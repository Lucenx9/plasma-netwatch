#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Collect network traffic statistics for Plasma NetWatch as the desktop user.

The widget calls `ensure` to start the daemon if necessary.
All widgets for the same user share the daemon and its monitoring settings.
The daemon writes snapshots in $XDG_RUNTIME_DIR/netwatch/:

  live.json     interface rates, application rates, and connections
  history.json  traffic by day, week, month, and year, plus the data limit

The daemon saves history in $XDG_DATA_HOME/netwatch/history.sqlite.

The daemon reads the following sources with the desktop user's permissions:

- /proc/net/dev supplies interface byte counters.
- NETLINK_SOCK_DIAG lists TCP and UDP sockets. TCP counters record bytes received and acknowledged.
- /proc/<pid>/fd identifies sockets that belong to a process.
- /proc/<pid>/cgroup identifies the application scope for a process.

An optional collector counts IP bytes for recognized application scopes.
These counts include UDP and connections that close between samples.
The daemon uses socket diagnostics for other traffic. It reports any remaining bytes as unattributed.
"""

import argparse
import collections
import fcntl
import functools
import ipaddress
import json
import math
import os
import queue
import re
import shlex
import shutil
import signal
import socket
import sqlite3
import struct
import subprocess
import sys
import threading
import time
from contextlib import closing, suppress
from datetime import datetime, timedelta
from pathlib import Path
from typing import NamedTuple

from attribution import AttributionSampler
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
    "includedInterfaces": [],
    "limitEnabled": False,
    "limitBytes": 250 * 10**9,
    "cycleDay": 1,
    "warnPercent": 90,
}

IDLE_EXIT = 900  # exit when no widget touched the heartbeat for 15 min
SOCKET_BASELINE_TTL = 60
HISTORY_FLUSH_RETRY = 5
SHUTDOWN_BUSY_TIMEOUT_MS = 2000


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


def numeric_setting(value, default):
    try:
        value = type(default)(value)
    except (TypeError, ValueError, OverflowError):
        return default
    return default if isinstance(value, float) and not math.isfinite(value) else value


def load_config():
    cfg = dict(DEFAULT_CONFIG)
    try:
        with open(CONFIG) as f:
            user = json.load(f)
        if isinstance(user, dict):
            cfg.update((key, user[key]) for key in cfg.keys() & user.keys())
    except (OSError, ValueError):
        pass
    for key in ("interval", "cycleDay", "minuteHours", "retentionDays", "keepClosed", "limitBytes", "warnPercent"):
        cfg[key] = numeric_setting(cfg[key], DEFAULT_CONFIG[key])
    for key in ("excludedInterfaces", "includedInterfaces"):
        if not isinstance(cfg[key], list):
            cfg[key] = DEFAULT_CONFIG[key]
    cfg["interval"] = min(10.0, max(0.5, cfg["interval"]))
    cfg["cycleDay"] = min(28, max(1, cfg["cycleDay"]))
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


def interface_counter_delta(current, previous):
    return current - previous if current >= previous else current

def sample_interfaces(previous, previous_indices):
    counters = read_ifaces()
    indices = {}
    with suppress(OSError):
        indices = {name: index for index, name in socket.if_nameindex() if name in counters}
    if previous is None:
        return counters, indices, dict.fromkeys(counters, (0, 0))

    previous_by_index = {index: previous[name] for name, index in previous_indices.items()}
    deltas = {}
    for name, (rx, tx) in counters.items():
        baseline = previous_by_index.get(indices.get(name))
        # Use the name only when either sample lacks a kernel identity for it.
        if baseline is None and (name not in indices or name not in previous_indices):
            baseline = previous.get(name)
        prx, ptx = baseline or (0, 0)
        deltas[name] = interface_counter_delta(rx, prx), interface_counter_delta(tx, ptx)
    return counters, indices, deltas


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


def default_ipv4_iface():
    zero = "00000000"
    half = f"{socket.htonl(0x80000000):08X}"
    prefixes = dict.fromkeys(((zero, zero), (zero, half), (half, half)), (math.inf, None))
    try:
        with open("/proc/net/route") as f:
            for line in f.readlines()[1:]:
                c = line.split()
                prefix = (c[1], c[7])
                if prefix not in prefixes or not (int(c[3], 16) & 1):
                    continue
                metric = int(c[6])
                if metric < prefixes[prefix][0]:
                    prefixes[prefix] = (metric, c[0])
    except OSError:
        pass
    # OpenVPN's def1 mode installs two /1 routes instead of replacing the /0.
    lower, upper = prefixes[zero, half][1], prefixes[half, half][1]
    return (lower if lower == upper else None) or prefixes[zero, zero][1]


def route_interface_index(reply):
    if len(reply) < 28:
        return None
    length, message_type = struct.unpack_from("=IH", reply)
    if message_type != 24 or length > len(reply):  # RTM_NEWROUTE
        return None
    offset = 28
    while offset + 4 <= length:
        size, attribute = struct.unpack_from("=HH", reply, offset)
        if size < 4 or offset + size > length:
            break
        if (attribute, size) == (4, 8):  # RTA_OIF with a u32 interface index
            return struct.unpack_from("=I", reply, offset + 4)[0]
        offset += (size + 3) & ~3
    return None


def ipv6_route_reply(destination, source, flags):
    # Apply the kernel's policy rules without sending any traffic.
    route = struct.pack("=BBBBBBBBI", socket.AF_INET6, 128, 128 if source else 0, 0, 0, 0, 0, 0, flags)
    attributes = struct.pack("=HH16s", 20, 1, destination.packed)  # RTA_DST
    if source:
        attributes += struct.pack("=HH16s", 20, 2, source.packed)  # RTA_SRC
    header = struct.pack("=IHHII", 16 + len(route) + len(attributes), 26, 1, 1, 0)  # RTM_GETROUTE
    with socket.socket(socket.AF_NETLINK, socket.SOCK_RAW, socket.NETLINK_ROUTE) as sock:
        sock.settimeout(0.05)
        sock.sendto(header + route + attributes, (0, 0))
        reply = sock.recv(4096)
    if len(reply) < 20:
        raise OSError("Truncated IPv6 route lookup reply")
    length, message_type = struct.unpack_from("=IH", reply)
    if message_type == 2:  # NLMSG_ERROR: the kernel rejected the route lookup.
        return b""
    if message_type != 24 or not 28 <= length <= len(reply):  # RTM_NEWROUTE
        raise OSError("Unusable IPv6 route lookup reply")
    return reply


def lookup_ipv6_default(destination, source):
    """Return the kernel's default interface, or raise OSError if the lookup is unavailable."""
    reply = ipv6_route_reply(destination, source, 0x2000)  # RTM_F_FIB_MATCH returns the matched prefix.
    if not reply or (reply[17], reply[23]) != (0, 1):  # rtm_dst_len, rtm_type (RTN_UNICAST)
        return None
    index = route_interface_index(reply)
    if not index:
        # A multipath or nexthop group can omit RTA_OIF until a nexthop is selected.
        index = route_interface_index(ipv6_route_reply(destination, source, 0))
    if index:
        with suppress(OSError):
            return socket.if_indextoname(index)
    return None


