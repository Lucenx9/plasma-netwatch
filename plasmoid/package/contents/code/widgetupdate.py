# SPDX-License-Identifier: GPL-2.0-or-later
"""Update only a per-user NetWatch installation from the signed GitHub release."""
import ctypes
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import urllib.request

PLUGIN = "org.kde.plasma.netwatch"
ROOT = Path(__file__).resolve().parents[2]
RELEASE = ROOT / "contents/data/github"
KEY = RELEASE / "release.gpg"
API = "https://api.github.com/repos/Lucenx9/plasma-netwatch/releases/latest"
DOWNLOAD = "https://github.com/Lucenx9/plasma-netwatch/releases/download"
INTERVAL = 86400


def version(value):
    if not isinstance(value, str) or not re.fullmatch(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)", value, re.ASCII):
        raise ValueError("Expected a stable release version.")
    return tuple(map(int, value.split(".")))


def user_install():
    data = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
    target = data.resolve() / "plasma/plasmoids" / PLUGIN
    return ROOT == target and KEY.is_file()


def paths():
    config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "netwatch"
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "netwatch"
    return config / "updates.json", cache / "updates.json"


def read(path):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return {}


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as temp:
        json.dump(data, temp)
    os.replace(temp.name, path)


def download(url, path, limit):
    request = urllib.request.Request(url, headers={"User-Agent": "Plasma-NetWatch"})
    with urllib.request.urlopen(request, timeout=20) as response, path.open("wb") as out:
        size = 0
        deadline = time.monotonic() + 90
        while chunk := response.read(65536):
            size += len(chunk)
            if size > limit or time.monotonic() > deadline:
                raise ValueError("The release download exceeded its limit.")
            out.write(chunk)


def verify(key, signature, payload):
    # Use only the key shipped in the installed release, never the user's GPG keyring.
    with tempfile.TemporaryDirectory() as home:
        result = subprocess.run(["/usr/bin/gpgv", "--homedir", home, "--keyring", str(key),
                        str(signature), str(payload)], capture_output=True, timeout=20)
        if result.returncode:
            raise ValueError("The release signature is invalid.")


def metadata(root):
    plugin = json.loads((root / "metadata.json").read_text())["KPlugin"]
    if plugin["Id"] != PLUGIN:
        raise ValueError("The release has a different widget ID.")
    version(plugin["Version"])
    return plugin["Version"]


def apply(directory, tag, automatic):
    asset = f"{PLUGIN}-{tag[1:]}.plasmoid"
    package = directory / asset
    signature = directory / "widget.sig"
    base = f"{DOWNLOAD}/{tag}/{asset}"
    download(base + ".sig", signature, 16384)
    download(base, package, 32 << 20)
    verify(KEY, signature, package)
    # KPackage validates the archive in a separate directory on the same filesystem.
    staging = directory / "staging"
    staging.mkdir()
    subprocess.run(["/usr/bin/kpackagetool6", "-t", "Plasma/Applet", "-p", str(staging),
                    "-i", str(package)], check=True, capture_output=True, timeout=60)
    candidate = staging / PLUGIN
    if metadata(candidate) != tag[1:] or not (candidate / "contents/data/github/release.gpg").is_file():
        raise ValueError("The widget does not match the signed release.")
    if not user_install() or version(metadata(ROOT)) >= version(tag[1:]):
        return "current"
    if automatic and not read(paths()[0]).get("automatic", True):
        return "paused"
    # Linux RENAME_EXCHANGE leaves the running copy intact on failure.
    exchange = ctypes.CDLL(None, use_errno=True).renameat2
    if exchange(-100, os.fsencode(candidate), -100, os.fsencode(ROOT), 2):
        raise OSError(ctypes.get_errno(), "Could not replace the installed widget")
    return "updated"


def action(verb):
    config, state = paths()
    managed = user_install()
    if not managed:
        return {"direct": False, "version": metadata(ROOT)}
    automatic = read(config).get("automatic", True)
    if verb in ("on", "off"):
        automatic = verb == "on"
        write(config, {"automatic": automatic})
    reply = {"direct": managed, "automatic": automatic, "version": metadata(ROOT)}
    if verb in ("status", "on", "off"):
        return {**reply, **read(state)}
    if verb not in ("tick", "update"):
        raise ValueError("Unknown update action.")
    state.parent.mkdir(parents=True, exist_ok=True)
    with state.with_suffix(".lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return {**reply, "result": "busy"}
        last = read(state)
        now = int(time.time())
        if verb == "tick" and (not automatic or 0 <= now - last.get("checked", 0) < INTERVAL):
            return {**reply, **last}
        result = {"checked": now}
        try:
            with tempfile.TemporaryDirectory(prefix=".netwatch-update-", dir=ROOT.parent) as temp:
                directory = Path(temp)
                release = directory / "latest.json"
                download(API, release, 1 << 20)
                info = read(release)
                tag = info["tag_name"]
                if info["draft"] or info["prerelease"] or not tag.startswith("v"):
                    raise ValueError("Expected a published stable release.")
                result["result"] = (apply(directory, tag, verb == "tick")
                                    if version(tag[1:]) > version(metadata(ROOT)) else "current")
        except (OSError, ValueError, KeyError, TypeError, AttributeError, subprocess.SubprocessError) as error:
            result.update(result="error", detail=str(error))
        write(state, result)
        return {**reply, **result, "version": metadata(ROOT)}


if __name__ == "__main__":
    try:
        print(json.dumps(action(sys.argv[1])))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(json.dumps({"result": "error", "detail": str(error)}))
