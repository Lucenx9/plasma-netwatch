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
    // A closed Plasma popup can keep its representation item visible in a hidden window.
    readonly property bool showing: visible && (Window.window?.visible ?? false)

    // overview | apps | app | conns | history
    property string view: "overview"
    property string appId: ""
    readonly property bool preferAdvanced: Plasmoid.configuration.advancedView
    readonly property bool advanced: preferAdvanced && !temporaryCompact
    property bool temporaryCompact: false
    property Item advancedReturnFocus: null
    readonly property var net: backend.live && backend.live.network ? backend.live.network : ({})

    Layout.minimumWidth: preferAdvanced ? Kirigami.Units.gridUnit * 48 : Math.max(Kirigami.Units.gridUnit * 20,
        Math.min(Kirigami.Units.gridUnit * 32, tabs.naturalWidth + tabs.leftPadding + tabs.rightPadding
            + 2 * Kirigami.Units.smallSpacing))
    Layout.preferredWidth: Math.max(Layout.minimumWidth, Kirigami.Units.gridUnit * (preferAdvanced ? 54 : 23.5))
    Layout.minimumHeight: Kirigami.Units.gridUnit * 24
    Layout.preferredHeight: Kirigami.Units.gridUnit * 33.5

    function openApp(id) {
        const focused = Window.window?.activeFocusItem;
        const reason = focused?.focusReason ?? Qt.OtherFocusReason;
        if (advanced) {
            advancedReturnFocus = focused ?? null;
            temporaryCompact = true;
        }
        appId = id;
        view = "app";
        appDetail.focusBack(reason);
    }

    function focusCurrentTab(reason) {
        tabs.itemAt(tabs.currentIndex).forceActiveFocus(reason);
    }

    function restoreHiddenFocus() {
        const focused = Window.window?.activeFocusItem;
        if (!showing || !focused || (focused.visible && focused.enabled))
            return;
        let owner = focused.parent;
        while (owner && owner !== full)
            owner = owner.parent;
        if (owner !== full)
            return;
        const reason = focused.focusReason ?? Qt.TabFocusReason;
        if (backend.unavailable)
            unavailablePage.focusRestart(reason);
        else if (!backend.available)
            modeButton.forceActiveFocus(reason);
        else if (advanced && backend.perApp)
            advSearch.forceActiveFocus(reason);
        else if (advanced)
            advancedPage.focusMonitoringSettings(reason);
        else if (view === "app")
            appDetail.focusBack(reason);
        else if (!backend.perApp && view === "apps")
            appsPage.focusMonitoringSettings(reason);
        else if (!backend.perApp && view === "conns")
            connectionsPage.focusSearch(reason);
        else
            focusCurrentTab(reason);
    }

    Connections {
        target: full.backend
        function onAvailableChanged() { Qt.callLater(full.restoreHiddenFocus); }
        function onUnavailableChanged() { Qt.callLater(full.restoreHiddenFocus); }
        function onPerAppChanged() { Qt.callLater(full.restoreHiddenFocus); }
    }

    function backToApps(reason = Window.window?.activeFocusItem?.focusReason ?? Qt.OtherFocusReason) {
        view = "apps";
        if (temporaryCompact && preferAdvanced) {
            const previousFocus = advancedReturnFocus;
            endTemporaryCompact();
            const target = previousFocus?.visible && previousFocus.enabled ? previousFocus : modeButton;
            target.forceActiveFocus(reason);
            return;
        }
        if (!appsPage.focusApp(appId, reason))
            focusCurrentTab(reason);
    }

    function endTemporaryCompact() {
        if (temporaryCompact && view === "app")
            view = "apps";
        temporaryCompact = false;
        advancedReturnFocus = null;
    }

    onShowingChanged: if (!showing && temporaryCompact) endTemporaryCompact()

    function showApplications() {
        const reason = Window.window?.activeFocusItem?.focusReason ?? Qt.OtherFocusReason;
        if (temporaryCompact) {
            backToApps(reason);
            return;
        }
        view = "apps";
        const first = appsPage.apps.find(app => !app.unattributed);
        if (!first || !appsPage.focusApp(first.id, reason))
            focusCurrentTab(reason);
    }

    function showConnections(filter, applicationId = "") {
        connectionsPage.setFilter(filter, applicationId);
        view = "conns";
    }

    function configure() {
        Plasmoid.internalAction("configure").trigger();
    }

    function netIcon() {
        if (backend.waitingForSample)
            return Qt.resolvedUrl("../icons/netwatch-symbolic.svg");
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

    readonly property string netTitle: backend.waitingForSample ? i18n("NetWatch")
        : net.name || (net.iface ? kindLabel(net.kind) : i18n("Not connected"))
    readonly property string netSubtitle: {
        if (backend.waitingForSample)
            return "";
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
        if (event.key === Qt.Key_Escape && view === "app" && appDetail.visible) {
            backToApps(Qt.BacktabFocusReason);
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
                    isMask: full.backend.waitingForSample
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
                        visible: text.length > 0
                        font: Kirigami.Theme.smallFont
                        opacity: 0.75
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                }

                PlasmaExtras.SearchField {
                    id: advSearch
                    objectName: "advancedSearch"
                    visible: full.advanced && full.backend.available && full.backend.perApp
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
                    objectName: "advancedHeaderRates"
                    visible: full.advanced && full.backend.available
                    spacing: Kirigami.Units.largeSpacing
                    Layout.rightMargin: Kirigami.Units.smallSpacing
                    RateValue {
                        units: full.backend.units
                        value: Fmt.rate(full.backend.dl, units)
                        direction: "↓"
                        directionColor: full.backend.dlColor
                        pointSize: Kirigami.Theme.defaultFont.pointSize
                    }
                    RateValue {
                        units: full.backend.units
                        value: Fmt.rate(full.backend.ul, units)
                        direction: "↑"
                        directionColor: full.backend.ulColor
                        pointSize: Kirigami.Theme.defaultFont.pointSize
                    }
                }

                PlasmaComponents3.ToolButton {
                    icon.name: full.backend.paused ? "media-playback-start" : "media-playback-pause"
                    enabled: full.backend.canTogglePause
                    onClicked: full.backend.togglePause()
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: full.backend.paused ? i18n("Resume updates") : i18n("Pause updates")
                    PlasmaComponents3.ToolTip.text: text
                    PlasmaComponents3.ToolTip.visible: hovered || visualFocus
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
                PlasmaComponents3.ToolButton {
                    id: modeButton
                    icon.name: "view-statistics"
                    checkable: true
                    checked: full.advanced
                    onClicked: {
                        Plasmoid.configuration.advancedView = !full.advanced;
                        full.endTemporaryCompact();
                        checked = Qt.binding(() => full.advanced);
                    }
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: full.advanced ? i18n("Compact view") : i18n("Advanced view")
                    PlasmaComponents3.ToolTip.text: text
                    PlasmaComponents3.ToolTip.visible: hovered || visualFocus
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
                PlasmaComponents3.ToolButton {
                    icon.name: "configure"
                    onClicked: full.configure()
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: Plasmoid.internalAction("configure").text
                    PlasmaComponents3.ToolTip.text: text
                    PlasmaComponents3.ToolTip.visible: hovered || visualFocus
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
                    PlasmaComponents3.ToolTip.visible: hovered || visualFocus
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
            }

            NavigationTabs {
                id: tabs
                hasConnectionFilter: connectionsPage.filter !== ""
                view: full.view
                enabled: full.backend.available
                visible: !full.advanced
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing
                onNavigate: destination => {
                    if (destination === "apps" && full.temporaryCompact)
                        full.backToApps();
                    else if (destination === "conns")
                        full.showConnections("");
                    else
                        full.view = destination;
                }
            }
        }
    }

    // ---- body -------------------------------------------------------------
    contentItem: Item {
        clip: true
        UnavailablePage {
            id: unavailablePage
            objectName: "unavailablePage"
            anchors.fill: parent
            visible: full.backend.unavailable
            backend: full.backend
        }

        ColumnLayout {
            anchors.centerIn: parent
            width: Math.max(0, parent.width - 2 * Kirigami.Units.gridUnit)
            visible: full.backend.waitingForSample

            PlasmaComponents3.BusyIndicator {
                Layout.alignment: Qt.AlignHCenter
                running: visible
                Accessible.ignored: true
            }
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: i18n("Waiting for the first traffic sample…")
            }
        }

        AdvancedView {
            id: advancedPage
            anchors.fill: parent
            visible: full.advanced && full.backend.available
            updating: full.showing && visible
            backend: full.backend
            search: advSearch.text
            onOpenApp: id => full.openApp(id)
            onConfigure: full.configure()
        }

        StackLayout {
            anchors.fill: parent
            visible: !full.advanced && full.backend.available
            currentIndex: ["overview", "apps", "app", "conns", "history"].indexOf(full.view)

            OverviewPage {
                backend: full.backend
                onOpenApp: id => full.openApp(id)
                onShowApps: full.showApplications()
                onConfigure: full.configure()
                onRestoreTabFocus: reason => full.focusCurrentTab(reason)
            }
            AppsPage {
                id: appsPage
                backend: full.backend
                onOpenApp: id => full.openApp(id)
                onConfigure: full.configure()
            }
            AppDetailPage {
                id: appDetail
                backend: full.backend
                appId: full.appId
                onBack: full.backToApps()
                onShowConnections: (filter, applicationId) => {
                    const reason = Window.window?.activeFocusItem?.focusReason ?? Qt.OtherFocusReason;
                    full.showConnections(filter, applicationId);
                    connectionsPage.focusSearch(reason);
                }
            }
            ConnectionsPage {
                id: connectionsPage
                objectName: "connectionsPage"
                updating: full.showing && visible
                backend: full.backend
                onOpenApp: id => full.openApp(id)
                onConfigure: full.configure()
            }
            HistoryPage {
                backend: full.backend
                active: full.showing && visible
                onConfigure: full.configure()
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
                objectName: "popupStatus"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                font: Kirigami.Theme.smallFont
                opacity: 0.75
                elide: Text.ElideRight
                readonly property string shortStatus: {
                    const b = full.backend;
                    if (b.unavailable || !b.live || !b.perApp)
                        return detail;
                    if (b.paused)
                        return i18n("Updates paused");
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
                    if (!b.live || b.waitingForSample)
                        return "";
                    if (!b.perApp)
                        return b.paused ? i18n("Updates paused") : i18n("Interface totals only");
                    if (b.paused)
                        return i18np("Updates paused · %1 active connection", "Updates paused · %1 active connections", b.activeConnectionCount);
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

}