def read_ipv6_routes():
    defaults, specific_ranges = [], []
    try:
        with open("/proc/net/ipv6_route") as f:
            for line in f:
                c = line.split()
                flags = int(c[8], 16)
                if bits := int(c[1], 16):
                    start = int(c[0], 16)
                    specific_ranges.append((start, start + (1 << (128 - bits))))
                elif c[9] != "lo" and flags & 0x201 == 0x1:  # RTF_UP without RTF_REJECT
                    source = ipaddress.IPv6Network((int(c[2], 16), int(c[3], 16)), strict=False)
                    defaults.append((int(c[5], 16), c[9], source))
    except OSError:
        pass
    return sorted(defaults, key=lambda route: route[0]), specific_ranges


def ipv6_probe_destinations(specific_ranges):
    # Start in the global unicast allocation and skip more specific routes.
    # A split tunnel can cover that entire allocation.
    destination = int(ipaddress.IPv6Address("2000::"))
    for start, end in sorted(specific_ranges):
        if start > destination:
            break
        destination = max(destination, end)
    # Procfs combines all policy tables, and rules can match a destination
    # prefix. Retry in other parts of the global unicast allocation.
    alternatives = ("2000::", "2600::", "2a00::")
    if destination < int(ipaddress.IPv6Address("fe80::")):
        alternatives = (destination, *alternatives[1:])
    return tuple(dict.fromkeys(map(ipaddress.IPv6Address, alternatives)))


def ipv6_source_addresses():
    try:
        with open("/proc/net/if_inet6") as f:
            for line in f:
                address, _, _, scope, flags, _ = line.split()
                if scope == "00" and not int(flags, 16) & 0x48:  # Global, neither tentative nor DAD failed
                    yield ipaddress.IPv6Address(int(address, 16))
    except OSError:
        pass


def ipv6_default_probes(routes):
    generic = [iface for _, iface, prefix in routes if prefix.prefixlen == 0]
    if generic:
        yield None, generic
    for source in dict.fromkeys(ipv6_source_addresses()):
        matching = [iface for _, iface, prefix in routes if source in prefix]
        if matching:
            yield source, matching


def default_route_iface():
    if iface := default_ipv4_iface():
        return iface
    routes, specific_ranges = read_ipv6_routes()
    if not routes:
        return None
    destinations = ipv6_probe_destinations(specific_ranges)
    checked = False
    for source, interfaces in ipv6_default_probes(routes):
        for destination in destinations:
            try:
                iface = lookup_ipv6_default(destination, source)
            except OSError:
                # Use metrics only when the kernel lookup is unavailable.
                return None if checked else interfaces[0]
            if iface in interfaces:
                return iface
            checked = True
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
    """Read and cache NetworkManager connection names in the background."""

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
IPV4_LINK_LOCAL_MULTICAST = ipaddress.IPv4Network("224.0.0.0/24")
IPV4_LOCAL_SCOPE_MULTICAST = ipaddress.IPv4Network("239.255.0.0/16")

def is_loopback(ip):
    try:
        return ipaddress.ip_address(ip).is_loopback
    except ValueError:
        return False


def is_lan(ip):
    try:
        a = ipaddress.ip_address(ip)
    except ValueError:
        return False
    if a.is_multicast:
        if a.version == 4:
            return a in IPV4_LINK_LOCAL_MULTICAST or a in IPV4_LOCAL_SCOPE_MULTICAST
        # The low nibble of the second byte is the IPv6 multicast scope.
        return 1 <= (a.packed[1] & 0x0F) <= 5
    return a.is_private or a.is_link_local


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
    """Resolve IP addresses in background threads and cache the host names."""

    CACHE_LIMIT = 4096

    def __init__(self):
        self.cache = collections.OrderedDict()
        self.q = queue.Queue()
        self.pending = set()
        self.lock = threading.Lock()
        for _ in range(3):
            threading.Thread(target=self._work, daemon=True).start()

    def get(self, ip):
        with self.lock:
            hit = self.cache.get(ip)
            if hit:
                self.cache.move_to_end(ip)
                if time.time() - hit[1] < 3600:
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
            with self.lock:
                self.cache[ip] = (host, time.time())
                self.cache.move_to_end(ip)
                if len(self.cache) > self.CACHE_LIMIT:
                    self.cache.popitem(last=False)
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


class SocketOwner(NamedTuple):
    pid: int
    fd_path: str


