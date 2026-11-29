// SPDX-License-Identifier: GPL-2.0-or-later
// Optional wide view: application sidebar, connection table, last 24 hours.
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras

import "Fmt.js" as Fmt

RowLayout {
    id: adv
    required property var backend
    property string search: ""
    property string selected: "all"
    property string sortKey: "down"   // process | host | proto | state | down | up
    property bool sortDesc: true
    signal openApp(string id)

    readonly property string units: backend.units

    readonly property var rows: {
        const f = search.trim().toLowerCase();
        let r = backend.connections.filter(c => (selected === "all" || c.app === selected)
            && (!f || [c.host, c.ip, c.appName, c.svc, String(c.port)].some(x => x && String(x).toLowerCase().indexOf(f) >= 0)));
        const key = {
            process: c => (c.appName || "").toLowerCase(),
            host: c => (c.host || c.ip).toLowerCase(),
            proto: c => c.proto,
            state: c => c.state,
            down: c => c.closedAt ? -1 : c.dl,
            up: c => c.closedAt ? -1 : c.ul
        }[sortKey];
        const dir = sortDesc ? -1 : 1;
        r.sort((a, b) => {
            const x = key(a), y = key(b);
            return x < y ? -dir : x > y ? dir : 0;
        });
        // closed connections always go last
        return r.filter(c => !c.closedAt).concat(r.filter(c => !!c.closedAt));
    }

    readonly property var sideModel: {
        const m = [{ id: "all", name: i18n("All traffic"), icon: "network-workgroup",
                     meta: i18np("%1 connection", "%1 connections", backend.activeConnections.length) },
                   { label: i18n("Applications") }];
        for (const a of backend.apps)
            if (!a.unattributed)
                m.push({ id: a.id, name: a.name, icon: a.icon,
                         meta: "↓ " + Fmt.rate(a.dl, units) + " · ↑ " + Fmt.rate(a.ul, units) });
        return m;
    }

    readonly property var colWidths: [Kirigami.Units.gridUnit * 6.2, -1, Kirigami.Units.gridUnit * 8,
                                      Kirigami.Units.gridUnit * 2.6, Kirigami.Units.gridUnit * 5,
                                      Kirigami.Units.gridUnit * 3.8, Kirigami.Units.gridUnit * 3.8]

    spacing: 0

    // ---- sidebar ---------------------------------------------------------
    Rectangle {
        Layout.fillHeight: true
        Layout.preferredWidth: Kirigami.Units.gridUnit * 11.8
        Kirigami.Theme.colorSet: Kirigami.Theme.View
        Kirigami.Theme.inherit: false
        color: Kirigami.Theme.backgroundColor

        PlasmaComponents3.ScrollView {
            anchors.fill: parent
            ListView {
                model: adv.sideModel
                clip: true
                topMargin: Kirigami.Units.smallSpacing
                leftMargin: Kirigami.Units.smallSpacing
                rightMargin: Kirigami.Units.smallSpacing
                delegate: Loader {
                    required property var modelData
                    property var row: modelData
                    width: ListView.view.width - ListView.view.leftMargin - ListView.view.rightMargin
                    sourceComponent: modelData.label ? sideLabel : sideItem
                }
            }
        }
        Kirigami.Separator {
            anchors.right: parent.right
            height: parent.height
        }
    }

    Component {
        id: sideLabel
        PlasmaComponents3.Label {
            text: row.label
            font: Kirigami.Theme.smallFont
            opacity: 0.75
            topPadding: Kirigami.Units.smallSpacing * 2
            leftPadding: Kirigami.Units.smallSpacing * 2
            bottomPadding: 2
        }
    }
    Component {
        id: sideItem
        PlasmaComponents3.ItemDelegate {
            highlighted: adv.selected === row.id
            onClicked: adv.selected = row.id
            onDoubleClicked: if (row.id !== "all") adv.openApp(row.id)
            contentItem: RowLayout {
                spacing: Kirigami.Units.smallSpacing * 2
                Kirigami.Icon {
                    source: row.icon
                    fallback: "application-x-executable"
                    Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    PlasmaComponents3.Label { Layout.fillWidth: true; text: row.name; elide: Text.ElideRight; textFormat: Text.PlainText; color: Kirigami.Theme.textColor }
                    PlasmaComponents3.Label { Layout.fillWidth: true; text: row.meta; font: Kirigami.Theme.smallFont; opacity: 0.75; elide: Text.ElideRight; color: Kirigami.Theme.textColor }
                }
            }
        }
    }

    // ---- main area -------------------------------------------------------
    ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 0

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: Kirigami.Units.gridUnit * 6.5
            Kirigami.Theme.colorSet: Kirigami.Theme.View
            Kirigami.Theme.inherit: false
            color: Kirigami.Theme.backgroundColor

            readonly property var app: adv.selected === "all" ? null : adv.backend.apps.find(a => a.id === adv.selected)

            TrafficGraph {
                id: advGraph
                anchors.fill: parent
                dl: parent.app ? parent.app.hist.dl : adv.backend.dlHist
                ul: parent.app ? parent.app.hist.ul : adv.backend.ulHist
                dlColor: adv.backend.dlColor
                ulColor: adv.backend.ulColor
                gridLines: 2
            }
            RowLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Kirigami.Units.smallSpacing * 2
                spacing: Kirigami.Units.largeSpacing
                PlasmaComponents3.Label { text: Fmt.rate(advGraph.maxValue, adv.units); font: Kirigami.Theme.smallFont; opacity: 0.75 }
                PlasmaComponents3.Label {
                    text: i18n("Peak ↓ %1 · ↑ %2", Fmt.rate(Fmt.maxOf(advGraph.dl, 0), adv.units), Fmt.rate(Fmt.maxOf(advGraph.ul, 0), adv.units))
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
                Item { Layout.fillWidth: true }
                PlasmaComponents3.Label { text: i18n("last 60 s"); font: Kirigami.Theme.smallFont; opacity: 0.75 }
            }
            Kirigami.Separator { anchors.bottom: parent.bottom; width: parent.width }
        }

        // table header
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: hdr.implicitHeight + Kirigami.Units.smallSpacing * 2
            color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.04)
            RowLayout {
                id: hdr
                anchors.fill: parent
                anchors.leftMargin: Kirigami.Units.largeSpacing
                anchors.rightMargin: Kirigami.Units.largeSpacing
                spacing: Kirigami.Units.smallSpacing * 2
                HeaderCell { idx: 0; key: "process"; title: i18n("Process") }
                HeaderCell { idx: 1; key: "host"; title: i18n("Remote host") }
                HeaderCell { idx: 2; key: ""; title: i18n("Address") }
                HeaderCell { idx: 3; key: "proto"; title: i18n("Proto") }
                HeaderCell { idx: 4; key: "state"; title: i18n("State") }
                HeaderCell { idx: 5; key: "down"; title: i18n("Down"); alignRight: true }
                HeaderCell { idx: 6; key: "up"; title: i18n("Up"); alignRight: true }
            }
            Kirigami.Separator { anchors.bottom: parent.bottom; width: parent.width }
        }

        PlasmaComponents3.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            ListView {
                id: table
                model: adv.rows
                clip: true
                reuseItems: true
                delegate: PlasmaComponents3.ItemDelegate {
                    id: trow
                    required property var modelData
                    width: ListView.view.width
                    opacity: modelData.closedAt ? 0.6 : 1
                    topPadding: 3
                    bottomPadding: 3
                    leftPadding: Kirigami.Units.largeSpacing
                    rightPadding: Kirigami.Units.largeSpacing
                    onDoubleClicked: if (modelData.app) adv.openApp(modelData.app)
                    PlasmaComponents3.ToolTip.text: (modelData.host ? modelData.host + "\n" : "") + Fmt.ipPort(modelData.ip, modelData.port)
                        + (modelData.svc ? " · " + modelData.svc : "") + (modelData.pid ? "\n" + i18n("PID %1", modelData.pid) : "")
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay * 2
                    contentItem: RowLayout {
                        spacing: Kirigami.Units.smallSpacing * 2
                        RowLayout {
                            Layout.preferredWidth: adv.colWidths[0]
                            Layout.maximumWidth: adv.colWidths[0]
                            spacing: Kirigami.Units.smallSpacing
                            Kirigami.Icon {
                                source: trow.modelData.icon || "network-workgroup"
                                fallback: "application-x-executable"
                                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                            }
                            Cell { Layout.fillWidth: true; text: trow.modelData.appName || (trow.modelData.user || i18n("Unknown")) }
                        }
                        Cell { Layout.fillWidth: true; text: trow.modelData.host || i18n("No reverse DNS"); opacity: trow.modelData.host ? 1 : 0.7 }
                        Cell { Layout.preferredWidth: adv.colWidths[2]; text: Fmt.ipPort(trow.modelData.ip, trow.modelData.port); font.family: "monospace"; opacity: 0.75; small: true }
                        Cell { Layout.preferredWidth: adv.colWidths[3]; text: trow.modelData.proto; opacity: 0.75; small: true }
                        Cell {
                            Layout.preferredWidth: adv.colWidths[4]
                            text: trow.modelData.closedAt ? trow.modelData.state + " · " + Fmt.ago(adv.backend.now - trow.modelData.closedAt) : trow.modelData.state
                            opacity: 0.75
                            small: true
                        }
                        Cell { Layout.preferredWidth: adv.colWidths[5]; horizontalAlignment: Text.AlignRight; text: trow.modelData.closedAt || trow.modelData.rx === null ? "—" : Fmt.rate(trow.modelData.dl, adv.units) }
                        Cell { Layout.preferredWidth: adv.colWidths[6]; horizontalAlignment: Text.AlignRight; text: trow.modelData.closedAt || trow.modelData.rx === null ? "—" : Fmt.rate(trow.modelData.ul, adv.units); opacity: 0.75 }
                    }
                }

                PlasmaExtras.PlaceholderMessage {
                    anchors.centerIn: parent
                    width: parent.width - Kirigami.Units.gridUnit * 4
                    visible: table.count === 0
                    iconName: "network-disconnect"
                    text: adv.search ? i18n("No connections match “%1”", adv.search) : i18n("No open connections")
                }
            }
        }

        // last 24 hours strip
        Kirigami.Separator { Layout.fillWidth: true }
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.largeSpacing
            spacing: Kirigami.Units.largeSpacing * 2

            id: dayRow
            readonly property var day: adv.backend.history && adv.backend.history.data ? adv.backend.history.data.all.day : null
            readonly property var totals: adv.backend.history && adv.backend.history.data ? adv.backend.history.data.all.totals : null

            ColumnLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing
                PlasmaComponents3.Label { text: i18n("Today, by hour"); font: Kirigami.Theme.smallFont; opacity: 0.75 }
                Row {
                    id: strip
                    Layout.fillWidth: true
                    Layout.preferredHeight: Kirigami.Units.gridUnit * 2.2
                    spacing: 2
                    readonly property var bars: dayRow.day ? dayRow.day.bars : []
                    readonly property real mx: Fmt.maxOf(bars.map(b => b.rx), 1)
                    Repeater {
                        model: strip.bars
                        Item {
                            required property var modelData
                            width: (strip.width - strip.spacing * 23) / 24
                            height: strip.height
                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: Math.max(modelData.rx > 0 ? 1 : 0, parent.height * modelData.rx / strip.mx)
                                radius: 1
                                color: adv.backend.dlColor
                                opacity: modelData.future ? 0.3 : 0.8
                            }
                        }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Repeater {
                        model: ["00:00", "06:00", "12:00", "18:00", "24:00"]
                        PlasmaComponents3.Label {
                            required property int index
                            required property string modelData
                            Layout.fillWidth: index < 4
                            text: modelData
                            font: Kirigami.Theme.smallFont
                            opacity: 0.75
                        }
                    }
                }
            }
            GridLayout {
                columns: 2
                columnSpacing: Kirigami.Units.largeSpacing
                rowSpacing: 2
                Layout.alignment: Qt.AlignBottom
                readonly property var t: dayRow.totals
                PlasmaComponents3.Label { text: i18n("Today"); opacity: 0.75 }
                PlasmaComponents3.Label { text: parent.t ? "↓ " + Fmt.bytes(parent.t.today.rx, adv.units) + " · ↑ " + Fmt.bytes(parent.t.today.tx, adv.units) : "—" }
                PlasmaComponents3.Label { text: parent.t ? Qt.locale().standaloneMonthName(new Date(parent.t.month.start * 1000).getMonth()) : ""; opacity: 0.75 }
                PlasmaComponents3.Label { text: parent.t ? "↓ " + Fmt.bytes(parent.t.month.rx, adv.units) + " · ↑ " + Fmt.bytes(parent.t.month.tx, adv.units) : "—" }
            }
        }
    }

    component Cell: PlasmaComponents3.Label {
        property bool small: false
        elide: Text.ElideRight
        textFormat: Text.PlainText
        font.pointSize: small ? Kirigami.Theme.smallFont.pointSize * 1.05 : Kirigami.Theme.defaultFont.pointSize * 0.95
        font.features: { "tnum": 1 }
        color: Kirigami.Theme.textColor
    }

    component HeaderCell: PlasmaComponents3.Label {
        property int idx
        property string key
        property string title
        property bool alignRight: false
        readonly property bool sorted: key !== "" && adv.sortKey === key
        Layout.fillWidth: adv.colWidths[idx] < 0
        Layout.preferredWidth: adv.colWidths[idx] < 0 ? -1 : adv.colWidths[idx]
        horizontalAlignment: alignRight ? Text.AlignRight : Text.AlignLeft
        font: Kirigami.Theme.smallFont
        opacity: sorted ? 1 : 0.75
        text: title + (sorted ? (adv.sortDesc ? " ▾" : " ▴") : "")
        MouseArea {
            anchors.fill: parent
            enabled: parent.key !== ""
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
                if (adv.sortKey === parent.key)
                    adv.sortDesc = !adv.sortDesc;
                else {
                    adv.sortKey = parent.key;
                    adv.sortDesc = parent.key === "down" || parent.key === "up";
                }
            }
        }
    }
}
