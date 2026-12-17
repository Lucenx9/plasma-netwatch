# SPDX-License-Identifier: GPL-2.0-or-later
"""Test the daemon helpers. Run `python3 -m unittest discover plasmoid/tests` from the repository root."""
import errno
import importlib.util
import os
from pathlib import Path
import struct
import sys
import tempfile
import time
import unittest
from unittest.mock import mock_open, patch

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "package", "contents", "code", "netwatchd.py")

_tmp = tempfile.mkdtemp()
os.environ["XDG_RUNTIME_DIR"] = _tmp
os.environ["XDG_DATA_HOME"] = _tmp
sys.path.insert(0, os.path.dirname(SCRIPT))
spec = importlib.util.spec_from_file_location("netwatchd", SCRIPT)
nw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(nw)


class DaemonStartupTest(unittest.TestCase):
    def test_daemon_starts_when_a_pid_probe_releases_the_lock(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        lock_path = root / "daemon.lock"
        with lock_path.open("w") as probe:
            nw.fcntl.flock(probe, nw.fcntl.LOCK_SH)
            with (patch.object(nw, "LOCK", str(lock_path)),
                  patch.object(nw, "ensure_dirs"),
                  patch.object(nw, "Daemon") as daemon,
                  patch.object(nw.signal, "signal"),
                  patch.object(nw.time, "sleep", side_effect=lambda _: nw.fcntl.flock(probe, nw.fcntl.LOCK_UN))):
                nw.cmd_daemon(None)
            daemon.return_value.run.assert_called_once()
            self.assertEqual(lock_path.read_text(), str(os.getpid()))

    def test_pid_probe_does_not_read_a_stale_pid_while_another_probe_runs(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        lock_path = root / "daemon.lock"
        lock_path.write_text("12345")
        with lock_path.open() as probe, patch.object(nw, "LOCK", str(lock_path)):
            nw.fcntl.flock(probe, nw.fcntl.LOCK_SH)
            self.assertIsNone(nw.daemon_pid())


class ScopeTest(unittest.TestCase):
    def cg(self, unit):
        return "0::/user.slice/user-1000.slice/user@1000.service/app.slice/" + unit

    def test_service(self):
        self.assertEqual(nw.scope_app_id(self.cg("app-firefox@3a9f.service")), ("firefox", False))

    def test_scope(self):
        self.assertEqual(nw.scope_app_id(self.cg("app-org.kde.kmail2-12345.scope")), ("org.kde.kmail2", False))

    def test_desktop_launcher_and_escaped_hyphen(self):
        self.assertEqual(nw.scope_app_id(self.cg(r"app-KDE-org.kde.discover\x2dnotifier@1.service")),
                         ("org.kde.discover-notifier", False))
        self.assertEqual(nw.scope_app_id(self.cg("app-gnome-org.example.Player-123.scope")),
                         ("org.example.Player", False))

    def test_flatpak(self):
        self.assertEqual(nw.scope_app_id(self.cg("app-flatpak-com.spotify.Client-4711.scope")), ("com.spotify.Client", True))

    def test_escaped(self):
        self.assertEqual(nw.scope_app_id(self.cg("app-org.kde.discover\\x2dnotifier@x.service"))[0], "org.kde.discover-notifier")

    def test_utf8_unit_name_maps_to_desktop_entry(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (root / "Café-Player.desktop").write_text("[Desktop Entry]\nName=Café Player\n", encoding="utf-8")
        desk = nw.DesktopIndex()
        with patch.object(nw, "desktop_dirs", return_value=[root]):
            desk.refresh()

        path = self.cg(r"app-KDE-Caf\xc3\xa9\x2dPlayer@123.service").split(":", 2)[-1]
        entry, flatpak = nw.desktop_for_scope(path, desk)
        expected = desk.lookup_id("Café-Player")
        self.assertIsNotNone(expected)
        self.assertEqual((entry, flatpak), (expected, False))

    def test_non_utf8_scope_matches_a_storable_desktop_id(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (root / os.fsdecode(b"music-\xff.desktop")).write_text("[Desktop Entry]\nName=Music\n")
        desk = nw.DesktopIndex()
        with patch.object(nw, "desktop_dirs", return_value=[root]):
            desk.refresh()
        scope = self.cg(r"app-KDE-music\x2d\xff@1.service")
        key, meta = nw.identify({"cgroup": scope, "comm": "music"}, desk, "hide")
        self.assertEqual(meta["name"], "Music")
        self.assertNotEqual(key, r"app:music-\xff")
        key.encode("utf-8")

    def test_no_app(self):
        self.assertEqual(nw.scope_app_id("0::/system.slice/NetworkManager.service"), (None, False))


class ProcInfoTest(unittest.TestCase):
    def test_reads_new_executable_when_process_execs_without_changing_pid(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (root / "stat").write_text("42 (worker) S 1 " + "0 " * 17 + "100 0\n")
        cmdline = root / "cmdline"
        cmdline.write_bytes(b"python3\0worker.py\0")

        def open_process_file(path, *args, **kwargs):
            return (root / Path(path).name).open(*args, **kwargs)

        with (patch.object(nw, "open", side_effect=open_process_file, create=True),
              patch.object(nw.os, "readlink", side_effect=["/usr/bin/python3", "/usr/bin/cat"])):
            processes = nw.ProcInfo()
            self.assertEqual(processes.get(42)["exe"], "/usr/bin/python3")
            cmdline.write_bytes(b"cat\0")
            info = processes.get(42)
            self.assertEqual((info["exe"], info["cmd"]), ("/usr/bin/cat", "cat"))

    def test_reads_process_info_when_comm_ends_with_truncated_utf8(self):
        folder = Path(self.enterContext(tempfile.TemporaryDirectory()))
        stat = folder / "stat"
        # Linux stores at most 15 bytes of comm and can split a UTF-8 character.
        stat.write_bytes(b"42 (" + "é".encode() * 7 + b"\xc3) S 21 " + b"0 " * 17 + b"100 0\n")

        def open_stat(path, *args, **kwargs):
            if path != "/proc/42/stat":
                raise FileNotFoundError(path)
            return stat.open(*args, **kwargs)

        with patch.object(nw, "open", side_effect=open_stat, create=True):
            info = nw.ProcInfo().get(42)
        self.assertEqual(info["comm"], "é" * 7 + "�")
        self.assertEqual(info["ppid"], 21)
        self.assertEqual(info["started"], nw.BOOT + 100 // nw.HZ)


class IdentifyTest(unittest.TestCase):
    def setUp(self):
        self.desk = nw.DesktopIndex()
        self.desk.loaded = time.time()
        self.desk.by_id = {"org.kde.kmail2": {"id": "org.kde.kmail2", "name": "KMail", "icon": "kmail"}}
        self.desk.by_exec = {"kmail": self.desk.by_id["org.kde.kmail2"]}

    def info(self, **kw):
        d = {"cgroup": "", "exe": "/usr/bin/python3.12", "comm": "python3", "cmd": "", "pid": 1, "started": 0}
        d.update(kw)
        return d

    def test_by_exec(self):
        key, meta = nw.identify(self.info(exe="/usr/bin/kmail", comm="kmail"), self.desk, "exe")
        self.assertEqual((key, meta["name"], meta["unknown"]), ("app:org.kde.kmail2", "KMail", False))

    def test_alias_points_to_non_utf8_executable(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        target = root / os.fsdecode(b"music-\xff")
        target.touch(mode=0o755)
        (root / "player").symlink_to(target)
        (root / "Music.desktop").write_text(f"[Desktop Entry]\nName=Music\nExec={root}/player\n")
        with patch.object(nw, "desktop_dirs", return_value=[root]):
            desk = nw.DesktopIndex()
            desk.refresh()
        with patch.object(os, "readlink", return_value=str(target)):
            info = nw.ProcInfo().get(os.getpid())
        info["cgroup"] = ""
        key, _ = nw.identify(info, desk, "hide")
        self.assertEqual(key, "app:Music")

    def test_non_utf8_executable_and_literal_escape_have_distinct_history(self):
        keys = []
        for path in (b"/bin/music-\xff", rb"/bin/music-\xff"):
            with patch.object(os, "readlink", return_value=os.fsdecode(path)):
                info = nw.ProcInfo().get(os.getpid())
            info["cgroup"] = ""
            key, _ = nw.identify(info, self.desk, "exe")
            keys.append(key)
        self.assertNotEqual(*keys)
        self.assertEqual(keys[1], r"exe:/bin/music-\xff:music-\xff")

    def test_localized_desktop_name(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (root / "Player.desktop").write_text(
            "[Desktop Entry]\nName=Player\nName[it]=Lettore\nName[sr]=Generic\n"
            "Name[sr_RS]=Regional\nName[sr@latin]=Latin\nName[sr_RS@latin]=Regional Latin\n",
            encoding="utf-8")
        cases = [
            ({"LANG": "de_DE.UTF-8", "LANGUAGE": "de:it"}, "Lettore"),
            ({"LANG": "de", "LC_MESSAGES": "sr", "LC_ALL": "it_IT.UTF-8"}, "Lettore"),
            ({"LANG": "it", "LC_MESSAGES": "sr_RS.UTF-8@latin"}, "Regional Latin"),
            ({"LANG": "sr_ME.UTF-8@latin"}, "Latin"),
            ({"LANG": "sr_RS@other"}, "Regional"),
            ({"LANG": "sr_ME"}, "Generic"),
            ({"LANG": "it", "LANGUAGE": "de:C:it"}, "Player"),
            ({"LC_ALL": "C", "LANGUAGE": "it"}, "Player"),
        ]
        for env, expected in cases:
            with self.subTest(env=env), patch.dict(os.environ, env, clear=True), \
                    patch.object(nw, "desktop_dirs", return_value=[root]):
                desk = nw.DesktopIndex()
                desk.refresh()
                self.assertEqual(desk.lookup_id("Player")["name"], expected)

    def test_identifies_apps_with_the_same_executable_basename_by_path(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        user, vendor = root / "user", root / "vendor"
        user.mkdir()
        vendor.mkdir()
        apps = (("firefox", "/usr/bin/firefox", vendor),
                ("nightly", "/opt/Firefox Nightly/firefox", user))
        for app_id, exe, directory in apps:
            (directory / f"{app_id}.desktop").write_text(f'[Desktop Entry]\nName={app_id}\nExec="{exe}" %u\n')
        with patch.object(nw, "desktop_dirs", return_value=[user, vendor]):
            desk = nw.DesktopIndex()
            desk.refresh()
        for app_id, exe, _ in apps:
            with self.subTest(app_id=app_id):
                key, _ = nw.identify(self.info(exe=exe, comm="firefox"), desk, "hide")
                self.assertEqual(key, f"app:{app_id}")

    def test_visible_explicit_path_takes_precedence_over_alias_from_path(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        executable = root / "example-app"
        executable.touch(mode=0o755)
        bin_dir, user, vendor = (root / name for name in ("bin", "user", "vendor"))
        for directory in (bin_dir, user, vendor):
            directory.mkdir()
        (bin_dir / executable.name).symlink_to(executable)
        (user / "App.desktop").write_text("[Desktop Entry]\nName=App\nExec=example-app\n")
        with (patch.dict(os.environ, {"PATH": str(bin_dir)}),
              patch.object(nw, "desktop_dirs", return_value=[user, vendor])):
            for hidden, expected in (("true", "app:App"), ("false", "app:Helper")):
                with self.subTest(no_display=hidden):
                    (vendor / "Helper.desktop").write_text(
                        f'[Desktop Entry]\nName=Helper\nExec="{executable}"\nNoDisplay={hidden}\n')
                    desk = nw.DesktopIndex()
                    desk.refresh()
                    key, _ = nw.identify(self.info(exe=str(executable), comm=executable.name), desk, "hide")
                    self.assertEqual(key, expected)

    def test_quoted_desktop_exec_identifies_apps_without_a_scope(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        entries = {
            "org.example.Player": ('"/opt/Media Suite/player" %U', "Media Player"),
            "org.example.Editor": ('env EDITOR_MODE="dark mode" "/opt/Text Suite/editor" %F', "Text Editor"),
            "org.example.Slash": (r'"/opt/Text Suite/copy\\\\tool" %F', "Copy Tool"),
            "org.example.Dollar": (r'"/opt/Text Suite/p\\$rint" %F', "Print"),
            "org.example.Reader": ('"/opt/O\'Reilly/reader" %u', "Reader"),
            "org.example.Legacy": ("/usr/bin/legacy --title=Joe's", "Legacy"),
            "org.example.Broken": ('"/opt/broken', "Broken"),
        }
        for app_id, (command, name) in entries.items():
            (root / f"{app_id}.desktop").write_text(f"[Desktop Entry]\nType=Application\nName={name}\nExec={command}\n")

        desk = nw.DesktopIndex()
        with patch.object(nw, "desktop_dirs", return_value=[root]):
            desk.refresh()

        for app_id, executable in (("org.example.Player", "/opt/Media Suite/player"),
                                   ("org.example.Editor", "/opt/Text Suite/editor"),
                                   ("org.example.Slash", r"/opt/Text Suite/copy\tool"),
                                   ("org.example.Dollar", "/opt/Text Suite/p$rint"),
                                   ("org.example.Reader", "/opt/O'Reilly/reader"),
                                   ("org.example.Legacy", "/usr/bin/legacy")):
            with self.subTest(app_id=app_id):
                key, meta = nw.identify(self.info(exe=executable, comm=Path(executable).name), desk, "hide")
                self.assertEqual(key, f"app:{app_id}")
                self.assertEqual(meta["name"], entries[app_id][1])

    def test_user_desktop_entries_replace_system_aliases_and_can_hide_apps(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        user, vendor = root / "user", root / "vendor"
        user.mkdir()
        vendor.mkdir()
        entries = (
            (vendor, "Player", "Name=System Player\nExec=oldplayer\nStartupWMClass=OldPlayer\n"),
            (user, "Player", "Name=Personal Player\nExec=newplayer\n"),
            (vendor, "Editor", "Name=System Editor\nExec=editor\n"),
            (user, "Editor", "Hidden=true\n"),
        )
        for directory, name, fields in entries:
            (directory / f"org.example.{name}.desktop").write_text(f"[Desktop Entry]\nType=Application\n{fields}")

        desk = nw.DesktopIndex()
        with patch.object(nw, "desktop_dirs", return_value=[user, vendor]):
            desk.refresh()

        key, meta = nw.identify(self.info(exe="/usr/bin/newplayer", comm="newplayer"), desk, "hide")
        self.assertEqual((key, meta["name"]), ("app:org.example.Player", "Personal Player"))
        self.assertEqual(desk.lookup_id("org.example.player")["name"], "Personal Player")
        for executable, comm in (("oldplayer", "oldplayer"), ("other", "OldPlayer"), ("editor", "editor")):
            with self.subTest(executable=executable, comm=comm):
                self.assertEqual(nw.identify(self.info(exe=f"/usr/bin/{executable}", comm=comm), desk, "hide"),
                                 (None, None))
        self.assertIsNone(desk.lookup_id("org.example.Editor"))

    def test_script_options_do_not_change_interpreter_identity(self):
        for command, expected in (
            ("python3 /opt/sync.py -m nightly", "python3 (sync.py)"),
            ("python3 /opt/sync.py -c nightly", "python3 (sync.py)"),
            ("python3 -m http.server", "python3 (http.server)"),
            ("python3 -X dev -m http.server", "python3 (http.server)"),
            ("python3 -X dev -c print(1)", "python3"),
            ("python3 -W ignore /opt/sync.py -m nightly", "python3 (sync.py)"),
            ("python3 --check-hash-based-pycs always -Imhttp.server", "python3 (http.server)"),
            ("python3 -- -m", "python3 (-m)"),
        ):
            with self.subTest(command=command):
                _key, meta = nw.identify(self.info(cmd=command), self.desk, "exe")
                self.assertEqual(meta["name"], expected)

    def test_script_named_after_script(self):
        _key, meta = nw.identify(self.info(cmd="python3 /home/a/bin/backup-sync.py --watch"), self.desk, "exe")
        self.assertEqual(meta["name"], "python3 (backup-sync.py)")
        self.assertTrue(meta["unknown"])

    def test_python_c_not_named_after_code(self):
        _key, meta = nw.identify(self.info(cmd="python3 -c import x"), self.desk, "exe")
        self.assertEqual(meta["name"], "python3")

    def test_group_and_hide(self):
        self.assertEqual(nw.identify(self.info(), self.desk, "group")[0], "other")
        self.assertEqual(nw.identify(self.info(), self.desk, "hide"), (None, None))


class CalendarTest(unittest.TestCase):
    def test_cycle_bounds(self):
        now = time.mktime((2026, 11, 29, 12, 0, 0, 0, 0, -1))
        start, end = nw.cycle_bounds(now, 1)
        self.assertEqual(time.localtime(start)[:3], (2026, 11, 1))
        self.assertEqual(time.localtime(end)[:3], (2026, 12, 1))
        start, end = nw.cycle_bounds(now, 28)
        self.assertEqual(time.localtime(start)[:3], (2026, 11, 28))
        now = time.mktime((2026, 1, 5, 12, 0, 0, 0, 0, -1))
        start, end = nw.cycle_bounds(now, 15)
        self.assertEqual(time.localtime(start)[:3], (2025, 12, 15))
        self.assertEqual(time.localtime(end)[:3], (2026, 1, 15))


class HistoryTest(unittest.TestCase):
    def test_rollup_keeps_totals(self):
        h = nw.History(os.path.join(_tmp, "t.sqlite"))
        self.addCleanup(h.db.close)
        now = int(time.time())
        old = now - 5 * 86400
        for m in range(0, 180, 1):
            h.add_traffic(old - old % 60 + m * 60, {"eth0": (100, 10)})
        h.commit()
        h.rollup(dict(nw.DEFAULT_CONFIG))
        rows = h.rows(0, now + 86400)
        self.assertEqual(sum(r[2] for r in rows), 180 * 100)
        self.assertEqual(sum(r[3] for r in rows), 180 * 10)
        res = {r[0] for r in h.db.execute("SELECT res FROM traffic")}
        self.assertEqual(res, {3600})


class RouteTest(unittest.TestCase):
    @staticmethod
    def ipv6_route_reply(prefix=0, interface=7):
        return struct.pack("=IHHIIBBBBBBBBIHHI", 36, 24, 0, 1, 0,
                           nw.socket.AF_INET6, prefix, 0, 0, 254, 0, 0, 1, 0, 8, 4, interface)

    def test_ipv6_default_can_use_a_source_specific_route(self):
        zero = "0" * 32
        routes = "".join(
            f"{zero} 00 {int(nw.ipaddress.IPv6Address(prefix)):032x} 40 {zero} "
            f"{metric:08x} 00000001 00000000 00000001 {iface}\n"
            for prefix, metric, iface in (("2001:db8:1::", 10, "other"), ("2001:db8:2::", 100, "uplink"))
        )
        address = nw.ipaddress.IPv6Address("2001:db8:2::1")
        addresses = f"{int(address):032x} 04 40 00 80 uplink\n"
        files = {"/proc/net/ipv6_route": mock_open(read_data=routes),
                 "/proc/net/if_inet6": mock_open(read_data=addresses)}
        with (patch.object(nw, "default_ipv4_iface", return_value=None),
              patch.object(nw, "open", side_effect=lambda path: files[path](), create=True),
              patch.object(nw, "lookup_ipv6_default", side_effect=lambda destination, source=None: "uplink" if source == address else None)):
            self.assertEqual(nw.default_route_iface(), "uplink")

    def test_ipv6_default_can_use_a_source_based_policy_rule(self):
        zero = "0" * 32
        route = f"{zero} 00 {zero} 00 {zero} 00000064 00000001 00000000 00000001 uplink\n"
        address = nw.ipaddress.IPv6Address("2001:db8:2::1")
        addresses = f"{int(address):032x} 04 40 00 80 uplink\n"
        files = {"/proc/net/ipv6_route": mock_open(read_data=route),
                 "/proc/net/if_inet6": mock_open(read_data=addresses)}
        with (patch.object(nw, "default_ipv4_iface", return_value=None),
              patch.object(nw, "open", side_effect=lambda path: files[path](), create=True),
              patch.object(nw, "lookup_ipv6_default",
                           side_effect=lambda destination, source=None: "uplink" if source == address else None) as lookup):
            self.assertEqual(nw.default_route_iface(), "uplink")
            self.assertEqual(lookup.call_args.args[-1], address)

    def test_ipv6_default_lookup_uses_a_destination_outside_specific_routes(self):
        zero = "0" * 32
        routes = "".join(
            f"{int(nw.ipaddress.IPv6Address(prefix)):032x} {bits:02x} {zero} 00 {zero} "
            f"00000064 00000001 00000000 00000001 {iface}\n"
            for prefix, bits, iface in (("::", 0, "uplink"), ("::", 64, "internal"), ("2000::", 4, "tunnel"))
        )
        reply = self.ipv6_route_reply()
        with (patch.object(nw, "default_ipv4_iface", return_value=None),
              patch.object(nw, "open", mock_open(read_data=routes), create=True),
              patch.object(nw.socket, "socket") as socket_factory,
              patch.object(nw.socket, "if_indextoname", return_value="uplink")):
            sock = socket_factory.return_value.__enter__.return_value
            sock.recv.return_value = reply
            self.assertEqual(nw.default_route_iface(), "uplink")
            self.assertEqual(sock.sendto.call_args.args[0][32:48], nw.ipaddress.IPv6Address("3000::").packed)
            routes += f"3000{'0' * 28} 04 {zero} 00 {zero} 00000064 00000001 00000000 00000001 tunnel\n"
            with patch.object(nw, "open", mock_open(read_data=routes), create=True):
                self.assertEqual(nw.default_route_iface(), "uplink")
                self.assertEqual(sock.sendto.call_args.args[0][32:48], nw.ipaddress.IPv6Address("4000::").packed)

    def test_ipv6_default_lookup_checks_the_matched_prefix_and_retries_other_destinations(self):
        zero = "0" * 32
        route = f"{zero} 00 {zero} 00 {zero} 00000064 00000001 00000000 00000001 uplink\n"
        throw_routes = "".join(
            f"{address:032x} 01 {zero} 00 {zero} 00000064 00000001 00000000 00000201 lo\n"
            for address in (0, 1 << 127)
        )
        prohibited = struct.pack("=IHHIIi", 20, 2, 0, 1, 0, -errno.EACCES)
        default = self.ipv6_route_reply()
        for routes, replies in ((route + throw_routes, [default]),
                                 (route, [prohibited, self.ipv6_route_reply(prefix=64), default])):
            with (patch.object(nw, "default_ipv4_iface", return_value=None),
                  patch.object(nw, "open", mock_open(read_data=routes), create=True),
                  patch.object(nw.socket, "socket") as socket_factory,
                  patch.object(nw.socket, "if_indextoname", return_value="uplink")):
                sock = socket_factory.return_value.__enter__.return_value
                sock.recv.side_effect = replies
                self.assertEqual(nw.default_route_iface(), "uplink")
                self.assertEqual(len(sock.sendto.call_args_list), len(replies))

    def test_ipv6_default_route_respects_policy_rejection(self):
        zero = "0" * 32
        route = f"{zero} 00 {zero} 00 {zero} 00000001 00000001 00000000 00000001 other-table\n"
        reply = struct.pack("=IHHIIi", 20, 2, 0, 1, 0, -errno.ENETUNREACH)
        files = {"/proc/net/ipv6_route": mock_open(read_data=route),
                 "/proc/net/if_inet6": mock_open(read_data="")}
        with (patch.object(nw, "default_ipv4_iface", return_value=None),
              patch.object(nw, "open", side_effect=lambda path: files[path](), create=True),
              patch.object(nw.socket, "socket") as socket_factory):
            socket_factory.return_value.__enter__.return_value.recv.return_value = reply
            self.assertIsNone(nw.default_route_iface())

    def test_ipv4_default_route_uses_split_prefixes_only_for_a_full_tunnel(self):
        half = f"{nw.socket.htonl(0x80000000):08X}"
        routes = f"""Iface Destination Gateway Flags RefCnt Use Metric Mask MTU Window IRTT
tun0 00000000 00000000 0001 0 0 5 {half} 0 0 0
eth0 00000000 0101A8C0 0003 0 0 100 00000000 0 0 0
eth1 00000000 0102A8C0 0003 0 0 200 00000000 0 0 0
"""
        for extra, expected in (("", "eth0"), ("tun0", "tun0"), ("tun1", "eth0")):
            with self.subTest(extra=extra):
                second_half = f"{extra} {half} 00000000 0001 0 0 300 {half} 0 0 0\n" if extra else ""
                with patch.object(nw, "open", mock_open(read_data=routes + second_half), create=True):
                    self.assertEqual(nw.default_route_iface(), expected)

    def test_ipv6_default_route_uses_the_lowest_metric_for_an_active_default(self):
        zero = "0" * 32
        gateway = "fe80" + "0" * 27 + "1"
        routes = "".join(
            f"{zero} 00 {source} {prefix} {gateway} {metric:08x} 00000001 00000000 {flags:08x} {iface}\n"
            for source, prefix, metric, flags, iface in (
                ("20010db8" + "0" * 24, "40", 10, 0x3, "source-only"),
                (zero, "00", 20, 0x2, "inactive"),
                (zero, "00", 30, 0x203, "reject"),
                (zero, "00", 200, 0x3, "backup"),
                (zero, "00", 100, 0x3, "primary"),
                (zero, "00", 0xffffffff, 0x200200, "lo"),
            )
        )
        with (patch.object(nw, "default_ipv4_iface", return_value=None),
              patch.object(nw, "lookup_ipv6_default", side_effect=TimeoutError),
              patch.object(nw, "open", mock_open(read_data=routes), create=True)):
            self.assertEqual(nw.default_route_iface(), "primary")

    def test_ipv6_default_route_prefers_the_kernel_over_a_lower_metric(self):
        zero = "0" * 32
        routes = "".join(f"{zero} 00 {zero} 00 {zero} {metric:08x} 00000001 00000000 00000001 {iface}\n"
                         for iface, metric in (("primary", 100), ("other-table", 10)))
        reply = self.ipv6_route_reply()
        with (patch.object(nw, "default_ipv4_iface", return_value=None),
              patch.object(nw, "open", mock_open(read_data=routes), create=True),
              patch.object(nw.socket, "socket") as socket_factory,
              patch.object(nw.socket, "if_indextoname", return_value="primary") as interface_name):
            socket_factory.return_value.__enter__.return_value.recv.return_value = reply
            self.assertEqual(nw.default_route_iface(), "primary")
            interface_name.assert_called_once_with(7)


class ResolverTest(unittest.TestCase):
    def test_reverse_dns_cache_evicts_the_least_recently_used_peer(self):
        with patch.object(nw.threading, "Thread"):
            resolver = nw.Resolver()
        queue_get = resolver.q.get

        def finish_lookups():
            with patch.object(resolver.q, "get", side_effect=lambda: queue_get(block=False)):
                with self.assertRaises(nw.queue.Empty):
                    resolver._work()

        first, second, third = "192.0.2.1", "192.0.2.2", "192.0.2.3"
        with (patch.object(nw.Resolver, "CACHE_LIMIT", 2),
              patch.object(nw.socket, "gethostbyaddr", side_effect=lambda ip: ("host-" + ip, [], []))):
            self.assertIsNone(resolver.get(first))
            self.assertIsNone(resolver.get(second))
            finish_lookups()
            self.assertEqual(resolver.get(first), "host-" + first)

            self.assertIsNone(resolver.get(third))
            finish_lookups()
            self.assertEqual(resolver.get(first), "host-" + first)
            self.assertEqual(resolver.get(third), "host-" + third)
            self.assertIsNone(resolver.get(second))


class AddressTest(unittest.TestCase):
    def test_lan(self):
        self.assertTrue(nw.is_lan("192.168.1.42"))
        self.assertFalse(nw.is_lan("140.82.121.6"))
        self.assertTrue(nw.is_loopback("::1"))

    def test_services(self):
        self.assertEqual(nw.service_name(443, "tcp"), "HTTPS")
        self.assertEqual(nw.service_name(1716, "tcp"), "KDE Connect")


if __name__ == "__main__":
    unittest.main()
