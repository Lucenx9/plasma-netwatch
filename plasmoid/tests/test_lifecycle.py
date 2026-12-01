# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise the command line with private data and runtime directories."""
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "package/contents/code/netwatchd.py"


class LifecycleTest(unittest.TestCase):
    def test_clear_history_finishes_if_daemon_exits_during_request(self):
        with tempfile.TemporaryDirectory() as profile:
            env = dict(os.environ, XDG_RUNTIME_DIR=profile, XDG_DATA_HOME=profile)
            path = Path(profile) / "netwatch"
            path.mkdir()
            history = path / "history.json"
            history.write_text("{}")
            request = path / "clear-history"

            with (path / "daemon.lock").open("w") as lock:
                # The daemon has left its sample loop but still holds its process lock.
                fcntl.flock(lock, fcntl.LOCK_EX)
                lock.write("12345")
                lock.flush()
                clear = subprocess.Popen([sys.executable, SCRIPT, "clear-history"], env=env,
                                         stdout=subprocess.PIPE)
                with clear:
                    try:
                        deadline = time.monotonic() + 3
                        while not request.exists() and clear.poll() is None and time.monotonic() < deadline:
                            time.sleep(0.01)
                        self.assertTrue(request.exists())
                    finally:
                        fcntl.flock(lock, fcntl.LOCK_UN)
                    output, _ = clear.communicate(timeout=5)

            self.assertEqual(clear.returncode, 0)
            self.assertTrue(json.loads(output)["ok"])
            self.assertFalse(history.exists())
            self.assertFalse(request.exists())

    def test_restart_replaces_collector_during_long_sampling_interval(self):
        with tempfile.TemporaryDirectory() as profile:
            env = dict(os.environ, XDG_RUNTIME_DIR=profile, XDG_DATA_HOME=profile)

            def command(*args):
                output = subprocess.check_output([sys.executable, SCRIPT, *args], env=env, timeout=12)
                return json.loads(output)

            try:
                first = command("ensure", "--initial-config", '{"interval":10,"attribution":"totals"}')
                live = Path(profile) / "netwatch/live.json"
                deadline = time.monotonic() + 3
                while not live.exists() and time.monotonic() < deadline:
                    time.sleep(0.05)
                self.assertTrue(live.exists())
                command("ensure", "--initial-config", '{"interval":1}')
                command("ensure")
                config = live.with_name("config.json")
                self.assertEqual(json.loads(config.read_text())["interval"], 10)
                second = command("restart")
                self.assertTrue(second["ok"])
                self.assertNotEqual(second["pid"], first["pid"])
                self.assertEqual(command("status")["pid"], second["pid"])
                command("ensure", "--config", '{"interval":2,"attribution":"totals"}')
                command("ensure")
                self.assertEqual(json.loads(config.read_text())["interval"], 2)
            finally:
                command("stop")
                deadline = time.monotonic() + 11
                while command("status")["pid"] and time.monotonic() < deadline:
                    time.sleep(0.1)

    def test_ensure_reports_a_startup_failure(self):
        with tempfile.TemporaryDirectory() as profile:
            env = dict(os.environ, XDG_RUNTIME_DIR=profile, XDG_DATA_HOME=profile)
            path = Path(profile) / "netwatch"
            path.mkdir()
            (path / "history.sqlite").write_text("invalid database")
            result = subprocess.run([sys.executable, SCRIPT, "ensure"], env=env,
                                    capture_output=True, text=True, timeout=10)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("did not start", result.stderr)
