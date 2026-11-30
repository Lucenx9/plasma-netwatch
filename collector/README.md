# Optional Linux IP collector

The collector counts incoming and outgoing IPv4 and IPv6 bytes for desktop applications. It can count unconnected UDP traffic, QUIC over UDP, and TCP connections that close between samples.

Linux uses control groups (cgroups) to group processes. The collector attaches eBPF programs to one user's systemd slice, the cgroup that contains that user's processes. It reports byte counts by socket cgroup and peer IP address. It does not store packet contents. The Python daemon identifies applications, applies filters, and stores history.

## Install the collector for one user

The collector requires Linux with cgroup v2, systemd, and cgroup eBPF support. The project tested the collector on Linux 6.12.

### Updates on Ubuntu and Kubuntu

NetWatch publishes its own signed APT repository for Ubuntu 24.04 and later on amd64 and arm64.
The first stable publication makes this repository available.

1. Download [netwatch-archive.deb](https://raw.githubusercontent.com/Lucenx9/plasma-netwatch/apt-stable/netwatch-archive.deb).
2. Run `sha256sum netwatch-archive.deb`. Compare the result with the checksum in the [stable release notes](https://github.com/Lucenx9/plasma-netwatch/releases/latest).
3. Install the repository configuration with `sudo apt install ./netwatch-archive.deb`.
4. Run `sudo apt update`. Open **Monitoring** again.
5. For a new collector, select **Install and enable…**. For an existing local DEB, let APT install the next higher version.

The archive package installs a repository-specific key. It allows unattended upgrades from the NetWatch origin.
Your system controls when unattended upgrades run. A system with automatic installation disabled uses its usual manual updates.
To keep the repository and select manual updates for this origin, remove `/etc/apt/apt.conf.d/52netwatch-upgrades`.
To remove the repository configuration, run `sudo apt purge netwatch-archive`.

A package upgrade keeps each account's socket setting. On a running Ubuntu system, the package requests a restart of active collector services.
The widget uses TCP counters until it receives IP samples again. Traffic history stays in your account.

### Arch Linux, CachyOS, Fedora KDE and Ubuntu/Kubuntu

Open **NetWatch Settings → Monitoring → Optional IP collector**. **Install and enable…** installs the collector system-wide and enables the socket for the requesting desktop account. On x86-64 and ARM64, select **Build and enable locally…** to compile the bundled sources if the repositories have no suitable package. It shows any build tools to install before you start. The local-build option is available to desktop accounts in the system administrator group (`wheel` or `sudo`). You authorize a package built from your copy of the widget. Install the widget from a source you trust. Compilation runs as your desktop user. Cargo can download the dependencies pinned by the bundled lockfile. The temporary build directory is removed when setup finishes or fails. Build tools and Cargo’s dependency cache stay available for later builds. **Cancel setup** stops the compiler. A package transaction already in progress finishes before cleanup. Plasma can ask for administrator authorization for each step. Cancelling the final activation prompt leaves the package installed, ready to enable later. Installing the package alone leaves every account disabled. With an existing package, each user can choose **Enable for this account**.

The widget follows the system's repository configuration and package selection. Arch/CachyOS requires trusted pacman package signatures. Fedora uses DNF5 and RPM signatures. It checks cached metadata when Settings opens. Local compilation works with an empty collector package cache. Ubuntu 24.04 LTS and later use APT's authenticated archive metadata and the system Python APT bindings (`python3-apt`). Fedora Atomic desktops use the guide. An administrator manages signing keys and repositories outside the widget.

Administrators can [build and distribute native packages](#publish-native-packages). Other distributions and unsupported architectures can use the setup guide. For an existing manual installation, use the manual instructions below.

### Manual installation

To download from GitHub, use an account with access to this repository. Your administrator can also give you the archive and checksum.

1. Run `uname -m` to find your CPU architecture. NetWatch builds packages for `x86_64` and `aarch64`.
2. If a [GitHub release](https://github.com/Lucenx9/plasma-netwatch/releases) includes the package, download the matching `.tar.gz` file and its `.sha256` file.
   For a development build, open a successful [build from the main branch](https://github.com/Lucenx9/plasma-netwatch/actions/workflows/ci.yml?query=branch%3Amain+event%3Apush). Select a revision you trust. Download the artifact for your architecture and extract the ZIP file.
3. Open a shell in the directory that contains both files. Check the archive and extract it.

   ```sh
   name="netwatch-collector-linux-$(uname -m)"
   sha256sum -c "$name.tar.gz.sha256" && tar -xzf "$name.tar.gz"
   cd "$name"
   binary=./netwatch-collector
   ```

If there is no archive for your system, [build the collector from source](#build-from-source).

### Install and enable the socket

1. From the same shell, install the binary and its systemd units.

   ```sh
   sudo install -Dm755 "$binary" /usr/local/libexec/netwatch-collector
   sudo install -m644 netwatch-collector@.socket netwatch-collector@.service /etc/systemd/system/
   sudo systemctl daemon-reload
   ```

2. From the desktop user's account, enable the socket. From another account, substitute the desktop user's numeric user ID (UID).

   ```sh
   sudo systemctl enable --now "netwatch-collector@$(id -u).socket"
   ```

3. In the NetWatch settings, open **Monitoring**. Select **Per application** and apply the change.

### Build from source

Install Rust 1.87 or later, Cargo, a C toolchain, and Clang with the BPF target.
Install the Linux UAPI and libbpf development headers. On Debian, use the `linux-libc-dev` and `libbpf-dev` packages.

From the repository root, run these commands.

```sh
cd collector
cargo build --locked --release
binary=./target/release/netwatch-collector
```

Continue with [Install and enable the socket](#install-and-enable-the-socket).

## Check the active source

The daemon connects to the collector automatically. If the socket is missing or the connection fails, the daemon tries again after 30 seconds. In **Monitoring**, check **Current source**. You can also move the pointer over the status text in the popup.

You can also read the `appCollector` field in `$XDG_RUNTIME_DIR/netwatch/live.json`.

| Value | Meaning |
| --- | --- |
| `cgroup` | The collector supplies IP byte counts for recognized application scopes. |
| `socket` | The daemon uses TCP socket counters when available. |
| `off` | The daemon monitors interface totals only. |

## Disable or uninstall

For a native package, **Monitoring → Disable for this account** stops the socket and service for your UID. **Uninstall collector…** asks for confirmation and removes the package for all users. The same cleanup runs when an administrator removes `netwatch-collector` with pacman, DNF, or APT. The widget uses RPM or dpkg for exact removal, so a dependent package can block the operation. Repository packages receive updates through the system package manager. APT can upgrade a local DEB in place when a repository offers a higher version. On systems without a package source, a local build still requires a manual update.

Removing a widget from the panel leaves other widgets and accounts alone. Traffic history belongs to the user. To erase it, use **NetWatch Settings → History → Clear History…**.

### Stop a manually installed collector

From the desktop user's account, disable the socket and stop the collector. From another account, substitute the desktop user's numeric UID in both commands.

```sh
sudo systemctl disable --now "netwatch-collector@$(id -u).socket"
sudo systemctl stop "netwatch-collector@$(id -u).service"
```

To uninstall a **manual** installation, repeat the stop commands for every enabled UID first. Check `systemctl list-unit-files 'netwatch-collector@*.socket'` and `systemctl list-units --all 'netwatch-collector@*'` for instances. Then remove the three files installed by this guide and reload systemd.

```sh
sudo rm -f /etc/systemd/system/netwatch-collector@.socket /etc/systemd/system/netwatch-collector@.service /usr/local/libexec/netwatch-collector
sudo systemctl daemon-reload
```

To migrate from a manual installation, complete these steps before installing the native package, then enable the desired accounts again.

## Refresh the bundled sources

After changing the Rust sources, lockfile, units or packaging recipes, run `python3 collector/bundle-sources.py` from the project root. CI checks the bundled inputs against this checkout.

## Publish native packages

CI builds Ubuntu DEB and Fedora RPM artifacts for x86-64 and ARM64 from the static release binary. To reproduce a package, run the matching command in the target distribution on the target architecture. Ubuntu needs `dpkg-deb`. Fedora needs `rpm-build` and `systemd-rpm-macros`.

```sh
collector/native/build deb /path/to/netwatch-collector ./dist
collector/native/build rpm /path/to/netwatch-collector ./dist
```

For Ubuntu, import the DEB into the distribution repository or your signed APT archive and publish its signed Release metadata. For Fedora, sign the RPM with your repository key and publish it with the repository metadata. The graphical installer prefers a trusted repository package when available. CI uses disposable test keys to verify the lifecycle. Release artifacts need production repository signing before distribution to users.

### Arch package

From a trusted release checkout on the target architecture, use an Arch build environment with `base-devel`, Rust/Cargo, Clang and libbpf. As the package builder, set `GPGKEY` to your repository signing key fingerprint and run:

```sh
cd collector/arch
makepkg --cleanbuild --sign --key "$GPGKEY"
repo-add --sign --key "$GPGKEY" netwatch.db.tar.gz ./*.pkg.tar.zst
```

Publish the package, repository database and signatures through the distribution's existing pacman repository process. Clients must already trust the signing key and require trusted package signatures. The widget uses the system keyring and configured repositories. CI packages are build artifacts. For production, a repository maintainer must sign and publish the package and bump its package version or release for updates.

## What the counts mean

**Access.** The configured user owns the socket file. The collector checks the UID of each client. The kernel programs filter traffic by socket UID. The collector attaches the programs only while a client uses them. It releases the kernel maps and links when the client session ends. The collector writes no history.

**Application totals.** For recognized desktop and Flatpak scopes, the totals include IP headers and retransmissions. Individual connection rows use socket diagnostics. A short connection can increase an application's total even if the connection never appears in the list. TCP byte counters and IP byte counters can therefore give different totals.

The daemon uses socket counters for scopes it does not recognize. If a scope ends before the daemon can read its name, the traffic may remain unattributed.

**Interface totals.** Interface counters supply both interface and billing totals. Application totals can include several interfaces. If traffic on excluded interfaces makes coverage uncertain, NetWatch omits the percentage. The daemon applies LAN and loopback filters to the peer address. The remote host history setting controls whether the daemon saves peer addresses.

**Accounting windows.** The collector reads and clears counters once per sample. Each window can contain up to 4,095 distinct pairs of cgroups and peer addresses. If the window exceeds this limit, the daemon uses socket counters for that sample. It reads the TCP counters before it starts a new IP window.

The two kernel reads can occur a few milliseconds apart. They also count different bytes. NetWatch marks coverage as unknown for the sample when the source changes. Interface counters continue to record traffic throughout the change.

## Test the installed collector

1. Use a disposable desktop account with its collector socket active.
2. Close all NetWatch widgets in the test account.
3. From the repository root, stop the test account's daemon to release the collector socket.

   ```sh
   python3 plasmoid/package/contents/code/netwatchd.py stop
   ```

4. Run the test in a new systemd scope.

   ```sh
   systemd-run --user --scope --unit=app-netwatchtest-1.scope python3 collector/tests/smoke-installed.py
   ```

The test sends local TCP and UDP traffic over IPv4 and IPv6. It closes each socket before it reads the counters. It checks that the byte counts belong to the test scope.