def socket_inode(fd_path):
    try:
        target = os.readlink(fd_path)
    except OSError:
        return None
    return int(target[8:-1]) if target.startswith("socket:[") else None


def scan_socket_owners(wanted, unreadable):
    """Find an inspectable process and open descriptor for each socket inode."""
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
            fd_path = fd_dir + "/" + fd
            ino = socket_inode(fd_path)
            if ino in wanted and ino not in owners:
                owners[ino] = SocketOwner(pid, fd_path)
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


def desktop_executable(command):
    escapes = {"s": " ", "n": "\n", "t": "\t", "r": "\r", "\\": "\\"}
    command = re.sub(r"\\([sntr\\])", lambda match: escapes[match[1]], command)
    # shlex handles quoted backslashes and double quotes. Decode the two
    # remaining Exec escapes without changing pairs of literal backslashes.
    command = re.sub(r'\\(?:[\\"]|([$`]))', lambda match: match[1] or match[0], command)
    args = shlex.shlex(command, posix=True)
    args.whitespace_split = True
    args.commenters = ""
    try:
        program = next(args, "")
        if program in ("env", "/usr/bin/env"):
            program = next((arg for arg in args if "=" not in arg), "")
    except ValueError:
        return ""
    return program


def desktop_executable_aliases(program):
    aliases = {program, os.path.basename(program)}
    if path := shutil.which(program):
        aliases.add(os.path.realpath(path))
    return aliases


def index_desktop_executable(index, program, entry, hidden):
    explicit = program if os.path.isabs(program) else None
    for alias in desktop_executable_aliases(program):
        if hidden:
            index.setdefault(alias, (0, entry))
            continue
        priority = 2 if alias == explicit else 1
        if priority >= index.get(alias, (0, None))[0]:
            index[alias] = (priority, entry)


def desktop_locale_variants(locale):
    name, separator, modifier = locale.partition("@")
    region = name.partition(".")[0]
    language = region.partition("_")[0]
    suffix = separator + modifier
    return dict.fromkeys((region + suffix, region, language + suffix, language))


def desktop_name_locales():
    messages = os.getenv("LC_ALL") or os.getenv("LC_MESSAGES") or os.getenv("LANG") or "C"
    if messages.partition(".")[0] in ("C", "POSIX"):
        return []
    candidates = []
    for locale in filter(None, (os.getenv("LANGUAGE") or messages).split(":")):
        variants = desktop_locale_variants(locale)
        if variants.keys() & {"C", "POSIX"}:
            break
        candidates.extend(variants)
    return candidates


class DesktopIndex:
    def __init__(self):
        self.by_id = {}
        self.by_exec = {}
        self.by_wmclass = {}
        self.loaded = 0
        self.langs = desktop_name_locales()

    def refresh(self):
        if time.time() - self.loaded < 300:
            return
        self.loaded = time.time()
        by_id, by_exec, by_wm = {}, {}, {}
        for did, entry_fields in self._desktop_entries().items():
            if entry_fields.get("Hidden") == "true" or entry_fields.get("Type", "Application") != "Application":
                continue
            entry = {"id": did, "name": entry_fields.get("_name") or did,
                     "icon": entry_fields.get("Icon") or "application-x-executable"}
            by_id[did] = entry
            by_id.setdefault(did.lower(), entry)
            prog = desktop_executable(entry_fields.get("Exec", ""))
            if prog and prog not in ("flatpak", "/usr/bin/flatpak", "sh", "bash", "python3"):
                index_desktop_executable(by_exec, prog, entry, entry_fields.get("NoDisplay") == "true")
            if entry_fields.get("StartupWMClass"):
                by_wm[entry_fields["StartupWMClass"].lower()] = entry
        self.by_id, self.by_wmclass = by_id, by_wm
        self.by_exec = {alias: entry for alias, (_, entry) in by_exec.items()}

    def _desktop_entries(self):
        entries = {}
        for d in reversed(desktop_dirs()):  # earlier dirs win
            for path in Path(d).rglob("*.desktop"):
                fields = self._parse(path)
                if fields is not None:
                    did = str(path.relative_to(d))[:-8].replace("/", "-")
                    # Index aliases in directory order after resolving overrides.
                    entries.pop(did, None)
                    entries[did] = fields
        return entries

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
    # KDE escapes each UTF-8 byte in a desktop ID separately.
    raw = re.sub(rb"\\x([0-9a-fA-F]{2})", lambda m: bytes([int(m[1], 16)]), os.fsencode(s))
    return os.fsdecode(raw)


def scope_app_id(cgroup_text):
    """Read the application ID and Flatpak status from the systemd cgroup path."""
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
            with open("/proc/%d/stat" % pid, encoding="utf-8", errors="replace") as f:
                stat = f.read()
        except OSError:
            self.cache.pop(pid, None)
            return None
        rp = stat.rfind(")")
        fields = stat[rp + 2:].split()
        start = int(fields[19])
        comm = stat[stat.find("(") + 1:rp]
        try:
            exe = os.readlink("/proc/%d/exe" % pid)
        except OSError:
            exe = None
        hit = self.cache.get(pid)
        # exec can change the executable and command line without changing the PID or start time.
        if hit and (hit["_start"], hit["exe"], hit["comm"]) == (start, exe, comm):
            return hit
        info = {"_start": start, "pid": pid, "started": BOOT + start // HZ,
                "comm": comm, "exe": exe, "ppid": int(fields[1])}
        try:
            with open("/proc/%d/cmdline" % pid, "rb") as f:
                argv = f.read().decode(errors="replace").removesuffix("\0").split("\0")
                info["argv"] = argv
                info["cmd"] = " ".join(argv).strip()
        except OSError:
            info["cmd"] = ""
        try:
            with open("/proc/%d/cgroup" % pid, errors="surrogateescape") as f:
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

