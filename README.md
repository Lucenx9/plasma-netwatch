# Plasma NetWatch

NetWatch shows live download and upload rates in your KDE Plasma 6 panel. The widget lists traffic by application and shows active and recently closed connections. You can also compare usage with your monthly data limit.

<img src="docs/media/netwatch-demo.gif" width="540" alt="NetWatch shows live rates, explains TCP socket counters, and displays traffic for Falkon, a recently closed connection, and daily totals in the weekly chart.">

The demo uses sample traffic data.

## Install the widget

NetWatch requires Linux, KDE Plasma 6, and Python 3.

Download the `.plasmoid` file from the [latest stable GitHub release](https://github.com/Lucenx9/plasma-netwatch/releases/latest).
In Plasma, open **Add Widgets… → Get New Widgets… → Install Widget From Local File…**. Select the downloaded file.

NetWatch checks GitHub once a day while the widget is running. It verifies and installs stable widget updates for your account.
Plasma loads the new widget at your next sign-in. Open **NetWatch Settings → Updates** to change this preference or check now.
The same download includes the optional collector for supported systems.

Discover manages copies from the KDE Store. Administrators can also [install system packages](release/install.md#optional-system-packages).

For a development installation, run this command from the repository root as your desktop user.

```sh
kpackagetool6 -t Plasma/Applet -i plasmoid/package
```

To show live rates on your panel, open **Add Widgets…**, search for **NetWatch**, and drag it onto the panel. If you prefer the system tray, enable **NetWatch** under **System Tray Settings → Entries**. The tray entry is off by default on a fresh installation.

To update a development installation, run this command from the repository root.

```sh
kpackagetool6 -t Plasma/Applet -u plasmoid/package
```

Updates preserve your tray settings. If an earlier version enabled NetWatch there, you can disable it under **Entries**.

## Measure UDP traffic and short connections

The Python daemon measures interface totals and uses TCP socket counters to estimate traffic by application. For per-application monitoring, we recommend the optional Linux IP collector. It also counts UDP traffic, including QUIC, and connections that close between samples in recognized application groups.

1. Open **Monitoring** in the NetWatch settings.
2. Select **Per application** and apply the change.
3. Under **Optional IP collector**, select **Install and enable…**. Approve the system prompts. When a widget update includes a newer collector, select **Install collector update…** here.
4. **Current source** shows **Linux IP collector** once NetWatch receives IP samples. NetWatch uses TCP socket counters while the collector is unavailable.

**Disable for this account** stops collection for your desktop user. **Uninstall collector…** removes the system package for all users. Both keep traffic history. Removing a widget from the panel only removes that widget. [Collector setup and cleanup](collector/README.md#install-the-collector-for-one-user)

[Maintainer instructions for a stable release](release/README.md)

## Repository layout

| Directory | Contents |
| --- | --- |
| [plasmoid/](plasmoid/README.md) | The installable widget in `package/`, its QML views, the Python daemon, and tests. The daemon stores traffic history in SQLite. |
| [collector/](collector/) | The optional Rust collector, its eBPF accounting code, and systemd units. |

## License

NetWatch uses the [GNU General Public License](LICENSE), version 2 or any later version.
