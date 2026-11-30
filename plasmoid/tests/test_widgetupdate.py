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