def python_target(args):
    remaining = iter(args)
    for arg in remaining:
        if arg == "--":
            return next(remaining, None)
        if arg == "-":
            return None
        if not arg.startswith("-"):
            return arg
        if arg == "--check-hash-based-pycs":
            next(remaining, None)
            continue
        # Short flags can be grouped, and an operand can follow its flag directly.
        option = re.fullmatch(r"-[bBdEhiIOPqRsSuvVx]*([cmWX])(.*)", arg, re.DOTALL)
        if not option:
            continue
        flag, operand = option.groups()
        if flag == "c":
            return None
        if flag == "m":
            return operand or next(remaining, None)
        if not operand:
            next(remaining, None)
    return None

def interpreter_target(base, args):
    if base.startswith("python"):
        return python_target(args)
    for arg in args:
        if arg == "-c":
            break
        if not arg.startswith("-"):
            return arg
    return None


def desktop_for_scope(path, desk):
    app_id, flatpak = scope_app_id(path)
    entry = desk.lookup_id(app_id) if app_id else None
    if entry is None and app_id and flatpak:
        entry = {"id": app_id, "name": app_id.split(".")[-1], "icon": app_id}
    return entry, flatpak


def display_path(path):
    if not path or path.isascii():
        return path
    return path.encode("utf-8", errors="surrogateescape").decode("utf-8", errors="backslashreplace")


def application_key(kind, identity):
    # Python's sqlite3 cannot bind surrogate escapes from Linux filenames.
    # Keep raw bytes distinct from a literal escape sequence in a UTF-8 name.
    try:
        identity.encode("utf-8")
    except UnicodeEncodeError:
        return kind + "-bytes:" + identity.encode("utf-8", errors="surrogateescape").hex()
    return kind + ":" + identity


def desktop_identity(entry, flatpak):
    return application_key("app", entry["id"]), {
        "name": display_path(entry["name"]), "icon": display_path(entry["icon"]),
        "desktopId": display_path(entry["id"]), "flatpak": flatpak, "unknown": False,
    }


def identify(info, desk, unknown_mode):
    """Return (key, meta) for a process."""
    entry, flatpak = desktop_for_scope(info["cgroup"], desk)
    exe = info.get("exe") or ""
    path = exe.removesuffix(" (deleted)")
    base = os.path.basename(path) if path else info["comm"]
    interp = base in INTERPRETERS or re.match(r"(python|perl|ruby|node)[\d.]*$", base or "")
    if entry is None and not interp:
        entry = (desk.by_exec.get(path, desk.by_exec.get(base))
                 or desk.by_exec.get(info["comm"]) or desk.by_wmclass.get(info["comm"].lower()))
    if entry is not None:
        return desktop_identity(entry, flatpak)
    if unknown_mode == "hide":
        return None, None
    if unknown_mode == "group":
        return "other", {"name": "Other processes", "icon": "application-x-executable", "unknown": True,
                         "flatpak": False, "group": True}
    name = info["comm"] if interp else (base or info["comm"])
    if interp:
        # Name scripts after the script, keep the interpreter as executable.
        args = (info.get("argv") or info["cmd"].split())[1:]
        script = interpreter_target(base, args)
        if script:
            name = "%s (%s)" % (name, os.path.basename(script))
    key = application_key("exe", (exe or info["comm"]) + ":" + name)
    return key, {"name": display_path(name), "icon": "application-x-executable", "unknown": True, "flatpak": flatpak}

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
        with self.db:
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
        with self.db:
            for t in ("traffic", "app_day", "host_day", "iface_kind"):
                self.db.execute("DELETE FROM " + t)
        try:
            self.db.execute("VACUUM")
            busy, _, _ = self.db.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchone()
            if busy:
                log("history compaction checkpoint blocked by another database connection")
        except sqlite3.Error as error:
            log("history compaction failed: %r" % error)


def local_midnight(ts):
    return add_days(ts, 0)


def local_hour(ts):
    midnight = local_midnight(ts)
    return midnight + (ts - midnight) // 3600 * 3600


def add_days(ts, n):
    t = time.localtime(ts)
    # A fresh datetime selects the first midnight when clocks repeat it.
    midnight = datetime(t.tm_year, t.tm_mon, t.tm_mday) + timedelta(days=n)
    return int(midnight.timestamp())


def month_start(year, month, day=1):
    year_offset, month_index = divmod(month - 1, 12)
    return int(datetime(year + year_offset, month_index + 1, day).timestamp())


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

class MissedConnection(NamedTuple):
    connection: dict
    missed_at: float
    multiple_samples: bool
    scope_covered: bool

    def has_untracked_scope_overlap(self, covered):
        # Only one missed IP window has overlap credits for TCP recovery.
        return self.multiple_samples and (self.scope_covered or covered)


