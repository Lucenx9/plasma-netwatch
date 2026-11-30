# Install NetWatch from GitHub

Use the NetWatch package repository for your distribution. The first stable publication makes the repository available.
The widget requires a Plasma 6 session. The `plasma-netwatch` package includes the Python daemon.
The `netwatch-collector` package is optional. You can enable the collector for your account later in **NetWatch Settings → Monitoring**.

| Desktop | Project repository |
| --- | --- |
| Ubuntu or Kubuntu, 24.04 or later, with Plasma 6 | APT for amd64 and arm64 |
| Fedora KDE with DNF5 | RPM for x86_64 and aarch64 |
| Arch Linux or CachyOS | pacman for x86_64 |

Use the setup checksums and signing fingerprint in the [latest stable release notes](https://github.com/Lucenx9/plasma-netwatch/releases/latest).
If a check fails, stop before you install the file or trust the key.

## Ubuntu and Kubuntu

1. Download [netwatch-archive.deb](https://raw.githubusercontent.com/Lucenx9/plasma-netwatch/packages-stable/netwatch-archive.deb).
2. Compare `sha256sum netwatch-archive.deb` with the checksum in the release notes.
3. Install the archive package, refresh the index, and install the widget.

   ```sh
   sudo apt install ./netwatch-archive.deb
   sudo apt update
   sudo apt install plasma-netwatch
   ```

The archive package registers the source, its signing key, and the NetWatch origin for unattended upgrades.
APT follows the system update schedule. To use manual updates for this origin, remove `/etc/apt/apt.conf.d/52netwatch-upgrades`.
To remove the source, run `sudo apt purge netwatch-archive`.

## Fedora KDE

1. Download the [public key](https://raw.githubusercontent.com/Lucenx9/plasma-netwatch/packages-stable/netwatch.asc) and [netwatch.repo](https://raw.githubusercontent.com/Lucenx9/plasma-netwatch/packages-stable/netwatch.repo).
2. Run `gpg --show-keys --with-fingerprint netwatch.asc`. Compare the full primary fingerprint with the release notes.
3. Compare `sha256sum netwatch.repo` with the checksum in the release notes.
4. Install the key and repository configuration. Install the widget.

   ```sh
   sudo install -Dm644 netwatch.asc /etc/pki/rpm-gpg/netwatch.asc
   sudo rpmkeys --import /etc/pki/rpm-gpg/netwatch.asc
   sudo install -m644 netwatch.repo /etc/yum.repos.d/netwatch.repo
   sudo dnf5 --refresh install plasma-netwatch
   ```

DNF checks signatures on the repository metadata and on each package. At the first metadata refresh, check the key fingerprint in the DNF prompt.
Normal DNF upgrades include NetWatch. For unattended installation, the system update policy must allow normal updates from this repository.
For example, `dnf5-automatic.timer` applies updates when the administrator enables the timer and sets `apply_updates=True`.
To disable this source, set `enabled=0` in `/etc/yum.repos.d/netwatch.repo`. Fedora Atomic desktops require a different installation process.

## Arch Linux and CachyOS

1. Download the [public key](https://raw.githubusercontent.com/Lucenx9/plasma-netwatch/packages-stable/netwatch.asc).
2. Run `gpg --show-keys --with-fingerprint netwatch.asc`. Compare the full primary fingerprint with the release notes.
3. Import the key with `sudo pacman-key --add netwatch.asc`. Run `sudo pacman-key --lsign-key FINGERPRINT` with the verified primary fingerprint.
4. Add this section once at the end of `/etc/pacman.conf`.

   ```ini
   [netwatch]
   SigLevel = Required TrustedOnly
   Server = https://raw.githubusercontent.com/Lucenx9/plasma-netwatch/packages-stable/pacman/$arch
   ```

5. Run `sudo pacman -Syu plasma-netwatch`.

Each subsequent full system upgrade includes NetWatch. NetWatch leaves the system upgrade schedule under your control.
To disable this source, remove the `[netwatch]` section.

## Switch an existing installation

Install the native widget first. A user-installed widget with the same ID can take precedence over the system package.
If you installed NetWatch from Git or the KDE Store, sign out of Plasma. Use a text console as the desktop user.
Move only the user copy of the widget to a backup directory outside the Plasma package path. For example:

```sh
backup=$(mktemp -d "$HOME/netwatch-widget-backup.XXXXXX")
mv "${XDG_DATA_HOME:-$HOME/.local/share}/plasma/plasmoids/org.kde.plasma.netwatch" "$backup/"
```

Sign in again. Plasma can now load the widget from `/usr/share/plasma/plasmoids/`. Keep your Plasma settings and the NetWatch history directory.
If you used the Store, avoid installing a second user copy through Discover after the switch.
The native package manager upgrades a locally built collector when the repository has a higher package version.
For a manual collector under `/usr/local`, follow the [manual migration instructions](../collector/README.md#stop-a-manually-installed-collector).
