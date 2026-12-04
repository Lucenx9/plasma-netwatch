// SPDX-License-Identifier: GPL-2.0-or-later
// Traffic history: Day / Week / Month (billing cycle) / Year, data limit.
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.plasma.plasmoid
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras

import "Fmt.js" as Fmt

FocusScrollView {
    id: page
    required property var backend
    property bool active: false
    property string range: "week"
    property string iface: "all"
    signal configure()

    onActiveChanged: if (active) backend.fetchHistory()

    readonly property string units: backend.units
    readonly property var hist: backend.history
    readonly property var interfaces: hist?.interfaces ?? []
    readonly property int interfaceIndex: iface === "all" ? -1 : interfaces.findIndex(i => i.name === iface)
    readonly property var rangeData: hist?.data?.[interfaceIndex < 0 ? "all" : iface] ?? hist?.data?.all ?? null
    readonly property var cur: rangeData ? rangeData[range] : null

    function d(t) {
        return new Date(t * 1000);
    }

    readonly property var bars: {
        if (!cur)
            return [];
        const out = [];
        const n = cur.bars.length;
        for (let i = 0; i < n; i++) {
            const b = cur.bars[i];
            const dt = d(b.t);
            let label = "", tip = "";
            if (range === "day") {
                label = i % 6 === 0 ? Fmt.time(b.t) : "";
                tip = Fmt.hourlyRange(cur, i);
            } else if (range === "week") {
                label = i === n - 1 ? i18n("Today") : Qt.locale().dayName(dt.getDay(), Locale.ShortFormat);
                tip = (dt).toLocaleDateString(Qt.locale(), Locale.LongFormat);
            } else if (range === "month") {
                label = i % 7 === 0 ? String(dt.getDate()) : "";
                tip = (dt).toLocaleDateString(Qt.locale(), Locale.LongFormat);
            } else {
                label = Qt.locale().monthName(dt.getMonth(), Locale.NarrowFormat);
                tip = Qt.formatDate(dt, "MMMM yyyy");
            }
            out.push({ label: label, tip: tip, rx: b.rx, tx: b.tx, future: b.future });
        }
        return out;
    }

    readonly property string period: {
        if (!cur)
            return "";
        const s = d(cur.start), e = d(cur.end - 1);
        if (range === "day")
            return i18n("Today, %1", Qt.formatDate(s, "d MMM"));
        if (range === "week")
            return Qt.formatDate(s, "d MMM") + " – " + Qt.formatDate(e, "d MMM");
        if (range === "month")
            return i18n("%1 – %2 · billing cycle", Qt.formatDate(s, "d MMM"), Qt.formatDate(e, "d MMM"));
        return Qt.formatDate(s, "MMM yyyy") + " – " + Qt.formatDate(e, "MMM yyyy");
    }
    readonly property real sumRx: bars.reduce((a, b) => a + b.rx, 0)
    readonly property real sumTx: bars.reduce((a, b) => a + b.tx, 0)

    readonly property real gutter: Kirigami.Units.smallSpacing * 3

    contentWidth: availableWidth
    PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff

    ColumnLayout {
        width: page.availableWidth
        spacing: page.gutter

        PlasmaExtras.PlaceholderMessage {
            visible: !page.cur
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.gridUnit * 4
            iconName: "view-history"
            text: i18n("No history yet")
            explanation: i18n("Traffic totals are saved once a minute.")
        }

        GridLayout {
            id: controlsGrid
            visible: !!page.cur
            Layout.fillWidth: true
            Layout.margins: page.gutter
            Layout.bottomMargin: 0
            columnSpacing: Kirigami.Units.smallSpacing * 2
            rowSpacing: Kirigami.Units.smallSpacing
            readonly property bool narrow: width > 0 && width < (segBox.implicitWidth + ifaceBox.implicitWidth + columnSpacing)
            columns: narrow ? 1 : 2

            // Segmented Day / Week / Month / Year control
            Item {
                Layout.fillWidth: true
                implicitWidth: segBox.implicitWidth
                implicitHeight: segBox.implicitHeight

                Rectangle {
                    id: segBox
                    width: controlsGrid.narrow ? parent.width : Math.min(parent.width, implicitWidth)
                    implicitWidth: seg.implicitWidth + 2
                    implicitHeight: seg.implicitHeight + 2
                    radius: Kirigami.Units.cornerRadius / 2
                    color: "transparent"
                    border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.2)
                    RowLayout {
                        id: seg
                        anchors.fill: parent
                        anchors.margins: 1
                        spacing: 0
                        Repeater {
                            model: [["day", i18n("Day")], ["week", i18n("Week")], ["month", i18n("Month")], ["year", i18n("Year")]]
                            PlasmaComponents3.ToolButton {
                                required property var modelData
                                Layout.fillWidth: controlsGrid.narrow
                                leftPadding: Kirigami.Units.smallSpacing * 1.5
                                rightPadding: Kirigami.Units.smallSpacing * 1.5
                                text: modelData[1]
                                checkable: true
                                checked: page.range === modelData[0]
                                onClicked: {
                                    page.range = modelData[0];
                                    checked = Qt.binding(() => page.range === modelData[0]);
                                }
                                QQC2.ButtonGroup.group: rangeGroup
                                Accessible.name: i18n("Show %1", text)
                            }
                        }
                    }
                    QQC2.ButtonGroup { id: rangeGroup }
                }
            }
            PlasmaComponents3.ComboBox {
                id: ifaceBox
                implicitWidth: implicitContentWidth + leftPadding + rightPadding
                Layout.fillWidth: controlsGrid.narrow
                Layout.maximumWidth: controlsGrid.width
                Layout.alignment: controlsGrid.narrow ? Qt.AlignLeft : Qt.AlignRight
                model: [i18n("All interfaces")].concat(page.interfaces.map(i => i.name))
                currentIndex: page.interfaceIndex + 1
                onActivated: index => page.iface = index === 0 ? "all" : page.interfaces[index - 1].name
            }
        }

        GridLayout {
            visible: !!page.cur
            Layout.fillWidth: true
            Layout.leftMargin: page.gutter
            Layout.rightMargin: page.gutter
            columns: width < periodLabel.implicitWidth + legend.implicitWidth + columnSpacing ? 1 : 2
            columnSpacing: Kirigami.Units.largeSpacing
            rowSpacing: Kirigami.Units.smallSpacing
            PlasmaComponents3.Label {
                id: periodLabel
                objectName: "historyPeriod"
                Layout.fillWidth: true
                text: page.period
                font: Kirigami.Theme.smallFont
                opacity: 0.75
                elide: Text.ElideRight
            }
            RowLayout {
                id: legend
                objectName: "historyLegend"
                spacing: Kirigami.Units.largeSpacing
                HistoryKey { swatchColor: page.backend.dlColor; text: i18n("Received %1", Fmt.bytes(page.sumRx, page.units)) }
                HistoryKey { swatchColor: page.backend.ulColor; text: i18n("Sent %1", Fmt.bytes(page.sumTx, page.units)) }
            }
        }

        BarChart {
            visible: !!page.cur
            Layout.fillWidth: true
            Layout.leftMargin: page.gutter
            Layout.rightMargin: page.gutter
            Layout.topMargin: Kirigami.Units.smallSpacing
            Layout.preferredHeight: Math.min(Kirigami.Units.gridUnit * 9, Math.max(Kirigami.Units.gridUnit * 6, page.height * 0.31))
            bars: page.bars
            dlColor: page.backend.dlColor
            ulColor: page.backend.ulColor
            units: page.units
        }

        // Monthly data limit
        ViewBox {
            readonly property var lim: page.hist ? page.hist.limit : null
            visible: !!lim && lim.enabled && page.interfaceIndex < 0
            Layout.fillWidth: true
            Layout.leftMargin: page.gutter
            Layout.rightMargin: page.gutter
            implicitHeight: limCol.implicitHeight + Kirigami.Units.smallSpacing * 4

            ColumnLayout {
                id: limCol
                anchors.fill: parent
                anchors.margins: Kirigami.Units.smallSpacing * 2
                spacing: Kirigami.Units.smallSpacing
                readonly property var lim: parent.lim || ({ used: 0, limit: 1, end: 0, warnPercent: 90 })
                readonly property real frac: lim.limit > 0 ? lim.used / lim.limit : 0
                RowLayout {
                    Layout.fillWidth: true
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        wrapMode: Text.Wrap
                        text: i18n("Monthly data limit")
                        font.weight: Font.DemiBold
                    }
                    PlasmaComponents3.Label {
                        text: i18n("Resets %1", Qt.formatDate(page.d(limCol.lim.end), "d MMM"))
                        font: Kirigami.Theme.smallFont
                        opacity: 0.75
                    }
                }
                PlasmaComponents3.ProgressBar {
                    Layout.fillWidth: true
                    from: 0
                    to: 1
                    value: Math.min(1, limCol.frac)
                }
                RowLayout {
                    Layout.fillWidth: true
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        wrapMode: Text.Wrap
                        objectName: "limitUsage"
                        text: i18n("%1 of %2 used", Fmt.bytes(limCol.lim.used), Fmt.bytes(limCol.lim.limit))
                        font: Kirigami.Theme.smallFont
                        color: limCol.lim.warn ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.textColor
                        opacity: limCol.lim.warn ? 1 : 0.75
                    }
                    PlasmaComponents3.Label {
                        text: i18n("Warn at %1%", limCol.lim.warnPercent)
                        font: Kirigami.Theme.smallFont
                        opacity: 0.75
                    }
                }
            }
        }

        // Totals table
        ViewBox {
            id: totalsBox
            visible: !!page.cur
            Layout.fillWidth: true
            Layout.leftMargin: page.gutter
            Layout.rightMargin: page.gutter
            implicitHeight: tbl.implicitHeight

            readonly property var t: page.rangeData ? page.rangeData.totals : null
            readonly property string receivedTitle: i18n("Received")
            readonly property string sentTitle: i18n("Sent")
            readonly property real columnWidth: Math.ceil(Math.max(
                totalsHeaderMetrics.advanceWidth(receivedTitle), totalsHeaderMetrics.advanceWidth(sentTitle),
                totalsValueMetrics.advanceWidth))

            FontMetrics {
                id: totalsHeaderMetrics
                font: Kirigami.Theme.smallFont
            }
            TextMetrics {
                id: totalsValueMetrics
                font: Kirigami.Theme.defaultFont
                text: Fmt.decimal(88.88, 2) + (page.units === "binary" ? " MiB" : " MB")
            }

            ColumnLayout {
                id: tbl
                width: parent.width
                spacing: 0
                TotalsRow { header: true; c1: i18n("Period"); c2: totalsBox.receivedTitle; c3: totalsBox.sentTitle }
                Kirigami.Separator { Layout.fillWidth: true; opacity: 0.6 }
                TotalsRow {
                    objectName: "historyTodayTotals"
                    readonly property var v: totalsBox.t ? totalsBox.t.today : null
                    c1: i18n("Today"); c2: v ? Fmt.bytes(v.rx, page.units) : "—"; c3: v ? Fmt.bytes(v.tx, page.units) : "—"
                }
                TotalsRow {
                    alt: true
                    readonly property var v: totalsBox.t ? totalsBox.t.week : null
                    c1: i18n("Last 7 days"); c2: v ? Fmt.bytes(v.rx, page.units) : "—"; c3: v ? Fmt.bytes(v.tx, page.units) : "—"
                }
                TotalsRow {
                    readonly property var v: totalsBox.t ? totalsBox.t.month : null
                    c1: v ? Qt.locale().standaloneMonthName(page.d(v.start).getMonth()) : ""
                    c2: v ? Fmt.bytes(v.rx, page.units) : "—"; c3: v ? Fmt.bytes(v.tx, page.units) : "—"
                }
            }
        }

        PlasmaComponents3.ToolButton {
            Layout.leftMargin: page.gutter
            Layout.bottomMargin: page.gutter
            icon.name: "configure"
            text: i18n("Configure History…")
            onYChanged: if (visualFocus) Qt.callLater(page.revealFocusedControl)
            onClicked: page.configure()
        }
    }

    component HistoryKey: RowLayout {
        id: key
        required property color swatchColor
        property alias text: label.text
        spacing: Kirigami.Units.smallSpacing
        Swatch { color: key.swatchColor }
        PlasmaComponents3.Label {
            id: label
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            font.features: { "tnum": 1 }
        }
    }

    component TotalsRow: Rectangle {
        id: totalRow
        property bool header: false
        property bool alt: false
        property string c1
        property string c2
        property string c3
        readonly property real valueWidth: Math.max(0, Math.min(totalsBox.columnWidth, (r.width - r.spacing * 2) / 3))
        Layout.fillWidth: true
        implicitHeight: r.implicitHeight + Kirigami.Units.smallSpacing * 2
        color: alt ? Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.03) : "transparent"
        RowLayout {
            id: r
            anchors.fill: parent
            anchors.leftMargin: Kirigami.Units.smallSpacing * 2
            anchors.rightMargin: Kirigami.Units.smallSpacing * 2
            TotalsLabel { header: totalRow.header; Layout.fillWidth: true; text: totalRow.c1 }
            TotalsLabel { header: totalRow.header; columnWidth: totalRow.valueWidth; text: totalRow.c2 }
            TotalsLabel { header: totalRow.header; columnWidth: totalRow.valueWidth; text: totalRow.c3 }
        }
    }

    component TotalsLabel: PlasmaComponents3.Label {
        required property bool header
        property real columnWidth: -1
        Layout.minimumWidth: Math.max(0, columnWidth)
        Layout.preferredWidth: columnWidth
        Layout.maximumWidth: columnWidth
        horizontalAlignment: columnWidth < 0 ? Text.AlignLeft : Text.AlignRight
        font.family: header ? Kirigami.Theme.smallFont.family : Kirigami.Theme.defaultFont.family
        font.pointSize: header ? Kirigami.Theme.smallFont.pointSize : Kirigami.Theme.defaultFont.pointSize
        font.features: { "tnum": 1 }
        opacity: header ? 0.75 : 1
        elide: Text.ElideRight
    }
}
