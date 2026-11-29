#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise an installed collector as a normal user in a disposable app scope."""

import os
from pathlib import Path
import socket
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "plasmoid/package/contents/code"))
from scope_collector import ScopeCollector


def exchange(family, ip, kind):
    payload = b"netwatch-test" * 64
    with socket.socket(family, kind) as receiver, socket.socket(family, kind) as sender:
        receiver.bind((ip, 0))
        sender.settimeout(2)
        receiver.settimeout(2)
        if kind == socket.SOCK_DGRAM:
            sender.sendto(payload, receiver.getsockname())
            assert receiver.recv(4096) == payload
        else:
            receiver.listen()
            sender.connect(receiver.getsockname())
            with receiver.accept()[0] as peer:
                sender.sendall(payload)
                assert peer.recv(len(payload), socket.MSG_WAITALL) == payload
    return len(payload)


def main():
    relative = next(line[3:] for line in Path("/proc/self/cgroup").read_text().splitlines()
                    if line.startswith("0::"))
    scope = Path("/sys/fs/cgroup") / relative.lstrip("/")
    collector = ScopeCollector()
    try:
        # Discard traffic from before the first exchange.
        if collector.read_window(timeout=1.0) is None:
            sys.exit("Collector unavailable. Enable its socket for UID %d in a test account." % os.getuid())
        for family, ip in [(socket.AF_INET, "127.0.0.1"), (socket.AF_INET6, "::1")]:
            for kind in (socket.SOCK_DGRAM, socket.SOCK_STREAM):
                size = exchange(family, ip, kind)
                rows = collector.read_window(timeout=1.0)
                assert rows is not None, "collector lost the sample"
                assert any(cg == scope.stat().st_ino and addr == ip and rx >= size and tx >= size
                           for cg, addr, rx, tx in rows), (family, kind, rows)
                print("%s %s accounted after socket close" % (ip, kind.name))
    finally:
        collector.close()


if __name__ == "__main__":
    main()
