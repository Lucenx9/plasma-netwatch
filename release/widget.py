# SPDX-License-Identifier: GPL-2.0-or-later
"""Build the KDE Store package from tracked files."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import tomllib
import zipfile

root = Path(__file__).resolve().parents[1]
package = root / "plasmoid/package"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path)
parser.add_argument("--tag")
args = parser.parse_args()
plugin = json.loads((package / "metadata.json").read_text())["KPlugin"]
version = plugin["Version"]
cargo = tomllib.loads((root / "collector/Cargo.toml").read_text())
arch = (root / "collector/arch/PKGBUILD").read_text().splitlines()
if cargo["package"]["version"] != version or f"pkgver={version}" not in arch:
    parser.error("Set the same version in metadata.json, Cargo.toml and PKGBUILD.")
if args.tag and args.tag != f"v{version}":
    parser.error("The tag must match the widget version.")
if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
    parser.error("Use a numeric major.minor.patch version for a stable release.")

args.output.mkdir(parents=True, exist_ok=True)
archive = args.output / f"{plugin['Id']}-{version}.plasmoid"
files = subprocess.check_output(["git", "ls-files", "-z", "."], cwd=package)
with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as widget:
    for name in files.decode().rstrip("\0").split("\0"):
        widget.write(package / name, name)
print(archive)
