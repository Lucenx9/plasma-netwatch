# Plasma NetWatch widget

NetWatch shows live download and upload rates in KDE Plasma 6. The popup shows traffic by application, active and recently closed connections, traffic history, and an optional monthly data limit.

The widget uses Plasma and Kirigami controls. It uses icon names from the theme. The controls follow your colour scheme, accent colour, fonts, and icon theme.

## Install and open the widget

The widget requires Linux, Plasma 6, and Python 3. The Python daemon uses only the standard library. Follow the [widget installation instructions](../README.md#install-the-widget) to install or update NetWatch.

To open the widget in a separate window, run this command from the repository root.

```sh
plasmoidviewer -a plasmoid/package
```

## How the widget receives data

NetWatch uses one daemon per user. The widget starts the daemon through the Plasma5Support executable engine. The first widget supplies the initial monitoring settings. A change to the monitoring settings in one widget applies to all widgets for that user. Each widget keeps its own appearance settings.

The daemon writes a live snapshot once per sampling interval. The default interval is one second. The widget uses `cat` to read the live snapshot each interval. It reads the history snapshot when the live snapshot reports an update and every 30 seconds as a fallback. The daemon stops 15 minutes after the last widget heartbeat.

| Path | Contents |
| --- | --- |
| `$XDG_RUNTIME_DIR/netwatch/live.json` | Current rates, applications, and connections |
| `$XDG_RUNTIME_DIR/netwatch/history.json` | Traffic totals, charts, and data limit status |
| `$XDG_DATA_HOME/netwatch/history.sqlite` | Traffic history on disk |

### Traffic sources

- The daemon reads interface counters from `/proc/net/dev`.
- Linux socket diagnostics (`NETLINK_SOCK_DIAG`) provide TCP and UDP socket information. TCP sockets also provide byte counters.
- The daemon uses `/proc/<pid>/fd` to match sockets to processes it can inspect.
- The daemon uses `/proc/<pid>/cgroup` to match a systemd application scope to a desktop entry. This also works for Flatpak applications.

If the scope does not identify an application, the daemon tries the executable name. The monitoring settings control whether NetWatch lists, groups, or hides unknown processes. NetWatch can include the script name for interpreted programs, for example `python3 (backup-sync.py)`.

### Coverage

Coverage is the share of monitored traffic that NetWatch can attribute to applications. With the default socket counters, these limits apply:

- Linux does not provide byte counts for individual UDP sockets. NetWatch can list connected UDP sockets, including those it identifies as possible QUIC traffic.
- NetWatch can list sockets from other users and system processes even when it cannot identify their owners.
- If a connection opens and closes between samples, only the interface counters record its traffic.

The [optional Linux collector](../collector/README.md) counts IP bytes for recognized application scopes. These totals include UDP, QUIC, and connections that close between samples. The individual connection rows still use socket diagnostics.

NetWatch lists the remaining traffic as **Unattributed traffic**. In **Per application** mode, the **Applications** tab shows the share of traffic matched to apps when coverage over the last 30 samples falls below 80%. NetWatch treats totals below 200 KiB over that window as full coverage when it can calculate coverage.

Open the coverage details in **Applications** to see why NetWatch cannot identify some traffic. If NetWatch uses TCP socket counters, the details also tell you about the optional IP collector. To check the collector or set it up, select **Configure monitoring…**. In **Monitoring**, select **Install and enable…** if available. If NetWatch shows **Enable for this account**, the collector is already on your system. On other systems, **Open collector setup guide** opens the installation instructions.

When excluded interfaces carry traffic at the same time as attributed traffic, NetWatch omits the percentage. It also omits the percentage during a change of accounting source.

### History

The daemon saves interface traffic by minute. By default, it combines minute totals into hourly totals after 48 hours. You can change this interval. After about 62 days, the daemon combines hourly totals into daily totals. It deletes records older than the configured retention period if you set one.

For a direct PPP modem link, select its interface under **History → Count interfaces**. Leave **Virtual and VPN interfaces** off to exclude the other links. For PPPoE and PPP-based VPNs, count the underlying Ethernet or Wi-Fi interface to avoid counting the same traffic twice. NetWatch saves the selection by interface name. Check the selection if a different connection uses that name.

Enable **Track per application** to save daily totals for each application. To save remote hosts on disk, also enable **Store remote hosts in history**.

### Widget states

- **Paused.** Use the pause button, middle-click the panel widget, or select the pause action in the context menu. Live values stay on screen while the daemon continues to record history.
- **Unavailable.** After startup, the widget checks the age of the latest snapshot. The timeout is five sampling intervals or six seconds, whichever is longer. The widget requests attention when the daemon is unavailable. Select **Details** to read the daemon log. Select **Restart Service** to restart the daemon.
- **Data limit.** If notifications are active, NetWatch sends one notification per billing cycle when usage reaches the warning threshold.

## QML source files

The QML files are in [`package/contents/ui/`](package/contents/ui/).

| View | QML files |
| --- | --- |
| Panel modes and status indicators | `CompactRepresentation.qml` |
| Main popup, tabs, and overview | `FullRepresentation.qml`, `NavigationTabs.qml`, `OverviewPage.qml` |
| Details for applications and unknown processes | `AppsPage.qml`, `AppDetailPage.qml` |
| Connection details and recently closed connections | `ConnectionsPage.qml` |
| Day, week, month, and year charts and the data limit | `HistoryPage.qml`, `BarChart.qml` |
| Unavailable and limited coverage states | `UnavailablePage.qml`, `ApplicationCoverage.qml` |
| Configuration dialog | `ConfigAppearance.qml`, `ConfigHistory.qml`, `ConfigMonitoring.qml`, `ConfigUpdates.qml` |
| Advanced view | `AdvancedView.qml` |

## Development

Run these commands from the repository root.

- Run the daemon tests with `python3 -m unittest discover plasmoid/tests`.
- Run the QML tests in a Plasma session with the Qt 6 command `qmltestrunner -import plasmoid/tests/qml/imports -input plasmoid/tests/qml`. The test import supplies the applet configuration.
- Run the Plasma smoke test with `./plasmoid/tests/smoke-plasma.sh`.
- Check the daemon status with `python3 plasmoid/package/contents/code/netwatchd.py status`.

The smoke test requires Plasma 6, `plasmoidviewer`, Xvfb, and D-Bus. It opens both the desktop and panel views in a temporary profile and checks for QML errors.

The daemon also accepts the commands `restart`, `stop`, and `clear-history`. The last command deletes saved traffic history.
