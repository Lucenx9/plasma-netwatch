# SPDX-License-Identifier: GPL-2.0-or-later
"""Bundle exactly the reviewed inputs needed to build from an installed widget."""
import argparse
import gzip
import io
import subprocess
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUNDLE = ROOT / "plasmoid/package/contents/data/collector-source.tar.gz"
INPUTS = (
    "LICENSE", "collector/Cargo.toml", "collector/Cargo.lock", "collector/build.rs",
    "collector/src/*", "collector/netwatch-collector@.*", "collector/native/*",
    "collector/arch/PKGBUILD", "collector/arch/netwatch-collector-remove.hook",
)


def archive():
    output = io.BytesIO()
    with tarfile.open(fileobj=output, mode="w", format=tarfile.USTAR_FORMAT) as tar:
        tracked = subprocess.check_output(["git", "ls-files", "--", *INPUTS], cwd=ROOT, text=True)
        for name in tracked.splitlines():
            path = ROOT / name
            entry = tarfile.TarInfo(name)
            entry.size = path.stat().st_size
            entry.mode = 0o755 if path.stat().st_mode & 0o111 else 0o644
            with path.open("rb") as source:
                tar.addfile(entry, source)
    return output.getvalue()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    if parser.parse_args().check:
        if gzip.decompress(BUNDLE.read_bytes()) != archive():
            raise SystemExit("Refresh the widget sources with python3 collector/bundle-sources.py")
    else:
        BUNDLE.parent.mkdir(parents=True, exist_ok=True)
        BUNDLE.write_bytes(gzip.compress(archive(), mtime=0))