class Daemon:
    def __init__(self, collector=None):
        self.cfg = load_config()
        self.cfg_mtime = self._mtime(CONFIG)
        self.hist = History(DB)
        self.res = Resolver()
        self.netname = NetName()
        self.desk = DesktopIndex()
        self.procs = ProcInfo()
        self.sources = AttributionSampler(collector if collector is not None else ScopeCollector(), log)
        self.covered_scopes = {}
        self.indexed_paths = None
        self.indexed_desktops = None
        self.started = time.time()
        self.prev_if = None
        self.prev_if_indices = {}
        self.prev_t = None
        self.prev_clock = None
        self.socket_cfg = None        # filters from the last socket sample
        self.closed = collections.OrderedDict()  # key -> conn dict
        self.last_conns = {}
        self.missing_conns = {}
        self._scope_credits = {}
        self._pending_tcp_recovery = []
        self.owner_cache = {}         # inode -> SocketOwner or None
        self.unreadable = set()
        self.unreadable_reset = 0
        self.app_meta = {}
        self.app_hist = collections.defaultdict(lambda: collections.deque(maxlen=60))
        self.total_hist = collections.deque(maxlen=60)
        self.app_seen = {}
        self.app_today = {}
        self.host_today = collections.defaultdict(lambda: collections.defaultdict(int))
        self.cover = collections.deque(maxlen=30)
        self.pend_if = collections.defaultdict(lambda: collections.defaultdict(lambda: [0, 0]))
        self.iface_kinds = self.hist.iface_kinds()
        self.pend_kinds = {}
        self.pend_app = collections.defaultdict(dict)
        self.pend_host = collections.defaultdict(lambda: collections.defaultdict(lambda: [0, 0]))
        self.pend_delete_hosts = not self.cfg["storeDomains"]
        self.next_history_flush = None
        self.minute = None
        self.last_history = 0
        self.last_history_attempt = -math.inf
        self.last_rollup = -math.inf
        self.stop = threading.Event()
        # A writer lock must not hold up the live sampling loop.
        self.hist.db.execute("PRAGMA busy_timeout=100")
        if self.pend_delete_hosts:
            self.try_history_flush(time.monotonic())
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
        for app, (_, rx, tx) in self.pend_app.get(day, {}).items():
            totals = self.app_today.setdefault(app, [0, 0])
            totals[0] += rx
            totals[1] += tx
        self.host_today.clear()
        if self.cfg["storeDomains"]:
            if not self.pend_delete_hosts:
                for app, hosts in self.hist.hosts_today(day).items():
                    self.host_today[app].update(hosts)
            for (app, host), (rx, tx) in self.pend_host.get(day, {}).items():
                self.host_today[app][host] += rx + tx
        start = local_midnight(now)
        tot = collections.defaultdict(lambda: [0, 0])
        for _b, i, rx, tx in self.history_rows(start, add_days(start, 1)):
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
        return (kind not in ("virtual", "vpn") or self.cfg["countVirtual"]
                or name in self.cfg["includedInterfaces"])

    @staticmethod
    def socket_included(cfg, loop, lan):
        return (cfg["includeLoopback"] or not loop) and (cfg["includeLan"] or not lan)

    def apply_config(self, cfg):
        old = self.cfg
        if old == cfg:
            return
        if old["storeDomains"] and not cfg["storeDomains"]:
            self.pend_delete_hosts = True
            self.pend_host.clear()
            self.host_today.clear()
        self.try_history_flush(time.monotonic())
        self.cfg = cfg
        if any(old[k] != cfg[k] for k in ("attribution", "unknownProcesses")):
            self.socket_cfg = None
            self.last_conns.clear()
            self.missing_conns.clear()
            self._scope_credits.clear()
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
                                           "countVirtual", "excludedInterfaces", "includedInterfaces")):
            self.cover.clear()
            self._pending_tcp_recovery.clear()
            self.sources.reset(disconnect=cfg["attribution"] == "totals")
            self.indexed_paths = None
            self.covered_scopes = {}

    # ---- one sample -------------------------------------------------------
    def sample_timing(self, now, clock):
        if self.prev_clock is None:
            return None, self.cfg["interval"]
        elapsed = clock - self.prev_clock
        dt = max(elapsed, 0.05)
        start = self.prev_t
        if now <= start or abs(now - start - elapsed) > 1:
            # Start a fresh chart segment using the corrected wall clock.
            self.total_hist.clear()
            for history in self.app_hist.values():
                history.clear()
            start = now - dt
        return start, dt

    def prepare_history_sample(self):
        previous_day = self.day
        # A flush or day reload can cross a bucket boundary. Take the clocks
        # again afterward, before reading either interface or app counters.
        while True:
            now, clock = time.time(), time.monotonic()
            day = time.strftime("%Y-%m-%d", time.localtime(now))
            minute = int(now // 60 * 60)
            bucket_changed = self.minute is not None and (self.minute, self.day) != (minute, day)
            retry_due = self.next_history_flush is not None and clock >= self.next_history_flush
            if bucket_changed or retry_due:
                self.minute = None
                self.try_history_flush(clock)
            elif self.day != day:
                self._load_today(now)
            else:
                self.minute = minute
                return now, clock, day != previous_day

    def record_interface_delta(self, name, rx, tx):
        kind = iface_kind(name)
        if kind == "loopback":
            return kind
        if kind == "unknown":
            kind = self.iface_kinds.get(name, kind)
        elif self.iface_kinds.get(name) != kind:
            self.iface_kinds[name] = self.pend_kinds[name] = kind
        if rx or tx:
            pending = self.pend_if[self.minute][name]
            pending[0] += rx
            pending[1] += tx
        today = self.today_if.setdefault(name, [0, 0])
        today[0] += rx
        today[1] += tx
        return kind

    def tick(self):
        cfg = self.cfg
        now, clock, day_changed = self.prepare_history_sample()
        ifs, indices, deltas = sample_interfaces(self.prev_if, self.prev_if_indices)
        start, dt = self.sample_timing(now, clock)
        ifaces = []
        tot_rx = tot_tx = 0
        excluded_traffic = False
        for name, (drx, dtx) in sorted(deltas.items()):
            kind = self.record_interface_delta(name, drx, dtx)
            counted = self.counted(name, kind)
            if counted:
                tot_rx += drx
                tot_tx += dtx
            elif kind != "loopback" and (drx or dtx):
                excluded_traffic = True
            ifaces.append({"name": name, "kind": kind, "counted": counted, "dl": drx / dt, "ul": dtx / dt})
        self.prev_if = ifs
        self.prev_if_indices = indices
        self.prev_t = now
        self.prev_clock = clock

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
                pa = self.pend_app[self.day].setdefault("unattributed", [("Unattributed traffic", "network-workgroup"), 0, 0])
                pa[1] += un_rx
                pa[2] += un_tx
            if un_rx or un_tx:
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
            if not self.sources.cgroup_active and any(c["proto"] != "TCP" and c["app"] for c in conns if not c.get("closedAt")):
                reasons.append("udp")
            if any(not c["app"] for c in conns):
                reasons.append("foreign")
            if self.sources.diagnostics_unavailable:
                reasons.append("nocounters")
            if not reasons:
                reasons.append("overhead")
        if cfg["attribution"] == "app" and self.sources.source_changed:
            coverage = None
            reasons.append("handoff")
        if self.sources.diagnostics_unavailable and not self.sources.cgroup_active:
            coverage = None
            reasons = sorted(set(reasons + ["nocounters"]))

        live = {
            "version": VERSION, "ts": now, "interval": cfg["interval"],
            "monitoringSince": self.started, "historyTs": self.last_history,
            "attribution": cfg["attribution"],
            "appCollector": ("cgroup" if self.sources.cgroup_active else "socket") if cfg["attribution"] == "app" else "off",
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
        self.refresh_history(now, clock, day_changed)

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

    def scope_metadata(self, paths):
        """Use the same desktop identity for kernel cgroups and socket owners."""
        if self.indexed_paths is paths and self.indexed_desktops == self.desk.loaded:
            return self.covered_scopes
        scopes = {}
        for cg, path in paths.items():
            entry, flatpak = desktop_for_scope(path, self.desk)
            if entry:
                scopes[cg] = desktop_identity(entry, flatpak)
        self.indexed_paths = paths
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
                pending = self.pend_host[self.day][(key, peer)]
                pending[0] += rx
                pending[1] += tx

    def credit_scope_rows(self, rows, groups, visible_tcp):
        attributed_rx = attributed_tx = 0
        scope_credits = {}
        scope_bytes = {}
        for cg, peer, rx, tx in rows:
            identity = self.covered_scopes.get(cg)
            if not identity:
                continue
            loop = is_loopback(peer)
            if not self.socket_included(self.cfg, loop, not loop and is_lan(peer)):
                continue
            akey, meta = identity
            host = self.res.get(peer) if self.cfg["resolveNames"] else None
            self.credit(self.app_group(groups, akey, meta), host or peer, rx, tx)
            scope_bytes[cg, peer] = (rx, tx)
            # Leave only credit that could overlap a returning socket's delta.
            visible_rx, visible_tx = visible_tcp.get((cg, peer), (0, 0))
            scope_credits[cg, peer] = (max(0, rx - visible_rx), max(0, tx - visible_tx))
            if not loop:
                attributed_rx += rx
                attributed_tx += tx
        return (attributed_rx, attributed_tx), scope_credits, scope_bytes

    def remember_missing_connections(self, current, clock):
        cfg = self.cfg
        covered = self.covered_scopes
        # Keep counter baselines independently of the recently closed list.
        self.missing_conns = {
            key: MissedConnection(miss.connection, miss.missed_at, True,
                                  miss.scope_covered or miss.connection["cgroup"] in covered)
            for key, miss in self.missing_conns.items()
            if key not in current and clock - miss.missed_at <= SOCKET_BASELINE_TTL
            and self.socket_included(cfg, is_loopback(miss.connection["ip"]), miss.connection["lan"])
        }
        newly_missing = {
            key: conn for key, conn in self.last_conns.items()
            if key not in current and self.socket_included(cfg, is_loopback(conn["ip"]), conn["lan"])
        }
        self.missing_conns.update((key, MissedConnection(conn, clock, False, conn["cgroup"] in covered))
                                  for key, conn in newly_missing.items())
        return newly_missing

    def previous_connection(self, key, tup, clock):
        prev = self.last_conns.get(key)
        if prev:
            return (prev, None) if prev["tuple"] == tup else (None, None)
        missed = self.missing_conns.get(key)
        if missed is None or clock - missed.missed_at > SOCKET_BASELINE_TTL:
            return None, None
        return (missed.connection, missed) if missed.connection["tuple"] == tup else (None, None)

    def update_connection_history(self, current, time_wait, now, clock):
        keep = self.cfg["keepClosed"]
        newly_missing = self.remember_missing_connections(current, clock)
        recently_closed = newly_missing.items() if keep > 0 else ()
        for key, conn in recently_closed:
            state = "Time wait" if conn["tuple"] in time_wait else "Closed"
            self.closed[key] = dict(conn, dl=0, ul=0, state=state, closedAt=now)
            self.closed.move_to_end(key)
        while self.closed and (len(self.closed) > 200 or
                               now - next(iter(self.closed.values()))["closedAt"] > keep):
            self.closed.popitem(last=False)
        self.last_conns = current

    @staticmethod
    def subtract_scope_overlap(credits, key, rx, tx):
        scope_rx, scope_tx = credits.get(key, (0, 0))
        overlap_rx, overlap_tx = min(rx, scope_rx), min(tx, scope_tx)
        credits[key] = (scope_rx - overlap_rx, scope_tx - overlap_tx)
        return rx - overlap_rx, tx - overlap_tx

    def recover_returning_tcp(self, groups, returning, scope_bytes):
        attributed_rx = attributed_tx = 0
        # The TCP read follows the IP read. A returning socket can include bytes
        # that only appear in the next IP window. Reserve all IP bytes for the
        # same scope and peer across both windows before crediting the remainder.
        for akey, meta, scope_peer, host, rx, tx in self._pending_tcp_recovery:
            rx, tx = self.subtract_scope_overlap(scope_bytes, scope_peer, rx, tx)
            if not (rx or tx):
                continue
            self.credit(self.app_group(groups, akey, meta), host, rx, tx)
            if not is_loopback(scope_peer[1]):
                attributed_rx += rx
                attributed_tx += tx

        self._pending_tcp_recovery = []
        for akey, meta, scope_peer, host, rx, tx in returning:
            rx, tx = self.subtract_scope_overlap(scope_bytes, scope_peer, rx, tx)
            self._pending_tcp_recovery.append((akey, meta, scope_peer, host, rx, tx))
        return attributed_rx, attributed_tx

    def connection_rows(self, current):
        active = sorted(current.values(), key=lambda c: -(c["dl"] + c["ul"]))
        closed = list(reversed(self.closed.values()))
        rows = [dict(conn) for conn in active[:400] + closed[:150]]
        for row in rows:
            row.pop("tuple")
            row.pop("cgroup")
        return rows

    def refresh_socket_owners(self, inodes, clock):
        # Retry missed owners and inaccessible processes periodically.
        if clock >= self.unreadable_reset:
            self.unreadable.clear()
            self.owner_cache = {ino: owner for ino, owner in self.owner_cache.items() if owner is not None}
            self.unreadable_reset = clock + 30
        for ino in self.owner_cache.keys() - inodes:
            del self.owner_cache[ino]
        # A live process can close or reuse its descriptor after a handoff.
        for ino, owner in list(self.owner_cache.items()):
            if owner is not None and socket_inode(owner.fd_path) != ino:
                del self.owner_cache[ino]
        missing = inodes - self.owner_cache.keys()
        if missing:
            found = scan_socket_owners(missing, self.unreadable)
            self.owner_cache.update(dict.fromkeys(missing) | found)

    def sample_sockets(self, start, now, dt):
        cfg = self.cfg
        window = self.sources.sample()
        baseline = self.socket_cfg is None or not window.continuous_tcp
        sample_start = start if self.sources.cgroup_active or not baseline else None
        clock = time.monotonic()
        self.refresh_socket_owners({s.inode for s in window.sockets if s.inode}, clock)
        self.desk.refresh()
        self.covered_scopes = self.scope_metadata(window.scope_paths)
        my_uid = os.getuid()
        process_info = functools.cache(self.procs.get)
        alive_pids = set()
        groups = {}   # key -> dict
        attributed = [0, 0]
        current = {}
        time_wait = {}
        visible_scope_tcp = collections.defaultdict(lambda: [0, 0])
        returning_scope_tcp = []
        for s in window.sockets:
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
            if key in current:
                continue
            owner = self.owner_cache.get(s.inode)
            pid = owner.pid if owner else None
            info = process_info(pid) if pid else None
            akey = meta = None
            if info:
                alive_pids.add(pid)
                akey, meta = identify(info, self.desk, cfg["unknownProcesses"])
            prev, missed = self.previous_connection(key, tup, clock)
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
                "pid": pid if info else None, "exe": display_path(info.get("exe")) if info else None,
                "app": akey, "appName": meta["name"] if meta else None, "icon": meta["icon"] if meta else None,
                "tuple": tup, "cgroup": s.cgroup if s.uid == my_uid else None,
            }
            current[key] = conn
            covered = s.uid == my_uid and s.cgroup in self.covered_scopes
            if covered and missed is None:
                # The delta covers this window, including a new socket's first bytes.
                visible = visible_scope_tcp[s.cgroup, s.rip]
                visible[0] += drx
                visible[1] += dtx
            if not akey:
                continue
            g = self.app_group(groups, akey, meta)
            g["conns"] += 1
            if pid not in g["pids"]:
                g["pids"].add(pid)
                g["infos"].append(info)
            if missed and missed.has_untracked_scope_overlap(covered):
                continue
            if covered:
                if missed and self.sources.source_changed:
                    returning_scope_tcp.append((akey, meta, (s.cgroup, s.rip), host or s.rip, drx, dtx))
                continue
            if missed:
                drx, dtx = self.subtract_scope_overlap(self._scope_credits, (s.cgroup, s.rip), drx, dtx)
            self.credit(g, host or s.rip, drx, dtx)
            if not loop:
                attributed[0] += drx
                attributed[1] += dtx

        (scope_rx, scope_tx), self._scope_credits, scope_bytes = self.credit_scope_rows(
            window.scope_rows, groups, visible_scope_tcp)
        recovered_rx, recovered_tx = self.recover_returning_tcp(groups, returning_scope_tcp, scope_bytes)
        attributed[0] += scope_rx + recovered_rx
        attributed[1] += scope_tx + recovered_tx

        keep = cfg["keepClosed"]
        self.update_connection_history(current, time_wait, now, clock)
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
                pa = self.pend_app[self.day].setdefault(akey, [(meta["name"], meta["icon"]), 0, 0])
                pa[0] = (meta["name"], meta["icon"])
                pa[1] += g["dl"]
                pa[2] += g["ul"]
            infos = sorted(g["infos"], key=lambda i: i["started"])
            main = infos[0] if infos else None
            # remembered for when the app only has closed connections left
            if main:
                meta["last"] = {"pid": main["pid"], "exe": display_path(main.get("exe")), "cmd": main.get("cmd"),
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

        return self.connection_rows(current), apps, attributed, sample_start

    # ---- persistence ------------------------------------------------------
    def try_history_flush(self, clock):
        if self.next_history_flush is not None and clock < self.next_history_flush:
            return
        try:
            self.flush()
        except sqlite3.Error as error:
            self.next_history_flush = time.monotonic() + HISTORY_FLUSH_RETRY
            log("history write failed: %r" % error)

    def flush(self):
        with self.hist.db:
            for minute, interfaces in self.pend_if.items():
                self.hist.add_traffic(minute, interfaces)
            if self.pend_kinds:
                self.hist.add_iface_kinds(self.pend_kinds)
            for day, apps in self.pend_app.items():
                self.hist.add_apps(day, apps)
            if self.pend_delete_hosts:
                self.hist.delete_hosts()
            for day, hosts in self.pend_host.items():
                self.hist.add_hosts(day, hosts)
        self.clear_pending_history()

    def clear_pending_history(self):
        self.pend_if.clear()
        self.pend_kinds.clear()
        self.pend_app.clear()
        self.pend_host.clear()
        self.pend_delete_hosts = False
        self.next_history_flush = None

    def history_rows(self, start, end):
        rows = self.hist.rows(start, end)
        for minute, interfaces in self.pend_if.items():
            if start <= minute < end:
                rows.extend((minute, iface, rx, tx) for iface, (rx, tx) in interfaces.items())
        return rows

    def refresh_history(self, now, clock, day_changed):
        if not day_changed and clock - self.last_history_attempt <= 60:
            return
        if self.next_history_flush is None and clock - self.last_rollup > 3600:
            self.hist.rollup(self.cfg)
            self.last_rollup = clock
        self.write_history(now)

    def write_history(self, now):
        self.last_history_attempt = time.monotonic()
        cfg = self.cfg
        today = local_midnight(now)
        tomorrow = add_days(today, 1)
        lt = time.localtime(now)
        year_start = month_start(lt.tm_year, lt.tm_mon - 11)
        cstart, cend = cycle_bounds(now, cfg["cycleDay"])
        earliest = min(year_start, cstart, add_days(today, -6))
        rows = self.history_rows(earliest, tomorrow)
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
        self.last_history = now

    # ---- main loop --------------------------------------------------------
    def clear_history(self, request):
        self.hist.clear()
        self.clear_pending_history()
        self._pending_tcp_recovery.clear()
        self.iface_kinds.clear()
        self.app_today.clear()
        self.host_today.clear()
        self.today_if.clear()
        try:
            self.write_history(time.time())
        except (OSError, sqlite3.Error) as error:
            with suppress(OSError):
                os.unlink(HISTORY)
            log("history snapshot refresh after clear failed: %r" % error)
        finally:
            # A failed snapshot refresh must not repeat a committed deletion.
            with suppress(FileNotFoundError):
                os.unlink(request)
        log("history cleared")

    def _heartbeat_expired(self, clock):
        observed_mtime = self._mtime(HEARTBEAT)
        if observed_mtime != self.heartbeat_mtime:
            self.heartbeat_mtime = observed_mtime
            self.heartbeat_seen = clock
        return not observed_mtime or clock - self.heartbeat_seen > IDLE_EXIT

    def sample_final_interfaces(self):
        if self.prev_clock is None or time.monotonic() <= self.prev_clock:
            return
        try:
            now, clock, _ = self.prepare_history_sample()
            counters, indices, deltas = sample_interfaces(self.prev_if, self.prev_if_indices)
            for name, (rx, tx) in deltas.items():
                self.record_interface_delta(name, rx, tx)
            self.prev_if, self.prev_if_indices = counters, indices
            self.prev_t, self.prev_clock = now, clock
        except (OSError, sqlite3.Error) as error:
            log("final interface sample failed: %r" % error)

    def run(self):
        log("netwatchd started (pid %d)" % os.getpid())
        clear_request = os.path.join(RUN, "clear-history")
        self.heartbeat_mtime = self._mtime(HEARTBEAT)
        # Account for an old heartbeat at startup, then exclude time spent suspended.
        self.heartbeat_seen = time.monotonic() - max(0, time.time() - self.heartbeat_mtime)
        while not self.stop.is_set():
            t0 = time.monotonic()
            try:
                m = self._mtime(CONFIG)
                if m != self.cfg_mtime:
                    cfg = load_config()
                    if cfg != self.cfg:
                        self.apply_config(cfg)
                        self.write_history(time.time())
                    self.cfg_mtime = m
                    log("configuration reloaded")
                if self._heartbeat_expired(t0):
                    log("no widget is using netwatchd any more, exiting")
                    break
                self.tick()
                if os.path.exists(clear_request):
                    self.clear_history(clear_request)
            except Exception as e:  # keep running, but tell the widget
                log("daemon iteration failed: %r" % e)
                import traceback
                log(traceback.format_exc())
            dt = self.cfg["interval"] - (time.monotonic() - t0)
            if dt > 0:
                self.stop.wait(dt)
        try:
            self.sources.reset(disconnect=True)
            self.sample_final_interfaces()
        finally:
            # There is no next sample to retry a busy writer. Leave time for
            # the restart command to observe shutdown within its three seconds.
            self.hist.db.execute(f"PRAGMA busy_timeout={SHUTDOWN_BUSY_TIMEOUT_MS}")
            self.flush()
        log("netwatchd stopped")

# --------------------------------------------------------------------------
# Command line

def daemon_pid():
    """Return the process ID of the running daemon, or None."""
    try:
        fd = os.open(LOCK, os.O_RDWR | os.O_CREAT, 0o600)
    except OSError:
        return None
    with os.fdopen(fd, "r") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_SH | fcntl.LOCK_NB)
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
    with os.fdopen(fd, "r+") as lock:
        # A concurrent PID probe can briefly hold a shared lock.
        deadline = time.monotonic() + 0.25
        while True:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() >= deadline:
                    return
                time.sleep(0.01)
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


def wait_for_history_clear(request):
    open(request, "w").close()
    deadline = time.monotonic() + 30
    while os.path.exists(request) and time.monotonic() < deadline:
        if not daemon_pid():
            return False
        time.sleep(0.05)
    with suppress(FileNotFoundError):
        os.unlink(request)
        sys.exit("The NetWatch daemon did not confirm that it cleared history.")
    return True


def cmd_clear(_args):
    ensure_dirs()
    request = os.path.join(RUN, "clear-history")
    with open(os.path.join(RUN, "control.lock"), "a") as control:
        fcntl.flock(control, fcntl.LOCK_EX)
        if not daemon_pid() or not wait_for_history_clear(request):
            history = History(DB)
            with closing(history.db):
                history.clear()
            for snapshot in (HISTORY, LIVE, request):
                with suppress(FileNotFoundError):
                    os.unlink(snapshot)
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
