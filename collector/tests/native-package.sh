#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Run as root in a disposable Ubuntu or Fedora container, with the built package.
set -eu
package=$(realpath "$1")
work=$(mktemp -d)
chmod 755 "$work"
export GNUPGHOME="$work/keys"
mkdir -m700 "$GNUPGHOME"
gpg --batch --passphrase '' --quick-generate-key 'NetWatch packaging test' rsa2048 sign 1d
key=$(gpg --batch --with-colons --list-secret-keys | awk -F: '$1=="fpr"{print $10; exit}')
repo="$work/repository"
mkdir "$repo"
cp "$package" "$repo"
cd "$repo"
case "$package" in
    *.deb)
        dpkg-scanpackages . /dev/null >Packages
        apt-ftparchive release . >Release
        gpg --batch --clearsign -o InRelease Release
        gpg --export "$key" >"$work/repo.gpg"
        echo "deb [signed-by=$work/repo.gpg] file:$repo ./" >/etc/apt/sources.list.d/netwatch-test.list
        apt-get -qq update
        # Explicit trust overrides must not enable graphical installation.
        sed -i 's/\[/[trusted=yes /' /etc/apt/sources.list.d/netwatch-test.list
        PYTHONPATH="$NETWATCH_CODE" python3 -c 'import collectorctl as c; assert not c.apt_provider()'
        sed -i 's/trusted=yes //' /etc/apt/sources.list.d/netwatch-test.list
        ;;
    *.rpm)
        rpmsign --define "_openpgp_sign_id $key" --addsign ./*.rpm
        gpg --export --armor "$key" > "$work/key.asc"
        rpmkeys --import "$work/key.asc"
        createrepo_c .
        cat > /etc/yum.repos.d/netwatch-test.repo <<EOF
[netwatch-test]
name=NetWatch packaging test
baseurl=file://$repo
enabled=1
gpgcheck=1
EOF
        dnf5 -q --refresh makecache
        ;;
    *) exit 2 ;;
esac

# Exercise the commands used by the widget with the actual native manager.
# The disposable container already runs as root and has no desktop auth agent.
python3 - "$NETWATCH_CODE" <<'PY'
import subprocess
import sys
sys.path.insert(0, sys.argv[1])
import collectorctl as ctl
manager = ctl.package_manager()
provider = ctl.provider_for(manager)
assert provider, (manager, provider)
assert not ctl.installed_package(manager)
subprocess.run(ctl.install_command(manager, provider), check=True)
assert ctl.installed_package(manager)
PY
links=/etc/systemd/system/sockets.target.wants
test ! -L "$links/netwatch-collector@1000.socket"
for uid in 1000 1001; do systemctl --root=/ enable "netwatch-collector@$uid.socket"; done
data="$work/home/.local/share/netwatch"
mkdir -p "$data"
echo 'saved traffic' > "$data/history.sqlite"
case "$package" in
    *.deb) apt-get -y --reinstall install netwatch-collector ;;
    *.rpm) dnf5 -y reinstall --from-repo=netwatch-test netwatch-collector ;;
esac
for uid in 1000 1001; do test -L "$links/netwatch-collector@$uid.socket"; done
python3 - "$NETWATCH_CODE" <<'PY'
import subprocess
import sys
sys.path.insert(0, sys.argv[1])
import collectorctl as ctl
manager = ctl.package_manager()
subprocess.run(ctl.remove_command(manager), check=True)
assert not ctl.installed_package(manager)
assert ctl.provider_for(manager), "Reinstallation must still be offered"
PY
for uid in 1000 1001; do test ! -L "$links/netwatch-collector@$uid.socket"; done
test ! -e /usr/lib/netwatch-collector/manage
test ! -e /usr/share/polkit-1/actions/org.kde.plasma.netwatch.collector.policy
test "$(cat "$data/history.sqlite")" = 'saved traffic'
