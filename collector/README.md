# Optional Linux IP collector

The collector counts incoming and outgoing IPv4 and IPv6 bytes for desktop applications. It can count unconnected UDP traffic, QUIC over UDP, and TCP connections that close between samples.

Linux uses control groups (cgroups) to group processes. The collector attaches eBPF programs to one user's systemd slice, the cgroup that contains that user's processes. It reports byte counts by socket cgroup and peer IP address. It does not store packet contents. The Python daemon identifies applications, applies filters, and stores history.

## Install the collector for one user

The collector requires Linux with cgroup v2, systemd, and cgroup eBPF support. The project tested the collector on Linux 6.12.

### Get the package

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

If there is no package for your system, [build the collector from source](#build-from-source).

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

## Stop the collector

From the desktop user's account, disable the socket and stop the collector. From another account, substitute the desktop user's numeric UID in both commands.

```sh
sudo systemctl disable --now "netwatch-collector@$(id -u).socket"
sudo systemctl stop "netwatch-collector@$(id -u).service"
```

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
