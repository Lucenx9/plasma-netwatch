# Plasma NetWatch

NetWatch shows live download and upload rates in your KDE Plasma 6 panel. The widget lists traffic by application and shows active and recently closed connections. You can also compare usage with your monthly data limit.

## Install the widget

NetWatch requires Linux, KDE Plasma 6, and Python 3. From the repository root, run the install command as your desktop user.

```sh
kpackagetool6 -t Plasma/Applet -i plasmoid/package
```

In Plasma, open **Add Widgets…**. Search for **NetWatch**. Add the widget to your panel. You can also enable NetWatch in **System Tray Settings**.

To update an existing installation, run this command from the repository root.

```sh
kpackagetool6 -t Plasma/Applet -u plasmoid/package
```

## Measure UDP traffic and short connections

By default, a Python daemon reads network interface totals and uses TCP socket counters to estimate traffic by application. The optional Linux collector counts IP bytes for recognized desktop application groups. These counts include UDP traffic, such as QUIC, and traffic from connections that close between samples.

1. Follow the [collector installation guide](collector/README.md) to install the collector with administrator privileges.
2. Enable the collector's systemd socket for your desktop user as described in the guide.
3. In the NetWatch settings, open **Monitoring**.
4. Under **Attribute traffic**, select **Per application**.

The daemon connects to the collector automatically. If the collector is unavailable, the daemon uses TCP socket counters. To see which source is active, move the pointer over the status text in the popup.

## Repository layout

| Directory | Contents |
| --- | --- |
| [plasmoid/](plasmoid/README.md) | The installable widget in `package/`, its QML views, the Python daemon, and tests. The daemon stores traffic history in SQLite. |
| [collector/](collector/) | The optional Rust collector, its eBPF accounting code, and systemd units. |
| [docs/design/](docs/design/) | The original HTML design prototypes and their assets. |
| [docs/design/chats/](docs/design/chats/) | The design conversation that accompanied the prototypes. |

## License

NetWatch uses the [GNU General Public License](LICENSE), version 2 or any later version.
