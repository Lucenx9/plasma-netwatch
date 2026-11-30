# SPDX-License-Identifier: GPL-2.0-or-later
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(all(shutil.which(tool) for tool in ("gpg", "gpgv", "zip")), "requires GnuPG and zip")
class SigningTest(unittest.TestCase):
    def test_transition_archive_uses_old_signer_and_ships_new_manifest_key(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            home = root / "keys"
            home.mkdir(mode=0o700)
            env = dict(os.environ, GNUPGHOME=str(home))

            def run(*args):
                return subprocess.run(args, env=env, check=True, capture_output=True)

            try:
                for name in ("old", "new"):
                    run("gpg", "--batch", "--passphrase", "", "--quick-generate-key",
                        name + "@example.invalid", "ed25519", "sign", "0")
                    (root / (name + ".gpg")).write_bytes(run("gpg", "--export", name + "@example.invalid").stdout)
                assets = root / "assets"
                assets.mkdir()
                for name in ("netwatch-collector_0.0.1-1_amd64.deb", "netwatch-collector_0.0.1-1_arm64.deb",
                             "netwatch-collector-0.0.1-1.x86_64.rpm", "netwatch-collector-0.0.1-1.aarch64.rpm",
                             "netwatch-collector-0.0.1-1-x86_64.pkg.tar.zst"):
                    (assets / name).write_bytes(b"fixture package")
                archive = assets / "org.kde.plasma.netwatch-0.0.1.plasmoid"
                with zipfile.ZipFile(archive, "w") as package:
                    package.writestr("metadata.json", "{}")
                run("bash", str(ROOT / "release/sign-widget"), "v0.0.1", "new@example.invalid",
                    str(assets), "old@example.invalid")
                run("gpgv", "--keyring", str(root / "old.gpg"), str(archive) + ".sig", str(archive))
                with zipfile.ZipFile(archive) as package:
                    package.extractall(root / "unpacked")
                bundle = root / "unpacked/contents/data/github"
                self.assertEqual((bundle / "release.gpg").read_bytes(), (assets / "netwatch-release.gpg").read_bytes())
                run("gpgv", "--keyring", str(bundle / "release.gpg"),
                    str(bundle / "SHA256SUMS.sig"), str(bundle / "SHA256SUMS"))
                self.assertEqual((bundle / "release.gpg").read_bytes(), (root / "new.gpg").read_bytes())
            finally:
                subprocess.run(["gpgconf", "--kill", "gpg-agent"], env=env, capture_output=True)
