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
    signal showConnections(string filter)

    // Keep the last known data so the page doesn't go blank when an app's
    // last connection closes while it's open.
    property var lastApp: null
    readonly property var liveApp: backend.apps.find(a => a.id === appId) || null
    onLiveAppChanged: if (liveApp) lastApp = liveApp
    onAppIdChanged: lastApp = liveApp
    readonly property var app: liveApp || (lastApp && lastApp.id === appId ? lastApp : null)
    readonly property bool gone: app !== null && liveApp === null

    readonly property var conns: backend.connections.filter(c => c.app === appId)
    readonly property var activeConns: conns.filter(c => !c.closedAt)
    readonly property string units: backend.units
    readonly property var a: app || ({})
    // Rates from a closed app or a dead daemon are history, not current.
    function liveRate(v) {
        return backend.unavailable ? "—" : Fmt.rate(gone ? 0 : v, units);
    }

    spacing: 0

    RowLayout {
        Layout.fillWidth: true
        Layout.margins: Kirigami.Units.smallSpacing
        PlasmaComponents3.ToolButton {
            icon.name: "go-previous"
            text: i18n("Applications")
            onClicked: page.back()
        }
    }
    Kirigami.Separator { Layout.fillWidth: true }

    PlasmaExtras.PlaceholderMessage {
        visible: page.app === null
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.margins: Kirigami.Units.gridUnit
        iconName: "application-x-executable"
        text: i18n("This application is no longer using the network")
    }

    PlasmaComponents3.ScrollView {
        id: scroll
        visible: page.app !== null
        Layout.fillWidth: true
        Layout.fillHeight: true
        contentWidth: availableWidth
        PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff

        ColumnLayout {
            width: scroll.availableWidth
            spacing: Kirigami.Units.largeSpacing

            RowLayout {
                Layout.fillWidth: true
                Layout.margins: Kirigami.Units.largeSpacing
                Layout.bottomMargin: 0
                spacing: Kirigami.Units.largeSpacing
                Kirigami.Icon {
                    source: page.a.icon || "application-x-executable"
                    fallback: "application-x-executable"
                    Layout.preferredWidth: Kirigami.Units.iconSizes.large
                    Layout.preferredHeight: Kirigami.Units.iconSizes.large
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Kirigami.Heading {
                        Layout.fillWidth: true
                        level: 3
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
                            if (a.unknown && !a.group)
                                return (a.exe || a.comm) + " · " + i18n("PID %1", a.pid);
                            const exe = a.exe ? a.exe.split("/").pop() : a.comm;
                            return exe + " · " + i18np("%1 process", "%1 processes", a.procs) + " · "
                                 + i18np("%1 connection", "%1 connections", a.conns);
                        }
                    }
                }
            }

            // Unknown process: explanation and process details in one info box.
            Rectangle {
                id: infoBox
                visible: !!page.a.unknown && !page.a.group
                Layout.fillWidth: true
                Layout.leftMargin: Kirigami.Units.largeSpacing
                Layout.rightMargin: Kirigami.Units.largeSpacing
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
                Layout.leftMargin: Kirigami.Units.largeSpacing
                Layout.rightMargin: Kirigami.Units.largeSpacing
                columns: 3
                columnSpacing: Kirigami.Units.smallSpacing * 2
                Stat { label: i18n("Download"); value: page.liveRate(page.a.dl) }
                Stat { label: i18n("Upload"); value: page.liveRate(page.a.ul) }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    spacing: 0
                    PlasmaComponents3.Label { Layout.fillWidth: true; elide: Text.ElideRight; text: i18n("Today"); font: Kirigami.Theme.smallFont; opacity: 0.75 }
                    PlasmaComponents3.Label { Layout.fillWidth: true; elide: Text.ElideRight; text: "↓ " + Fmt.bytes(page.a.todayRx, page.units) }
                    PlasmaComponents3.Label { Layout.fillWidth: true; elide: Text.ElideRight; text: "↑ " + Fmt.bytes(page.a.todayTx, page.units); font: Kirigami.Theme.smallFont; opacity: 0.75 }
                }
            }

            ViewBox {
                Layout.fillWidth: true
                Layout.leftMargin: Kirigami.Units.largeSpacing
                Layout.rightMargin: Kirigami.Units.largeSpacing
                Layout.preferredHeight: Kirigami.Units.gridUnit * 4.6
                TrafficGraph {
                    anchors.fill: parent
                    dl: page.a.hist ? page.a.hist.dl : []
                    ul: page.a.hist ? page.a.hist.ul : []
                    dlColor: page.backend.dlColor
                    ulColor: page.backend.ulColor
                    gridLines: 1
                    headroom: 1.2
                    fixedMax: 0
                }
                PlasmaComponents3.Label {
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: Kirigami.Units.smallSpacing
                    text: page.backend.graphWindowLabel
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: Kirigami.Units.largeSpacing
                Layout.rightMargin: Kirigami.Units.largeSpacing
                spacing: 0

                SectionHeader {
                    title: i18n("Connections")
                    link: page.conns.length ? i18n("All %1", page.conns.length) : ""
                    onLinkActivated: page.showConnections(page.app ? page.app.name : "")
                    Layout.bottomMargin: Kirigami.Units.smallSpacing
                }
                Repeater {
                    model: page.activeConns.slice(0, 5)
                    PlasmaComponents3.ItemDelegate {
                        id: crow
                        required property var modelData
                        Layout.fillWidth: true
                        onClicked: page.showConnections(modelData.host || modelData.ip)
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
                            PlasmaComponents3.Label {
                                text: crow.rateText
                                font: Kirigami.Theme.smallFont
                                opacity: 0.75
                                color: Kirigami.Theme.textColor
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
                Layout.fillWidth: true
                Layout.leftMargin: Kirigami.Units.largeSpacing
                Layout.rightMargin: Kirigami.Units.largeSpacing
                Layout.bottomMargin: Kirigami.Units.largeSpacing
                spacing: Kirigami.Units.smallSpacing
                visible: domains.length > 0
                readonly property var domains: page.a.domains || []
                readonly property real dmax: Fmt.maxOf(domains.map(d => d[1]), 1)

                SectionHeader { title: i18n("Top remote hosts today") }
                Repeater {
                    model: parent.domains
                    ColumnLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 2
                        RowLayout {
                            Layout.fillWidth: true
                            PlasmaComponents3.Label {
                                Layout.fillWidth: true
                                text: modelData[0]
                                font.pointSize: Kirigami.Theme.smallFont.pointSize * 1.1
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                            }
                            PlasmaComponents3.Label {
                                text: Fmt.bytes(modelData[1], page.units)
                                font.pointSize: Kirigami.Theme.smallFont.pointSize * 1.1
                                opacity: 0.75
                            }
                        }
                        StackedBar {
                            Layout.fillWidth: true
                            dlFraction: modelData[1] / parent.parent.dmax
                            dlColor: page.backend.dlColor
                            ulColor: page.backend.ulColor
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
    component Stat: ColumnLayout {
        property alias label: l.text
        property alias value: v.text
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        spacing: 0
        PlasmaComponents3.Label { id: l; Layout.fillWidth: true; elide: Text.ElideRight; font: Kirigami.Theme.smallFont; opacity: 0.75 }
        PlasmaComponents3.Label {
            id: v
            Layout.fillWidth: true
            // shrink rather than overflow when the three columns get narrow
            fontSizeMode: Text.HorizontalFit
            minimumPointSize: Kirigami.Theme.smallFont.pointSize
            font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.3
            font.weight: Font.Light
            font.features: { "tnum": 1 }
        }
    }
}
