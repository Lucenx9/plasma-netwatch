# SPDX-License-Identifier: GPL-2.0-or-later
from pathlib import Path
from subprocess import CompletedProcess
import sys
import unittest
from unittest.mock import patch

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
        state = {"manager": "pacman", "installed": True, "legacy": False, "manageable": True}
        with patch.object(ctl, "status", return_value=state), patch.object(ctl, "run", return_value=result()) as command:
            self.assertEqual(ctl.action("disable")["result"], "ok")
            command.assert_called_once_with(ctl.PKEXEC, "--disable-internal-agent", ctl.MANAGE, "disable", timeout=None)
            command.reset_mock()
            self.assertEqual(ctl.action("remove")["result"], "ok")
            command.assert_called_once_with(ctl.PKEXEC, "--disable-internal-agent", ctl.PACMAN,
                                            "-R", "--noconfirm", "--", ctl.PACKAGE, timeout=None)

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
