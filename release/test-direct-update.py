# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise a signed release in an isolated profile with a local GitHub fixture."""
import fcntl
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from unittest.mock import patch

archive = Path(sys.argv[1]).resolve()


def install_widget(profile):
    data = profile / "data"
    for name in ("DATA", "CONFIG", "CACHE", "RUNTIME"):
        path = profile / name.lower()
        path.mkdir(mode=0o700)
        variable = "XDG_RUNTIME_DIR" if name == "RUNTIME" else f"XDG_{name}_HOME"
        os.environ[variable] = str(path)
    os.environ["QT_QPA_PLATFORM"] = "offscreen"

    plasma_data = profile / "plasma-data"
    plasma_data.mkdir()
    (data / "plasma").symlink_to(plasma_data, target_is_directory=True)
    subprocess.run(["kpackagetool6", "-t", "Plasma/Applet", "-i", str(archive)], check=True)
    root = data / "plasma/plasmoids/org.kde.plasma.netwatch"
    sys.path.insert(0, str(root / "contents/code"))
    return root


def check_widget_update(updater, root, data):
    current = updater.metadata(root)
    meta = updater.read(root / "metadata.json")
    meta["KPlugin"]["Version"] = "0.0.0"
    updater.write(root / "metadata.json", meta)
    history = data / "netwatch/history.sqlite"
    history.parent.mkdir()
    history.write_bytes(b"existing account history")
    marker = root / "old-version"
    marker.touch()

    tag = "v" + current
    asset = f"{updater.DOWNLOAD}/{tag}/{archive.name}"
    files = {asset: archive, asset + ".sig": Path(str(archive) + ".sig")}
    calls = []

    def download(url, target, limit):
        calls.append(url)
        if url == updater.API:
            target.write_text(json.dumps({"tag_name": tag, "draft": False, "prerelease": False}))
        else:
            shutil.copyfile(files[url], target)

    with patch.object(updater, "download", side_effect=download):
        assert updater.action("status")["automatic"]
        with patch.object(updater, "KEY", root / "absent"):
            assert not updater.action("tick")["direct"]
        updater.action("off")
        updater.action("tick")
        assert not calls

        files[asset + ".sig"] = history
        failed = updater.action("update")
        assert failed["result"] == "error" and "signature" in failed["detail"], failed
        assert updater.metadata(root) == "0.0.0" and marker.exists()
        check_retry_and_lock(updater, calls)
        files[asset + ".sig"] = Path(str(archive) + ".sig")
        updated = updater.action("tick")
        assert updated["result"] == "updated" and updated["version"] == current, updated
        assert not marker.exists() and history.read_bytes() == b"existing account history"
        updater.action("off")
        calls.clear()
        assert updater.action("update")["result"] == "current" and calls == [updater.API]
        assert not updater.action("status")["automatic"]


def check_retry_and_lock(updater, calls):
    # Automatic retries wait for the next day, across widget instances.
    updater.action("on")
    calls.clear()
    updater.action("tick")
    assert not calls
    state = updater.paths()[1]
    updater.write(state, {"checked": 0})
    with state.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        assert updater.action("tick")["result"] == "busy"
        assert not calls


def check_collector_transactions(collector, manager, authorize):
    source = collector.bundled_package(manager)
    assert source and source.is_file()

    def confirm(*args):
        if args[0] != collector.MANAGE:
            assert Path(args[-1]).read_bytes() == source.read_bytes()
        return {"result": "ok"}

    authorize.side_effect = confirm
    assert collector.action("install-bundle")["result"] == "ok"
    assert authorize.call_count == 2 and authorize.call_args.args == (collector.MANAGE, "enable")
    authorize.reset_mock()
    assert collector.action("upgrade-bundle")["result"] == "ok"
    assert authorize.call_count == 1

    authorize.reset_mock()
    authorize.side_effect = None
    authorize.return_value = {"result": "cancelled"}
    assert collector.action("install-bundle")["result"] == "cancelled"
    assert authorize.call_count == 1

    source.write_bytes(b"damaged package")
    authorize.reset_mock()
    try:
        collector.action("install-bundle")
    except ValueError as error:
        assert "signed release" in str(error)
    else:
        raise AssertionError("The installer accepted a damaged package")
    authorize.assert_not_called()


def check_install_options(collector, manager):
    with patch.object(collector, "provider_for", return_value=""):
        install = collector.install_options(manager, can_install=True, can_upgrade=False)
        assert install["bundleInstall"] and not install["localBuild"]
        for newer in (True, False):
            with patch.object(collector, "newer_bundle", return_value=newer):
                installed = collector.install_options(manager, can_install=False, can_upgrade=True)
                assert installed["bundleUpdate"] == newer
                assert not installed["bundleInstall"]

    with patch.object(collector, "provider_for", return_value="stable"):
        installed = collector.install_options(manager, can_install=False, can_upgrade=True)
        assert installed["repositoryUpdates"] and not installed["bundleUpdate"]


def check_collector_package(collector, manager, arch):
    state = {"manager": manager, "bundleInstall": True, "bundleUpdate": True, "manageable": True}
    with (patch.object(collector.platform, "machine", return_value=arch),
          patch.object(collector, "status", return_value=state),
          patch.object(collector, "newer_bundle", return_value=True),
          patch.object(collector, "authorize") as authorize):
        check_install_options(collector, manager)
        check_collector_transactions(collector, manager, authorize)


def exercise(profile):
    root = install_widget(profile)
    import widgetupdate
    import collectorctl

    check_widget_update(widgetupdate, root, profile / "data")
    # Keep every authorization inside this process. The host package database stays intact.
    with patch.object(collectorctl, "desktop_admin", return_value=True), patch.object(os, "geteuid", return_value=1000):
        for manager, arch in (("apt", "x86_64"), ("apt", "aarch64"), ("dnf", "x86_64"),
                              ("dnf", "aarch64"), ("pacman", "x86_64")):
            check_collector_package(collectorctl, manager, arch)


with tempfile.TemporaryDirectory() as directory:
    exercise(Path(directory))
print("Signed widget update and collector authorization checks passed.")
