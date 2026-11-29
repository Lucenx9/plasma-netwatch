# Optional Linux IP collector

NetWatch can count IPv4 and IPv6 bytes for desktop application cgroups, including
unconnected UDP, QUIC over UDP and TCP connections that close between samples.
The collector uses cgroup socket-buffer hooks on one user's systemd slice. It
counts IP bytes in both directions and exports counters by socket cgroup and
peer address. It never stores packet contents. The unprivileged Python daemon
owns app naming, filters, history and the fallback to TCP socket counters.

## Install for one user

Use a Linux system with cgroup v2, systemd and cgroup eBPF support. The collector
was tested on Linux 6.12. To build natively, install Rust and Cargo (Rust 1.87 or newer), a C toolchain, Clang with its
BPF target and the Linux UAPI and libbpf development headers (on Debian the
header packages are `linux-libc-dev` and `libbpf-dev`). From the repository root,
build as the desktop user. Use administrator privileges only for installation.

```sh
cargo build --locked --release --manifest-path collector/Cargo.toml
sudo install -Dm755 collector/target/release/netwatch-collector /usr/local/libexec/netwatch-collector
sudo install -m644 collector/netwatch-collector@.{socket,service} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now "netwatch-collector@$(id -u).socket"
```

Use the numerical UID of the intended desktop user if installing from another
account. The daemon connects automatically in **Per application** mode and
retries after 30 seconds if the socket is missing or a sample fails. Inspect
`appCollector` in `$XDG_RUNTIME_DIR/netwatch/live.json`: `cgroup` indicates
active IP accounting, `socket` indicates TCP socket accounting, and `off`
indicates interface-only mode. The popup status tooltip also identifies the active source. To disable the collector, stop and disable the
socket and stop any active service instance.

```sh
sudo systemctl disable --now "netwatch-collector@$(id -u).socket"
sudo systemctl stop "netwatch-collector@$(id -u).service"
```

## What the numbers include

* The helper attaches only while a client is using it. The socket file belongs
  to its configured UID. The service verifies the connecting UID, and the
  kernel hooks filter by socket UID. The kernel map and links are released
  when the helper exits. The helper writes no history.
* For recognized desktop and Flatpak scopes, the app totals include IP headers
  and retransmissions. The connections list still comes from socket diagnostics.
  A short connection can add to an app total without appearing in that list.
  Per-connection TCP figures can differ from IP totals. Unrecognized scopes
  retain the previous socket-based accounting. A scope which starts and vanishes
  before its name can be read may remain unattributed.
* Interface and billing totals always come from interface counters. As with the
  socket backend, app totals span interfaces. NetWatch omits the coverage
  percentage if excluded-interface traffic makes the comparison ambiguous.
  LAN and loopback filters apply to the remote address. Remote-host history
  follows the existing storage setting.
* Counters are drained once per sample. A window can contain 4,095 distinct
  cgroup/peer pairs. If more pairs arrive, the daemon uses socket accounting for
  that window. After reading the fallback TCP counters, NetWatch starts a fresh
  IP window. During handoff the two kernel samples can be a few milliseconds
  apart and use different byte definitions. NetWatch marks coverage unknown for
  that sample. Interface totals continue throughout.

## Verify the installed collector

In a disposable desktop account with its collector socket enabled, use a fresh
scope and leave NetWatch closed while the smoke test acts as its client:

```sh
systemd-run --user --scope --unit=app-netwatchtest-1.scope python3 collector/tests/smoke-installed.py
```

The test sends local IPv4 and IPv6 datagrams and TCP data. It closes each socket
before requesting its counters and checks the result against the test scope.
