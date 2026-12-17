// SPDX-License-Identifier: GPL-2.0-or-later
// Per-application detail: rates, graph, connections, top hosts today.
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras

import "Fmt.js" as Fmt

ColumnLayout {
    id: page
    required property var backend
    property string appId: ""
    signal back()
    signal showConnections(string filter, string applicationId)

    function focusBack(reason) {
        (backButton.visible ? backButton : emptyBackButton).forceActiveFocus(reason);
    }

    function restoreHiddenFocus() {
        const focused = Window.window?.activeFocusItem;
        if (!visible || !focused || focused.visible)
            return;
        for (let item = focused.parent; item; item = item.parent) {
            if (item === page) {
                focusBack(focused.focusReason ?? Qt.TabFocusReason);
                return;
            }
        }
    }

    // Keep the last known data so the page doesn't go blank when an app's
    // last connection closes while it's open.
    property var lastApp: null
    readonly property bool perApp: backend.perApp
    readonly property var liveApp: perApp ? (backend.apps.find(a => a.id === appId) || null) : null
    onPerAppChanged: if (!perApp) lastApp = null
    onLiveAppChanged: if (liveApp) lastApp = liveApp
    onAppIdChanged: lastApp = liveApp
    readonly property var app: liveApp || (lastApp && lastApp.id === appId ? lastApp : null)
    readonly property bool hasApp: app !== null
    onHasAppChanged: Qt.callLater(restoreHiddenFocus)
    readonly property bool gone: app !== null && liveApp === null

    readonly property var conns: backend.connections.filter(c => c.app === appId)
    readonly property var activeConns: conns.filter(c => !c.closedAt)
    readonly property int gutter: Kirigami.Units.smallSpacing * 3
    readonly property string units: backend.units
    readonly property var a: app || ({})
    // Rates from a closed app or a dead daemon are history, not current.
    function liveRate(v) {
        return backend.unavailable ? "—" : Fmt.rate(gone ? 0 : v, units);
    }

    spacing: 0

    PlasmaExtras.PlaceholderMessage {
        visible: !page.hasApp
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.margins: Kirigami.Units.gridUnit
        spacing: Kirigami.Units.largeSpacing
        iconName: "applications-other"
        type: PlasmaExtras.PlaceholderMessage.Type.Actionable
        text: page.perApp ? i18n("This application is no longer using the network") : i18n("Per-application monitoring is off")

        PlasmaComponents3.Button {
            id: emptyBackButton
            Layout.alignment: Qt.AlignHCenter
            text: i18n("Back to Applications")
            icon.name: mirrored ? "go-next" : "go-previous"
            onClicked: page.back()
        }
    }

    FocusScrollView {
        id: scroll
        visible: page.hasApp
        Layout.fillWidth: true
        Layout.fillHeight: true
        contentWidth: availableWidth
        PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff

        ColumnLayout {
            width: scroll.availableWidth
            spacing: Kirigami.Units.smallSpacing

            RowLayout {
                Layout.fillWidth: true
                Layout.margins: page.gutter
                Layout.bottomMargin: 0
                spacing: page.gutter
                PlasmaComponents3.ToolButton {
                    id: backButton
                    icon.name: mirrored ? "go-next" : "go-previous"
                    text: i18n("Back to Applications")
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    onClicked: page.back()
                    PlasmaComponents3.ToolTip.text: text
                    PlasmaComponents3.ToolTip.visible: hovered || visualFocus
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
                AppIcon {
                    iconName: page.a.icon || "application-x-executable"
                    Layout.preferredWidth: Kirigami.Units.iconSizes.large
                    Layout.preferredHeight: Kirigami.Units.iconSizes.large
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Kirigami.Heading {
                        Layout.fillWidth: true
                        level: 2
                        text: page.a.name || ""
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        font: Kirigami.Theme.smallFont
                        opacity: 0.75
                        elide: Text.ElideMiddle
                        textFormat: Text.PlainText
                        text: {
                            const a = page.a;
                            if (page.gone || a.idle)
                                return i18n("No open connections");
                            if (!a.procs && !a.conns)
                                return i18n("Traffic recorded between connection samples");
                            if (a.unknown && !a.group)
                                return (a.exe || a.comm) + " · " + i18n("PID %1", String(a.pid));
                            const exe = a.exe ? a.exe.split("/").pop() : a.comm;
                            return exe + " · " + i18np("%1 process", "%1 processes", a.procs) + " · "
                                 + i18np("%1 open connection", "%1 open connections", a.conns);
                        }
                    }
                }
            }

            // Unknown process: explanation and process details in one info box.
            Rectangle {
                id: infoBox
                visible: !!page.a.unknown && !page.a.group
                Layout.fillWidth: true
                Layout.leftMargin: page.gutter
                Layout.rightMargin: page.gutter
                implicitHeight: infoCol.implicitHeight + Kirigami.Units.smallSpacing * 4
                radius: Kirigami.Units.cornerRadius / 2
                readonly property color tint: Kirigami.Theme.highlightColor
                color: Qt.rgba(tint.r, tint.g, tint.b, 0.1)
                border.color: Qt.rgba(tint.r, tint.g, tint.b, 0.5)

                ColumnLayout {
                    id: infoCol
                    anchors.fill: parent
                    anchors.margins: Kirigami.Units.smallSpacing * 2
                    spacing: Kirigami.Units.smallSpacing * 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing * 2
                        Kirigami.Icon {
                            source: "dialog-information"
                            Layout.preferredWidth: Kirigami.Units.iconSizes.small
                            Layout.preferredHeight: Kirigami.Units.iconSizes.small
                            Layout.alignment: Qt.AlignTop
                        }
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: i18n("This process has no desktop entry, so it is shown by executable name.")
                            font.pointSize: Kirigami.Theme.smallFont.pointSize * 1.1
                            wrapMode: Text.Wrap
                        }
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: Kirigami.Units.largeSpacing
                        rowSpacing: 2
                        KeyLabel { text: i18n("Executable") }
                        ValueLabel { text: page.a.exe || page.a.comm || "—"; mono: true }
                        KeyLabel { text: i18n("Command") }
                        ValueLabel { text: page.a.cmd || "—"; mono: true; elide: Text.ElideRight }
                        KeyLabel { text: i18n("User") }
                        ValueLabel { text: page.a.user || "—" }
                        KeyLabel { text: i18n("Started") }
                        ValueLabel { text: page.a.started ? (new Date(page.a.started * 1000)).toLocaleString(Qt.locale(), Locale.ShortFormat) : "—" }
                    }
                }
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.leftMargin: page.gutter
                Layout.rightMargin: page.gutter
                columns: 2
                columnSpacing: page.gutter
                Stat {
                    swatchColor: page.backend.dlColor
                    label: i18n("Download")
                    value: page.liveRate(page.a.dl)
                    today: Fmt.bytes(page.a.todayRx, page.units)
                }
                Stat {
                    swatchColor: page.backend.ulColor
                    label: i18n("Upload")
                    value: page.liveRate(page.a.ul)
                    today: Fmt.bytes(page.a.todayTx, page.units)
                }
            }

            RateChart {
                Layout.fillWidth: true
                Layout.leftMargin: page.gutter
                Layout.rightMargin: page.gutter
                showLegend: false
                sampleStart: page.a.hist?.sampleStart ?? 0
                sampleEnd: page.a.hist?.sampleEnd ?? 0
                sampleOffsets: page.a.hist?.sampleOffsets ?? []
                plotHeight: Math.min(Kirigami.Units.gridUnit * 5.5, scroll.height * 0.20)
                fixedMaximum: 0
                dl: page.a.hist ? page.a.hist.dl : []
                ul: page.a.hist ? page.a.hist.ul : []
                dlColor: page.backend.dlColor
                ulColor: page.backend.ulColor
                units: page.units
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: page.gutter
                Layout.rightMargin: page.gutter
                spacing: 0

                SectionHeader {
                    title: i18n("Connections")
                    link: page.conns.length ? i18n("View all") : ""
                    onLinkActivated: page.showConnections(page.a.name, page.appId)
                    onFocusFallback: reason => page.focusBack(reason)
                    Layout.bottomMargin: Kirigami.Units.smallSpacing
                }
                SnapshotRepeater {
                    view: scroll
                    onFocusFallback: reason => page.focusBack(reason)
                    model: SnapshotListModel {
                        rows: page.visible ? page.activeConns.slice(0, 5) : null
                    }
                    PlasmaComponents3.ItemDelegate {
                        id: crow
                        required property string payload
                        readonly property var modelData: JSON.parse(payload)
                        activeFocusOnTab: true
                        Layout.fillWidth: true
                        Keys.onReturnPressed: clicked()
                        Keys.onEnterPressed: clicked()
                        onClicked: page.showConnections(modelData.host || modelData.ip, "")
                        readonly property string rateText: modelData.rx === null ? "—" : page.liveRate(modelData.dl + modelData.ul)
                        text: modelData.host || Fmt.ipPort(modelData.ip, modelData.port)
                        Accessible.description: modelData.proto + " · " + modelData.state + " · " + rateText
                        contentItem: RowLayout {
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                PlasmaComponents3.Label {
                                    Layout.fillWidth: true
                                    text: crow.modelData.host || i18n("No reverse DNS")
                                    opacity: crow.modelData.host ? 1 : 0.7
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    color: Kirigami.Theme.textColor
                                }
                                AddressLine {
                                    Layout.fillWidth: true
                                    address: Fmt.ipPort(crow.modelData.ip, crow.modelData.port)
                                    details: " · " + crow.modelData.proto + " · " + crow.modelData.state
                                }
                            }
                            RateValue {
                                units: page.units
                                value: crow.rateText
                            }
                        }
                    }
                }
                PlasmaComponents3.Label {
                    visible: page.activeConns.length === 0
                    text: i18n("No open connections")
                    opacity: 0.6
                    Layout.leftMargin: Kirigami.Units.smallSpacing
                }
            }

            ColumnLayout {
                id: hostList
                Layout.fillWidth: true
                Layout.leftMargin: page.gutter
                Layout.rightMargin: page.gutter
                Layout.bottomMargin: Kirigami.Units.smallSpacing * 2
                spacing: Kirigami.Units.smallSpacing
                visible: domains.length > 0
                readonly property var domains: page.a.domains || []
                readonly property real todayTotal: (page.a.todayRx || 0) + (page.a.todayTx || 0)

                SectionHeader { title: i18n("Top remote hosts today") }
                Repeater {
                    model: hostList.domains
                    RowLayout {
                        id: hostRow
                        required property var modelData
                        readonly property real fraction: hostList.todayTotal > 0 ? modelData[1] / hostList.todayTotal : 0
                        readonly property string amount: Fmt.bytes(modelData[1], page.units)
                        readonly property string share: i18nc("Percentage of the application's traffic today", "%1%", Math.round(fraction * 100))
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.largeSpacing
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: hostRow.modelData[0]
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            HoverHandler { id: hostHover }
                            PlasmaComponents3.ToolTip.text: text
                            PlasmaComponents3.ToolTip.visible: truncated && hostHover.hovered
                            PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                        }
                        StackedBar {
                            visible: hostList.todayTotal > 0
                            Layout.preferredWidth: Math.min(scroll.availableWidth / 5, Kirigami.Units.gridUnit * 4)
                            implicitHeight: Kirigami.Units.smallSpacing
                            dlFraction: Math.min(1, hostRow.fraction)
                            dlColor: Kirigami.Theme.textColor
                            opacity: 0.55
                        }
                        PlasmaComponents3.Label {
                            text: hostList.todayTotal > 0 ? i18n("%1 · %2", hostRow.amount, hostRow.share) : hostRow.amount
                            Accessible.name: hostList.todayTotal > 0
                                ? i18n("%1, %2 of this application's traffic today", hostRow.amount, hostRow.share) : hostRow.amount
                            font.pointSize: Kirigami.Theme.smallFont.pointSize * 1.1
                            font.features: { "tnum": 1 }
                        }
                    }
                }
            }
        }
    }

    component KeyLabel: PlasmaComponents3.Label {
        Layout.alignment: Qt.AlignRight | Qt.AlignTop
        font: Kirigami.Theme.smallFont
        opacity: 0.75
    }
    component ValueLabel: PlasmaComponents3.Label {
        property bool mono: false
        Layout.fillWidth: true
        font.family: mono ? "monospace" : Kirigami.Theme.smallFont.family
        font.pointSize: Kirigami.Theme.smallFont.pointSize
        textFormat: Text.PlainText
        elide: Text.ElideMiddle
    }
    component StatLabel: PlasmaComponents3.Label {
        Layout.fillWidth: true
        elide: Text.ElideRight
        font.weight: Font.DemiBold
    }
    component Stat: ColumnLayout {
        id: stat
        required property color swatchColor
        required property string today
        property alias label: l.text
        property alias value: v.text
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.alignment: Qt.AlignTop
        spacing: 0
        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            Swatch { color: stat.swatchColor }
            StatLabel { id: l }
        }
        LiveRate {
            id: v
            units: page.units
            scaleFactor: 1.55
            minimumRateSize: Kirigami.Theme.smallFont.pointSize
        }
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            text: i18n("Today %1", stat.today)
            font: Kirigami.Theme.smallFont
            opacity: 0.75
            elide: Text.ElideRight
        }
    }
}
