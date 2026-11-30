# SPDX-License-Identifier: GPL-2.0-or-later
"""Read TCP and cgroup counters over disjoint accounting windows."""

import collections
import ipaddress
import socket
import struct
import time
from typing import NamedTuple


Sock = collections.namedtuple("Sock", "proto family state lip lport rip rport uid inode rx tx cgroup", defaults=[None])


def _addr(family, raw):
    if family == socket.AF_INET:
        return socket.inet_ntop(socket.AF_INET, raw[:4])
    a = ipaddress.IPv6Address(raw)
    if a.ipv4_mapped:
        return str(a.ipv4_mapped)
    return str(a)


def netlink_sockets():
    """Read TCP and UDP socket records through NETLINK_SOCK_DIAG."""
    out = []
    nl = socket.socket(socket.AF_NETLINK, socket.SOCK_RAW, 4)
    nl.settimeout(2)
    try:
        seq = 0
        for proto in (socket.IPPROTO_TCP, socket.IPPROTO_UDP):
            for family in (socket.AF_INET, socket.AF_INET6):
                seq += 1
                ext = 1 << (2 - 1) if proto == socket.IPPROTO_TCP else 0  # INET_DIAG_INFO
                sockid = struct.pack(">HH16s16s", 0, 0, b"\0" * 16, b"\0" * 16) + struct.pack("=III", 0, 0, 0)
                req = struct.pack("=BBBBI", family, proto, ext, 0, 0xFFFFFFFF) + sockid
                nl.send(struct.pack("=IHHII", 16 + len(req), 20, 0x301, seq, 0) + req)
                done = False
                while not done:
                    data = nl.recv(1 << 17)
                    off = 0
                    while off + 16 <= len(data):
                        ln, typ, _fl, _sq, _pid = struct.unpack_from("=IHHII", data, off)
                        if ln < 16:
                            done = True
                            break
                        if typ == 3:  # NLMSG_DONE
                            done = True
                            break
                        if typ == 2:  # NLMSG_ERROR
                            raise OSError("sock_diag error")
                        body = off + 16
                        fam, state = data[body], data[body + 1]
                        sport, dport = struct.unpack_from(">HH", data, body + 4)
                        src = data[body + 8:body + 24]
                        dst = data[body + 24:body + 40]
                        uid, inode = struct.unpack_from("=II", data, body + 64)
                        rx = tx = cgroup = None
                        a = body + 72
                        end = off + ln
                        while a + 4 <= end:
                            alen, atyp = struct.unpack_from("=HH", data, a)
                            if alen < 4 or a + alen > end:
                                break
                            if atyp == 2 and alen - 4 >= 136:
                                tx, rx = struct.unpack_from("=QQ", data, a + 4 + 120)
                            elif atyp == 21 and alen == 12:  # INET_DIAG_CGROUP_ID
                                cgroup, = struct.unpack_from("=Q", data, a + 4)
                            a += (alen + 3) & ~3
                        out.append(Sock("tcp" if proto == socket.IPPROTO_TCP else "udp", fam, state,
                                        _addr(fam, src), sport, _addr(fam, dst), dport, uid, inode, rx, tx, cgroup))
                        off += (ln + 3) & ~3
    finally:
        nl.close()
    return out


def proc_sockets():
    """Read TCP and UDP socket records from /proc/net. These records contain no byte counters."""
    out = []
    for proto in ("tcp", "udp"):
        for fam, suffix in ((socket.AF_INET, ""), (socket.AF_INET6, "6")):
            try:
                with open("/proc/net/%s%s" % (proto, suffix)) as f:
                    lines = f.readlines()[1:]
            except OSError:
                continue
            for line in lines:
                c = line.split()
                (la, lp), (ra, rp) = c[1].split(":"), c[2].split(":")

                def dec(h):
                    b = bytes.fromhex(h)
                    # stored as host-order 32-bit words
                    b = b"".join(b[i:i + 4][::-1] for i in range(0, len(b), 4))
                    return _addr(fam, b if fam == socket.AF_INET6 else b[:4])
                out.append(Sock(proto, fam, int(c[3], 16), dec(la), int(lp, 16), dec(ra), int(rp, 16),
                                int(c[7]), int(c[9]), None, None))
    return out


class AttributionWindow(NamedTuple):
    sockets: list
    continuous_tcp: bool
    scope_rows: list
    scope_paths: dict


class AttributionSampler:
    def __init__(self, collector, log):
        self._collector = collector
        self._log = log
        self._primed = False
        self._retry_at = 0
        self._last_tcp_ok = None
        self.cgroup_active = False
        self.source_changed = False

    @property
    def diagnostics_unavailable(self):
        return self._last_tcp_ok is False

    def reset(self, *, disconnect):
        if disconnect:
            self._collector.close()
            self.cgroup_active = False
        self._primed = False
        self.source_changed = False

    def _read_sockets(self):
        clock = time.monotonic()
        if not self.diagnostics_unavailable or clock >= self._retry_at:
            try:
                sockets = netlink_sockets()
            except OSError as exc:
                if not self.diagnostics_unavailable:
                    self._log("sock_diag unavailable, falling back to /proc/net: %s" % exc)
                self._last_tcp_ok = False
                self._retry_at = clock + 30
            else:
                if self.diagnostics_unavailable:
                    self._log("sock_diag available again")
                self._last_tcp_ok = True
                return sockets
        return proc_sockets()

    def sample(self):
        """Read the socket counters and return any complete IP window."""
        # Close an active IP window before reading the TCP counters.
        rows = self._collector.read_window(timeout=0.4) if self._primed else None
        had_tcp = self._last_tcp_ok is True
        sockets = self._read_sockets()
        active = rows is not None
        if not active:
            # Discard IP bytes through this TCP snapshot before the next IP window.
            self._primed = self._collector.read_window(timeout=1.0) is not None
        self.source_changed = self.cgroup_active != active
        self.cgroup_active = active
        return AttributionWindow(sockets, had_tcp and self._last_tcp_ok, rows or [],
                                 self._collector.paths if active else {})
