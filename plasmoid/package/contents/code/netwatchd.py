#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""netwatchd - unprivileged data collector for the Plasma NetWatch widget.

The widget starts this script with `ensure`, which launches a small per-user
daemon (if one is not already running) and hands it the widget configuration.
The daemon samples once per interval and writes two JSON snapshots into
$XDG_RUNTIME_DIR/netwatch/:

  live.json     interface rates, per-application rates, connections
  history.json  aggregated traffic history (day/week/month/year), data limit

History is stored in $XDG_DATA_HOME/netwatch/history.sqlite.

Data sources (no root required):
  * /proc/net/dev                  interface byte counters
  * NETLINK_SOCK_DIAG              every TCP/UDP socket, with tcp_info byte
                                   counters (bytes_received / bytes_acked)
  * /proc/<pid>/fd                 socket inode -> process (own processes only)
  * /proc/<pid>/cgroup             systemd app scope -> desktop entry

An optional system-installed cgroup collector reports per-app IP bytes,
including UDP and connections between polls. Other traffic falls back to
socket diagnostics or is reported as unattributed.
"""

import argparse
import collections
import fcntl
import ipaddress
import json
import os
import queue
import re
import signal
import socket
import sqlite3
import struct
import subprocess
import sys
import threading
import time

from scope_collector import ScopeCollector

VERSION = 1

# --------------------------------------------------------------------------
# Paths

def runtime_dir():
    base = os.environ.get("XDG_RUNTIME_DIR") or "/tmp/netwatch-%d" % os.getuid()
    return os.path.join(base, "netwatch")


def data_dir():
    base = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
    return os.path.join(base, "netwatch")


RUN = runtime_dir()
LIVE = os.path.join(RUN, "live.json")
HISTORY = os.path.join(RUN, "history.json")
CONFIG = os.path.join(RUN, "config.json")
LOCK = os.path.join(RUN, "daemon.lock")
HEARTBEAT = os.path.join(RUN, "heartbeat")
LOG = os.path.join(RUN, "daemon.log")
DB = os.path.join(data_dir(), "history.sqlite")

DEFAULT_CONFIG = {
    "interval": 1.0,
    "attribution": "app",          # app | totals
    "unknownProcesses": "exe",     # exe | group | hide
    "resolveNames": True,
    "serviceNames": True,
    "keepClosed": 600,             # seconds, 0 = drop immediately
    "includeLan": True,
    "includeLoopback": False,
    "storeDomains": False,
    "perAppHistory": True,
    "retentionDays": 365,          # 0 = forever
    "minuteHours": 48,
    "countVirtual": False,
    "excludedInterfaces": [],
    "limitEnabled": False,
    "limitBytes": 250 * 10**9,
    "cycleDay": 1,
    "warnPercent": 90,
}

IDLE_EXIT = 900  # exit when no widget touched the heartbeat for 15 min


def ensure_dirs():
    os.makedirs(RUN, mode=0o700, exist_ok=True)
    os.makedirs(data_dir(), mode=0o700, exist_ok=True)


def write_atomic(path, text):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        f.write(text)
    os.replace(tmp, path)


def log(msg):
    try:
        with open(LOG, "a") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg + "\n")
        if os.path.getsize(LOG) > 256 * 1024:
            with open(LOG) as f:
                tail = f.readlines()[-200:]
            write_atomic(LOG, "".join(tail))
    except OSError:
        pass


def load_config():
    cfg = dict(DEFAULT_CONFIG)
    try:
        with open(CONFIG) as f:
            user = json.load(f)
        for k, v in user.items():
            if k in cfg:
                cfg[k] = v
    except (OSError, ValueError):
        pass
    cfg["interval"] = min(10.0, max(0.5, float(cfg["interval"])))
    cfg["cycleDay"] = min(28, max(1, int(cfg["cycleDay"])))
    return cfg

# --------------------------------------------------------------------------
# Interfaces

def read_ifaces():
    out = {}
    with open("/proc/net/dev") as f:
        for line in f.readlines()[2:]:
            name, rest = line.split(":", 1)
            cols = rest.split()
            out[name.strip()] = (int(cols[0]), int(cols[8]))
    return out


def iface_kind(name):
    if name == "lo":
        return "loopback"
    p = "/sys/class/net/" + name
    if os.path.exists(p + "/wireless") or os.path.exists(p + "/phy80211"):
        return "wifi"
    if os.path.exists(p + "/device"):
        try:
            # WWAN modems expose a device too
            with open(p + "/uevent") as f:
                if "DEVTYPE=wwan" in f.read():
                    return "mobile"
        except OSError:
            pass
        return "ethernet"
    if name.startswith(("tun", "wg", "tap", "ppp", "vpn")):
        return "vpn"
    return "virtual" if os.path.exists(p) else "unknown"


def default_route_iface():
    best = None
    try:
        with open("/proc/net/route") as f:
            for line in f.readlines()[1:]:
                c = line.split()
                if c[1] == "00000000" and int(c[3], 16) & 1:
                    metric = int(c[6])
                    if best is None or metric < best[1]:
                        best = (c[0], metric)
    except OSError:
        pass
    if best:
        return best[0]
    try:
        with open("/proc/net/ipv6_route") as f:
            for line in f:
                c = line.split()
                if c[0] == "0" * 32 and c[1] == "00" and c[9] != "lo":
                    return c[9]
    except OSError:
        pass
    return None


def iface_ipv4(name):
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            res = fcntl.ioctl(s.fileno(), 0x8915, struct.pack("256s", name[:15].encode()))
            return socket.inet_ntoa(res[20:24])
        finally:
            s.close()
    except OSError:
        return None


class NetName:
    """Connection name from NetworkManager, looked up in the background."""

    def __init__(self):
        self.cache = {}
        self.busy = set()

    def get(self, iface):
        now = time.time()
        hit = self.cache.get(iface)
        if (hit is None or now - hit[1] > 30) and iface not in self.busy:
            self.busy.add(iface)
            threading.Thread(target=self._lookup, args=(iface,), daemon=True).start()
        return hit[0] if hit else None

    def _lookup(self, iface):
        name = None
        try:
            r = subprocess.run(["nmcli", "-t", "-g", "GENERAL.CONNECTION", "device", "show", iface],
                               capture_output=True, text=True, timeout=3)
            name = r.stdout.strip().replace("\\:", ":") or None
        except (OSError, subprocess.SubprocessError):
            pass
        self.cache[iface] = (name, time.time())
        self.busy.discard(iface)

# --------------------------------------------------------------------------
# Sockets

TCP_STATES = {1: "Established", 2: "Connecting", 3: "Connecting", 4: "Closing", 5: "Closing",
              6: "Time wait", 7: "Closed", 8: "Close wait", 9: "Closing", 10: "Listen", 11: "Closing"}

Sock = collections.namedtuple("Sock", "proto family state lip lport rip rport uid inode rx tx cgroup", defaults=[None])


def _addr(family, raw):
    if family == socket.AF_INET:
        return socket.inet_ntop(socket.AF_INET, raw[:4])
    a = ipaddress.IPv6Address(raw)
    if a.ipv4_mapped:
        return str(a.ipv4_mapped)
    return str(a)


def netlink_sockets():
    """Dump TCP and UDP sockets through NETLINK_SOCK_DIAG."""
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
    """Fallback without byte counters: /proc/net/{tcp,udp}{,6}."""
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


def is_loopback(ip):
    try:
        return ipaddress.ip_address(ip).is_loopback
    except ValueError:
        return False


def is_lan(ip):
    try:
        a = ipaddress.ip_address(ip)
        return a.is_private or a.is_link_local
    except ValueError:
        return False


SERVICES = {22: "SSH", 53: "DNS", 80: "HTTP", 443: "HTTPS", 465: "SMTPS", 587: "SMTP", 993: "IMAPS",
            995: "POP3S", 143: "IMAP", 853: "DNS over TLS", 1716: "KDE Connect", 3478: "STUN",
            5222: "XMPP", 5228: "Google Play", 5353: "mDNS", 6881: "BitTorrent", 8080: "HTTP alt",
            8443: "HTTPS alt", 8448: "Matrix", 51413: "BitTorrent", 3074: "Xbox Live", 27015: "Steam",
            27036: "Steam", 4070: "Spotify", 19302: "STUN", 6697: "IRC (TLS)", 1194: "OpenVPN",
            51820: "WireGuard"}


def service_name(port, proto):
    if port in SERVICES:
        return SERVICES[port]
    try:
        return socket.getservbyport(port, proto).upper()
    except OSError:
        return None


class Resolver:
    """Reverse DNS with a cache, worked off by background threads."""

    def __init__(self):
        self.cache = {}
        self.q = queue.Queue()
        self.pending = set()
        for _ in range(3):
            threading.Thread(target=self._work, daemon=True).start()

    def get(self, ip):
        hit = self.cache.get(ip)
        if hit and time.time() - hit[1] < 3600:
            return hit[0]
        if ip not in self.pending and len(self.pending) < 256:
            self.pending.add(ip)
            self.q.put(ip)
        return hit[0] if hit else None

    def _work(self):
        while True:
            ip = self.q.get()
            try:
                host = socket.gethostbyaddr(ip)[0]
            except (OSError, UnicodeError):
                host = None
            self.cache[ip] = (host, time.time())
            self.pending.discard(ip)

# --------------------------------------------------------------------------
# Processes and applications

def btime():
    with open("/proc/stat") as f:
        for line in f:
            if line.startswith("btime"):
                return int(line.split()[1])
    return 0


BOOT = btime()
HZ = os.sysconf("SC_CLK_TCK") if hasattr(os, "sysconf") else 100


def scan_socket_owners(wanted, unreadable):
    """Map socket inode -> pid for the processes we are allowed to inspect."""
    owners = {}
    for ent in os.scandir("/proc"):
        if not ent.name.isdigit():
            continue
        pid = int(ent.name)
        if pid in unreadable:
            continue
        fd_dir = "/proc/%d/fd" % pid
        try:
            fds = os.listdir(fd_dir)
        except (PermissionError, FileNotFoundError, ProcessLookupError):
            unreadable.add(pid)
            continue
        for fd in fds:
            try:
                target = os.readlink(fd_dir + "/" + fd)
            except OSError:
                continue
            if target.startswith("socket:["):
                ino = int(target[8:-1])
                if ino in wanted and ino not in owners:
                    owners[ino] = pid
    return owners


DESKTOP_DIRS = None


def desktop_dirs():
    home = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
    dirs = [home] + (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
    dirs += [os.path.expanduser("~/.local/share/flatpak/exports/share"), "/var/lib/flatpak/exports/share"]
    seen, out = set(), []
    for d in dirs:
        p = os.path.join(d, "applications")
        if p not in seen and os.path.isdir(p):
            seen.add(p)
            out.append(p)
    return out


class DesktopIndex:
    def __init__(self):
        self.by_id = {}
        self.by_exec = {}
        self.by_wmclass = {}
        self.loaded = 0
        lang = (os.environ.get("LANGUAGE") or os.environ.get("LC_MESSAGES") or os.environ.get("LANG") or "")
        lang = lang.split(":")[0].split(".")[0]
        self.langs = [x for x in (lang, lang.split("_")[0]) if x and x not in ("C", "POSIX")]

    def refresh(self):
        if time.time() - self.loaded < 300:
            return
        self.loaded = time.time()
        by_id, by_exec, by_wm = {}, {}, {}
        for d in reversed(desktop_dirs()):  # earlier dirs win
            for root, _dirs, files in os.walk(d):
                for fn in files:
                    if not fn.endswith(".desktop"):
                        continue
                    path = os.path.join(root, fn)
                    did = os.path.relpath(path, d)[:-8].replace("/", "-")
                    e = self._parse(path)
                    if not e or e.get("Type", "Application") != "Application":
                        continue
                    entry = {"id": did, "name": e.get("_name") or did, "icon": e.get("Icon") or "application-x-executable"}
                    by_id[did] = entry
                    by_id.setdefault(did.lower(), entry)
                    ex = e.get("Exec", "").split()
                    if ex:
                        prog = ex[0]
                        if prog in ("env", "/usr/bin/env"):
                            prog = next((x for x in ex[1:] if "=" not in x), "")
                        if prog and prog not in ("flatpak", "/usr/bin/flatpak", "sh", "bash", "python3"):
                            base = os.path.basename(prog)
                            if not e.get("NoDisplay") == "true" or base not in by_exec:
                                by_exec[base] = entry
                    if e.get("StartupWMClass"):
                        by_wm[e["StartupWMClass"].lower()] = entry
        self.by_id, self.by_exec, self.by_wmclass = by_id, by_exec, by_wm

    def _parse(self, path):
        e = {}
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                section = None
                for line in f:
                    line = line.strip()
                    if line.startswith("["):
                        section = line
                        continue
                    if section != "[Desktop Entry]" or "=" not in line:
                        continue
                    k, v = line.split("=", 1)
                    k = k.strip()
                    e[k] = v.strip()
        except OSError:
            return None
        name = None
        for lg in self.langs:
            name = name or e.get("Name[%s]" % lg)
        e["_name"] = name or e.get("Name")
        return e

    def lookup_id(self, app_id):
        for cand in (app_id, app_id.lower()):
            if cand in self.by_id:
                return self.by_id[cand]
        return None


def unescape_unit(s):
    return re.sub(r"\\x([0-9a-fA-F]{2})", lambda m: chr(int(m.group(1), 16)), s)


def scope_app_id(cgroup_text):
    """Application ID from a systemd app unit (app-<id>-<rand>.scope etc.)."""
    flatpak = False
    for line in cgroup_text.splitlines():
        path = line.split(":", 2)[-1]
        for part in reversed(path.split("/")):
            if not part.startswith("app-"):
                continue
            name = part
            if name.endswith(".scope"):
                name = name[:-6]
                name = re.sub(r"-[0-9a-zA-Z]+$", "", name) if "-" in name[4:] else name
            elif name.endswith(".service"):
                name = name[:-8]
                name = name.split("@", 1)[0]
            else:
                continue
            name = name[4:]
            launcher, sep, app_id = name.partition("-")
            if sep and launcher.lower() in ("flatpak", "kde", "gnome"):
                name = app_id
                flatpak = launcher.lower() == "flatpak"
            return unescape_unit(name), flatpak
    return None, flatpak


class ProcInfo:
    def __init__(self):
        self.cache = {}  # pid -> info
        self.users = {}

    def user(self, uid):
        if uid not in self.users:
            try:
                import pwd
                self.users[uid] = pwd.getpwuid(uid).pw_name
            except (KeyError, ImportError):
                self.users[uid] = str(uid)
        return self.users[uid]

    def get(self, pid):
        try:
            with open("/proc/%d/stat" % pid) as f:
                stat = f.read()
        except OSError:
            self.cache.pop(pid, None)
            return None
        rp = stat.rfind(")")
        fields = stat[rp + 2:].split()
        start = int(fields[19])
        hit = self.cache.get(pid)
        if hit and hit["_start"] == start:
            return hit
        info = {"_start": start, "pid": pid, "started": BOOT + start // HZ,
                "comm": stat[stat.find("(") + 1:rp], "ppid": int(fields[1])}
        try:
            info["exe"] = os.readlink("/proc/%d/exe" % pid)
        except OSError:
            info["exe"] = None
        try:
            with open("/proc/%d/cmdline" % pid, "rb") as f:
                info["cmd"] = f.read().replace(b"\0", b" ").decode(errors="replace").strip()
        except OSError:
            info["cmd"] = ""
        try:
            with open("/proc/%d/cgroup" % pid) as f:
                info["cgroup"] = f.read()
        except OSError:
            info["cgroup"] = ""
        try:
            info["uid"] = os.stat("/proc/%d" % pid).st_uid
        except OSError:
            info["uid"] = -1
        self.cache[pid] = info
        return info

    def prune(self, alive):
        for pid in list(self.cache):
            if pid not in alive:
                del self.cache[pid]


INTERPRETERS = {"python", "python3", "perl", "ruby", "node", "bash", "sh", "java", "lua"}


def desktop_for_scope(path, desk):
    app_id, flatpak = scope_app_id(path)
    entry = desk.lookup_id(app_id) if app_id else None
    if entry is None and app_id and flatpak:
        entry = {"id": app_id, "name": app_id.split(".")[-1], "icon": app_id}
    return entry, flatpak


def identify(info, desk, unknown_mode):
    """Return (key, meta) for a process."""
    entry, flatpak = desktop_for_scope(info["cgroup"], desk)
    exe = info.get("exe") or ""
    base = os.path.basename(exe.split(" (deleted)")[0]) if exe else info["comm"]
    interp = base in INTERPRETERS or re.match(r"(python|perl|ruby|node)[\d.]*$", base or "")
    if entry is None and not interp:
        entry = desk.by_exec.get(base) or desk.by_exec.get(info["comm"]) or desk.by_wmclass.get(info["comm"].lower())
    if entry is not None:
        return "app:" + entry["id"], {"name": entry["name"], "icon": entry["icon"], "unknown": False,
                                      "flatpak": flatpak, "desktopId": entry["id"]}
    if unknown_mode == "hide":
        return None, None
    if unknown_mode == "group":
        return "other", {"name": "Other processes", "icon": "application-x-executable", "unknown": True,
                         "flatpak": False, "group": True}
    name = info["comm"] if interp else (base or info["comm"])
    if interp:
        # Name scripts after the script, keep the interpreter as executable.
        args = info["cmd"].split()
        script = None
        if "-m" in args[1:-1]:
            script = args[args.index("-m") + 1]
        elif "-c" not in args:
            script = next((a for a in args[1:] if not a.startswith("-")), None)
        if script:
            name = "%s (%s)" % (name, os.path.basename(script))
    return "exe:" + (exe or info["comm"]) + ":" + name, {"name": name, "icon": "application-x-executable",
                                                          "unknown": True, "flatpak": flatpak}

# --------------------------------------------------------------------------
# History database

class History:
    def __init__(self, path):
        self.path = path
        self.db = sqlite3.connect(path, timeout=5)
        self.db.execute("PRAGMA journal_mode=WAL")
        self.db.executescript("""
            CREATE TABLE IF NOT EXISTS traffic(res INTEGER, bucket INTEGER, iface TEXT, rx INTEGER, tx INTEGER,
                                               PRIMARY KEY(res, bucket, iface));
            CREATE TABLE IF NOT EXISTS app_day(day TEXT, app TEXT, name TEXT, icon TEXT, rx INTEGER, tx INTEGER,
                                               PRIMARY KEY(day, app));
            CREATE TABLE IF NOT EXISTS host_day(day TEXT, app TEXT, host TEXT, rx INTEGER, tx INTEGER,
                                                PRIMARY KEY(day, app, host));
            CREATE TABLE IF NOT EXISTS iface_kind(iface TEXT PRIMARY KEY, kind TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT);
        """)
        self.db.commit()

    def add_traffic(self, minute, per_iface):
        self.db.executemany(
            "INSERT INTO traffic VALUES(60, ?, ?, ?, ?) ON CONFLICT(res, bucket, iface) "
            "DO UPDATE SET rx = rx + excluded.rx, tx = tx + excluded.tx",
            [(minute, i, rx, tx) for i, (rx, tx) in per_iface.items() if rx or tx])

    def add_apps(self, day, per_app):
        self.db.executemany(
            "INSERT INTO app_day VALUES(?, ?, ?, ?, ?, ?) ON CONFLICT(day, app) "
            "DO UPDATE SET rx = rx + excluded.rx, tx = tx + excluded.tx, name = excluded.name, icon = excluded.icon",
            [(day, k, m[0], m[1], rx, tx) for k, (m, rx, tx) in per_app.items() if rx or tx])

    def add_hosts(self, day, per_host):
        self.db.executemany(
            "INSERT INTO host_day VALUES(?, ?, ?, ?, ?) ON CONFLICT(day, app, host) "
            "DO UPDATE SET rx = rx + excluded.rx, tx = tx + excluded.tx",
            [(day, a, h, rx, tx) for (a, h), (rx, tx) in per_host.items() if rx or tx])

    def iface_kinds(self):
        return dict(self.db.execute("SELECT iface, kind FROM iface_kind"))

    def add_iface_kinds(self, kinds):
        self.db.executemany("INSERT INTO iface_kind VALUES(?, ?) ON CONFLICT(iface) "
                            "DO UPDATE SET kind = excluded.kind", kinds.items())

    def delete_hosts(self):
        self.db.execute("DELETE FROM host_day")

    def commit(self):
        self.db.commit()

    def app_today(self, day):
        return {r[0]: (r[1], r[2]) for r in self.db.execute("SELECT app, rx, tx FROM app_day WHERE day = ?", (day,))}

    def hosts_today(self, day):
        out = collections.defaultdict(dict)
        for a, h, rx, tx in self.db.execute("SELECT app, host, rx, tx FROM host_day WHERE day = ?", (day,)):
            out[a][h] = rx + tx
        return out

    def rollup(self, cfg):
        now = int(time.time())
        cut_min = local_hour(now - int(cfg["minuteHours"]) * 3600)
        rows = self.db.execute("SELECT bucket, iface, rx, tx FROM traffic WHERE res = 60 AND bucket < ?",
                               (cut_min,)).fetchall()
        self._move(rows, 60, 3600, local_hour)
        rows = self.db.execute("SELECT bucket, iface, rx, tx FROM traffic WHERE res = 3600 AND bucket < ?",
                               (add_days(now, -62),)).fetchall()
        self._move(rows, 3600, 86400, local_midnight)
        days = int(cfg["retentionDays"])
        if days > 0:
            cut = add_days(now, -days)
            self.db.execute("DELETE FROM traffic WHERE bucket < ?", (cut,))
            cday = time.strftime("%Y-%m-%d", time.localtime(cut))
            self.db.execute("DELETE FROM app_day WHERE day < ?", (cday,))
            self.db.execute("DELETE FROM host_day WHERE day < ?", (cday,))
        if not cfg["storeDomains"]:
            self.delete_hosts()
        self.db.commit()

    def _move(self, rows, src_res, dst_res, binfn):
        if not rows:
            return
        agg = collections.defaultdict(lambda: [0, 0])
        for b, i, rx, tx in rows:
            a = agg[(binfn(b), i)]
            a[0] += rx
            a[1] += tx
        self.db.executemany(
            "INSERT INTO traffic VALUES(?, ?, ?, ?, ?) ON CONFLICT(res, bucket, iface) "
            "DO UPDATE SET rx = rx + excluded.rx, tx = tx + excluded.tx",
            [(dst_res, b, i, v[0], v[1]) for (b, i), v in agg.items()])
        self.db.executemany("DELETE FROM traffic WHERE res = ? AND bucket = ? AND iface = ?",
                            [(src_res, b, i) for b, i, _rx, _tx in rows])

    def rows(self, start, end):
        return self.db.execute("SELECT bucket, iface, rx, tx FROM traffic WHERE bucket >= ? AND bucket < ?",
                               (start, end)).fetchall()

    def first(self):
        r = self.db.execute("SELECT MIN(bucket) FROM traffic").fetchone()
        return r[0] if r else None

    def clear(self):
        for t in ("traffic", "app_day", "host_day", "iface_kind"):
            self.db.execute("DELETE FROM " + t)
        self.db.commit()
        self.db.execute("VACUUM")


def local_midnight(ts):
    t = time.localtime(ts)
    return int(time.mktime((t.tm_year, t.tm_mon, t.tm_mday, 0, 0, 0, 0, 0, -1)))


def local_hour(ts):
    midnight = local_midnight(ts)
    return midnight + (ts - midnight) // 3600 * 3600


def add_days(ts, n):
    t = time.localtime(ts)
    return int(time.mktime((t.tm_year, t.tm_mon, t.tm_mday + n, 0, 0, 0, 0, 0, -1)))


def month_start(year, month, day=1):
    return int(time.mktime((year + (month - 1) // 12, (month - 1) % 12 + 1, day, 0, 0, 0, 0, 0, -1)))


def cycle_bounds(now, day):
    t = time.localtime(now)
    if t.tm_mday >= day:
        start = month_start(t.tm_year, t.tm_mon, day)
        end = month_start(t.tm_year, t.tm_mon + 1, day)
    else:
        start = month_start(t.tm_year, t.tm_mon - 1, day)
        end = month_start(t.tm_year, t.tm_mon, day)
    return start, end

# --------------------------------------------------------------------------
# Daemon

class Daemon:
    def __init__(self):
        self.cfg = load_config()
        self.cfg_mtime = self._mtime(CONFIG)
        self.hist = History(DB)
        if not self.cfg["storeDomains"]:
            with self.hist.db:
                self.hist.delete_hosts()
        self.res = Resolver()
        self.netname = NetName()
        self.desk = DesktopIndex()
        self.procs = ProcInfo()
        self.collector = ScopeCollector()
        self.covered_scopes = {}
        self.indexed_paths = None
        self.indexed_desktops = None
        self.collector_active = False
        self.source_transition = False
        self.started = time.time()
        self.prev_if = None
        self.prev_t = None
        self.socket_cfg = None        # filters from the last socket sample
        self.closed = collections.OrderedDict()  # key -> conn dict
        self.last_conns = {}
        self.owner_cache = {}         # inode -> pid
        self.unreadable = set()
        self.unreadable_reset = 0
        self.app_meta = {}
        self.app_hist = collections.defaultdict(lambda: collections.deque(maxlen=60))
        self.total_hist = collections.deque(maxlen=60)
        self.app_seen = {}
        self.app_today = {}
        self.host_today = collections.defaultdict(lambda: collections.defaultdict(int))
        self.cover = collections.deque(maxlen=30)
        self.pend_if = collections.defaultdict(lambda: [0, 0])
        self.iface_kinds = self.hist.iface_kinds()
        self.pend_kinds = {}
        self.pend_app = {}
        self.pend_host = collections.defaultdict(lambda: [0, 0])
        self.minute = None
        self.netlink_ok = True
        self.netlink_retry = 0
        self.last_history = 0
        self.last_rollup = 0
        self.stop = threading.Event()
        self._load_today(self.started)

    @staticmethod
    def _mtime(p):
        try:
            return os.stat(p).st_mtime
        except OSError:
            return 0

    def _load_today(self, now):
        day = time.strftime("%Y-%m-%d", time.localtime(now))
        self.app_today = {k: list(v) for k, v in self.hist.app_today(day).items()}
        self.host_today.clear()
        if self.cfg["storeDomains"]:
            for a, hosts in self.hist.hosts_today(day).items():
                self.host_today[a].update(hosts)
        start = local_midnight(now)
        tot = collections.defaultdict(lambda: [0, 0])
        for _b, i, rx, tx in self.hist.rows(start, add_days(start, 1)):
            tot[i][0] += rx
            tot[i][1] += tx
        self.today_if = tot
        self.day = day

    def history_iface_kind(self, name):
        return self.iface_kinds.get(name) or iface_kind(name)

    def counted(self, name, kind):
        if kind == "loopback":
            return False
        if name in self.cfg["excludedInterfaces"]:
            return False
        # VPN tunnels carry traffic that is also counted on the physical
        # interface underneath; adding both would double the totals.
        if kind in ("virtual", "vpn") and not self.cfg["countVirtual"]:
            return False
        return True

    @staticmethod
    def socket_included(cfg, loop, lan):
        return (cfg["includeLoopback"] or not loop) and (cfg["includeLan"] or not lan)

    def apply_config(self, cfg):
        old = self.cfg
        if old == cfg:
            return
        drop_hosts = old["storeDomains"] and not cfg["storeDomains"]
        self.flush(drop_hosts=drop_hosts)
        self.cfg = cfg
        if drop_hosts:
            self.host_today.clear()
        if any(old[k] != cfg[k] for k in ("attribution", "unknownProcesses")):
            self.socket_cfg = None
            self.last_conns.clear()
            self.closed.clear()
            self.app_meta.clear()
            self.app_hist.clear()
            self.app_seen.clear()
        if not cfg["keepClosed"]:
            self.closed.clear()
        if any(old[k] != cfg[k] for k in ("includeLan", "includeLoopback")):
            for key, conn in list(self.closed.items()):
                if not self.socket_included(cfg, is_loopback(conn["ip"]), conn["lan"]):
                    del self.closed[key]
        if any(old[k] != cfg[k] for k in ("attribution", "unknownProcesses", "includeLan", "includeLoopback",
                                           "countVirtual", "excludedInterfaces")):
            self.cover.clear()
            if cfg["attribution"] == "totals":
                self.collector.close()
            self.collector.primed = False
            self.indexed_paths = None
            self.covered_scopes = {}
            self.collector_active = False

    # ---- one sample -------------------------------------------------------
    def tick(self):
        now = time.time()
        cfg = self.cfg
        day = time.strftime("%Y-%m-%d", time.localtime(now))
        day_changed = day != self.day
        minute = int(now // 60 * 60)
        if self.minute != minute or day_changed:
            if self.minute is not None:
                self.flush()
            self.minute = minute
        if day_changed:
            self._load_today(now)

        ifs = read_ifaces()
        start = self.prev_t
        dt = (now - start) if start is not None else cfg["interval"]
        dt = max(dt, 0.05)
        ifaces = []
        tot_rx = tot_tx = 0
        excluded_traffic = False
        for name, (rx, tx) in sorted(ifs.items()):
            kind = iface_kind(name)
            if kind == "unknown":
                kind = self.iface_kinds.get(name, kind)
            elif kind != "loopback" and self.iface_kinds.get(name) != kind:
                self.iface_kinds[name] = self.pend_kinds[name] = kind
            drx = dtx = 0
            if self.prev_if and name in self.prev_if:
                prx, ptx = self.prev_if[name]
                drx, dtx = max(0, rx - prx), max(0, tx - ptx)
            counted = self.counted(name, kind)
            if kind != "loopback":
                p = self.pend_if[name]
                p[0] += drx
                p[1] += dtx
                t = self.today_if.setdefault(name, [0, 0])
                t[0] += drx
                t[1] += dtx
            if counted:
                tot_rx += drx
                tot_tx += dtx
            elif kind != "loopback" and (drx or dtx):
                excluded_traffic = True
            ifaces.append({"name": name, "kind": kind, "counted": counted, "dl": drx / dt, "ul": dtx / dt})
        self.prev_if = ifs
        self.prev_t = now

        conns, apps, attributed = [], [], (0, 0)
        app_start = None
        if cfg["attribution"] == "app":
            conns, apps, attributed, app_start = self.sample_sockets(start, now, dt)

        attr_total = attributed[0] + attributed[1]
        # Socket counters cover all interfaces. A percentage for the selected
        # interfaces is ambiguous when excluded traffic overlaps attributed bytes.
        self.cover.append((attr_total, tot_rx + tot_tx, bool(attr_total and excluded_traffic)))
        wa = sum(c[0] for c in self.cover)
        wt = sum(c[1] for c in self.cover)
        coverage = 1.0 if wt < 200 * 1024 else min(1.0, wa / wt)

        if cfg["attribution"] == "app":
            un_rx = max(0, tot_rx - attributed[0])
            un_tx = max(0, tot_tx - attributed[1])
            self._record_rate(self.app_hist["unattributed"], app_start, now, un_rx / dt, un_tx / dt)
            ut = self.app_today.setdefault("unattributed", [0, 0])
            ut[0] += un_rx
            ut[1] += un_tx
            if cfg["perAppHistory"]:
                pa = self.pend_app.setdefault("unattributed", [("Unattributed traffic", "network-workgroup"), 0, 0])
                pa[1] += un_rx
                pa[2] += un_tx
            if un_rx + un_tx > 0 or any(a["dl"] + a["ul"] for a in apps):
                apps.append({"id": "unattributed", "name": "Unattributed traffic", "icon": "network-workgroup",
                             "unattributed": True, "unknown": False, "flatpak": False,
                             "dl": un_rx / dt, "ul": un_tx / dt,
                             "todayRx": ut[0], "todayTx": ut[1], "conns": 0, "procs": 0,
                             "hist": self._rate_history(self.app_hist["unattributed"])})

        self._record_rate(self.total_hist, start, now, tot_rx / dt, tot_tx / dt)
        primary = default_route_iface()
        pk = iface_kind(primary) if primary else None
        today_counted = [v for k, v in self.today_if.items() if self.counted(k, self.history_iface_kind(k))]
        today_rx = sum(v[0] for v in today_counted)
        today_tx = sum(v[1] for v in today_counted)

        reasons = []
        if any(c[2] for c in self.cover):
            coverage = None
            reasons.append("interfaces")
        elif coverage < 0.8:
            if not self.collector_active and any(c["proto"] != "TCP" and c["app"] for c in conns if not c.get("closedAt")):
                reasons.append("udp")
            if any(not c["app"] for c in conns):
                reasons.append("foreign")
            if not self.netlink_ok:
                reasons.append("nocounters")
            if not reasons:
                reasons.append("overhead")
        if cfg["attribution"] == "app" and self.source_transition:
            coverage = None
            reasons.append("handoff")
        if not self.netlink_ok and not self.collector_active:
            coverage = None
            reasons = sorted(set(reasons + ["nocounters"]))

        live = {
            "version": VERSION, "ts": now, "interval": cfg["interval"], "monitoringSince": self.started,
            "attribution": cfg["attribution"],
            "appCollector": ("cgroup" if self.collector_active else "socket") if cfg["attribution"] == "app" else "off",
            "network": {"iface": primary, "kind": pk, "name": self.netname.get(primary) if primary else None,
                        "ip": iface_ipv4(primary) if primary else None},
            "dl": tot_rx / dt, "ul": tot_tx / dt, "todayRx": today_rx, "todayTx": today_tx,
            "interfaces": ifaces,
            "hist": self._rate_history(self.total_hist),
            "coverage": coverage, "limited": cfg["attribution"] == "app" and (coverage is None or coverage < 0.8),
            "limitedReasons": reasons,
            "apps": apps, "connections": conns,
        }
        write_atomic(LIVE, json.dumps(live, separators=(",", ":")))
        if day_changed or now - self.last_history > 60:
            if now - self.last_rollup > 3600:
                self.hist.rollup(cfg)
                self.last_rollup = now
            self.write_history(now)

    @staticmethod
    def _record_rate(history, start, end, dl, ul):
        if start is not None and end > start:
            history.append((start, end, round(dl), round(ul)))

    @staticmethod
    def _rate_history(history):
        if not history:
            return {"dl": [], "ul": [], "sampleStart": None, "sampleEnd": None}
        end = history[-1][1]
        end_ms = int(end * 1000)
        return {"dl": [sample[2] for sample in history], "ul": [sample[3] for sample in history],
                "sampleStart": history[0][0], "sampleEnd": end,
                "sampleOffsets": [int(sample[1] * 1000) - end_ms for sample in history]}

    def scope_metadata(self):
        """Use the same desktop identity for kernel cgroups and socket owners."""
        if self.indexed_paths is self.collector.paths and self.indexed_desktops == self.desk.loaded:
            return self.covered_scopes
        scopes = {}
        for cg, path in self.collector.paths.items():
            entry, flatpak = desktop_for_scope(path, self.desk)
            if entry:
                scopes[cg] = ("app:" + entry["id"], {"name": entry["name"], "icon": entry["icon"],
                              "desktopId": entry["id"], "flatpak": flatpak, "unknown": False})
        self.indexed_paths = self.collector.paths
        self.indexed_desktops = self.desk.loaded
        return scopes

    @staticmethod
    def app_group(groups, key, meta):
        if key not in groups:
            groups[key] = {"id": key, "dl": 0, "ul": 0, "conns": 0, "pids": set(),
                           "infos": [], "meta": meta}
        return groups[key]

    def credit(self, group, peer, rx, tx):
        group["dl"] += rx
        group["ul"] += tx
        if rx or tx:
            key = group["id"]
            self.host_today[key][peer] += rx + tx
            if self.cfg["storeDomains"] and self.cfg["perAppHistory"]:
                pending = self.pend_host[(key, peer)]
                pending[0] += rx
                pending[1] += tx

    def sample_sockets(self, start, now, dt):
        cfg = self.cfg
        # An accepted IP window ends before the warm TCP snapshot. A window
        # used for fallback must instead START the next IP window after TCP.
        # The two sources have different clocks and byte semantics.
        scope_deltas = self.collector.sample() if self.collector.primed else None
        was_active = self.collector_active
        self.collector_active = scope_deltas is not None
        self.source_transition = was_active != self.collector_active
        if not self.collector_active:
            self.indexed_paths = None
        clock = time.monotonic()
        baseline = self.socket_cfg is None or not self.netlink_ok
        if self.netlink_ok or clock >= self.netlink_retry:
            try:
                socks = netlink_sockets()
            except OSError as e:
                if self.netlink_ok:
                    log("sock_diag unavailable, falling back to /proc/net: %s" % e)
                self.netlink_ok = False
                self.netlink_retry = clock + 30
            else:
                if not self.netlink_ok:
                    log("sock_diag available again")
                self.netlink_ok = True
        if not self.netlink_ok:
            socks = proc_sockets()
        if not self.collector.primed:
            # Discard IP bytes accumulated up to this TCP sample, including
            # after an overflow or reconnect. The next accepted window is disjoint.
            self.collector.sample()
        sample_start = start if self.netlink_ok and not baseline else None

        # Retry missed owners and inaccessible processes periodically.
        if clock >= self.unreadable_reset:
            self.unreadable.clear()
            self.owner_cache = {ino: pid for ino, pid in self.owner_cache.items() if pid is not None}
            self.unreadable_reset = clock + 30
        # A socket outlives its owner when it was inherited or passed on
        # (fork, socket activation): forget owners that have exited so the
        # inode is looked up again.
        gone = {pid for pid in set(self.owner_cache.values())
                if pid is not None and not os.path.exists("/proc/%d" % pid)}
        if gone:
            self.owner_cache = {ino: pid for ino, pid in self.owner_cache.items() if pid not in gone}
        inodes = {s.inode for s in socks if s.inode}
        missing = inodes - set(self.owner_cache)
        if missing:
            self.owner_cache.update(scan_socket_owners(missing, self.unreadable))
            for ino in missing:
                self.owner_cache.setdefault(ino, None)
        for ino in list(self.owner_cache):
            if ino not in inodes:
                del self.owner_cache[ino]

        self.desk.refresh()
        self.covered_scopes = self.scope_metadata() if self.collector_active else {}
        if self.collector_active:
            sample_start = start
        my_uid = os.getuid()
        alive_pids = set()
        groups = {}   # key -> dict
        attributed = [0, 0]
        current = {}
        time_wait = {}
        for s in socks:
            if s.proto == "tcp" and s.state == 10:
                continue  # listening
            if s.rport == 0:
                continue  # unconnected UDP / not connected
            loop = is_loopback(s.rip)
            lan = is_lan(s.rip) and not loop
            if not self.socket_included(cfg, loop, lan):
                continue
            tup = (s.proto, s.lip, s.lport, s.rip, s.rport)
            if not s.inode:
                if s.state == 6:
                    time_wait[tup] = s
                continue
            key = "%s-%d" % (s.proto, s.inode)
            pid = self.owner_cache.get(s.inode)
            info = self.procs.get(pid) if pid else None
            akey = meta = None
            if info:
                alive_pids.add(pid)
                akey, meta = identify(info, self.desk, cfg["unknownProcesses"])
            prev = self.last_conns.get(key)
            if prev and prev["tuple"] != tup:
                prev = None
            closed = self.closed.pop(key, None)
            drx = dtx = 0
            if s.rx is not None and not baseline:
                if prev and prev["rx"] is not None:
                    drx, dtx = max(0, s.rx - prev["rx"]), max(0, s.tx - prev["tx"])
                elif (not prev and (not closed or closed["tuple"] != tup)
                      and self.socket_included(self.socket_cfg, loop, lan)):
                    drx, dtx = s.rx, s.tx
            first = prev["since"] if prev else now
            proto = "QUIC" if s.proto == "udp" and s.rport == 443 else s.proto.upper()
            state = TCP_STATES.get(s.state, "Active") if s.proto == "tcp" else "Active"
            host = self.res.get(s.rip) if cfg["resolveNames"] else None
            conn = {
                "id": key, "proto": proto, "state": state, "local": s.lip, "localPort": s.lport,
                "ip": s.rip, "port": s.rport, "host": host, "lan": lan,
                "svc": service_name(s.rport, s.proto) if cfg["serviceNames"] else None,
                "dl": drx / dt, "ul": dtx / dt, "rx": s.rx, "tx": s.tx, "since": first,
                "sinceApprox": first <= self.started + 1, "uid": s.uid,
                "user": self.procs.user(s.uid) if s.uid != my_uid else None,
                "pid": pid if info else None, "exe": info.get("exe") if info else None,
                "app": akey, "appName": meta["name"] if meta else None, "icon": meta["icon"] if meta else None,
                "tuple": tup,
            }
            current[key] = conn
            if akey:
                g = self.app_group(groups, akey, meta)
                g["conns"] += 1
                if pid not in g["pids"]:
                    g["pids"].add(pid)
                    g["infos"].append(info)
                # Socket rates remain visible on the individual connection.
                covered = s.uid == my_uid and s.cgroup in self.covered_scopes
                if not covered:
                    self.credit(g, host or s.rip, drx, dtx)
                    if not loop:
                        attributed[0] += drx
                        attributed[1] += dtx

        for cg, peer, rx, tx in scope_deltas or ():
            identity = self.covered_scopes.get(cg)
            if not identity:
                continue
            loop = is_loopback(peer)
            if not self.socket_included(cfg, loop, not loop and is_lan(peer)):
                continue
            akey, meta = identity
            host = self.res.get(peer) if cfg["resolveNames"] else None
            self.credit(self.app_group(groups, akey, meta), host or peer, rx, tx)
            if not loop:
                attributed[0] += rx
                attributed[1] += tx

        # Connections that went away since the last sample.
        keep = cfg["keepClosed"]
        for key, c in self.last_conns.items():
            if key in current or not self.socket_included(cfg, is_loopback(c["ip"]), c["lan"]):
                continue
            if keep > 0:
                c = dict(c, dl=0, ul=0, closedAt=now)
                c["state"] = "Time wait" if c["tuple"] in time_wait else "Closed"
                self.closed[key] = c
                self.closed.move_to_end(key)
        while self.closed and (len(self.closed) > 200 or
                               now - next(iter(self.closed.values()))["closedAt"] > keep):
            self.closed.popitem(last=False)
        self.last_conns = current
        self.socket_cfg = cfg

        # Applications
        apps = []
        for akey, g in groups.items():
            meta = g["meta"]
            if akey in self.app_meta and "last" in self.app_meta[akey] and "last" not in meta:
                meta["last"] = self.app_meta[akey]["last"]
            self.app_meta[akey] = meta
            self.app_seen[akey] = now
            self._record_rate(self.app_hist[akey], sample_start, now, g["dl"] / dt, g["ul"] / dt)
            t = self.app_today.setdefault(akey, [0, 0])
            t[0] += g["dl"]
            t[1] += g["ul"]
            if cfg["perAppHistory"]:
                pa = self.pend_app.setdefault(akey, [(meta["name"], meta["icon"]), 0, 0])
                pa[0] = (meta["name"], meta["icon"])
                pa[1] += g["dl"]
                pa[2] += g["ul"]
            infos = sorted(g["infos"], key=lambda i: i["started"])
            main = infos[0] if infos else None
            # remembered for when the app only has closed connections left
            if main:
                meta["last"] = {"pid": main["pid"], "exe": main.get("exe"), "cmd": main.get("cmd"),
                                "comm": main["comm"], "user": self.procs.user(main["uid"]), "started": main["started"]}
            doms = sorted(self.host_today[akey].items(), key=lambda kv: -kv[1])[:5]
            apps.append({
                "id": akey, "name": meta["name"], "icon": meta["icon"], "unknown": meta["unknown"],
                "flatpak": meta["flatpak"], "group": meta.get("group", False),
                "dl": g["dl"] / dt, "ul": g["ul"] / dt, "todayRx": t[0], "todayTx": t[1],
                "conns": g["conns"], "procs": len(g["pids"]), **(meta["last"] if main else {}),
                "hist": self._rate_history(self.app_hist[akey]), "domains": [[d, b] for d, b in doms],
            })
        # Apps that only have closed connections stay listed, idle.
        active_scope_apps = {identity[0] for identity in self.covered_scopes.values()}
        closed_apps = {c["app"] for c in self.closed.values() if c["app"]}
        for akey in list(self.app_hist):
            if akey in groups or akey == "unattributed":
                continue
            recently_sampled = akey in active_scope_apps and now - self.app_seen.get(akey, 0) <= 60
            if recently_sampled and akey not in closed_apps:
                self._record_rate(self.app_hist[akey], sample_start, now, 0, 0)
                continue
            if akey in closed_apps and akey in self.app_meta:
                self._record_rate(self.app_hist[akey], sample_start, now, 0, 0)
                meta = self.app_meta[akey]
                t = self.app_today.get(akey, [0, 0])
                apps.append(dict(meta.get("last", {}), **{
                             "id": akey, "name": meta["name"], "icon": meta["icon"], "unknown": meta["unknown"],
                             "flatpak": meta["flatpak"], "group": meta.get("group", False), "dl": 0, "ul": 0,
                             "todayRx": t[0], "todayTx": t[1], "conns": 0, "procs": 0, "idle": True,
                             "hist": self._rate_history(self.app_hist[akey]),
                             "domains": [[d, b] for d, b in sorted(self.host_today[akey].items(),
                                                                    key=lambda kv: -kv[1])[:5]]}))
            elif now - self.app_seen.get(akey, 0) > max(keep, 60):
                del self.app_hist[akey]
                self.app_meta.pop(akey, None)
                self.app_seen.pop(akey, None)
        apps.sort(key=lambda a: -(a["dl"] + a["ul"] * 0.001))
        self.procs.prune(alive_pids)

        out_conns = []
        for c in list(current.values()) + list(reversed(self.closed.values())):
            c = dict(c)
            c.pop("tuple", None)
            out_conns.append(c)
        active = [c for c in out_conns if not c.get("closedAt")]
        active.sort(key=lambda c: -(c["dl"] + c["ul"]))
        closed = [c for c in out_conns if c.get("closedAt")]
        return active[:400] + closed[:150], apps, attributed, sample_start

    # ---- persistence ------------------------------------------------------
    def flush(self, drop_hosts=False):
        with self.hist.db:
            if self.minute is not None and self.pend_if:
                self.hist.add_traffic(self.minute, self.pend_if)
            if self.pend_kinds:
                self.hist.add_iface_kinds(self.pend_kinds)
            if self.cfg["perAppHistory"] and self.pend_app:
                self.hist.add_apps(self.day, self.pend_app)
            if drop_hosts:
                self.hist.delete_hosts()
            elif self.cfg["storeDomains"] and self.cfg["perAppHistory"] and self.pend_host:
                self.hist.add_hosts(self.day, self.pend_host)
        self.pend_if.clear()
        self.pend_kinds.clear()
        self.pend_app.clear()
        self.pend_host.clear()

    def write_history(self, now):
        self.last_history = now
        cfg = self.cfg
        today = local_midnight(now)
        tomorrow = add_days(today, 1)
        lt = time.localtime(now)
        year_start = month_start(lt.tm_year, lt.tm_mon - 11)
        cstart, cend = cycle_bounds(now, cfg["cycleDay"])
        earliest = min(year_start, cstart, add_days(today, -6))
        rows = self.hist.rows(earliest, tomorrow)
        # include the minute not yet flushed
        if self.minute is not None:
            rows.extend((self.minute, i, v[0], v[1]) for i, v in self.pend_if.items())
        kinds = {}
        names = sorted({r[1] for r in rows} | {i for i in self.today_if})
        for n in names:
            kinds[n] = self.history_iface_kind(n)
        counted = [n for n in names if self.counted(n, kinds[n])]

        def bins(edges):
            out = {}
            for key in ["all"] + counted:
                sel = counted if key == "all" else [key]
                vals = [[0, 0] for _ in range(len(edges) - 1)]
                for b, i, rx, tx in rows:
                    if i not in sel or b < edges[0] or b >= edges[-1]:
                        continue
                    # binary search
                    lo, hi = 0, len(edges) - 1
                    while hi - lo > 1:
                        mid = (lo + hi) // 2
                        if edges[mid] <= b:
                            lo = mid
                        else:
                            hi = mid
                    vals[lo][0] += rx
                    vals[lo][1] += tx
                out[key] = [{"t": edges[k], "rx": v[0], "tx": v[1], "future": edges[k] > now}
                            for k, v in enumerate(vals)]
            return out

        # Advance by elapsed hours between local midnights, including repeated hours.
        day_edges = list(range(today, tomorrow, 3600)) + [tomorrow]
        week_edges = [add_days(today, d) for d in range(-6, 2)]
        n_cycle = round((cend - cstart) / 86400)
        month_edges = [add_days(cstart, d) for d in range(n_cycle + 1)]
        year_edges = [month_start(lt.tm_year, lt.tm_mon - 11 + m) for m in range(13)]
        ranges = {"day": (day_edges, bins(day_edges)), "week": (week_edges, bins(week_edges)),
                  "month": (month_edges, bins(month_edges)), "year": (year_edges, bins(year_edges))}

        def total(start, end, sel):
            rx = tx = 0
            for b, i, r, t in rows:
                if i in sel and start <= b < end:
                    rx += r
                    tx += t
            return {"rx": rx, "tx": tx}

        cal_month = month_start(lt.tm_year, lt.tm_mon)
        data = {}
        for key in ["all"] + counted:
            sel = counted if key == "all" else [key]
            data[key] = {
                r: {"start": e[0], "end": e[-1], "bars": b[key]} for r, (e, b) in ranges.items()
            }
            data[key]["totals"] = {
                "today": total(today, tomorrow, sel),
                "week": total(add_days(today, -6), tomorrow, sel),
                "month": dict(total(cal_month, month_start(lt.tm_year, lt.tm_mon + 1), sel), start=cal_month),
                "cycle": dict(total(cstart, cend, sel), start=cstart, end=cend),
            }
        used = data["all"]["totals"]["cycle"]
        used_b = used["rx"] + used["tx"]
        limit = {"enabled": bool(cfg["limitEnabled"]), "used": used_b, "limit": int(cfg["limitBytes"]),
                 "start": cstart, "end": cend, "warnPercent": cfg["warnPercent"],
                 "warn": bool(cfg["limitEnabled"]) and cfg["limitBytes"] > 0 and
                 used_b >= cfg["limitBytes"] * cfg["warnPercent"] / 100}
        try:
            size = os.path.getsize(DB) + (os.path.getsize(DB + "-wal") if os.path.exists(DB + "-wal") else 0)
        except OSError:
            size = 0
        hist = {"version": VERSION, "ts": now,
                "interfaces": [{"name": n, "kind": kinds[n]} for n in counted],
                "data": data, "limit": limit, "db": {"size": size, "since": self.hist.first()}}
        write_atomic(HISTORY, json.dumps(hist, separators=(",", ":")))

    # ---- main loop --------------------------------------------------------
    def run(self):
        log("netwatchd started (pid %d)" % os.getpid())
        while not self.stop.is_set():
            t0 = time.monotonic()
            m = self._mtime(CONFIG)
            if m != self.cfg_mtime:
                cfg = load_config()
                if cfg != self.cfg:
                    self.apply_config(cfg)
                    self.write_history(time.time())
                self.cfg_mtime = m
                log("configuration reloaded")
            if time.time() - self._mtime(HEARTBEAT) > IDLE_EXIT:
                log("no widget is using netwatchd any more, exiting")
                break
            try:
                self.tick()
            except Exception as e:  # keep running, but tell the widget
                log("sample failed: %r" % e)
                import traceback
                log(traceback.format_exc())
            if os.path.exists(os.path.join(RUN, "clear-history")):
                os.unlink(os.path.join(RUN, "clear-history"))
                self.pend_if.clear()
                self.pend_kinds.clear()
                self.pend_app.clear()
                self.pend_host.clear()
                self.hist.clear()
                self.iface_kinds.clear()
                self.app_today.clear()
                self.host_today.clear()
                self.today_if = collections.defaultdict(lambda: [0, 0])
                self.write_history(time.time())
                log("history cleared")
            dt = self.cfg["interval"] - (time.monotonic() - t0)
            if dt > 0:
                self.stop.wait(dt)
        self.collector.close()
        self.flush()
        log("netwatchd stopped")

# --------------------------------------------------------------------------
# Command line

def daemon_pid():
    """PID of the running daemon, or None."""
    try:
        fd = os.open(LOCK, os.O_RDWR | os.O_CREAT, 0o600)
    except OSError:
        return None
    with os.fdopen(fd, "r") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            try:
                return int(lock.read().strip()) or -1
            except ValueError:
                return -1  # The daemon is starting.
    return None


def write_config(text):
    if not text:
        return
    try:
        new = json.loads(text)
    except ValueError:
        print(json.dumps({"ok": False, "error": "invalid configuration"}))
        sys.exit(1)
    try:
        with open(CONFIG) as f:
            if json.load(f) == new:
                return
    except (OSError, ValueError):
        pass
    write_atomic(CONFIG, json.dumps(new, indent=1))


def spawn():
    with open(LOG, "a") as stderr:
        subprocess.Popen([sys.executable, os.path.abspath(__file__), "daemon"],
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=stderr, start_new_session=True, close_fds=True)


def cmd_ensure(args, restart=False):
    ensure_dirs()
    # Serialize configuration writes and replacement of the shared daemon.
    with open(os.path.join(RUN, "control.lock"), "a") as control:
        fcntl.flock(control, fcntl.LOCK_EX)
        if args.config or not os.path.exists(CONFIG):
            write_config(args.config or args.initial_config)
        with open(HEARTBEAT, "a"):
            os.utime(HEARTBEAT)
        pid = daemon_pid()
        if restart and pid:
            if pid > 0:
                try:
                    os.kill(pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
            for _ in range(30):
                if daemon_pid() is None:
                    break
                time.sleep(0.1)
            else:
                sys.exit("The previous NetWatch daemon did not stop.")
            pid = None
        started = pid is None
        if started:
            spawn()
        for _ in range(30):
            pid = daemon_pid()
            if pid and pid > 0:
                break
            time.sleep(0.1)
        else:
            sys.exit("The NetWatch daemon did not start. Check the daemon log.")
        print(json.dumps({"ok": True, "pid": pid, "started": started, "runtime": RUN}))


def cmd_daemon(_args):
    ensure_dirs()
    fd = os.open(LOCK, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return  # another instance is running
    os.ftruncate(fd, 0)
    d = Daemon()

    def stop(*_):
        d.stop.set()
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    os.write(fd, str(os.getpid()).encode())
    try:
        d.run()
    except Exception as e:
        log("fatal: %r" % e)
        raise


def cmd_stop(_args):
    pid = daemon_pid()
    if pid and pid > 0:
        os.kill(pid, signal.SIGTERM)
    print(json.dumps({"ok": True, "pid": pid}))


def cmd_clear(_args):
    ensure_dirs()
    if daemon_pid():
        open(os.path.join(RUN, "clear-history"), "w").close()
    else:
        History(DB).clear()
    print(json.dumps({"ok": True}))


def cmd_status(_args):
    lines = []
    try:
        with open(LOG) as f:
            lines = f.readlines()[-8:]
    except OSError:
        pass
    print(json.dumps({"pid": daemon_pid(), "runtime": RUN, "database": DB, "python": sys.version.split()[0],
                      "log": "".join(lines)}))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("ensure", "restart"):
        p = sub.add_parser(name)
        group = p.add_mutually_exclusive_group()
        group.add_argument("--config", default="")
        group.add_argument("--initial-config", default="")
    for name in ("daemon", "stop", "clear-history", "status"):
        sub.add_parser(name)
    args = ap.parse_args()
    if args.cmd == "ensure":
        cmd_ensure(args)
    elif args.cmd == "restart":
        cmd_ensure(args, restart=True)
    elif args.cmd == "daemon":
        cmd_daemon(args)
    elif args.cmd == "stop":
        cmd_stop(args)
    elif args.cmd == "clear-history":
        cmd_clear(args)
    elif args.cmd == "status":
        cmd_status(args)


if __name__ == "__main__":
    main()
