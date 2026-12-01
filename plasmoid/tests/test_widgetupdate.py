# SPDX-License-Identifier: GPL-2.0-or-later
import http.client
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "package/contents/code"))
import widgetupdate as updater


class TruncatedSocket:
    def makefile(self, mode):
        return io.BytesIO(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nab")


class UpdateTest(unittest.TestCase):
    def test_invalid_cached_status_does_not_block_updates(self):
        for damaged in ('{"checked":', 'null', '{"checked":"yesterday"}'):
            for verb in ("tick", "update"):
                with self.subTest(damaged=damaged, verb=verb), tempfile.TemporaryDirectory() as directory:
                    config = Path(directory) / "config.json"
                    state = Path(directory) / "cache.json"
                    state.write_text(damaged)
                    with (patch.object(updater, "paths", return_value=(config, state)),
                          patch.object(updater, "user_install", return_value=True),
                          patch.object(updater, "metadata", return_value="1.0.0"),
                          patch.object(updater, "check_release", return_value={"result": "current"}) as check):
                        self.assertTrue(updater.action("status")["direct"])
                        self.assertEqual(updater.action(verb)["result"], "current")
                        check.assert_called_once_with(verb == "tick")
                    self.assertEqual(json.loads(state.read_text())["result"], "current")

    def test_truncated_download_records_error_and_throttles_retry(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            response = http.client.HTTPResponse(TruncatedSocket())
            response.begin()
            with patch.object(updater, "ROOT", root / "widget"), \
                 patch.object(updater.urllib.request, "urlopen", return_value=response) as download:
                state = root / "updates.json"
                reply = updater.check_updates(state, scheduled=True, enabled=True)
                self.assertEqual(reply["result"], "error")
                self.assertGreater(reply["checked"], 0)
                self.assertEqual(json.loads(state.read_text()), reply)
                self.assertEqual(updater.check_updates(state, scheduled=True, enabled=True), reply)
                download.assert_called_once()
