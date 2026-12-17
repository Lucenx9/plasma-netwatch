# SPDX-License-Identifier: GPL-2.0-or-later
import importlib.util
from contextlib import closing
import json
import os
import sys
from pathlib import Path
import sqlite3
import socket
import struct
import subprocess
import threading
import tempfile
import time
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / "package" / "contents" / "code" / "netwatchd.py"
sys.path.insert(0, os.path.dirname(SCRIPT))
spec = importlib.util.spec_from_file_location("netwatchd_sampling", SCRIPT)
import attribution

nw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(nw)


def timestamp(year, month, day, hour=0, minute=0, second=0):
    return int(time.mktime((year, month, day, hour, minute, second, 0, 0, -1)))


class SamplingTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        paths = {name: str(self.root / filename) for name, filename in {
            "DB": "history.sqlite", "LIVE": "live.json", "HISTORY": "history.json",
            "CONFIG": "config.json", "HEARTBEAT": "heartbeat", "LOG": "daemon.log",
        }.items()}
        self.enterContext(patch.multiple(nw, RUN=str(self.root), **paths))
        self.now = timestamp(2026, 11, 29, 12)
        self.ifaces = {}
        self.sockets = []
        self.owner = {42: 7, 43: 7}
        self.enterContext(patch.object(nw.time, "time", side_effect=lambda: self.now))
        self.enterContext(patch.object(nw.time, "monotonic", side_effect=lambda: self.now))
        self.enterContext(patch.object(nw, "read_ifaces", side_effect=lambda: self.ifaces))
        self.enterContext(patch.object(nw, "default_route_iface", return_value=None))
        self.enterContext(patch.object(nw, "Resolver"))
        self.enterContext(patch.object(nw.DesktopIndex, "refresh"))
        self.original_proc_get = nw.ProcInfo.get
        self.enterContext(patch.object(nw.ProcInfo, "get", side_effect=lambda pid: {
            "pid": pid, "started": 0, "exe": "/usr/bin/test-app", "comm": "test-app",
            "cmd": "", "cgroup": "", "uid": os.getuid(),
        }))
        self.scan_proc = nw.scan_socket_owners
        self.scan_owners = self.enterContext(patch.object(
            nw, "scan_socket_owners", side_effect=self.scan_fixture_owners,
        ))
        self.netlink = self.enterContext(patch.object(attribution, "netlink_sockets", side_effect=lambda: self.sockets))
        self.cfg = dict(nw.DEFAULT_CONFIG, resolveNames=False)

    def scan_fixture_owners(self, wanted, _):
        owners = {}
        for inode in wanted & self.owner.keys():
            pid = self.owner[inode]
            fd_path = self.root / f"fd-{pid}-{inode}"
            if not fd_path.is_symlink():
                fd_path.symlink_to(f"socket:[{inode}]")
            owners[inode] = nw.SocketOwner(pid, str(fd_path))
        return owners

    def use_timezone(self, name):
        self.addCleanup(time.tzset)
        self.enterContext(patch.dict(os.environ, {"TZ": name}))
        time.tzset()

    def write_config(self, **changes):
        self.cfg.update(changes)
        Path(nw.CONFIG).write_text(json.dumps(self.cfg))
        os.utime(nw.CONFIG, (self.now, self.now))

    def daemon(self, **changes):
        self.write_config(**changes)
        self.collector = nw.ScopeCollector()
        daemon = nw.Daemon(self.collector)
        self.collector.endpoint = str(self.root / "collector.sock")
        self.addCleanup(self.collector.close)
        self.addCleanup(daemon.hist.db.close)
        return daemon

    def reload(self, daemon, **changes):
        self.write_config(**changes)
        Path(nw.HEARTBEAT).touch()
        os.utime(nw.HEARTBEAT, (self.now, self.now))
        with patch.object(daemon.stop, "wait", side_effect=lambda _: daemon.stop.set()):
            daemon.run()
        daemon.stop.clear()

    def sock(self, rx, ip="8.8.8.8", inode=42):
        return attribution.Sock("tcp", nw.socket.AF_INET, 1, "192.168.2.1", 1234 + inode,
                       ip, 443, os.getuid(), inode, rx, 0 if rx is not None else None)

    def live(self):
        return json.loads(Path(nw.LIVE).read_text())

    def history(self):
        return json.loads(Path(nw.HISTORY).read_text())

    def scope_fixture(self, samples):
        # A real Unix peer sends disjoint kernel accounting windows on request.
        root = self.root / "cgroups"
        app = root / "app-flatpak-org.example.Player-123.scope"
        app.mkdir(parents=True)
        cg = app.stat().st_ino
        self.collector.root = str(root)
        server = socket.socket(socket.AF_UNIX)
        server.bind(self.collector.endpoint)
        server.listen()
        self.addCleanup(server.close)

        def serve():
            with server.accept()[0] as client:
                for rows in samples:
                    if client.recv(1) != b"S":
                        return
                    if rows is None:
                        return
                    if rows == "overflow":
                        client.sendall(struct.pack("<4sI", b"NWL1", 0))
                        continue
                    wire = bytearray(struct.pack("<4sI", b"NWD1", len(rows)))
                    for peer, rx, tx in rows:
                        family = 6 if ":" in peer else 4
                        addr = socket.inet_pton(socket.AF_INET6 if family == 6 else socket.AF_INET, peer)
                        wire.extend(struct.pack("<QI16sQQ", cg, family, addr, rx, tx))
                    client.sendall(wire)

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        return cg

    def test_scope_bytes_without_open_socket_and_history_privacy(self):
        daemon = self.daemon()
        self.scope_fixture([
            [("8.8.8.8", 1000, 500)],
            [("8.8.8.8", 300, 100), ("::1", 900, 900)],
        ])
        self.ifaces = {"eth0": (0, 0)}
        daemon.tick()
        self.assertEqual(self.live()["apps"], [])
        self.now += 1
        self.ifaces = {"eth0": (300, 100)}
        daemon.tick()
        live = self.live()
        app = next(a for a in live["apps"] if a["id"] == "app:org.example.Player")
        self.assertEqual((live["appCollector"], live["connections"]), ("cgroup", []))
        self.assertEqual((app["dl"], app["ul"], app["conns"], app["procs"]), (300, 100, 0, 0))
        self.assertEqual(app["domains"], [["8.8.8.8", 400]])
        daemon.flush()
        self.assertEqual(daemon.hist.app_today(daemon.day)[app["id"]], (300, 100))
        self.assertFalse(daemon.hist.hosts_today(daemon.day))

    def test_scope_filters_overflow_and_idle_intervals(self):
        daemon = self.daemon(includeLan=False, includeLoopback=True, perAppHistory=False)
        self.scope_fixture([
            [], [("10.0.0.3", 1000, 0), ("127.0.0.1", 200, 30)], [],
            "overflow", [("::1", 999, 999)], [("::1", 32, 64)],
        ])
        daemon.tick()
        self.now += 1
        daemon.tick()
        first = self.live()["apps"][0]
        self.assertEqual((first["todayRx"], first["todayTx"]), (200, 30))
        self.assertEqual(first["domains"], [["127.0.0.1", 230]])
        self.now += 1
        daemon.tick()
        self.assertEqual(self.live()["apps"], [])
        self.now += 1
        daemon.tick()
        self.assertEqual(self.live()["appCollector"], "socket")
        self.assertIn("handoff", self.live()["limitedReasons"])
        self.now += 1
        daemon.tick()
        live = self.live()
        self.assertEqual(live["appCollector"], "cgroup")
        self.assertEqual(live["apps"][0]["hist"]["dl"], [200, 0, 32])
        self.assertEqual((live["apps"][0]["todayRx"], live["apps"][0]["todayTx"]), (232, 94))
        daemon.flush()
        self.assertEqual(daemon.hist.app_today(daemon.day), {})

    def test_scope_lan_filter_excludes_local_multicast(self):
        daemon = self.daemon(includeLan=False, storeDomains=True)
        self.scope_fixture([[], [
            ("224.0.0.251", 0, 200), ("ff02::fb", 0, 300),
            ("ff12::42", 0, 400), ("239.255.255.250", 0, 500),
            ("ff05::c", 0, 600), ("8.8.8.8", 0, 100),
            ("233.252.0.1", 0, 50), ("ff0e::c", 0, 25),
        ]])
        daemon.tick()
        self.now += 1
        daemon.tick()

        app = self.live()["apps"][0]
        self.assertEqual(app["id"], "app:org.example.Player")
        self.assertEqual(app["todayTx"], 175)
        self.assertEqual(app["domains"], [["8.8.8.8", 100], ["233.252.0.1", 50], ["ff0e::c", 25]])
        daemon.flush()
        self.assertEqual(daemon.hist.hosts_today(daemon.day)[app["id"]], dict(app["domains"]))

    def test_filter_change_marks_both_collector_handoffs(self):
        daemon = self.daemon()
        self.scope_fixture([[], [], [], [], []])
        daemon.tick()
        self.now += 1
        daemon.tick()
        self.assertEqual(self.live()["appCollector"], "cgroup")

        daemon.apply_config(dict(daemon.cfg, includeLan=not daemon.cfg["includeLan"]))
        for source in ("socket", "cgroup"):
            self.now += 1
            daemon.tick()
            live = self.live()
            self.assertEqual(live["appCollector"], source)
            self.assertIn("handoff", live["limitedReasons"])
            self.assertIsNone(live["coverage"])

        self.now += 1
        daemon.tick()
        self.assertNotIn("handoff", self.live()["limitedReasons"])

    def test_suspend_keeps_daemon_running_until_heartbeat_is_idle(self):
        daemon = self.daemon(attribution="totals")
        Path(nw.HEARTBEAT).touch()
        os.utime(nw.HEARTBEAT, (self.now, self.now))
        clock = self.now

        def wait(_):
            nonlocal clock
            self.now += nw.IDLE_EXIT + 1
            if tick.call_count == 2:
                clock += nw.IDLE_EXIT + 1
            if tick.call_count == 3:
                daemon.stop.set()

        with (patch.object(nw.time, "monotonic", side_effect=lambda: clock),
              patch.object(daemon.stop, "wait", side_effect=wait),
              patch.object(daemon, "tick", wraps=daemon.tick) as tick):
            daemon.run()
        self.assertEqual(tick.call_count, 2)

    def test_graceful_stop_keeps_traffic_after_the_last_poll(self):
        self.use_timezone("UTC")
        midnight = timestamp(2026, 12, 1)
        self.now = midnight - 0.25
        daemon = self.daemon(attribution="totals")
        self.ifaces = {"test-ethernet": (100, 10)}
        Path(nw.HEARTBEAT).touch()
        os.utime(nw.HEARTBEAT, (self.now, self.now))

        def stop_after_traffic(_):
            self.now += 0.5
            self.ifaces = {"test-ethernet": (200, 30)}
            daemon.stop.set()

        with (patch.object(daemon.stop, "wait", side_effect=stop_after_traffic),
              patch.object(nw, "iface_kind", return_value="ethernet")):
            daemon.run()

        self.assertEqual(daemon.hist.rows(midnight - 60, midnight + 60),
                         [(midnight, "test-ethernet", 100, 20)])

    def test_shutdown_preserves_pending_traffic_after_a_short_writer_lock(self):
        daemon = self.daemon(attribution="totals")
        self.ifaces = {"test-ethernet": (0, 0)}
        daemon.tick()
        self.now += 1
        self.ifaces = {"test-ethernet": (1500, 20)}
        daemon.stop.set()

        with closing(sqlite3.connect(nw.DB, check_same_thread=False)) as writer:
            writer.execute("BEGIN IMMEDIATE")
            release = threading.Timer(0.3, writer.rollback)
            release.start()
            try:
                daemon.run()
            finally:
                release.join()

        self.assertEqual(daemon.hist.rows(self.now - 60, self.now + 1),
                         [(self.now // 60 * 60, "test-ethernet", 1500, 20)])

    def test_non_utf8_executable_keeps_interface_app_and_host_history(self):
        daemon = self.daemon(storeDomains=True)
        with patch.object(os, "readlink", return_value=os.fsdecode(b"/bin/music-\xff")):
            info = self.original_proc_get(daemon.procs, os.getpid())
        info["cgroup"] = ""
        nw.ProcInfo.get.side_effect = lambda pid: info
        for elapsed, rx in [(0, 0), (1, 500), (60, 500)]:
            self.now += elapsed
            self.sockets = [self.sock(rx)]
            self.ifaces = {"test-ethernet": (rx, 0)}
            daemon.tick()

        app = self.live()["apps"][0]
        self.assertEqual(self.live()["ts"], self.now)
        self.assertEqual(daemon.hist.rows(0, self.now + 1)[0][2], 500)
        self.assertEqual(daemon.hist.app_today(daemon.day)[app["id"]], (500, 0))
        self.assertEqual(daemon.hist.hosts_today(daemon.day)[app["id"]]["8.8.8.8"], 500)

    def test_final_sample_failure_preserves_pending_history(self):
        daemon = self.daemon(attribution="totals")
        self.ifaces = {"test-ethernet": (100, 10)}
        daemon.tick()
        self.now += 1
        self.ifaces = {"test-ethernet": (150, 15)}
        Path(nw.HEARTBEAT).touch()
        os.utime(nw.HEARTBEAT, (self.now, self.now))

        def stop_before_failed_sample(_):
            self.now += 0.5
            daemon.stop.set()
            self.enterContext(patch.object(nw, "sample_interfaces", side_effect=ValueError("invalid interface counters")))

        with patch.object(daemon.stop, "wait", side_effect=stop_before_failed_sample):
            with self.assertRaisesRegex(ValueError, "invalid interface counters"):
                daemon.run()

        self.assertEqual(daemon.hist.rows(self.now - 60, self.now + 60),
                         [(self.now // 60 * 60, "test-ethernet", 50, 5)])

    def test_exited_scope_keeps_its_final_collector_window(self):
        daemon = self.daemon()
        cg = self.scope_fixture([[], [], [("8.8.8.8", 160, 0)], [], []])
        daemon.tick()
        self.assertIn(cg, self.collector.paths)

        # The previous window is empty. The final packet belongs to the next window.
        (Path(self.collector.root) / "app-flatpak-org.example.Player-123.scope").rmdir()
        self.now += 5
        daemon.tick()
        self.now += 5
        daemon.tick()

        daemon.flush()
        self.assertEqual(daemon.hist.app_today(daemon.day), {"app:org.example.Player": (160, 0)})
        self.now += 5
        daemon.tick()
        self.assertNotIn(cg, self.collector.paths)

    def test_scope_accounting_and_tcp_fallback_do_not_replay_bytes(self):
        daemon = self.daemon(storeDomains=True)
        cg = self.scope_fixture([[], [("8.8.8.8", 300, 60)], None])
        self.enterContext(patch.object(nw, "identify", return_value=("app:org.example.Player", {
            "name": "Player", "desktopId": "org.example.Player", "flatpak": True,
            "icon": "org.example.Player", "unknown": False})))
        def tick(rx):
            self.sockets = [self.sock(rx)._replace(cgroup=cg)]
            daemon.tick()
            self.now += 1
            return self.live()["apps"][0]
        tick(0)
        packet_sample = tick(250)
        self.assertEqual((packet_sample["dl"], packet_sample["todayRx"]), (300, 300))
        self.assertEqual(self.live()["connections"][0]["dl"], 250)
        self.assertEqual(tick(350)["todayRx"], 400)
        self.assertEqual(self.live()["appCollector"], "socket")
        self.assertEqual(tick(370)["todayRx"], 420)
        daemon.flush()
        self.assertEqual(daemon.hist.hosts_today(daemon.day)["app:org.example.Player"]["8.8.8.8"], 480)

    def test_missing_sockets_share_the_credit_from_the_cgroup_window(self):
        daemon = self.daemon(storeDomains=True)
        cg = self.scope_fixture([[], [("8.8.8.8", 100, 0)], None])
        app_id = "app:org.example.Player"
        self.enterContext(patch.object(nw, "identify", return_value=(app_id, {
            "name": "Player", "icon": "player", "unknown": False, "flatpak": True})))

        def sample(rx):
            self.sockets = [] if rx is None else [self.sock(rx, inode=ino)._replace(cgroup=cg) for ino in (42, 43)]
            daemon.tick()
            self.now += 1
            live = self.live()
            return live["appCollector"], live["apps"][0]["todayRx"]

        self.assertEqual(sample(100), ("socket", 0))
        self.assertEqual(sample(None), ("cgroup", 100))
        self.assertEqual(sample(200), ("socket", 200))
        self.assertEqual(sample(210), ("socket", 220))
        daemon.flush()
        self.assertEqual(daemon.hist.hosts_today(daemon.day)[app_id]["8.8.8.8"], 220)

    def test_returning_socket_keeps_bytes_from_the_tcp_window(self):
        peer, late_peer = "8.8.8.8", "1.1.1.1"
        app_id = "app:org.example.Player"
        daemon = self.daemon(storeDomains=True)
        cg = self.scope_fixture(["overflow", [], [(peer, 50, 0), (late_peer, 50, 0)], [(late_peer, 30, 0)]])

        def sockets(rx):
            return [self.sock(rx, ip, inode)._replace(cgroup=cg)
                    for ip, inode in ((peer, 42), (late_peer, 43))]

        with patch.object(nw, "identify", return_value=(app_id, {
            "name": "Player", "icon": "player", "unknown": False, "flatpak": True,
        })):
            self.sockets = sockets(100)
            daemon.tick()
            self.now += 1
            self.sockets = []
            daemon.tick()
            self.assertEqual(self.live()["appCollector"], "socket")
            self.now += 1
            self.sockets = sockets(180)
            daemon.tick()
            live = self.live()
            self.assertEqual(live["appCollector"], "cgroup")
            self.assertEqual(live["connections"][0]["dl"], 80)
            # The next IP window includes bytes that the returning TCP sample
            # had already seen for one peer.
            self.now += 1
            daemon.tick()
        daemon.flush()
        self.assertEqual(daemon.hist.app_today(daemon.day)[app_id], (160, 0))
        self.assertEqual(daemon.hist.hosts_today(daemon.day)[app_id], {peer: 80, late_peer: 80})

    def test_returning_socket_does_not_subtract_credit_of_visible_socket(self):
        daemon = self.daemon(storeDomains=True)
        peer = "8.8.8.8"
        cg = self.scope_fixture([[], [(peer, 100, 0)], None])
        app_id = "app:org.example.Player"
        self.enterContext(patch.object(nw, "identify", return_value=(app_id, {
            "name": "Player", "icon": "player", "unknown": False, "flatpak": True})))

        def sample(first, second):
            self.sockets = [self.sock(rx, peer, inode)._replace(cgroup=cg)
                            for inode, rx in ((42, first), (43, second)) if rx is not None]
            daemon.tick()
            self.now += 1
            live = self.live()
            return live["appCollector"], live["apps"][0]["todayRx"]

        self.assertEqual(sample(100, 100), ("socket", 0))
        self.assertEqual(sample(150, None), ("cgroup", 100))
        self.assertEqual(sample(200, 200), ("socket", 200))
        daemon.flush()
        self.assertEqual(daemon.hist.app_today(daemon.day)[app_id], (200, 0))
        self.assertEqual(daemon.hist.hosts_today(daemon.day)[app_id][peer], 200)

    def test_returning_socket_does_not_lose_bytes_to_a_new_visible_socket(self):
        daemon = self.daemon()
        peer = "8.8.8.8"
        cg = self.scope_fixture([[], [(peer, 100, 0)], None])
        self.enterContext(patch.object(nw, "identify", return_value=("app:org.example.Player", {
            "name": "Player", "icon": "player", "unknown": False, "flatpak": True})))

        def sample(*counters):
            self.sockets = [self.sock(rx, peer, inode)._replace(cgroup=cg) for inode, rx in counters]
            daemon.tick()
            self.now += 1
            live = self.live()
            return live["appCollector"], live["apps"][0]["todayRx"]

        self.assertEqual(sample((42, 100)), ("socket", 0))
        self.assertEqual(sample((43, 100)), ("cgroup", 100))
        self.assertEqual(sample((42, 200), (43, 100)), ("socket", 200))

    def test_overflow_discards_ip_bytes_through_the_fallback_tcp_snapshot(self):
        daemon = self.daemon()
        cg = 123
        self.collector.paths = {cg: "/app-flatpak-org.example.Player-123.scope"}
        # Represent equal IP and TCP bytes so any duplicate credit is visible.
        tcp_total = 0
        ip_pending = 0
        overflow = False

        def read_tcp():
            nonlocal tcp_total, ip_pending
            tcp_total += 20
            ip_pending += 20
            return [self.sock(tcp_total)._replace(cgroup=cg)]

        def read_ip(*, timeout):
            nonlocal ip_pending, overflow
            count, ip_pending = ip_pending, 0
            if overflow:
                overflow = False
                return None
            return [(cg, "8.8.8.8", count, 0)]

        self.netlink.side_effect = read_tcp
        self.enterContext(patch.object(self.collector, "read_window", side_effect=read_ip))
        self.enterContext(patch.object(nw, "identify", return_value=("app:org.example.Player", {
            "name": "Player", "icon": "player", "unknown": False, "flatpak": True})))

        def sample():
            daemon.tick()
            self.now += 1
            live = self.live()
            return live["appCollector"], live["apps"][0]["todayRx"]

        self.assertEqual(sample(), ("socket", 0))
        self.assertEqual(sample(), ("cgroup", 0))
        overflow = True
        self.assertEqual(sample(), ("socket", 20))
        self.assertEqual(sample(), ("cgroup", 20))
        self.assertEqual(sample(), ("cgroup", 40))

    def test_rate_history_uses_measured_intervals_and_no_startup_padding(self):
        daemon = self.daemon()
        self.enterContext(patch.object(nw, "iface_kind", return_value="ethernet"))
        self.ifaces = {"eth0": (100, 200)}
        self.sockets = [self.sock(100)]
        started = self.now
        daemon.tick()
        empty = {"dl": [], "ul": [], "sampleStart": None, "sampleEnd": None}
        self.assertEqual(self.live()["hist"], empty)
        self.assertEqual(self.live()["apps"][0]["hist"], empty)

        self.now += 1.75
        self.ifaces = {"eth0": (380, 235)}
        self.sockets = [self.sock(275)]
        daemon.tick()
        self.now += 3.125
        self.ifaces = {"eth0": (380, 298)}
        self.sockets = [self.sock(275)]
        self.reload(daemon, interval=5)

        live = self.live()
        self.assertEqual(live["hist"], {
            "dl": [160, 0], "ul": [20, 20], "sampleStart": started, "sampleEnd": self.now,
            "sampleOffsets": [-3125, 0],
        })
        app = next(app for app in live["apps"] if not app.get("unattributed"))
        self.assertEqual(app["hist"], {
            "dl": [100, 0], "ul": [0, 0], "sampleStart": started, "sampleEnd": self.now,
            "sampleOffsets": [-3125, 0],
        })

    def test_rate_history_start_moves_when_old_sample_expires(self):
        daemon = self.daemon(attribution="totals")
        started = self.now
        daemon.tick()
        self.now += 3
        daemon.tick()
        for _ in range(60):
            self.now += 1
            daemon.tick()

        self.assertEqual(self.live()["hist"], {
            "dl": [0] * 60, "ul": [0] * 60, "sampleStart": started + 3, "sampleEnd": self.now,
            "sampleOffsets": list(range(-59000, 1, 1000)),
        })

    def test_live_rate_uses_elapsed_time_when_wall_clock_moves(self):
        daemon = self.daemon(attribution="totals")
        with patch.object(nw.time, "monotonic", return_value=100) as clock:
            self.ifaces = {"eth0": (0, 0)}
            daemon.tick()
            for direction, rx in ((-1, 1000), (1, 2000)):
                with self.subTest(direction=direction):
                    clock.return_value += 1
                    self.now += 3600 * direction
                    self.ifaces = {"eth0": (rx, 0)}
                    daemon.tick()
                    self.assertEqual(self.live()["dl"], 1000)
                    self.assertEqual(self.live()["hist"]["sampleStart"], self.now - 1)
                    self.assertEqual(self.live()["hist"]["dl"], [1000])

    def test_unattributed_row_tracks_unmatched_bytes_in_each_sample(self):
        daemon = self.daemon()

        def sample(interface_rx, interface_tx, socket_rx):
            self.now += 1
            self.ifaces = {"eth0": (interface_rx, interface_tx)}
            self.sockets = [self.sock(socket_rx)]
            daemon.tick()
            return [(app["dl"], app["ul"]) for app in self.live()["apps"] if app.get("unattributed")]

        self.assertEqual(sample(0, 0, 0), [])
        self.assertEqual(sample(150, 0, 100), [(50, 0)])
        self.assertEqual(sample(250, 0, 200), [])
        self.assertEqual(sample(350, 30, 300), [(0, 30)])
        self.assertEqual(sample(350, 30, 300), [])
        daemon.flush()
        self.assertEqual(daemon.hist.app_today(daemon.day)["unattributed"], (50, 30))

    def test_coverage_is_unknown_when_excluded_interfaces_carry_traffic(self):
        daemon = self.daemon(excludedInterfaces=["usb0"])
        self.ifaces = {"eth0": (0, 0), "usb0": (0, 0)}
        self.sockets = [self.sock(0)]
        with patch.object(nw, "iface_kind", return_value="ethernet"):
            daemon.tick()
            self.now += 1
            self.ifaces = {"eth0": (300000, 0), "usb0": (500000, 0)}
            self.sockets = [self.sock(500000)]
            daemon.tick()
        live = self.live()
        self.assertEqual(live["dl"], 300000)
        self.assertIsNone(live["coverage"])
        self.assertTrue(live["limited"])
        self.assertIn("interfaces", live["limitedReasons"])

    def test_attribution_resume_baselines_sockets_and_forgets_old_connections(self):
        daemon = self.daemon()
        self.sockets = [self.sock(100), self.sock(150, inode=43)]
        daemon.tick()

        self.now += 1
        self.sockets = [self.sock(250)]
        self.reload(daemon, attribution="totals")
        self.assertEqual(self.live()["connections"], [])

        self.now += 1
        self.sockets = [self.sock(1000), self.sock(900, inode=99)]
        self.reload(daemon, attribution="app")
        conns = self.live()["connections"]
        self.assertEqual({conn["id"] for conn in conns}, {"tcp-42", "tcp-99"})
        self.assertTrue(all(conn["dl"] == 0 and "closedAt" not in conn for conn in conns))

        self.now += 1
        self.sockets = [self.sock(1011)]
        daemon.tick()
        self.assertEqual(self.live()["apps"][0]["todayRx"], 11)

    def test_socket_filters_hide_without_closing_and_baseline_when_reenabled(self):
        daemon = self.daemon()
        lan = "192.168.2.2"
        self.sockets = [self.sock(100), self.sock(200, lan, 43)]
        daemon.tick()

        self.now += 1
        self.sockets = [self.sock(105), self.sock(500, lan, 43)]
        self.reload(daemon, includeLan=False)
        conns = self.live()["connections"]
        self.assertEqual([(conn["id"], conn["dl"]) for conn in conns], [("tcp-42", 5)])

        self.now += 1
        self.sockets = [self.sock(110), self.sock(600, lan, 43)]
        self.reload(daemon, includeLan=True)
        conns = self.live()["connections"]
        self.assertEqual([(conn["id"], conn["dl"]) for conn in conns], [("tcp-42", 5), ("tcp-43", 0)])
        self.assertTrue(all("closedAt" not in conn for conn in conns))

    def test_reappearing_socket_has_one_connection_entry(self):
        for keep_closed, missing_samples in ((0, 1), (600, 1), (0, 2), (600, 2)):
            with self.subTest(keep_closed=keep_closed, missing_samples=missing_samples):
                daemon = self.daemon(keepClosed=keep_closed)
                since = self.now
                self.sockets = [self.sock(10**9)]
                daemon.tick()
                self.now += 1
                self.sockets = [self.sock(10**9 + 100)]
                daemon.tick()

                self.sockets = []
                for _ in range(missing_samples):
                    self.now += 1
                    daemon.tick()
                conns = self.live()["connections"]
                self.assertEqual([c["id"] for c in conns if c.get("closedAt")], ["tcp-42"] if keep_closed else [])

                self.now += 1
                self.sockets = [self.sock(10**9 + 200)]
                daemon.tick()
                live = self.live()
                self.assertEqual(live["apps"][0]["todayRx"], 200)
                self.assertEqual([(c["id"], c["since"]) for c in live["connections"]], [("tcp-42", since)])
                self.assertNotIn("closedAt", live["connections"][0])

    def test_duplicate_socket_is_counted_once(self):
        daemon = self.daemon()
        for counters in ([1000], [1100], [1200, 1200]):
            self.sockets = [self.sock(rx) for rx in counters]
            daemon.tick()
            self.now += 1

        live = self.live()
        self.assertEqual(len(live["connections"]), 1)
        app = live["apps"][0]
        self.assertEqual((app["todayRx"], app["conns"]), (200, 1))

    def test_return_after_two_ip_windows_does_not_repeat_collector_bytes(self):
        daemon = self.daemon(keepClosed=0)
        peer = "8.8.8.8"
        cg = self.scope_fixture([[], [(peer, 100, 0)], [(peer, 100, 0)], None])
        self.enterContext(patch.object(nw, "identify", return_value=("app:org.example.Player", {
            "name": "Player", "icon": "player", "unknown": False, "flatpak": True})))
        for counters in ([1000], [], [], [1200]):
            self.sockets = [self.sock(rx, peer)._replace(cgroup=cg) for rx in counters]
            daemon.tick()
            self.now += 1

        live = self.live()
        self.assertEqual(live["appCollector"], "socket")
        self.assertEqual(live["connections"][0]["dl"], 200)
        self.assertEqual(live["apps"][0]["todayRx"], 200)

    def test_slow_minute_flush_does_not_skew_interface_rate(self):
        self.now = timestamp(2026, 11, 29, 12, 0, 57)
        daemon = self.daemon(attribution="totals")
        flush = daemon.flush

        def slow_flush():
            flush()
            self.now += 0.5

        rates = []
        with patch.object(daemon, "flush", side_effect=slow_flush), \
             patch.object(nw, "read_ifaces", side_effect=lambda: {"eth0": (int(self.now * 1000), 0)}):
            for _ in range(6):
                daemon.tick()
                rates.append(self.live()["dl"])
                self.now += 1
        self.assertEqual(rates, [0, 1000, 1000, 1000, 1000, 1000])

    def test_slow_minute_flush_keeps_interface_and_app_windows_aligned(self):
        self.now = timestamp(2026, 11, 29, 12, 0, 57)
        start = self.now
        daemon = self.daemon()
        flush = daemon.flush

        def slow_flush():
            flush()
            self.now += 0.5

        def counter():
            return int((self.now - start) * 1000)

        rates = []
        with (patch.object(daemon, "flush", side_effect=slow_flush),
              patch.object(nw, "read_ifaces", side_effect=lambda: {"test-ethernet": (counter(), 0)}),
              patch.object(nw, "iface_kind", return_value="ethernet"),
              patch.object(attribution, "netlink_sockets", side_effect=lambda: [self.sock(counter())])):
            for _ in range(6):
                daemon.tick()
                live = self.live()
                rates.append((live["dl"], live["apps"][0]["dl"]))
                self.assertNotIn("unattributed", [app["id"] for app in live["apps"]])
                self.now += 1
        self.assertEqual(rates, [(0, 0)] + [(1000, 1000)] * 5)

    def test_invalid_history_config_falls_back_to_defaults_on_reload(self):
        daemon = self.daemon(attribution="totals", interval=2, cycleDay=2, minuteHours=72)
        self.now += 1
        self.reload(daemon, interval=None, cycleDay="invalid", minuteHours="invalid")
        for key in ("interval", "cycleDay", "minuteHours"):
            self.assertEqual(daemon.cfg[key], nw.DEFAULT_CONFIG[key])
        self.assertEqual(self.history()["ts"], self.now)

    def test_disconnected_interface_keeps_its_kind_and_totals_after_restart(self):
        daemon = self.daemon(attribution="totals", limitEnabled=True)
        self.ifaces = {"test-ethernet": (100, 200), "test-virtual": (100, 200)}
        with patch.object(nw, "iface_kind", side_effect=lambda name: name.removeprefix("test-")):
            daemon.tick()
            self.now += 1
            self.ifaces = {"test-ethernet": (110, 220), "test-virtual": (150, 250)}
            daemon.tick()
        daemon.flush()
        self.now += 1
        self.ifaces = {}
        restarted = self.daemon()
        restarted.tick()

        self.assertEqual(self.live()["todayRx"], 10)
        self.assertEqual(self.live()["todayTx"], 20)
        self.assertEqual(self.history()["interfaces"], [{"name": "test-ethernet", "kind": "ethernet"}])
        self.assertEqual(self.history()["limit"]["used"], 30)

    def test_reappearing_interface_counts_its_new_counter(self):
        daemon = self.daemon(attribution="totals", limitEnabled=True)
        with patch.object(nw, "iface_kind", return_value="mobile"):
            for counters in ({"wwan0": (1000, 0)}, {}, {"wwan0": (5000, 0)}, {"wwan0": (6000, 0)}):
                self.ifaces = counters
                daemon.tick()
                self.now += 1
        daemon.flush()
        daemon.write_history(self.now)
        self.assertEqual(self.live()["todayRx"], 6000)
        self.assertEqual(self.history()["limit"]["used"], 6000)

    def test_interface_rename_preserves_baseline_and_replacement_counts_from_zero(self):
        daemon = self.daemon(attribution="totals", limitEnabled=True)
        with patch.object(nw, "iface_kind", return_value="ethernet"), \
             patch.object(nw.socket, "if_nameindex", side_effect=[[(5, "eth0")], [(5, "lan0")], [(6, "lan0")]]):
            self.ifaces = {"eth0": (1000, 100)}
            daemon.tick()
            self.now += 1
            self.ifaces = {"lan0": (1030, 110)}
            daemon.tick()
            self.assertEqual((self.live()["todayRx"], self.live()["todayTx"]), (30, 10))
            self.now += 1
            self.ifaces = {"lan0": (1200, 150)}
            daemon.tick()
        daemon.flush()
        daemon.write_history(self.now)
        self.assertEqual(self.history()["limit"]["used"], 1390)

    def test_history_publication_failure_during_reload_keeps_daemon_running(self):
        daemon = self.daemon(attribution="totals")
        daemon.tick()
        self.now += 1
        with patch.object(nw, "HISTORY", str(self.root / "missing" / "history.json")):
            self.reload(daemon, limitEnabled=True)
        self.assertTrue(daemon.cfg["limitEnabled"])
        daemon.tick()
        self.assertEqual(self.live()["ts"], self.now)

    def test_database_failure_during_clear_keeps_daemon_running(self):
        daemon = self.daemon(attribution="totals")
        Path(nw.HEARTBEAT).touch()
        Path(nw.RUN, "clear-history").touch()
        with patch.object(daemon.hist, "clear", side_effect=sqlite3.OperationalError("database is locked")), \
             patch.object(daemon.stop, "wait", side_effect=lambda _: daemon.stop.set()):
            daemon.run()
        self.now += 1
        daemon.tick()
        self.assertEqual(self.live()["ts"], self.now)

    def test_compaction_failure_after_clear_does_not_keep_stale_totals(self):
        daemon = self.daemon(attribution="totals", limitEnabled=True)
        with patch.object(nw, "iface_kind", return_value="ethernet"):
            for counter in (0, 1000):
                self.ifaces = {"eth0": (counter, 0)}
                daemon.tick()
                self.now += 1
            daemon.flush()
            self.assertEqual(daemon.hist.first(), self.now // 60 * 60)
            # VACUUM attaches a temporary database. The preceding deletes can still commit.
            daemon.hist.db.set_authorizer(
                lambda action, *_: sqlite3.SQLITE_DENY if action == sqlite3.SQLITE_ATTACH else sqlite3.SQLITE_OK
            )
            Path(nw.HEARTBEAT).touch()
            Path(nw.RUN, "clear-history").touch()
            with patch.object(daemon.stop, "wait", side_effect=lambda _: daemon.stop.set()):
                daemon.run()
            self.assertIsNone(daemon.hist.first())
            daemon.tick()
        self.assertEqual(self.history()["limit"]["used"], 0)
        self.assertEqual(self.live()["todayRx"], 0)

    def test_clear_history_shrinks_database_while_daemon_is_running(self):
        daemon = self.daemon(storeDomains=True)
        with daemon.hist.db:
            daemon.hist.add_hosts(daemon.day, {("app:browser", f"private-{i}.example"): (10, 0)
                                              for i in range(5000)})
        daemon.hist.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        path = Path(nw.DB)
        self.assertIn(b"private-1000.example", path.read_bytes())
        daemon.write_history(self.now)
        original_size = self.history()["db"]["size"]
        request = self.root / "clear-history"
        request.touch()

        daemon.clear_history(request)

        self.assertFalse(request.exists())
        self.assertLess(self.history()["db"]["size"], original_size)
        self.assertEqual(Path(nw.DB + "-wal").stat().st_size, 0)
        self.assertNotIn(b"private-1000.example", path.read_bytes())

    def test_snapshot_failure_after_clear_keeps_new_traffic(self):
        daemon = self.daemon(attribution="totals", limitEnabled=True)
        self.ifaces = {"test-ethernet": (1000, 0)}
        daemon.tick()
        self.now += 1
        self.ifaces = {"test-ethernet": (2000, 0)}
        daemon.tick()
        daemon.flush()
        daemon.write_history(self.now)
        self.assertEqual(self.history()["limit"]["used"], 1000)
        Path(nw.HEARTBEAT).touch()
        request = Path(nw.RUN, "clear-history")
        request.touch()

        original_write = nw.write_atomic
        failed = False

        def write(path, text):
            nonlocal failed
            if path == nw.HISTORY and not failed:
                failed = True
                raise OSError("history snapshot is temporarily unavailable")
            original_write(path, text)

        def wait(_):
            if self.ifaces["test-ethernet"] == (2040, 0):
                daemon.stop.set()
            self.now += 1
            self.ifaces = {"test-ethernet": (2040, 0)}

        with patch.object(nw, "write_atomic", side_effect=write), \
             patch.object(daemon.stop, "wait", side_effect=wait):
            daemon.run()

        self.assertTrue(failed)
        self.assertFalse(request.exists())
        self.assertFalse(Path(nw.HISTORY).exists())
        daemon.write_history(self.now)
        self.assertEqual(self.history()["limit"]["used"], 40)

    def test_interface_counter_reset_keeps_bytes_from_the_new_counter(self):
        daemon = self.daemon(attribution="totals", limitEnabled=True)
        with patch.object(nw, "iface_kind", return_value="mobile"):
            for rx, tx in ((10_000_000, 1_000), (5_000, 1_200), (6_000, 20)):
                self.ifaces = {"wwan0": (rx, tx)}
                daemon.tick()
                self.now += 1
        daemon.flush()
        daemon.write_history(self.now)
        live = self.live()
        self.assertEqual((live["todayRx"], live["todayTx"]), (6_000, 220))
        self.assertEqual(self.history()["limit"]["used"], 6_220)

    def test_legacy_unclassified_disconnected_interface_keeps_its_bytes(self):
        with closing(sqlite3.connect(nw.DB)) as legacy, legacy:
            legacy.execute("CREATE TABLE traffic(res INTEGER, bucket INTEGER, iface TEXT, rx INTEGER, tx INTEGER, "
                           "PRIMARY KEY(res, bucket, iface))")
            legacy.execute("INSERT INTO traffic VALUES(60, ?, 'test-detached', 20, 40)", (self.now,))
        daemon = self.daemon(attribution="totals", limitEnabled=True)
        daemon.tick()

        self.assertEqual(self.history()["limit"]["used"], 60)
        self.assertEqual(self.live()["todayRx"], 20)
        self.now += 1
        self.reload(daemon, excludedInterfaces=["test-detached"])
        self.assertEqual(self.history()["limit"]["used"], 0)

    def test_disabling_host_history_purges_saved_and_pending_hosts(self):
        day = time.strftime("%Y-%m-%d", time.localtime(self.now))
        hist = nw.History(nw.DB)
        with closing(hist.db), hist.db:
            hist.add_hosts(day, {("exe:/usr/bin/test-app:test-app", "saved.example"): (30, 0)})
        daemon = self.daemon(storeDomains=True)
        self.sockets = [self.sock(100)]
        daemon.tick()
        self.now += 1
        self.sockets = [self.sock(120)]
        daemon.tick()
        self.assertEqual(self.live()["apps"][0]["domains"], [["saved.example", 30], ["8.8.8.8", 20]])

        self.now += 1
        self.reload(daemon, storeDomains=False)
        self.assertEqual(list(daemon.hist.db.execute("SELECT * FROM host_day")), [])
        self.assertEqual(self.live()["apps"][0]["domains"], [])
        self.assertEqual(self.live()["apps"][0]["todayRx"], 20)

    def test_disabling_host_history_while_locked_purges_hosts_after_recovery(self):
        daemon = self.daemon(storeDomains=True)
        daemon.hist.db.execute("PRAGMA busy_timeout=0")
        with daemon.hist.db:
            daemon.hist.add_hosts(daemon.day, {("exe:/usr/bin/test-app:test-app", "saved.example"): (30, 0)})
        self.sockets = [self.sock(100)]
        daemon.tick()
        self.now += 1
        self.sockets = [self.sock(120)]
        daemon.tick()
        self.assertEqual(self.live()["apps"][0]["domains"], [["8.8.8.8", 20]])

        with closing(sqlite3.connect(nw.DB)) as writer:
            writer.execute("BEGIN IMMEDIATE")

            def stop_after_sample(_):
                writer.rollback()
                daemon.stop.set()

            self.now += 1
            self.write_config(storeDomains=False)
            Path(nw.HEARTBEAT).touch()
            os.utime(nw.HEARTBEAT, (self.now, self.now))
            with patch.object(daemon.stop, "wait", side_effect=stop_after_sample):
                daemon.run()

        self.assertEqual(self.live()["ts"], self.now)
        self.assertEqual(self.live()["apps"][0]["domains"], [])
        self.assertFalse(daemon.hist.hosts_today(daemon.day))

    def test_startup_with_host_history_disabled_removes_previous_rows(self):
        hist = nw.History(nw.DB)
        day = time.strftime("%Y-%m-%d", time.localtime(self.now))
        hist.add_hosts(day, {("exe:/usr/bin/test-app", "saved.example"): (30, 0)})
        hist.commit()
        hist.db.close()
        daemon = self.daemon(storeDomains=False)
        self.assertEqual(list(daemon.hist.db.execute("SELECT * FROM host_day")), [])

    def test_locked_host_history_at_startup_keeps_sampling_and_retries_purge(self):
        day = time.strftime("%Y-%m-%d", time.localtime(self.now))
        app = "exe:/usr/bin/test-app:test-app"
        hist = nw.History(nw.DB)
        with closing(hist.db), hist.db:
            hist.add_hosts(day, {(app, "saved.example"): (30, 0)})
        with closing(sqlite3.connect(nw.DB)) as writer:
            writer.execute("BEGIN IMMEDIATE")
            daemon = self.daemon(storeDomains=False)
            self.sockets = [self.sock(100)]
            daemon.tick()
            self.assertEqual(self.live()["apps"][0]["domains"], [])
        self.now += nw.HISTORY_FLUSH_RETRY + 1
        daemon.tick()
        self.assertEqual(daemon.hist.hosts_today(day), {})

    def test_clear_history_while_stopped_drops_old_snapshots(self):
        self.enterContext(patch.object(nw, "data_dir", return_value=str(self.root)))
        self.enterContext(patch.object(nw, "LOCK", str(self.root / "daemon.lock")))
        daemon = self.daemon(attribution="totals", limitEnabled=True)
        self.ifaces = {"test-ethernet": (0, 0)}
        daemon.tick()
        self.now += 1
        self.ifaces = {"test-ethernet": (20, 40)}
        daemon.tick()
        daemon.flush()
        daemon.write_history(self.now)
        self.assertEqual(self.history()["limit"]["used"], 60)
        self.assertEqual(self.live()["todayRx"], 20)

        with patch("sys.stdout"):
            nw.cmd_clear(None)

        self.assertIsNone(daemon.hist.first())
        self.assertFalse(Path(nw.HISTORY).exists())
        self.assertFalse(Path(nw.LIVE).exists())

    def test_live_snapshot_identifies_history_published_after_config_reload(self):
        daemon = self.daemon(attribution="totals")
        self.ifaces = {"eth0": (0, 0)}
        daemon.tick()
        self.now += 1
        daemon.tick()
        self.assertEqual(self.live()["historyTs"], self.history()["ts"])
        self.assertFalse(self.history()["limit"]["enabled"])

        self.now += 1
        self.reload(daemon, limitEnabled=True)

        self.assertEqual(self.live()["historyTs"], self.now)
        self.assertEqual(self.history()["ts"], self.now)
        self.assertTrue(self.history()["limit"]["enabled"])

    def test_history_write_failure_keeps_last_snapshot_and_waits_before_retry(self):
        daemon = self.daemon(attribution="totals")
        daemon.tick()
        published_at = self.history()["ts"]
        self.now += 61
        with patch.object(nw, "HISTORY", str(self.root / "missing" / "history.json")):
            with self.assertRaises(FileNotFoundError):
                daemon.tick()
            self.now += 1
            daemon.tick()

        self.assertEqual(self.live()["ts"], self.now)
        self.assertEqual(self.live()["historyTs"], published_at)
        self.assertEqual(self.history()["ts"], published_at)

        self.now += 60
        daemon.tick()
        self.assertEqual(self.history()["ts"], self.now)
        self.now += 1
        daemon.tick()
        self.assertEqual(self.live()["historyTs"], self.history()["ts"])

    def test_history_refresh_and_rollup_follow_elapsed_time_after_clock_correction(self):
        daemon = self.daemon(attribution="totals")
        self.ifaces = {"test-ethernet": (0, 0)}
        with (patch.object(nw, "iface_kind", return_value="ethernet"),
              patch.object(nw.time, "monotonic", return_value=10) as clock,
              patch.object(daemon.hist, "rollup", wraps=daemon.hist.rollup) as rollup):
            daemon.tick()
            first = self.history()["ts"]
            rollup.assert_called_once()

            self.now -= 3600
            self.ifaces = {"test-ethernet": (600, 0)}
            clock.return_value += 61
            daemon.tick()
            self.assertEqual(self.history()["ts"], first - 3600)
            self.assertEqual(self.history()["data"]["all"]["totals"]["today"]["rx"], 600)
            rollup.assert_called_once()

            self.now += 3540
            clock.return_value += 3540
            daemon.tick()
            self.assertEqual(rollup.call_count, 2)

    def test_failed_rollup_cannot_double_billing_totals_on_retry(self):
        daemon = self.daemon(attribution="totals", limitEnabled=True, minuteHours=24)
        old_minute = self.now - 2 * 86400
        with daemon.hist.db:
            daemon.hist.add_traffic(old_minute, {"eth0": (20, 40)})
            daemon.hist.db.execute("""
                CREATE TRIGGER reject_minute_deletion BEFORE DELETE ON traffic
                WHEN OLD.res = 60 BEGIN
                    SELECT RAISE(ABORT, 'could not delete original minute');
                END
            """)

        with self.assertRaisesRegex(sqlite3.IntegrityError, "could not delete original minute"):
            daemon.tick()
        daemon.flush()
        daemon.hist.db.execute("DROP TRIGGER reject_minute_deletion")
        self.now += 60
        daemon.tick()

        self.assertEqual(self.history()["limit"]["used"], 60)

    def test_boundary_samples_share_minute_and_day_of_measurement(self):
        self.enterContext(patch.object(nw, "iface_kind", return_value="ethernet"))
        self.now = timestamp(2026, 11, 29, 23, 58, 58)
        first_minute = self.now + 2
        daemon = self.daemon(storeDomains=True)
        self.ifaces = {"test-ethernet": (100, 0)}
        self.sockets = [self.sock(100)]
        daemon.tick()

        self.now += 2
        self.ifaces = {"test-ethernet": (120, 0)}
        self.sockets = [self.sock(120)]
        daemon.tick()
        self.now += 59
        daemon.tick()
        self.now += 1
        self.ifaces = {"test-ethernet": (150, 0)}
        self.sockets = [self.sock(150)]
        daemon.tick()
        self.assertEqual(self.history()["data"]["all"]["totals"]["today"]["rx"], 30)
        daemon.flush()

        self.assertEqual(sorted(daemon.hist.rows(first_minute - 60, self.now + 60)), [
            (first_minute, "test-ethernet", 20, 0), (self.now, "test-ethernet", 30, 0),
        ])
        self.assertEqual(list(daemon.hist.db.execute("SELECT day, SUM(rx) FROM app_day GROUP BY day")),
                         [("2026-11-29", 20), ("2026-11-30", 30)])
        self.assertEqual(list(daemon.hist.db.execute("SELECT day, SUM(rx) FROM host_day GROUP BY day")),
                         [("2026-11-29", 20), ("2026-11-30", 30)])

    def test_locked_history_keeps_live_rates_and_preserves_sample_buckets(self):
        self.use_timezone("UTC")
        self.enterContext(patch.object(nw, "iface_kind", return_value="ethernet"))
        midnight = timestamp(2026, 11, 30)
        self.now = midnight - 20
        daemon = self.daemon(storeDomains=True)
        daemon.hist.db.execute("PRAGMA busy_timeout=0")

        def sample(now, rx):
            self.now = now
            self.ifaces = {"test-ethernet": (rx, 0)}
            self.sockets = [self.sock(rx)]
            daemon.tick()
            self.assertEqual(self.live()["ts"], now)

        sample(midnight - 20, 100)
        sample(midnight - 10, 120)
        with closing(sqlite3.connect(nw.DB)) as writer:
            writer.execute("BEGIN IMMEDIATE")
            sample(midnight, 150)
            self.assertEqual((self.live()["dl"], self.live()["todayRx"]), (3, 30))
            self.assertEqual(self.live()["apps"][0]["todayRx"], 30)
            sample(midnight + 1, 160)
            writer.rollback()

        sample(midnight + 10, 170)
        self.assertEqual(sorted(daemon.hist.rows(midnight - 60, midnight + 60)), [
            (midnight - 60, "test-ethernet", 20, 0), (midnight, "test-ethernet", 40, 0),
        ])
        daemon.flush()
        self.assertEqual(self.live()["todayRx"], 50)
        self.assertEqual(list(daemon.hist.db.execute("SELECT day, SUM(rx) FROM app_day GROUP BY day")),
                         [("2026-11-29", 20), ("2026-11-30", 50)])
        self.assertEqual(list(daemon.hist.db.execute("SELECT day, SUM(rx) FROM host_day GROUP BY day")),
                         [("2026-11-29", 20), ("2026-11-30", 50)])

    def test_delayed_flush_keeps_interface_bytes_in_the_sample_day(self):
        self.use_timezone("UTC")
        midnight = timestamp(2026, 12, 1)
        self.now = midnight - 62
        daemon = self.daemon(attribution="totals")
        self.ifaces = {"test-ethernet": (0, 0)}
        flush = daemon.flush

        def cross_midnight():
            flush()
            self.now = midnight + 0.25
            self.ifaces = {"test-ethernet": (100, 0)}

        with (patch.object(daemon, "flush", side_effect=cross_midnight),
              patch.object(nw, "iface_kind", return_value="ethernet")):
            daemon.tick()
            self.now = midnight - 0.25
            daemon.tick()
        daemon.tick()
        daemon.flush()

        self.assertEqual(daemon.hist.rows(midnight - 60, midnight + 60),
                         [(midnight, "test-ethernet", 100, 0)])
        self.assertEqual(self.live()["todayRx"], 100)

    def test_dst_day_chart_uses_real_elapsed_hours(self):
        self.use_timezone("Europe/Rome")
        for month, day, hours in ((3, 29, 23), (10, 25, 25)):
            with self.subTest(month=month):
                self.now = timestamp(2026, month, day, 12)
                daemon = self.daemon(attribution="totals")
                start = timestamp(2026, month, day)
                end = timestamp(2026, month, day + 1)
                for hour in range(start, end, 3600):
                    daemon.hist.add_traffic(hour, {"test-detached": (1, 0)})
                daemon.hist.commit()
                daemon.write_history(self.now)
                chart = self.history()["data"]["all"]["day"]
                self.assertEqual((chart["start"], chart["end"]), (start, end))
                self.assertEqual([bar["t"] for bar in chart["bars"]], list(range(start, end, 3600)))
                self.assertEqual([bar["rx"] for bar in chart["bars"]], [1] * hours)

    def test_repeated_midnight_counts_both_hours_in_the_day_and_billing_cycle(self):
        self.use_timezone("Atlantic/Azores")
        first = timestamp(2026, 10, 24, 23) + 3600
        self.now = timestamp(2026, 10, 25, 12)
        daemon = self.daemon(attribution="totals", cycleDay=25)
        daemon.hist.add_traffic(first + 60, {"test-ethernet": (777, 0)})
        daemon.hist.add_traffic(first + 3600 + 60, {"test-ethernet": (222, 0)})
        daemon.hist.commit()

        daemon.write_history(self.now)

        data = self.history()["data"]["all"]
        self.assertEqual(len(data["day"]["bars"]), 25)
        self.assertEqual([bar["rx"] for bar in data["day"]["bars"][:2]], [777, 222])
        self.assertEqual(data["totals"]["today"]["rx"], 999)
        self.assertEqual(self.history()["limit"]["used"], 999)

    def test_hourly_rollup_keeps_local_midnight_boundary(self):
        self.use_timezone("Asia/Kolkata")
        self.now = timestamp(2026, 11, 29, 12)
        midnight = timestamp(2026, 11, 25)
        daemon = self.daemon(attribution="totals")
        daemon.hist.add_traffic(midnight - 60, {"test-ethernet": (11, 0)})
        daemon.hist.add_traffic(midnight, {"test-ethernet": (21, 0)})
        daemon.hist.rollup(daemon.cfg)

        self.assertEqual(daemon.hist.rows(midnight, midnight + 3600), [(midnight, "test-ethernet", 21, 0)])
        self.assertEqual(daemon.hist.rows(midnight - 3600, midnight),
                         [(midnight - 3600, "test-ethernet", 11, 0)])

    def test_negative_owner_cache_expires(self):
        daemon = self.daemon()
        self.owner.clear()
        self.sockets = [self.sock(100)]
        daemon.tick()
        self.assertIsNone(self.live()["connections"][0]["app"])

        self.owner[42] = 7
        self.now += 1
        daemon.tick()
        self.assertEqual(self.scan_owners.call_count, 1)
        self.now += 31
        daemon.tick()
        self.assertIsNotNone(self.live()["connections"][0]["app"])

    def test_vpn_tunnel_is_not_counted_on_top_of_its_uplink(self):
        kinds = {"eth0": "ethernet", "tun0": "vpn"}
        self.enterContext(patch.object(nw, "iface_kind", side_effect=lambda name: kinds.get(name, "virtual")))
        daemon = self.daemon()
        self.ifaces = {"eth0": (0, 0), "tun0": (0, 0)}
        daemon.tick()
        # one download through a full-tunnel VPN shows up on both devices
        self.ifaces = {"eth0": (1000, 0), "tun0": (1000, 0)}
        self.now += 1
        daemon.tick()
        self.assertEqual(self.live()["dl"], 1000)

        self.reload(daemon, countVirtual=True)
        self.ifaces = {"eth0": (2000, 0), "tun0": (2000, 0)}
        self.now += 1
        daemon.tick()
        self.assertEqual(self.live()["dl"], 2000)

    def test_selected_ppp_interface_counts_towards_the_limit(self):
        daemon = self.daemon(attribution="totals", includedInterfaces=["ppp0"], limitEnabled=True)
        self.ifaces = {"ppp0": (0, 0), "tun0": (0, 0)}
        daemon.tick()

        self.now += 1
        self.ifaces = {"ppp0": (100_000_000, 10), "tun0": (100_000_000, 10)}
        daemon.tick()
        daemon.write_history(self.now)

        live = self.live()
        self.assertEqual((live["dl"], live["todayRx"]), (100_000_000, 100_000_000))
        self.assertEqual([i["name"] for i in live["interfaces"] if i["counted"]], ["ppp0"])
        self.assertEqual(self.history()["limit"]["used"], 100_000_010)

    def test_socket_owner_is_looked_up_again_after_it_exits(self):
        daemon = self.daemon()
        self.sockets = [self.sock(100)]
        daemon.tick()
        self.assertEqual(self.live()["connections"][0]["pid"], 7)

        # pid 7 handed the socket to pid 8 and exited
        self.owner[42] = 8
        (self.root / "fd-7-42").unlink()
        self.now += 1
        daemon.tick()
        self.assertEqual(self.live()["connections"][0]["pid"], 8)

    def test_socket_owner_is_looked_up_again_while_original_process_is_alive(self):
        daemon = self.daemon()
        self.scan_owners.side_effect = self.scan_proc
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as connection:
            fd = connection.fileno()
            self.sockets = [self.sock(100, inode=os.fstat(fd).st_ino)]
            daemon.tick()
            self.assertEqual(self.live()["connections"][0]["pid"], os.getpid())

            with subprocess.Popen([sys.executable, "-c", "import sys; sys.stdin.read()"],
                                  stdin=subprocess.PIPE, pass_fds=(fd,)) as worker:
                try:
                    connection.close()
                    self.now += 1
                    daemon.tick()
                    self.assertEqual(self.live()["connections"][0]["pid"], worker.pid)
                finally:
                    worker.stdin.close()

    def test_netlink_recovery_baselines_counters_before_resuming(self):
        daemon = self.daemon()
        self.netlink.side_effect = [
            [self.sock(100)], [self.sock(120)], OSError("transient"), [self.sock(500)], [self.sock(510)],
        ]
        with patch.object(attribution, "proc_sockets", return_value=[self.sock(None)]):
            daemon.tick()
            started = self.now
            self.now += 1
            daemon.tick()
            self.assertEqual(self.live()["apps"][0]["hist"]["sampleOffsets"], [0])

            self.now += 1
            daemon.tick()
            self.assertIn("nocounters", self.live()["limitedReasons"])
            self.now += 1
            daemon.tick()
            self.assertEqual(self.netlink.call_count, 3)

            self.now += 31
            daemon.tick()
            self.assertNotIn("nocounters", self.live()["limitedReasons"])
            self.assertEqual(self.live()["connections"][0]["dl"], 0)
            self.assertEqual(self.live()["apps"][0]["hist"]["dl"], [20])

            self.now += 1
            daemon.tick()
            self.assertEqual(self.live()["connections"][0]["dl"], 10)
            self.assertEqual(self.live()["apps"][0]["todayRx"], 30)
            self.assertEqual(self.live()["apps"][0]["hist"], {
                "dl": [20, 10], "ul": [0, 0], "sampleStart": started, "sampleEnd": self.now,
                "sampleOffsets": [-34000, 0],
            })
