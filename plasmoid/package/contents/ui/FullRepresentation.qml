// SPDX-License-Identifier: GPL-2.0-or-later
// Popup: header (network + actions), tabs Overview / Applications /
// Connections / History, and the optional wide Advanced view.

import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

import "Fmt.js" as Fmt

PlasmaExtras.Representation {
    id: full

    required property var backend
    required property var plasmoidItem

    // overview | apps | app | conns | history
    property string view: "overview"
    property string appId: ""
    property string connFilter: ""
    readonly property bool advanced: Plasmoid.configuration.advancedView
    readonly property var net: backend.live && backend.live.network ? backend.live.network : ({})

    Layout.minimumWidth: Kirigami.Units.gridUnit * (advanced ? 48 : 20)
    Layout.preferredWidth: Kirigami.Units.gridUnit * (advanced ? 54 : 23.5)
    Layout.minimumHeight: Kirigami.Units.gridUnit * 24
    Layout.preferredHeight: Kirigami.Units.gridUnit * 33.5

    function openApp(id) {
        appId = id;
        view = "app";
        if (advanced)
            Plasmoid.configuration.advancedView = false;
    }

    function showConnections(filter) {
        connFilter = filter || "";
        view = "conns";
    }

    function configure() {
        Plasmoid.internalAction("configure").trigger();
    }

    function netIcon() {
        if (backend.unavailable)
            return "network-disconnect";
        switch (net.kind) {
        case "wifi": return "network-wireless";
        case "mobile": return "network-mobile";
        case "vpn": return "network-vpn";
        case "ethernet": return "network-wired";
        default: return net.iface ? "network-wired" : "network-disconnect";
        }
    }

    function kindLabel(kind) {
        switch (kind) {
        case "wifi": return i18n("Wi-Fi");
        case "mobile": return i18n("Mobile broadband");
        case "vpn": return i18n("VPN");
        case "ethernet": return i18n("Ethernet");
        case "virtual": return i18n("Virtual");
        default: return i18n("Network");
        }
    }

    readonly property string netTitle: net.name || (net.iface ? kindLabel(net.kind) : i18n("Not connected"))
    readonly property string netSubtitle: {
        const parts = [];
        if (net.iface) {
            if (net.name)
                parts.push(kindLabel(net.kind));
            parts.push(net.iface);
        }
        if (backend.unavailable)
            parts.push(i18n("not monitoring"));
        else if (backend.paused)
            parts.push(i18n("updates paused"));
        else if (net.ip)
            parts.push(net.ip);
        return parts.join(" · ");
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Escape && view === "app") {
            view = "apps";
            event.accepted = true;
        }
    }

    // ---- header -----------------------------------------------------------
    header: PlasmaExtras.PlasmoidHeading {
        contentItem: ColumnLayout {
            spacing: 0

            RowLayout {
                Layout.fillWidth: true
                Layout.margins: Kirigami.Units.smallSpacing
                spacing: Kirigami.Units.smallSpacing * 2

                Kirigami.Icon {
                    source: full.netIcon()
                    Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                    Layout.leftMargin: Kirigami.Units.smallSpacing
                }
                ColumnLayout {
                    spacing: 0
                    Layout.fillWidth: !full.advanced
                    Layout.minimumWidth: full.advanced ? Kirigami.Units.gridUnit * 8 : 0
                    Layout.preferredWidth: full.advanced ? Kirigami.Units.gridUnit * 10.5 : -1
                    Layout.maximumWidth: full.advanced ? Kirigami.Units.gridUnit * 12 : Number.POSITIVE_INFINITY
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        text: full.netTitle
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        text: full.netSubtitle
                        font: Kirigami.Theme.smallFont
                        opacity: 0.75
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                }

                PlasmaExtras.SearchField {
                    id: advSearch
                    visible: full.advanced && !full.backend.unavailable && full.backend.perApp
                    Layout.fillWidth: true
                    Layout.minimumWidth: Kirigami.Units.gridUnit * 8
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 14
                    Layout.maximumWidth: Kirigami.Units.gridUnit * 18
                    placeholderText: i18n("Search apps, domains, IPs…")
                }
                Item {
                    visible: full.advanced
                    Layout.fillWidth: true
                }
                RowLayout {
                    visible: full.advanced && !full.backend.unavailable
                    spacing: Kirigami.Units.largeSpacing
                    Layout.rightMargin: Kirigami.Units.smallSpacing
                    ArrowRate { arrow: "↓"; arrowColor: full.backend.dlColor; text: Fmt.rate(full.backend.dl, full.backend.units) }
                    ArrowRate { arrow: "↑"; arrowColor: full.backend.ulColor; text: Fmt.rate(full.backend.ul, full.backend.units) }
                }

                PlasmaComponents3.ToolButton {
                    icon.name: "media-playback-pause"
                    checkable: true
                    checked: full.backend.paused
                    enabled: !full.backend.unavailable
                    onClicked: {
                        full.backend.togglePause();
                        checked = Qt.binding(() => full.backend.paused);
                    }
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: full.backend.paused ? i18n("Resume updates") : i18n("Pause updates")
                    PlasmaComponents3.ToolTip.text: text
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
                PlasmaComponents3.ToolButton {
                    icon.name: "view-statistics"
                    checkable: true
                    checked: full.advanced
                    onClicked: {
                        Plasmoid.configuration.advancedView = !full.advanced;
                        checked = Qt.binding(() => full.advanced);
                    }
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: full.advanced ? i18n("Compact view") : i18n("Advanced view")
                    PlasmaComponents3.ToolTip.text: text
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
                PlasmaComponents3.ToolButton {
                    icon.name: "configure"
                    onClicked: full.configure()
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: Plasmoid.internalAction("configure").text
                    PlasmaComponents3.ToolTip.text: text
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
                PlasmaComponents3.ToolButton {
                    icon.name: "window-pin"
                    checkable: true
                    checked: !full.plasmoidItem.hideOnWindowDeactivate
                    onToggled: {
                        full.plasmoidItem.hideOnWindowDeactivate = !checked;
                        checked = Qt.binding(() => !full.plasmoidItem.hideOnWindowDeactivate);
                    }
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: i18n("Keep open")
                    PlasmaComponents3.ToolTip.text: text
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
            }

            PlasmaComponents3.TabBar {
                id: tabs
                enabled: full.backend.available
                visible: !full.advanced
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing
                position: PlasmaComponents3.TabBar.Header
                currentIndex: ["overview", "apps", "conns", "history"].indexOf(full.view === "app" ? "apps" : full.view)

                // Distribute spare width after each translated label has its space.
                readonly property real sparePerTab: Math.max(0, (availableWidth - overviewTab.implicitWidth
                    - appsTab.implicitWidth - connsTab.implicitWidth - historyTab.implicitWidth) / 4)
                PageTab { id: overviewTab; text: i18n("Overview"); onClicked: full.view = "overview" }
                PageTab { id: appsTab; text: i18n("Applications"); onClicked: full.view = "apps" }
                PageTab { id: connsTab; text: i18n("Connections"); onClicked: full.showConnections("") }
                PageTab { id: historyTab; text: i18n("History"); onClicked: full.view = "history" }
            }
        }
    }

    // ---- body -------------------------------------------------------------
    contentItem: Item {
        clip: true
        UnavailablePage {
            anchors.fill: parent
            visible: full.backend.unavailable
            backend: full.backend
        }

        PlasmaComponents3.BusyIndicator {
            anchors.centerIn: parent
            visible: full.backend.starting && !full.backend.available
            running: visible
        }

        AdvancedView {
            anchors.fill: parent
            visible: full.advanced && full.backend.available
            updating: full.plasmoidItem.expanded && visible
            backend: full.backend
            search: advSearch.text
            onOpenApp: id => full.openApp(id)
            onConfigure: full.configure()
        }

        ColumnLayout {
            anchors.fill: parent
            visible: !full.advanced && full.backend.available
            spacing: 0

            LimitedBanner {
                Layout.fillWidth: true
                Layout.margins: Kirigami.Units.smallSpacing * 3
                Layout.bottomMargin: 0
                backend: full.backend
                visible: full.backend.limited && (full.view === "apps" || full.view === "conns")
                onConfigure: full.configure()
            }

            StackLayout {
                Layout.minimumHeight: 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: ["overview", "apps", "app", "conns", "history"].indexOf(full.view)

                OverviewPage {
                    backend: full.backend
                    onOpenApp: id => full.openApp(id)
                    onShowApps: full.view = "apps"
                    onConfigure: full.configure()
                }
                AppsPage {
                    backend: full.backend
                    onOpenApp: id => full.openApp(id)
                }
                AppDetailPage {
                    backend: full.backend
                    appId: full.appId
                    onBack: full.view = "apps"
                    onShowConnections: filter => full.showConnections(filter)
                }
                ConnectionsPage {
                    objectName: "connectionsPage"
                    updating: full.plasmoidItem.expanded && visible
                    backend: full.backend
                    filter: full.connFilter
                    onFilterEdited: text => full.connFilter = text
                    onOpenApp: id => full.openApp(id)
                }
                HistoryPage {
                    backend: full.backend
                    active: full.view === "history" && full.plasmoidItem.expanded
                    onConfigure: full.configure()
                }
            }
        }
    }

    // ---- footer -----------------------------------------------------------
    footer: PlasmaExtras.PlasmoidHeading {
        position: PlasmaComponents3.ToolBar.Footer
        visible: !full.advanced || full.backend.unavailable
        leftPadding: Kirigami.Units.smallSpacing * 3
        rightPadding: Kirigami.Units.smallSpacing * 2
        contentItem: RowLayout {
            PlasmaComponents3.Label {
                id: statusLabel
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                font: Kirigami.Theme.smallFont
                opacity: 0.75
                elide: Text.ElideRight
                readonly property bool showCoverage: full.backend.limited && (full.view === "app" || full.view === "history")
                readonly property string shortStatus: {
                    const b = full.backend;
                    if (b.unavailable || !b.live)
                        return detail;
                    if (b.paused)
                        return i18n("Updates paused");
                    if (showCoverage)
                        return b.live.coverage == null ? i18n("Limited coverage")
                             : i18n("%1% coverage", Math.round(b.live.coverage * 100));
                    return i18np("%1 active connection", "%1 active connections", b.activeConnectionCount);
                }
                FontMetrics { id: footerMetrics; font: statusLabel.font }
                text: footerMetrics.advanceWidth(detail) <= width ? detail : shortStatus
                readonly property string statusDescription: {
                    if (full.backend.unavailable)
                        return detail;
                    const source = full.backend.live?.appCollector;
                    if (source === "cgroup")
                        return detail + "\n" + i18n("Application usage includes IP counters from the Linux collector.");
                    if (source === "socket")
                        return detail + "\n" + i18n("Application usage comes from TCP socket counters.");
                    return detail;
                }
                Accessible.description: statusDescription
                HoverHandler { id: statusHover }
                PlasmaComponents3.ToolTip.text: statusDescription
                PlasmaComponents3.ToolTip.visible: statusHover.hovered && text !== statusDescription
                PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                readonly property string detail: {
                    const b = full.backend;
                    if (b.unavailable) {
                        const t = b._latest ? (new Date(b._latest.ts * 1000)).toLocaleTimeString(Qt.locale(), Locale.ShortFormat) : "";
                        return t ? i18n("Last update %1", t) : i18n("No recent traffic sample");
                    }
                    if (!b.live)
                        return i18n("Starting…");
                    if (b.paused)
                        return i18np("Updates paused · %1 active connection", "Updates paused · %1 active connections", b.activeConnectionCount);
                    if (showCoverage && b.live.coverage == null)
                        return i18n("Limited monitoring coverage");
                    if (showCoverage)
                        return i18n("Partial coverage · %1% of traffic attributed", Math.round(b.live.coverage * 100));
                    return i18np("%1 active connection · since %2", "%1 active connections · since %2", b.activeConnectionCount,
                                (new Date(b.live.monitoringSince * 1000)).toLocaleTimeString(Qt.locale(), Locale.ShortFormat));
                }
            }
            PlasmaComponents3.Button {
                icon.name: "utilities-system-monitor"
                text: i18n("System Monitor")
                onClicked: full.backend.launch("plasma-systemmonitor")
            }
        }
    }

    component PageTab: PlasmaComponents3.TabButton {
        width: implicitWidth + tabs.sparePerTab
    }

    component ArrowRate: RowLayout {
        property string arrow
        property color arrowColor
        property alias text: lbl.text
        spacing: Kirigami.Units.smallSpacing
        PlasmaComponents3.Label { text: parent.arrow; color: parent.arrowColor; font.bold: true }
        PlasmaComponents3.Label { id: lbl; font.features: { "tnum": 1 } }
    }
}
