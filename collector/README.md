# Optional Linux IP collector

The collector counts incoming and outgoing IPv4 and IPv6 bytes for desktop applications. It can count unconnected UDP traffic, QUIC over UDP, and TCP connections that close between samples.

Linux uses control groups (cgroups) to group processes. The collector attaches eBPF programs to one user's systemd slice, the cgroup that contains that user's processes. It reports byte counts by socket cgroup and peer IP address. It does not store packet contents. The Python daemon identifies applications, applies filters, and stores history.

## Install the collector for one user

The collector requires Linux with cgroup v2, systemd, and cgroup eBPF support. The project tested the collector on Linux 6.12.

Install these tools on the system where you will run the collector:

- Rust 1.87 or later and Cargo
- A C toolchain and Clang with the BPF target
- Linux UAPI headers and libbpf development headers. On Debian, the packages are `linux-libc-dev` and `libbpf-dev`.

1. Open a shell in the repository root as the desktop user.
2. Build the collector.

   ```sh
   cargo build --locked --release --manifest-path collector/Cargo.toml
   ```

3. Install the collector and the systemd units with administrator privileges.

   ```sh
   sudo install -Dm755 collector/target/release/netwatch-collector /usr/local/libexec/netwatch-collector
   sudo install -m644 collector/netwatch-collector@.socket collector/netwatch-collector@.service /etc/systemd/system/
   sudo systemctl daemon-reload
   ```

4. Enable the socket for the desktop user. If you use another account, replace `$(id -u)` with the desktop user's numeric user ID (UID).

   ```sh
   sudo systemctl enable --now "netwatch-collector@$(id -u).socket"
   ```

5. In the NetWatch monitoring settings, select **Per application**.

## Check the active source

The daemon connects to the collector automatically. If the socket is missing or the connection fails, the daemon tries again after 30 seconds. Move the pointer over the status text in the popup to see the active source.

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
