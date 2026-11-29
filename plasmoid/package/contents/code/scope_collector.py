# SPDX-License-Identifier: GPL-2.0-or-later
"""Client for the optional, system-installed per-user IP collector."""

import os
import socket
import struct
import time

HEADER = struct.Struct("<4sI")
ROW = struct.Struct("<QI16sQQ")
MAX_ROWS = 4096


class ScopeCollector:
    def __init__(self):
        uid = os.getuid()
        self.endpoint = "/run/netwatch-collector/%d.sock" % uid
        self.root = "/sys/fs/cgroup/user.slice/user-%d.slice" % uid
        self.client = None
        self.paths = {}
        self._scanned_ids = set()
        self.retry = 0
        self.unresolved = set()
        self.next_scan = 0

    def close(self):
        if self.client is not None:
            self.client.close()
            self.client = None
        self.paths.clear()
        self._scanned_ids.clear()
        self.unresolved = set()
        self.next_scan = 0

    def _read(self, size, deadline):
        data = bytearray()
        while len(data) < size:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError("collector sample timed out")
            self.client.settimeout(remaining)
            chunk = self.client.recv(size - len(data))
            if not chunk:
                raise EOFError
            data.extend(chunk)
        return data

    def _scan(self, retained):
        # A scope can exit after the collector switched to the next window.
        # Keep paths from the preceding scan so that window can still use them.
        keep = retained | self._scanned_ids
        paths = {cg: path for cg, path in self.paths.items() if cg in keep}
        scanned_ids = set()
        for directory, _, _ in os.walk(self.root):
            try:
                cg = os.stat(directory).st_ino
            except OSError:
                continue
            scanned_ids.add(cg)
            paths[cg] = directory
        self._scanned_ids = scanned_ids
        self.paths = paths
        self.unresolved = retained - paths.keys()

    def read_window(self, *, timeout):
        now = time.monotonic()
        if now < self.retry:
            return None
        try:
            if self.client is None:
                self.client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                self.client.settimeout(0.5)
                self.client.connect(self.endpoint)
            deadline = now + timeout
            self.client.settimeout(timeout)
            self.client.sendall(b"S")
            magic, count = HEADER.unpack(self._read(HEADER.size, deadline))
            if magic == b"NWL1" and count == 0:
                return None
            if magic != b"NWD1" or count >= MAX_ROWS:
                raise ValueError("invalid collector window")
            ids = set()
            deltas = []
            for cg, family, addr, rx, tx in ROW.iter_unpack(self._read(count * ROW.size, deadline)):
                if not cg or family not in (4, 6):
                    raise ValueError("invalid collector row")
                ids.add(cg)
                peer = socket.inet_ntop(socket.AF_INET if family == 4 else socket.AF_INET6,
                                       addr[:4] if family == 4 else addr)
                deltas.append((cg, peer, rx, tx))
            if now >= self.next_scan or ids - self.paths.keys() - self.unresolved:
                self._scan(ids)
                self.next_scan = now + 5
            return deltas
        except (OSError, EOFError, ValueError):
            self.close()
            self.retry = now + 30
            return None
