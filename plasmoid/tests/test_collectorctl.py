# SPDX-License-Identifier: GPL-2.0-or-later
from pathlib import Path
from subprocess import CompletedProcess
import sys
import tempfile
import unittest
from unittest.mock import patch

try:
    import apt_pkg
except ImportError:
    apt_pkg = None

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "package/contents/code"))
import collectorctl as ctl


def result(stdout="", code=0):
    return CompletedProcess([], code, stdout, "")


class CollectorSettingsTest(unittest.TestCase):
    def test_repository_signature_policy(self):
        for repo, global_policy, accepted in (
            ("", "PackageRequired PackageTrustedOnly", True),
            ("PackageRequired PackageTrustedOnly", "", True),
            ("PackageOptional PackageTrustedOnly", "PackageRequired PackageTrustedOnly", False),
            ("PackageRequired PackageTrustAll", "", False),
            ("", "", False),
        ):
            with self.subTest(repo=repo, global_policy=global_policy):
                replies = [result("extra/netwatch-collector"), result(repo), result(global_policy)]
                with patch.object(ctl, "run", side_effect=replies):
                    self.assertEqual(ctl.pacman_provider(), "extra" if accepted else "")

    def test_reject_package_alias_and_unavailable_repository(self):
        for reply in [result("extra/unrelated"), result(code=1)]:
            with patch.object(ctl, "run", return_value=reply) as command:
                self.assertEqual(ctl.pacman_provider(), "")
                self.assertEqual(command.call_count, 1)

    def test_dnf_requires_package_signatures_and_pretrusted_keys(self):
        with patch.object(ctl, "run", side_effect=[result("netwatch-collector local"), result("pkg_gpgcheck = 0")]):
            self.assertEqual(ctl.provider_for("dnf"), "")
        with patch.object(ctl, "run", side_effect=[result("netwatch-collector fedora"), result("pkg_gpgcheck = 1")]):
            self.assertEqual(ctl.provider_for("dnf"), "fedora")
        command = ctl.install_command("dnf", "fedora")
        self.assertIn("--setopt=fedora.pkg_gpgcheck=1", command)
        self.assertIn("--setopt=fedora.gpgkey=", command)
        self.assertIn("--from-repo=fedora", command)

    def test_apt_pins_verified_candidate_and_protects_installed_packages(self):
        command = ctl.install_command("apt", "1.2-3")
        self.assertIn("--no-remove", command)
        self.assertIn("APT::Get::AllowUnauthenticated=false", command)
        self.assertEqual(command[-1], "netwatch-collector=1.2-3")

    @unittest.skipIf(apt_pkg is None, "requires python3-apt")
    def test_apt_ignores_deb822_comments_when_reading_source_stanzas(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "example.sources"
            source.write_text(
                "# Disabled source\n# Types: deb\n\n"
                "# First active source\nTypes: deb\nURIs: https://example.org/first\nSuites: ./\n\n"
                "# Second active source\nTrusted: no\nTypes: deb\nURIs: https://example.org/second\nSuites: ./\n"
            )
            self.assertTrue(ctl.apt_checks_signatures(f"{source}:1", apt_pkg))
            self.assertFalse(ctl.apt_checks_signatures(f"{source}:2", apt_pkg))
            self.assertFalse(ctl.apt_checks_signatures(f"{source}:3", apt_pkg))

    def test_apt_checks_installed_rust_before_building(self):
        for installed, expected in (("1.85.0", ["rustc"]), ("1:1.88.0+dfsg", [])):
            def command(*args):
                if args[0] == "/usr/bin/apt-cache":
                    return result("  Installed: " + installed + "\n  Candidate: 1.88.0\n")
                if args[-1] == "rustc":
                    return result("installed " + installed)
                return result("installed")

            with self.subTest(installed=installed), patch.object(ctl.Path, "glob", return_value=[]), \
                 patch.object(ctl, "run", side_effect=command):
                self.assertEqual(ctl.missing_tools("apt"), expected)

    def test_interrupted_deb_installation_can_be_removed(self):
        def unit(kind):
            return {"LoadState": "loaded", "ActiveState": "inactive",
                    "FragmentPath": f"/usr/lib/systemd/system/netwatch-collector@.{kind}"}

        with patch.object(ctl, "package_manager", return_value="apt"), \
             patch.object(ctl, "run", return_value=result("unpacked ok")), \
             patch.object(ctl, "unit_properties", side_effect=unit), \
             patch.object(ctl, "authorize", return_value={"result": "ok"}) as elevated:
            state = ctl.status()
            self.assertFalse(state["legacy"])
            self.assertTrue(state["incomplete"])
            self.assertFalse(state["manageable"])
            self.assertEqual(ctl.action("remove"), {"result": "ok"})
            elevated.assert_called_once_with(ctl.DPKG, "--purge", ctl.PACKAGE)

    def test_deb_that_requires_reinstallation_cannot_be_purged(self):
        def query(*args):
            return result("half-installed reinstreq" if "db:Status-Eflag" in args[2] else "half-installed")

        with patch.object(ctl, "package_manager", return_value="apt"), \
             patch.object(ctl, "run", side_effect=query), \
             patch.object(ctl, "unit_properties", return_value={"LoadState": "not-found"}), \
             patch.object(ctl, "provider_for") as provider, patch.object(ctl, "authorize") as elevated:
            state = ctl.status()
            self.assertFalse(state["removable"])
            self.assertFalse(state["localBuild"])
            self.assertTrue(state["needsReinstall"])
            self.assertEqual(ctl.action("remove"), {"result": "unavailable"})
            provider.assert_not_called()
            elevated.assert_not_called()

    def test_cancel_install_skips_activation(self):
        with patch.object(ctl, "status", return_value={"provider": "extra", "manager": "pacman"}), \
             patch.object(ctl, "run", return_value=result(code=126)) as command:
            self.assertEqual(ctl.action("install")["result"], "cancelled")
            command.assert_called_once_with(ctl.PKEXEC, "--disable-internal-agent", ctl.PACMAN,
                                            "-S", "--needed", "--noconfirm", "--", "extra/netwatch-collector", timeout=None)

    def test_cancel_activation_then_retry_installed_package(self):
        installed = {"manageable": True, "provider": ""}
        with patch.object(ctl, "status", side_effect=[{"provider": "extra", "manager": "pacman"}, installed, installed]), \
             patch.object(ctl, "run", side_effect=[result(), result(code=126), result()]) as command:
            self.assertEqual(ctl.action("install")["result"], "cancelled")
            self.assertEqual(ctl.action("enable")["result"], "ok")
            for invocation in command.call_args_list[1:]:
                self.assertEqual(invocation.args, (ctl.PKEXEC, "--disable-internal-agent", ctl.MANAGE, "enable"))

    def test_enabling_after_external_uninstall_does_not_reinstall(self):
        with patch.object(ctl, "status", return_value={"provider": "extra", "manageable": False}), \
             patch.object(ctl, "authorize") as elevated:
            self.assertEqual(ctl.action("enable")["result"], "unavailable")
            elevated.assert_not_called()

    def test_disable_and_global_remove_are_distinct(self):
        state = {"manager": "pacman", "removable": True, "manageable": True}
        with patch.object(ctl, "status", return_value=state), patch.object(ctl, "run", return_value=result()) as command:
            self.assertEqual(ctl.action("disable")["result"], "ok")
            command.assert_called_once_with(ctl.PKEXEC, "--disable-internal-agent", ctl.MANAGE, "disable", timeout=None)
            command.reset_mock()
            self.assertEqual(ctl.action("remove")["result"], "ok")
            command.assert_called_once_with(ctl.PKEXEC, "--disable-internal-agent", ctl.PACMAN,
                                            "-R", "--noconfirm", "--", ctl.PACKAGE, timeout=None)

    def test_build_then_enable_only_after_installation(self):
        before = {"localBuild": True, "manager": "pacman", "installed": False, "legacy": False}
        after = {"manageable": True}
        with patch.object(ctl, "status", side_effect=[before, before, after]), \
             patch.object(ctl, "desktop_admin", return_value=True), patch.object(ctl.os, "geteuid", return_value=1000), \
             patch.object(ctl, "missing_tools", return_value=[]), \
             patch.object(ctl, "build_package", side_effect=lambda manager, work, pid: work / "pkg"), \
             patch.object(ctl, "authorize", return_value={"result": "ok"}) as auth:
            self.assertEqual(ctl.action("build"), {"result": "ok"})
            self.assertEqual(auth.call_count, 2)
            self.assertEqual(auth.call_args.args, (ctl.MANAGE, "enable"))

    def test_build_rechecks_debian_package_state_before_installing(self):
        for state in ("unpacked ok", "half-installed reinstreq", "installed ok"):
            with self.subTest(state=state), tempfile.TemporaryDirectory() as cache, \
                 patch.object(ctl, "build_cache", return_value=Path(cache)), \
                 patch.object(ctl, "desktop_admin", return_value=True), \
                 patch.object(ctl.os, "geteuid", return_value=1000), \
                 patch.object(ctl.os, "access", return_value=True), \
                 patch.object(ctl.platform, "machine", return_value="x86_64"), \
                 patch.object(ctl, "package_manager", return_value="apt"), \
                 patch.object(ctl, "run", side_effect=[result(code=1), result(state), result(state)]), \
                 patch.object(ctl, "unit_properties", return_value={"LoadState": "not-found"}), \
                 patch.object(ctl, "provider_for", return_value=""), \
                 patch.object(ctl, "missing_tools", return_value=[]), \
                 patch.object(ctl, "build_package", return_value=Path(cache) / "collector.deb"), \
                 patch.object(ctl, "authorize", return_value={"result": "ok"}) as auth:
                reply = ctl.action("build")
                if state == "installed ok":
                    auth.assert_called_once_with(ctl.MANAGE, "enable")
                    self.assertEqual(reply, {"result": "ok"})
                else:
                    auth.assert_not_called()
                    self.assertEqual(reply, {"result": "unavailable"})

    def test_cancelling_build_tools_skips_compilation(self):
        with patch.object(ctl, "desktop_admin", return_value=True), patch.object(ctl.os, "geteuid", return_value=1000), \
             patch.object(ctl, "status", return_value={"localBuild": True, "manager": "apt"}), \
             patch.object(ctl, "missing_tools", return_value=["clang"]), \
             patch.object(ctl, "authorize", return_value={"result": "cancelled"}) as auth, \
             patch.object(ctl, "build_package") as build:
            self.assertEqual(ctl.action("build"), {"result": "cancelled"})
            auth.assert_called_once_with(ctl.APT, "-y", "--no-remove", "install", "clang")
            build.assert_not_called()

    def test_cancelling_local_install_cleans_build_and_skips_activation(self):
        before = {"localBuild": True, "manager": "pacman", "installed": False, "legacy": False}
        with patch.object(ctl, "status", return_value=before), patch.object(ctl, "desktop_admin", return_value=True), \
             patch.object(ctl.os, "geteuid", return_value=1000), \
             patch.object(ctl, "missing_tools", return_value=[]), \
             patch.object(ctl, "build_package", side_effect=lambda manager, work, pid: work / "local.pkg.tar.zst") as build, \
             patch.object(ctl, "authorize", return_value={"result": "cancelled"}) as auth:
            self.assertEqual(ctl.action("build"), {"result": "cancelled"})
            directory = build.call_args.args[1]
            self.assertFalse(directory.exists())
            auth.assert_called_once_with(ctl.PACMAN, "-U", "--needed", "--noconfirm", "--",
                                         str(directory / "local.pkg.tar.zst"))

    def test_standard_account_cannot_start_local_package_install(self):
        with patch.object(ctl, "desktop_admin", return_value=False), patch.object(ctl, "authorize") as auth:
            self.assertEqual(ctl.action("build"), {"result": "unavailable"})
            auth.assert_not_called()

    def test_cancel_before_worker_start_skips_build_and_authorization(self):
        with tempfile.TemporaryDirectory() as directory, \
             patch.object(ctl, "build_cache", return_value=Path(directory)), \
             patch.object(ctl, "desktop_admin", return_value=True), \
             patch.object(ctl.os, "geteuid", return_value=1000), \
             patch.object(ctl, "status", return_value={"localBuild": True, "manager": "apt", "manageable": True}), \
             patch.object(ctl, "missing_tools", return_value=[]), \
             patch.object(ctl, "build_package") as build, \
             patch.object(ctl, "authorize", return_value={"result": "ok"}) as auth:
            ctl.cancel_build("ab12")
            self.assertEqual(ctl.install_from_source("ab12"), {"result": "cancelled"})
            build.assert_not_called()
            auth.assert_not_called()

    def test_cancel_is_scoped_to_the_requested_build(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(ctl, "build_cache", return_value=Path(directory)):
            first = Path(directory, "build-ab12-session")
            second = Path(directory, "build-1234-session")
            first.mkdir()
            second.mkdir()
            ctl.cancel_build("ab12")
            with self.assertRaises(ctl.BuildCancelled):
                ctl.check_cancelled(first, None)
            ctl.check_cancelled(second, None)
            with self.assertRaises(ctl.BuildCancelled):
                ctl.check_cancelled(second, -1)

    def test_local_unit_override_goes_to_manual_guide(self):
        socket = {"LoadState": "loaded", "ActiveState": "active", "UnitFileState": "enabled",
                  "FragmentPath": "/etc/systemd/system/netwatch-collector@.socket"}
        service = {"LoadState": "loaded", "ActiveState": "inactive",
                   "FragmentPath": "/usr/lib/systemd/system/netwatch-collector@.service"}
        with patch.object(ctl, "package_manager", return_value="pacman"), patch.object(ctl, "run", return_value=result()), \
             patch.object(ctl, "unit_properties", side_effect=[socket, service]):
            state = ctl.status()
        self.assertTrue(state["legacy"])
        self.assertFalse(state["manageable"])
        with patch.object(ctl, "status", return_value=state), patch.object(ctl, "authorize") as elevated:
            self.assertEqual(ctl.action("remove")["result"], "unavailable")
            elevated.assert_not_called()
