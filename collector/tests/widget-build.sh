#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Exercise the installed-widget source path in a fresh distribution container.
set -eu
export PYTHONPATH="$PWD/plasmoid/package/contents/code"
manager=$1
python3 - "$manager" <<'PY'
import subprocess, sys
import collectorctl as ctl
manager = sys.argv[1]
missing = ctl.missing_tools(manager)
if missing:
    subprocess.run(ctl.tool_install_command(manager, missing), check=True)
PY
id -u widgetbuilder >/dev/null 2>&1 || useradd -m widgetbuilder
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
chown widgetbuilder "$work"
artifact=$(runuser -u widgetbuilder -- env PYTHONPATH="$PYTHONPATH" python3 - "$manager" "$work" <<'PY'
from pathlib import Path
import sys
import collectorctl as ctl
print(ctl.build_package(sys.argv[1], Path(sys.argv[2])))
PY
)
python3 - "$manager" "$artifact" <<'PY'
import subprocess, sys
import collectorctl as ctl
manager, artifact = sys.argv[1:]
subprocess.run(ctl.local_install_command(manager, artifact), check=True)
assert ctl.installed_package(manager)
subprocess.run(ctl.remove_command(manager), check=True)
assert not ctl.installed_package(manager)
PY
