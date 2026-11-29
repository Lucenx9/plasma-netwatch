# Plasma NetWatch

A KDE Plasma 6 widget for network monitoring: live download/upload rates, per-application usage, active and recently closed connections, and traffic history with an optional monthly data limit.

The widget follows the [NetWatch v2 design](../docs/design/Plasma%20NetWatch%20v2.dc.html).

| Design | Implementation |
|---|---|
| 2a: panel modes A–E plus paused/limited/unavailable states | `CompactRepresentation.qml` |
| 2b: main popup, 1b header over 1c tabs | `FullRepresentation.qml`, `OverviewPage.qml` |
| 2c: per-app detail, known and unknown process | `AppDetailPage.qml` (from `AppsPage.qml`) |
| 2d: expandable connections, recently closed | `ConnectionsPage.qml` |
| 2e: history Day/Week/Month/Year, data limit | `HistoryPage.qml`, `BarChart.qml` |
| 2f: unavailable and limited-coverage states | `UnavailablePage.qml`, `LimitedBanner.qml` |
| 2g: configuration dialog | `ConfigAppearance.qml`, `ConfigHistory.qml`, `ConfigMonitoring.qml` |
| 2h: Advanced view (from 1d) | `AdvancedView.qml` |

Everything uses Plasma, Kirigami and Breeze theme components and icon names, so it follows the user's colour scheme, accent colour, fonts and icon theme. No icons are bundled.

## Install

Requires Plasma 6 and `python3` (standard library only). For UDP and short-lived connections, see the [optional Linux IP collector](../collector/README.md).

```sh
kpackagetool6 -t Plasma/Applet -i plasmoid/package     # first install
kpackagetool6 -t Plasma/Applet -u plasmoid/package     # update
```

Then add **NetWatch** from *Add Widgets…*, or turn it on in *System Tray Settings*. To try it in a window:

```sh
plasmoidviewer -a plasmoid/package
```

## How it works

```
 panel / popup (QML)  ──ensure──▶  netwatchd.py (per-user daemon, no root)
        ▲                                │  /proc/net/dev        interface counters
        │ cat live.json (every tick)     │  NETLINK_SOCK_DIAG    all TCP/UDP sockets + tcp_info byte counts
        │ cat history.json (30 s)        │  /proc/<pid>/fd       socket → process (own session)
        └────────────────────────────────┤  /proc/<pid>/cgroup   systemd app scope → .desktop entry
                                         ▼
          $XDG_RUNTIME_DIR/netwatch/{live,history}.json   (tmpfs)
          $XDG_DATA_HOME/netwatch/history.sqlite          (history)
```

* The widget starts `contents/code/netwatchd.py ensure --config '{…}'` through the Plasma5Support executable engine. One daemon serves all NetWatch widgets for a user. The first widget supplies the initial monitoring settings. When you change monitoring settings in any widget, they apply to the shared daemon. Each widget keeps its display settings. The daemon stops 15 minutes after the last widget stops checking in.
* Each interval (1 s by default) the daemon writes `live.json`. The widget reads it with `cat`, which is cheap, instead of starting Python every second.
* Applications are found from systemd app scopes, which Plasma creates for every launched app, including Flatpaks. Failing that, they are matched by executable name against `.desktop` files. Anything else is an *unknown process*, shown by executable name. Interpreted scripts are named after the script, for example `python3 (backup-sync.py)`.
* History is saved once a minute. Per-minute rows are rolled up into hourly totals after 48 h (configurable), and hourly into daily after about 60 days. Data older than the retention period is deleted. Per-app daily totals are stored only when *Track per application* is on. Remote hosts are written to disk only when *Store remote hosts in history* is on.

### Coverage and its limits

With the default, unprivileged socket backend, some traffic cannot be credited to an application:

* **UDP and QUIC** sockets have no per-socket byte counters. Their connections are listed, but their bytes count as unattributed.
* **Other users' and system services'** sockets are listed without a process.
* **Connections that open and close between two samples** are seen only in the interface totals.

If excluded interfaces carry traffic at the same time as monitored applications, NetWatch cannot calculate a reliable coverage percentage. It shows a warning and omits the percentage.

Whatever can't be attributed appears as **Unattributed traffic**. If less than 80 % of traffic is attributed over the last 30 samples, the widget shows the *Limited monitoring coverage* state (warning badge in the panel, banner in the popup). When enabled, the optional collector supplies IP byte counts for recognized application scopes, including UDP/QUIC and sockets that close between samples. Individual connection rows still use socket diagnostics.

### States

* **Paused** (pause button, middle-click on the panel, or the context menu): the display freezes while the daemon keeps recording history.
* **Unavailable**: no fresh snapshot for 5 intervals. The popup offers *Restart Service* and a *Details* view with the daemon log.
* **Data limit**: when usage in the current billing cycle reaches the warning threshold, a notification is sent once per cycle and the widget asks for attention.

## Development

```sh
python3 -m unittest discover plasmoid/tests          # daemon tests
./plasmoid/tests/smoke-plasma.sh                      # native desktop and panel smoke test
python3 plasmoid/package/contents/code/netwatchd.py status
```

`netwatchd.py` also accepts `restart`, `stop` and `clear-history`.

The native smoke test requires Plasma 6, `plasmoidviewer`, Xvfb, and D-Bus. It loads the applet in a temporary profile and checks both representations for QML errors.
