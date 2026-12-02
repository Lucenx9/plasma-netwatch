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
    required property bool updating
    property string search: ""
    property string selected: "all"
    property string sortKey: "down"   // process | host | proto | state | down | up
    property bool sortDesc: true
    signal openApp(string id)
    signal configure()

    readonly property string units: backend.units
    readonly property string queryText: search.trim()

    readonly property var selectedApp: selected === "all" || !backend.perApp
        ? null
        : (backend.apps.find(a => !a.unattributed && a.id === selected) || null)
    readonly property string effectiveSelected: selectedApp ? selectedApp.id : "all"

    function focusMonitoringSettings(reason) {
        attributionDisabled.focusConfigure(reason);
    }

    function _reconcileSelection() {
        if (selected !== "all" && (!backend.perApp || (backend.available && !backend.apps.some(a => !a.unattributed && a.id === selected))))
            selected = "all";
    }

    Connections {
        target: adv.backend
        function onAppsChanged() { adv._reconcileSelection(); }
        function onPerAppChanged() { adv._reconcileSelection(); }
    }

    function connectionRows() {
        if (!backend.perApp)
            return [];
        const f = queryText.toLowerCase();
        const sel = effectiveSelected;
        let r = backend.connections.filter(c => (sel === "all" || c.app === sel)
            && (!f || [c.host, c.ip, c.appName, c.svc, c.proto, String(c.port)].some(x => x && String(x).toLowerCase().indexOf(f) >= 0)));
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

    function sidebarRows() {
        const m = [{ id: "all", name: i18n("All traffic"), icon: "network-workgroup",
                     meta: i18np("%1 connection", "%1 connections", backend.activeConnectionCount) },
                   { id: "applications-header", isHeader: true, label: i18n("Applications") }];
        for (const a of backend.apps)
            if (!a.unattributed)
                m.push({ id: a.id, name: a.name, icon: a.icon,
                         meta: Fmt.directionPair(Fmt.rate(a.dl, units), Fmt.rate(a.ul, units), backend.dlColor, backend.ulColor) });
        return m;
    }

    SnapshotListModel {
        id: rowModel
        rows: adv.updating ? adv.connectionRows() : null
    }

    readonly property var chartHist: selectedApp ? selectedApp.hist : (backend.live ? backend.live.hist : null)
    readonly property var chartDl: chartHist && chartHist.dl ? chartHist.dl : []
    readonly property var chartUl: chartHist && chartHist.ul ? chartHist.ul : []

    FontMetrics {
        id: smallFontMetrics
        font: Kirigami.Theme.smallFont
    }
    FontMetrics {
        id: cellMetrics
        font.family: Kirigami.Theme.defaultFont.family
        font.pointSize: Kirigami.Theme.defaultFont.pointSize * 0.95
    }
    FontMetrics {
        id: smallCellMetrics
        font.family: Kirigami.Theme.smallFont.family
        font.pointSize: Kirigami.Theme.smallFont.pointSize * 1.05
    }
    FontMetrics {
        id: monoCellMetrics
        font.family: "monospace"
        font.pointSize: Kirigami.Theme.smallFont.pointSize * 1.05
    }

    readonly property real colSpacing: Kirigami.Units.smallSpacing * 1.5
    readonly property real contentInset: Kirigami.Units.smallSpacing * 3
    readonly property real sidebarWidth: Math.round(Math.max(
        Kirigami.Units.gridUnit * 10.2,
        Math.min(Kirigami.Units.gridUnit * 11.5, width * 0.215)
    ))
    readonly property real processColWidth: Math.ceil(Math.max(
        smallFontMetrics.advanceWidth(i18n("Process") + " ▾"),
        Kirigami.Units.iconSizes.small + Kirigami.Units.smallSpacing + cellMetrics.averageCharacterWidth * 14
    )) + Kirigami.Units.smallSpacing
    readonly property real addressColWidth: Math.ceil(Math.max(
        smallFontMetrics.advanceWidth(i18n("Address")),
        Math.min(monoCellMetrics.averageCharacterWidth * 18, (width - sidebarWidth) * 0.155)
    )) + Kirigami.Units.smallSpacing
    readonly property real protoColWidth: Math.ceil(Math.max(
        smallFontMetrics.advanceWidth(i18n("Proto") + " ▾"),
        smallCellMetrics.advanceWidth("ICMP")
    )) + Kirigami.Units.smallSpacing
    readonly property real stateColWidth: Math.ceil(Math.max(
        smallFontMetrics.advanceWidth(i18n("State") + " ▾"),
        smallCellMetrics.advanceWidth(i18n("Established"))
    )) + Kirigami.Units.smallSpacing
    readonly property real rateSampleWidth: cellMetrics.advanceWidth(Fmt.rateWidthSample(units))
    readonly property real downColWidth: Math.ceil(Math.max(
        smallFontMetrics.advanceWidth(i18n("Down") + " ▾"),
        rateSampleWidth
    )) + Kirigami.Units.smallSpacing
    readonly property real upColWidth: Math.ceil(Math.max(
        smallFontMetrics.advanceWidth(i18n("Up") + " ▾"),
        rateSampleWidth
    )) + Kirigami.Units.smallSpacing

    readonly property var colWidths: [
        processColWidth,
        -1,
        addressColWidth,
        protoColWidth,
        stateColWidth,
        downColWidth,
        upColWidth
    ]
    readonly property real hostMinWidth: Math.ceil(Math.max(
        smallFontMetrics.advanceWidth(i18n("Remote host") + " ▾"),
        cellMetrics.averageCharacterWidth * 12
    ))
    readonly property real optionalColumnRoom: width - sidebarWidth - 2 * contentInset - Kirigami.Units.largeSpacing
        - processColWidth - hostMinWidth - downColWidth - upColWidth - 3 * colSpacing
    readonly property bool showState: optionalColumnRoom >= stateColWidth + colSpacing
    readonly property bool showAddress: optionalColumnRoom >= stateColWidth + addressColWidth + 2 * colSpacing
    readonly property bool showProto: optionalColumnRoom >= stateColWidth + addressColWidth + protoColWidth + 3 * colSpacing

    spacing: 0

    // ---- sidebar ---------------------------------------------------------
    Rectangle {
        visible: adv.backend.perApp
        Layout.fillHeight: true
        Layout.minimumWidth: adv.sidebarWidth
        Layout.preferredWidth: adv.sidebarWidth
        Layout.maximumWidth: adv.sidebarWidth
        Kirigami.Theme.colorSet: Kirigami.Theme.View
        Kirigami.Theme.inherit: false
        color: Kirigami.Theme.backgroundColor

        PlasmaComponents3.ScrollView {
            QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff
            anchors.fill: parent
            ListView {
                id: sidebar
                property bool keyboardFocus: false
                onActiveFocusChanged: if (!activeFocus) keyboardFocus = false

                function moveFocus(index, step) {
                    const next = sidebarModel.adjacentItemIndex(index, step);
                    if (next === index)
                        return;
                    currentIndex = next;
                    positionViewAtIndex(next, ListView.Contain);
                    forceLayout();
                    const target = itemAtIndex(next)?.item;
                    if (target) {
                        target.forceActiveFocus(Qt.TabFocusReason);
                        target.focusReason = Qt.TabFocusReason;
                    }
                }
                function restoreVisualFocus() {
                    const target = currentItem?.item;
                    if (keyboardFocus && target?.activeFocus && target.focusReason === Qt.OtherFocusReason)
                        target.focusReason = Qt.TabFocusReason;
                }
                onCurrentItemChanged: {
                    if (currentItem && currentItem.row.isHeader)
                        currentIndex = sidebarModel.adjacentItemIndex(currentIndex, -1);
                    if (activeFocus)
                        Qt.callLater(restoreVisualFocus);
                }
                model: SnapshotListModel {
                    id: sidebarModel
                    rows: adv.updating ? adv.sidebarRows() : null
                }
                clip: true
                topMargin: Kirigami.Units.smallSpacing
                leftMargin: Kirigami.Units.smallSpacing
                rightMargin: Kirigami.Units.smallSpacing
                delegate: Loader {
                    required property int index
                    required property string payload
                    readonly property var row: JSON.parse(payload)
                    width: ListView.view.width - ListView.view.leftMargin - ListView.view.rightMargin
                    sourceComponent: row.isHeader ? sideLabel : sideItem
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
            focus: true
            activeFocusOnTab: true
            objectName: "sidebar-" + row.id
            Accessible.name: row.name
            highlighted: adv.effectiveSelected === row.id
            function rememberFocusMode() {
                if (activeFocus && focusReason !== Qt.OtherFocusReason)
                    sidebar.keyboardFocus = visualFocus;
            }
            onFocusReasonChanged: rememberFocusMode()
            onActiveFocusChanged: if (activeFocus) {
                rememberFocusMode();
                sidebar.currentIndex = index;
                sidebar.positionViewAtIndex(index, ListView.Contain);
            }
            onClicked: adv.selected = row.id
            function activate() {
                if (row.id === "all")
                    adv.selected = row.id;
                else
                    adv.openApp(row.id);
            }
            onDoubleClicked: activate()
            Keys.onReturnPressed: activate()
            Keys.onEnterPressed: activate()
            Keys.onUpPressed: sidebar.moveFocus(index, -1)
            Keys.onDownPressed: sidebar.moveFocus(index, 1)
            contentItem: RowLayout {
                spacing: Kirigami.Units.smallSpacing * 2
                AppIcon {
                    iconName: row.icon || ""
                    Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 0
                    PlasmaComponents3.Label {
                        id: sideName
                        Layout.fillWidth: true
                        text: row.name
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        color: Kirigami.Theme.textColor
                        HoverHandler { id: sideNameHover }
                        PlasmaComponents3.ToolTip.text: sideName.text
                        PlasmaComponents3.ToolTip.visible: sideNameHover.hovered && sideName.truncated
                        PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                    PlasmaComponents3.Label {
                        id: sideMeta
                        Layout.fillWidth: true
                        textFormat: Text.StyledText
                        text: row.meta
                        font: Kirigami.Theme.smallFont
                        opacity: 0.75
                        elide: Text.ElideRight
                        color: Kirigami.Theme.textColor
                        HoverHandler { id: sideMetaHover }
                        PlasmaComponents3.ToolTip.text: sideMeta.text
                        PlasmaComponents3.ToolTip.visible: sideMetaHover.hovered && sideMeta.truncated
                        PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                }
            }
        }
    }

    // ---- main area -------------------------------------------------------
    ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumWidth: 0
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: adv.contentInset
            Layout.rightMargin: adv.contentInset
            Layout.topMargin: Kirigami.Units.largeSpacing
            Layout.bottomMargin: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.largeSpacing

            RowLayout {
                spacing: Kirigami.Units.smallSpacing * 3
                RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Swatch { color: adv.backend.dlColor }
                    PlasmaComponents3.Label {
                        text: i18n("Download")
                        font: Kirigami.Theme.smallFont
                        opacity: 0.85
                    }
                }
                RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Swatch { color: adv.backend.ulColor }
                    PlasmaComponents3.Label {
                        text: i18n("Upload")
                        font: Kirigami.Theme.smallFont
                        opacity: 0.85
                    }
                }
                PlasmaComponents3.Label {
                    visible: adv.selectedApp !== null
                    text: adv.selectedApp ? "· " + adv.selectedApp.name : ""
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    Layout.maximumWidth: Kirigami.Units.gridUnit * 10
                }
            }

            Item { Layout.fillWidth: true }

            RowLayout {
                spacing: Kirigami.Units.smallSpacing * 1.5
                PlasmaComponents3.Label {
                    text: i18n("Peak")
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
                RateValue {
                    units: adv.units
                    value: Fmt.rate(Fmt.maxOf(adv.chartDl, 0), units)
                    direction: "↓"
                    directionColor: adv.backend.dlColor
                }
                RateValue {
                    units: adv.units
                    value: Fmt.rate(Fmt.maxOf(adv.chartUl, 0), units)
                    direction: "↑"
                    directionColor: adv.backend.ulColor
                }
            }
        }

        RateChart {
            id: advChart
            Layout.fillWidth: true
            Layout.leftMargin: adv.contentInset
            Layout.rightMargin: adv.contentInset
            Layout.bottomMargin: Kirigami.Units.largeSpacing
            showLegend: false
            plotHeight: Math.min(Kirigami.Units.gridUnit * 8, Math.max(Kirigami.Units.gridUnit * 5, adv.height * 0.22))
            dl: adv.chartDl
            ul: adv.chartUl
            sampleStart: adv.chartHist && adv.chartHist.sampleStart ? adv.chartHist.sampleStart : 0
            sampleEnd: adv.chartHist && adv.chartHist.sampleEnd ? adv.chartHist.sampleEnd : 0
            sampleOffsets: adv.chartHist?.sampleOffsets ?? []
            dlColor: adv.backend.dlColor
            ulColor: adv.backend.ulColor
            units: adv.units
        }

        Kirigami.Separator { Layout.fillWidth: true }

        // table header
        Rectangle {
            visible: adv.backend.perApp
            Layout.fillWidth: true
            implicitHeight: hdr.implicitHeight + Kirigami.Units.smallSpacing * 2
            color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.04)
            RowLayout {
                id: hdr
                anchors.fill: parent
                anchors.leftMargin: adv.contentInset
                anchors.rightMargin: adv.contentInset + Math.max(0, tableScroll.width - table.width)
                spacing: adv.colSpacing
                HeaderCell { idx: 0; key: "process"; title: i18n("Process") }
                HeaderCell { idx: 1; key: "host"; title: i18n("Remote host") }
                HeaderLabel { idx: 2; text: i18n("Address"); visible: adv.showAddress }
                HeaderCell { idx: 3; key: "proto"; title: i18n("Proto"); visible: adv.showProto }
                HeaderCell { idx: 4; key: "state"; title: i18n("State"); visible: adv.showState }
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
                model: rowModel
                clip: true
                reuseItems: true
                snapMode: ListView.SnapToItem
                function moveFocus(index, step) {
                    const next = rowModel.adjacentItemIndex(index, step, row => !!row.app);
                    if (next === index)
                        return;
                    currentIndex = next;
                    positionViewAtIndex(next, ListView.Contain);
                    forceLayout();
                    const target = itemAtIndex(next);
                    if (target) {
                        target.forceActiveFocus(Qt.TabFocusReason);
                        target.focusReason = Qt.TabFocusReason;
                    }
                }
                delegate: PlasmaComponents3.ItemDelegate {
                    id: trow
                    objectName: "advanced-connection-" + modelData.id
                    Accessible.name: [modelData.appName, modelData.host || modelData.ip, modelData.proto].filter(Boolean).join(", ")
                    Accessible.description: [Fmt.ipPort(modelData.ip, modelData.port), modelData.state].filter(Boolean).join(", ")
                    required property int index
                    required property string payload
                    readonly property var modelData: JSON.parse(payload)
                    property bool pooled: false
                    readonly property bool cellTipActive: processCell.elidedHovered || hostCell.elidedHovered
                        || addrCell.elidedHovered || protoCell.elidedHovered
                        || stateCell.elidedHovered || downCell.elidedHovered || upCell.elidedHovered
                    width: table.width
                    // Share the viewport among whole rows at rest. Keep native row
                    // height when the list fits or the viewport is shorter than a row.
                    readonly property int visibleRows: Math.floor(table.height / Math.max(1, implicitHeight))
                    height: visibleRows > 0 && table.count > visibleRows ? table.height / visibleRows : implicitHeight
                    opacity: modelData.closedAt ? 0.8 : 1
                    topPadding: 3
                    bottomPadding: 3
                    leftPadding: adv.contentInset
                    rightPadding: adv.contentInset
                    activeFocusOnTab: !pooled && !!modelData.app
                    onActiveFocusChanged: if (activeFocus && !pooled && index >= 0) {
                        table.currentIndex = index;
                        table.positionViewAtIndex(index, ListView.Contain);
                    }
                    ListView.onPooled: {
                        if (activeFocus && adv.visible) {
                            if (adv.backend.perApp)
                                sidebar.forceActiveFocus(focusReason);
                            else
                                adv.focusMonitoringSettings(focusReason);
                        }
                        pooled = true;
                    }
                    ListView.onReused: pooled = false
                    function openDetails() {
                        if (!pooled && index >= 0 && modelData.app)
                            adv.openApp(modelData.app);
                    }
                    onDoubleClicked: openDetails()
                    Keys.onReturnPressed: openDetails()
                    Keys.onEnterPressed: openDetails()
                    Keys.onUpPressed: table.moveFocus(index, -1)
                    Keys.onDownPressed: table.moveFocus(index, 1)
                    PlasmaComponents3.ToolTip.text: (modelData.host ? modelData.host + "\n" : "")
                        + Fmt.ipPort(modelData.ip, modelData.port)
                        + (modelData.proto ? " · " + modelData.proto : "")
                        + (modelData.svc ? " · " + modelData.svc : "")
                        + (modelData.state ? " · " + modelData.state : "")
                        + (modelData.pid ? "\n" + i18n("PID %1", String(modelData.pid)) : "")
                    PlasmaComponents3.ToolTip.visible: (hovered && !cellTipActive)
                        || (visualFocus && !(adv.showAddress && adv.showState && adv.showProto))
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay * 2
                    contentItem: RowLayout {
                        spacing: adv.colSpacing
                        RowLayout {
                            Layout.minimumWidth: adv.colWidths[0]
                            Layout.preferredWidth: adv.colWidths[0]
                            Layout.maximumWidth: adv.colWidths[0]
                            spacing: Kirigami.Units.smallSpacing
                            AppIcon {
                                iconName: trow.modelData.icon || "network-workgroup"
                                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                            }
                            Cell {
                                id: processCell
                                Layout.fillWidth: true
                                text: trow.modelData.appName || (trow.modelData.user || i18n("Unknown"))
                            }
                        }
                        Cell {
                            id: hostCell
                            Layout.fillWidth: true
                            Layout.minimumWidth: adv.hostMinWidth
                            text: trow.modelData.host || i18n("No reverse DNS")
                            opacity: trow.modelData.host ? 1 : 0.7
                        }
                        FixedCell {
                            id: addrCell
                            column: 2
                            visible: adv.showAddress
                            text: Fmt.ipPort(trow.modelData.ip, trow.modelData.port)
                            font.family: "monospace"
                            opacity: 0.85
                            small: true
                        }
                        FixedCell {
                            id: protoCell
                            column: 3
                            visible: adv.showProto
                            text: trow.modelData.proto
                            opacity: 0.85
                            small: true
                        }
                        FixedCell {
                            id: stateCell
                            column: 4
                            visible: adv.showState
                            text: trow.modelData.closedAt
                                ? trow.modelData.state + " · " + i18n("%1 ago", Fmt.duration(adv.backend.now - trow.modelData.closedAt, i18nc))
                                : trow.modelData.state
                            opacity: 0.85
                            small: true
                        }
                        FixedCell {
                            id: downCell
                            column: 5
                            horizontalAlignment: Text.AlignRight
                            text: trow.modelData.closedAt || trow.modelData.rx === null ? "—" : Fmt.rate(trow.modelData.dl, adv.units)
                        }
                        FixedCell {
                            id: upCell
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
                    text: adv.queryText ? i18n("No connections match “%1”", adv.queryText) : i18n("No open connections")
                }
            }
        }

        AttributionDisabled {
            id: attributionDisabled
            visible: !adv.backend.perApp
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: Kirigami.Units.gridUnit
            onConfigure: adv.configure()
        }

        // last 24 hours strip
        Kirigami.Separator { Layout.fillWidth: true }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: adv.contentInset
            Layout.rightMargin: adv.contentInset
            Layout.topMargin: Kirigami.Units.largeSpacing
            Layout.bottomMargin: adv.contentInset
            spacing: Kirigami.Units.largeSpacing * 1.5

            id: dayRow
            readonly property var allHistory: adv.backend.history && adv.backend.history.data ? adv.backend.history.data.all : null
            readonly property var day: allHistory ? allHistory.day : null
            readonly property var totals: allHistory ? allHistory.totals : null

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Kirigami.Units.smallSpacing

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.largeSpacing
                    PlasmaComponents3.Label {
                        text: i18n("Today, by hour")
                        font: Kirigami.Theme.smallFont
                        opacity: 0.75
                    }
                    Item { Layout.fillWidth: true }
                    RowLayout {
                        spacing: Kirigami.Units.smallSpacing
                        Swatch { color: adv.backend.dlColor }
                        PlasmaComponents3.Label {
                            text: i18n("Down")
                            font: Kirigami.Theme.smallFont
                            opacity: 0.75
                        }
                    }
                    RowLayout {
                        spacing: Kirigami.Units.smallSpacing
                        Swatch { color: adv.backend.ulColor }
                        PlasmaComponents3.Label {
                            text: i18n("Up")
                            font: Kirigami.Theme.smallFont
                            opacity: 0.75
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    LayoutMirroring.enabled: false
                    LayoutMirroring.childrenInherit: true
                    columns: strip.rawMax > 0 ? 2 : 1
                    columnSpacing: Kirigami.Units.smallSpacing * 1.5
                    rowSpacing: Kirigami.Units.smallSpacing

                    ColumnLayout {
                        visible: strip.rawMax > 0
                        Layout.fillHeight: true
                        spacing: 0
                        PlasmaComponents3.Label {
                            Layout.alignment: Qt.AlignRight | Qt.AlignTop
                            text: Fmt.bytes(strip.mx, adv.units)
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            font.features: { "tnum": 1 }
                            opacity: 0.7
                        }
                        Item { Layout.fillHeight: true }
                        PlasmaComponents3.Label {
                            Layout.alignment: Qt.AlignRight | Qt.AlignBottom
                            text: "0"
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            font.features: { "tnum": 1 }
                            opacity: 0.6
                        }
                    }

                    HistoryPlot {
                        id: hourlyPlot
                        Layout.fillWidth: true
                        Layout.preferredHeight: Kirigami.Units.gridUnit * 2.6
                        periods: strip.bars
                        periodSpacing: strip.spacing
                        Accessible.name: i18n("Traffic today, by hour")
                        describePeriod: index => {
                            const bar = periods[index];
                            if (!bar)
                                return "";
                            const time = Fmt.hourlyRange(dayRow.day, index);
                            return bar.future ? i18n("%1\nLater today", time)
                                : i18n("%1\nReceived %2, sent %3", time,
                                    Fmt.bytes(bar.rx || 0, adv.units), Fmt.bytes(bar.tx || 0, adv.units));
                        }

                        Rectangle {
                            y: 0
                            width: parent.width
                            height: 1
                            color: Kirigami.Theme.textColor
                            opacity: 0.08
                        }
                        Rectangle {
                            y: Math.round(parent.height / 2)
                            width: parent.width
                            height: 1
                            color: Kirigami.Theme.textColor
                            opacity: 0.08
                        }

                        Rectangle {
                            id: futureShade
                            visible: strip.firstFutureIndex >= 0
                            x: Math.max(0, Math.round(strip.firstFutureIndex * (hourlyPlot.periodWidth + strip.spacing) - strip.spacing / 2))
                            y: 0
                            width: Math.max(0, parent.width - x)
                            height: parent.height
                            color: Kirigami.Theme.textColor
                            opacity: 0.045
                        }
                        PlasmaComponents3.Label {
                            anchors.horizontalCenter: futureShade.horizontalCenter
                            anchors.top: futureShade.top
                            anchors.topMargin: Kirigami.Units.smallSpacing
                            visible: futureShade.visible && futureShade.width >= implicitWidth + adv.contentInset * 2
                            text: i18n("Later today")
                            font: Kirigami.Theme.smallFont
                            opacity: 0.75
                        }
                        Rectangle {
                            visible: strip.firstFutureIndex > 0
                            x: futureShade.x
                            y: 0
                            width: 1
                            height: parent.height
                            color: Kirigami.Theme.textColor
                            opacity: 0.25
                        }

                        Row {
                            id: strip
                            objectName: "hourlyBars"
                            anchors.fill: parent
                            spacing: 2
                            readonly property var bars: dayRow.day ? dayRow.day.bars : []
                            readonly property int firstFutureIndex: bars.findIndex(b => !!b.future)
                            readonly property real rawMax: Fmt.maxOf(bars.map(b => (b.rx || 0) + (b.tx || 0)), 0)
                            readonly property real mx: rawMax > 0 ? Fmt.niceMax(rawMax * 1.05) : 1
                            Repeater {
                                model: strip.bars
                                Item {
                                    id: barSlot
                                    required property var modelData
                                    required property int index
                                    readonly property real rxVal: modelData.rx || 0
                                    readonly property real txVal: modelData.tx || 0
                                    readonly property real rawRxH: rxVal > 0 ? Math.max(1, Math.round(height * rxVal / strip.mx)) : 0
                                    readonly property real txH: txVal > 0 ? Math.max(1, Math.round(height * txVal / strip.mx)) : 0
                                    readonly property real rxH: rawRxH + txH > height ? Math.max(1, height - txH) : rawRxH

                                    width: hourlyPlot.periodWidth
                                    height: strip.height
                                    opacity: modelData.future ? 0.3 : 1

                                    Rectangle {
                                        anchors.fill: parent
                                        visible: barSlot.index === hourlyPlot.selectedIndex
                                        color: Qt.alpha(Kirigami.Theme.focusColor, 0.16)
                                        border.color: Kirigami.Theme.focusColor
                                    }

                                    Rectangle {
                                        id: dlBar
                                        anchors.bottom: parent.bottom
                                        width: parent.width
                                        height: barSlot.rxH
                                        radius: barSlot.txH > 0 ? 0 : 1
                                        color: adv.backend.dlColor
                                    }
                                    Rectangle {
                                        anchors.bottom: dlBar.top
                                        width: parent.width
                                        height: barSlot.txH
                                        radius: 1
                                        color: adv.backend.ulColor
                                    }

                                    PlasmaComponents3.ToolTip {
                                        visible: barSlot.index === hourlyPlot.inspectedIndex
                                        text: hourlyPlot.describePeriod(barSlot.index)
                                    }
                                }
                            }
                        }

                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: 1
                            color: Kirigami.Theme.textColor
                            opacity: 0.18
                        }
                    }

                    Item {
                        visible: strip.rawMax > 0
                    }

                    Item {
                        id: stripLabels
                        objectName: "hourlyLabels"
                        Layout.fillWidth: true
                        implicitHeight: Math.ceil(smallFontMetrics.height)
                        Repeater {
                            model: strip.bars.length > 0 ? strip.bars : [{ t: 0 }, { t: 0 }, { t: 0 }, { t: 0 }, { t: 0 }]
                            PlasmaComponents3.Label {
                                required property var modelData
                                required property int index
                                readonly property bool hasBars: strip.bars.length > 0
                                visible: hasBars
                                    ? ((index % 6 === 0 && index <= strip.bars.length - 4) || index === strip.bars.length - 1)
                                    : true
                                readonly property real center: hasBars
                                    ? index * (hourlyPlot.periodWidth + strip.spacing) + hourlyPlot.periodWidth / 2
                                    : (stripLabels.width * index / 4)
                                x: Math.max(0, Math.min(stripLabels.width - implicitWidth, Math.round(center - implicitWidth / 2)))
                                text: hasBars
                                    ? Fmt.time(modelData.t)
                                    : ["00:00", "06:00", "12:00", "18:00", "23:00"][index]
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                font.features: { "tnum": 1 }
                                opacity: 0.75
                            }
                        }
                    }
                }
            }
            GridLayout {
                columns: 3
                columnSpacing: Kirigami.Units.smallSpacing * 2.5
                rowSpacing: 3
                Layout.alignment: Qt.AlignVCenter
                readonly property var t: dayRow.totals
                PlasmaComponents3.Label { text: i18n("Today"); opacity: 0.75 }
                PlasmaComponents3.Label {
                    Layout.alignment: Qt.AlignRight
                    textFormat: Text.StyledText
                    font.features: { "tnum": 1 }
                    text: parent.t ? "<font color=\"" + adv.backend.dlColor + "\"><b>↓</b></font> " + Fmt.bytes(parent.t.today.rx, adv.units) : "—"
                }
                PlasmaComponents3.Label {
                    Layout.alignment: Qt.AlignRight
                    textFormat: Text.StyledText
                    font.features: { "tnum": 1 }
                    text: parent.t ? "<font color=\"" + adv.backend.ulColor + "\"><b>↑</b></font> " + Fmt.bytes(parent.t.today.tx, adv.units) : "—"
                }
                PlasmaComponents3.Label { text: parent.t ? Qt.locale().standaloneMonthName(new Date(parent.t.month.start * 1000).getMonth()) : ""; opacity: 0.75 }
                PlasmaComponents3.Label {
                    Layout.alignment: Qt.AlignRight
                    textFormat: Text.StyledText
                    font.features: { "tnum": 1 }
                    text: parent.t ? "<font color=\"" + adv.backend.dlColor + "\"><b>↓</b></font> " + Fmt.bytes(parent.t.month.rx, adv.units) : "—"
                }
                PlasmaComponents3.Label {
                    Layout.alignment: Qt.AlignRight
                    textFormat: Text.StyledText
                    font.features: { "tnum": 1 }
                    text: parent.t ? "<font color=\"" + adv.backend.ulColor + "\"><b>↑</b></font> " + Fmt.bytes(parent.t.month.tx, adv.units) : "—"
                }
            }
        }
    }

    component Cell: PlasmaComponents3.Label {
        id: cell
        property bool small: false
        readonly property bool elidedHovered: cellHover.hovered && truncated
        elide: Text.ElideRight
        textFormat: Text.PlainText
        verticalAlignment: Text.AlignVCenter
        font.pointSize: small ? Kirigami.Theme.smallFont.pointSize * 1.05 : Kirigami.Theme.defaultFont.pointSize * 0.95
        font.features: { "tnum": 1 }
        color: Kirigami.Theme.textColor

        HoverHandler { id: cellHover }
        PlasmaComponents3.ToolTip.text: cell.text
        PlasmaComponents3.ToolTip.visible: cell.elidedHovered
        PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
    }

    component FixedCell: Cell {
        required property int column
        Layout.minimumWidth: adv.colWidths[column]
        Layout.preferredWidth: adv.colWidths[column]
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
