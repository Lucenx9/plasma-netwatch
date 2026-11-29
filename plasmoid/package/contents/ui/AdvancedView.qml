// SPDX-License-Identifier: GPL-2.0-or-later
// Optional wide view: application sidebar, connection table, last 24 hours.
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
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
    signal configure()

    readonly property string units: backend.units

    readonly property var selectedApp: selected === "all" || !backend.perApp
        ? null
        : (backend.apps.find(a => !a.unattributed && a.id === selected) || null)
    readonly property string effectiveSelected: selectedApp ? selectedApp.id : "all"

    function _reconcileSelection() {
        if (selected !== "all" && (!backend.perApp || (backend.available && !backend.apps.some(a => !a.unattributed && a.id === selected))))
            selected = "all";
    }

    Connections {
        target: adv.backend
        function onAppsChanged() { adv._reconcileSelection(); }
        function onPerAppChanged() { adv._reconcileSelection(); }
    }

    readonly property var rows: {
        if (!backend.perApp)
            return [];
        const f = search.trim().toLowerCase();
        const sel = effectiveSelected;
        let r = backend.connections.filter(c => (sel === "all" || c.app === sel)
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

    readonly property var colWidths: [Kirigami.Units.gridUnit * 6.0, -1, Kirigami.Units.gridUnit * 7.2,
                                      Kirigami.Units.gridUnit * 2.8, Kirigami.Units.gridUnit * 4.8,
                                      Kirigami.Units.gridUnit * 4.0, Kirigami.Units.gridUnit * 4.0]
    readonly property real colSpacing: Kirigami.Units.smallSpacing
    readonly property real hostMinWidth: Kirigami.Units.gridUnit * 5.5
    readonly property real tableMinWidth: colWidths.reduce((total, column) => total + (column < 0 ? hostMinWidth : column), 0)
        + colSpacing * (colWidths.length - 1) + Kirigami.Units.largeSpacing * 2 + Kirigami.Units.gridUnit

    spacing: 0

    // ---- sidebar ---------------------------------------------------------
    Rectangle {
        visible: adv.backend.perApp
        Layout.fillHeight: true
        Layout.minimumWidth: Kirigami.Units.gridUnit * 10
        Layout.preferredWidth: Kirigami.Units.gridUnit * 11.5
        Layout.maximumWidth: Kirigami.Units.gridUnit * 12.5
        Kirigami.Theme.colorSet: Kirigami.Theme.View
        Kirigami.Theme.inherit: false
        color: Kirigami.Theme.backgroundColor

        PlasmaComponents3.ScrollView {
            QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff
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
            Accessible.name: row.name
            highlighted: adv.effectiveSelected === row.id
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
        Layout.minimumWidth: adv.backend.perApp ? adv.tableMinWidth : Kirigami.Units.gridUnit * 20
        spacing: 0

        LimitedBanner {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.smallSpacing * 2
            backend: adv.backend
            visible: adv.backend.limited
            onConfigure: adv.configure()
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: Kirigami.Units.gridUnit * 6.5
            Kirigami.Theme.colorSet: Kirigami.Theme.View
            Kirigami.Theme.inherit: false
            color: Kirigami.Theme.backgroundColor

            TrafficGraph {
                id: advGraph
                anchors.fill: parent
                dl: adv.selectedApp ? adv.selectedApp.hist.dl : adv.backend.dlHist
                ul: adv.selectedApp ? adv.selectedApp.hist.ul : adv.backend.ulHist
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
                PlasmaComponents3.Label {
                    text: adv.backend.graphWindowLabel
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
            }
            Kirigami.Separator { anchors.bottom: parent.bottom; width: parent.width }
        }

        // table header
        Rectangle {
            visible: adv.backend.perApp
            Layout.fillWidth: true
            implicitHeight: hdr.implicitHeight + Kirigami.Units.smallSpacing * 2
            color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.04)
            RowLayout {
                id: hdr
                anchors.fill: parent
                anchors.leftMargin: Kirigami.Units.largeSpacing
                anchors.rightMargin: Kirigami.Units.largeSpacing + Math.max(0, tableScroll.width - table.width)
                spacing: adv.colSpacing
                HeaderCell { idx: 0; key: "process"; title: i18n("Process") }
                HeaderCell { idx: 1; key: "host"; title: i18n("Remote host") }
                HeaderLabel { idx: 2; text: i18n("Address") }
                HeaderCell { idx: 3; key: "proto"; title: i18n("Proto") }
                HeaderCell { idx: 4; key: "state"; title: i18n("State") }
                HeaderCell { idx: 5; key: "down"; title: i18n("Down"); alignRight: true }
                HeaderCell { idx: 6; key: "up"; title: i18n("Up"); alignRight: true }
            }
            Kirigami.Separator { anchors.bottom: parent.bottom; width: parent.width }
        }

        PlasmaComponents3.ScrollView {
            QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff
            id: tableScroll
            visible: adv.backend.perApp
            Layout.fillWidth: true
            Layout.fillHeight: true
            ListView {
                id: table
                model: adv.rows
                clip: true
                reuseItems: true
                delegate: PlasmaComponents3.ItemDelegate {
                    id: trow
                    Accessible.name: [modelData.appName, modelData.host || modelData.ip, modelData.proto].filter(Boolean).join(", ")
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
                        spacing: adv.colSpacing
                        RowLayout {
                            Layout.minimumWidth: adv.colWidths[0]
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
                        Cell { Layout.fillWidth: true; Layout.minimumWidth: adv.hostMinWidth; text: trow.modelData.host || i18n("No reverse DNS"); opacity: trow.modelData.host ? 1 : 0.7 }
                        FixedCell {
                            column: 2
                            text: Fmt.ipPort(trow.modelData.ip, trow.modelData.port)
                            font.family: "monospace"
                            opacity: 0.75
                            small: true
                        }
                        FixedCell {
                            column: 3
                            text: trow.modelData.proto
                            opacity: 0.75
                            small: true
                        }
                        FixedCell {
                            column: 4
                            text: trow.modelData.closedAt ? trow.modelData.state + " · " + Fmt.ago(adv.backend.now - trow.modelData.closedAt) : trow.modelData.state
                            opacity: 0.75
                            small: true
                        }
                        FixedCell {
                            column: 5
                            horizontalAlignment: Text.AlignRight
                            text: trow.modelData.closedAt || trow.modelData.rx === null ? "—" : Fmt.rate(trow.modelData.dl, adv.units)
                        }
                        FixedCell {
                            column: 6
                            horizontalAlignment: Text.AlignRight
                            text: trow.modelData.closedAt || trow.modelData.rx === null ? "—" : Fmt.rate(trow.modelData.ul, adv.units)
                            opacity: 0.75
                        }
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

        PlasmaExtras.PlaceholderMessage {
            visible: !adv.backend.perApp
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: Kirigami.Units.gridUnit
            iconName: "network-workgroup"
            text: i18n("Per-application monitoring is off")
            explanation: i18n("NetWatch only counts interface totals. Turn on per-application attribution in the Monitoring settings.")
            helpfulAction: Kirigami.Action {
                icon.name: "configure"
                text: i18n("Configure…")
                onTriggered: adv.configure()
            }
        }

        // last 24 hours strip
        Kirigami.Separator { Layout.fillWidth: true }
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.largeSpacing
            spacing: Kirigami.Units.largeSpacing * 2

            id: dayRow
            readonly property var allHistory: adv.backend.history && adv.backend.history.data ? adv.backend.history.data.all : null
            readonly property var day: allHistory ? allHistory.day : null
            readonly property var totals: allHistory ? allHistory.totals : null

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
                    readonly property int barCount: Math.max(1, bars.length)
                    readonly property real mx: Fmt.maxOf(bars.map(b => b.rx), 1)
                    Repeater {
                        model: strip.bars
                        Item {
                            required property var modelData
                            width: Math.max(0, (strip.width - strip.spacing * (strip.barCount - 1)) / strip.barCount)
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
                Item {
                    id: stripLabels
                    Layout.fillWidth: true
                    implicitHeight: endLabel.implicitHeight
                    readonly property real slot: (width - strip.spacing * (strip.barCount - 1)) / strip.barCount
                    Repeater {
                        model: strip.bars.length > 0 ? strip.bars : [{ t: 0 }, { t: 0 }, { t: 0 }, { t: 0 }]
                        PlasmaComponents3.Label {
                            required property var modelData
                            required property int index
                            readonly property bool hasBars: strip.bars.length > 0
                            visible: hasBars ? (index % 6 === 0 && index <= strip.bars.length - 3) : true
                            readonly property real center: hasBars
                                ? index * (stripLabels.slot + strip.spacing) + stripLabels.slot / 2
                                : (stripLabels.width * index / 4)
                            x: Math.max(0, Math.min(stripLabels.width - implicitWidth, index === 0 ? 0 : center - implicitWidth / 2))
                            text: hasBars
                                ? Qt.formatTime(new Date(modelData.t * 1000), "HH:mm")
                                : ["00:00", "06:00", "12:00", "18:00"][index]
                            font: Kirigami.Theme.smallFont
                            opacity: 0.75
                        }
                    }
                    PlasmaComponents3.Label {
                        id: endLabel
                        anchors.right: parent.right
                        text: "24:00"
                        font: Kirigami.Theme.smallFont
                        opacity: 0.75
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
        verticalAlignment: Text.AlignVCenter
        font.pointSize: small ? Kirigami.Theme.smallFont.pointSize * 1.05 : Kirigami.Theme.defaultFont.pointSize * 0.95
        font.features: { "tnum": 1 }
        color: Kirigami.Theme.textColor
    }

    component FixedCell: Cell {
        required property int column
        Layout.minimumWidth: adv.colWidths[column]
        Layout.maximumWidth: adv.colWidths[column]
    }

    component HeaderLabel: PlasmaComponents3.Label {
        property int idx
        Layout.minimumWidth: adv.colWidths[idx]
        Layout.preferredWidth: adv.colWidths[idx]
        Layout.maximumWidth: adv.colWidths[idx]
        font: Kirigami.Theme.smallFont
        opacity: 0.75
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }

    component HeaderCell: PlasmaComponents3.ToolButton {
        id: hdrBtn
        property int idx
        property string key
        property string title
        property bool alignRight: false
        readonly property bool sorted: adv.sortKey === key

        flat: true
        leftPadding: 0
        rightPadding: 0
        topPadding: 2
        bottomPadding: 2
        implicitHeight: contentItem.implicitHeight + topPadding + bottomPadding
        Layout.fillWidth: adv.colWidths[idx] < 0
        Layout.minimumWidth: adv.colWidths[idx] < 0 ? adv.hostMinWidth : adv.colWidths[idx]
        Layout.preferredWidth: adv.colWidths[idx] < 0 ? -1 : adv.colWidths[idx]
        Layout.maximumWidth: adv.colWidths[idx] < 0 ? Number.POSITIVE_INFINITY : adv.colWidths[idx]

        Accessible.name: sorted
            ? (adv.sortDesc ? i18n("Sort by %1, descending", title) : i18n("Sort by %1, ascending", title))
            : i18n("Sort by %1", title)

        onClicked: {
            if (adv.sortKey === key)
                adv.sortDesc = !adv.sortDesc;
            else {
                adv.sortKey = key;
                adv.sortDesc = key === "down" || key === "up";
            }
        }

        HoverHandler {
            cursorShape: Qt.PointingHandCursor
        }

        contentItem: PlasmaComponents3.Label {
            text: hdrBtn.title + (hdrBtn.sorted ? (adv.sortDesc ? " ▾" : " ▴") : "")
            font: Kirigami.Theme.smallFont
            opacity: hdrBtn.sorted ? 1 : 0.75
            horizontalAlignment: hdrBtn.alignRight ? Text.AlignRight : Text.AlignLeft
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }
    }
}
