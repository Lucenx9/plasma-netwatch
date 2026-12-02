// SPDX-License-Identifier: GPL-2.0-or-later
// Paired download/upload bars for the history view.

import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

import "Fmt.js" as Fmt

ColumnLayout {
    id: chart

    // Keep bars, axis and time labels on the same chronological axis.
    LayoutMirroring.enabled: false
    LayoutMirroring.childrenInherit: true

    // [{label, tip, rx, tx, future}]
    property var bars: []
    property color dlColor
    property color ulColor
    property string units: "bytes"
    property real barSpacing: bars.length > 14 ? 2 : 6
    property bool paired: true
    readonly property real slotSpacing: Math.min(barSpacing, plot.width / (2 * Math.max(1, bars.length)))
    readonly property real slotWidth: plot.periodWidth

    // Prefer 2–4 evenly spaced ticks and use whole bytes below the first unit prefix.
    readonly property var scale: {
        let m = 0;
        for (let i = 0; i < bars.length; i++)
            m = Math.max(m, bars[i].rx, paired ? bars[i].tx : 0);
        if (!(m > 0))
            return { max: 1, ticks: [] };
        if (m <= 1)
            return { max: 1, ticks: [1] };
        const base = units === "binary" ? 1024 : 1000;
        const u = Math.pow(base, Math.max(0, Math.floor(Math.log(m) / Math.log(base) + 1e-9)));
        const x = m / u;
        const p = Math.pow(10, Math.floor(Math.log10(x)));
        let best = null;
        for (const s of [50, 25, 20, 10, 5, 2.5, 2, 1]) { // large steps first: fewer ticks win ties
            const step = s * p / 10;
            if (u === 1 && !Number.isInteger(step))
                continue;
            const n = Math.ceil(x / step - 1e-9);
            if (n >= 2 && n <= 4 && (!best || n * step < best.n * best.step - 1e-9))
                best = { n: n, step: step };
        }
        // Near 1024, a decimal step can put the ceiling at 1500 KiB or MiB.
        if (best.n * best.step > base) {
            const nextUnit = base * u;
            return { max: nextUnit, ticks: [nextUnit / 2, nextUnit] };
        }
        const ticks = [];
        for (let k = 1; k <= best.n; k++)
            ticks.push(k * best.step * u);
        return { max: best.n * best.step * u, ticks: ticks };
    }
    readonly property real maxValue: scale.max
    // "2.50 GB" -> "2.5 GB", "5.00 GB" -> "5 GB"
    function tickText(v) {
        const locale = Qt.locale();
        const [amount, unit] = Fmt.bytes(v, units, locale).split(" ");
        if (!amount.includes(locale.decimalPoint))
            return amount + " " + unit;
        const trimmed = amount.replace(new RegExp(locale.zeroDigit + "+$"), "");
        return (trimmed.endsWith(locale.decimalPoint) ? trimmed.slice(0, -locale.decimalPoint.length) : trimmed) + " " + unit;
    }

    function describeBar(bar) {
        return bar.future ? i18n("%1\nNo data yet", bar.tip)
            : i18n("%1\nReceived %2, sent %3", bar.tip, Fmt.bytes(bar.rx, units), Fmt.bytes(bar.tx, units));
    }

    spacing: Kirigami.Units.smallSpacing

    FontMetrics { id: fm; font: Kirigami.Theme.smallFont }

    RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.topMargin: Math.ceil(fm.height / 2) // room for the top tick label
        spacing: Kirigami.Units.smallSpacing

        // Tick labels, right-aligned, vertically centred on their gridline
        Item {
            id: axis
            Layout.fillHeight: true
            implicitWidth: Math.ceil(chart.scale.ticks.reduce((w, v) => Math.max(w, fm.advanceWidth(chart.tickText(v))), 0))
            Repeater {
                model: chart.scale.ticks.length ? [0].concat(chart.scale.ticks) : []
                PlasmaComponents3.Label {
                    required property real modelData
                    width: axis.width
                    y: Math.round(axis.height * (1 - modelData / chart.maxValue)) - (modelData === 0 ? height * 0.75 : height / 2)
                    horizontalAlignment: Text.AlignRight
                    text: modelData === 0 ? (0).toLocaleString(Qt.locale(), "f", 0) : chart.tickText(modelData)
                    font: Kirigami.Theme.smallFont
                    opacity: 0.85
                }
            }
        }

        HistoryPlot {
            id: plot
            objectName: "historyPlot"
            Layout.fillWidth: true
            Layout.fillHeight: true
            periods: chart.bars
            periodSpacing: chart.slotSpacing
            describePeriod: index => chart.describeBar(chart.bars[index])

            Repeater {
                model: chart.scale.ticks
                Canvas {
                    required property real modelData
                    width: parent.width
                    height: 1
                    y: Math.round(parent.height * (1 - modelData / chart.maxValue))
                    readonly property color lineColor: Kirigami.Theme.textColor
                    onLineColorChanged: requestPaint()
                    onVisibleChanged: if (visible) requestPaint()
                    onAvailableChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    onPaint: {
                        const c = getContext("2d");
                        c.reset();
                        c.clearRect(0, 0, width, height);
                        c.strokeStyle = lineColor;
                        c.globalAlpha = 0.12;
                        c.setLineDash([3, 3]);
                        c.beginPath();
                        c.moveTo(0, 0.5);
                        c.lineTo(width, 0.5);
                        c.stroke();
                    }
                }
            }

            Row {
                id: row
                anchors.fill: parent
                spacing: chart.slotSpacing

                Repeater {
                    objectName: "historyBars"
                    model: chart.bars
                    Item {
                        id: slot
                        required property int index
                        required property var modelData
                        width: chart.slotWidth
                        height: row.height
                        opacity: modelData.future ? 0.35 : 1
                        readonly property real pairSpacing: chart.paired ? Math.min(1, width / 3) : 0
                        readonly property real barWidth: chart.paired ? (width - pairSpacing) / 2 : width

                        Rectangle {
                            anchors.fill: parent
                            visible: slot.index === plot.selectedIndex
                            color: Qt.alpha(Kirigami.Theme.focusColor, 0.16)
                            border.color: Kirigami.Theme.focusColor
                        }

                        Row {
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: parent.height
                            spacing: slot.pairSpacing
                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: slot.barWidth
                                height: Math.max(slot.modelData.rx > 0 ? 1 : 0, parent.height * slot.modelData.rx / chart.maxValue)
                                color: chart.dlColor
                                radius: 2
                                Rectangle { // square off the bottom corners
                                    anchors.bottom: parent.bottom
                                    width: parent.width
                                    height: Math.min(parent.height, 2)
                                    color: parent.color
                                }
                            }
                            Rectangle {
                                visible: chart.paired
                                anchors.bottom: parent.bottom
                                width: slot.barWidth
                                height: Math.max(slot.modelData.tx > 0 ? 1 : 0, parent.height * slot.modelData.tx / chart.maxValue)
                                color: chart.ulColor
                                radius: 2
                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    width: parent.width
                                    height: Math.min(parent.height, 2)
                                    color: parent.color
                                }
                            }
                        }

                        PlasmaComponents3.ToolTip {
                            visible: slot.index === plot.inspectedIndex
                            text: chart.describeBar(slot.modelData)
                        }
                    }
                }
            }

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Kirigami.Theme.textColor
                opacity: 0.15
            }
        }
    }

    Item {
        id: labels
        Layout.fillWidth: true
        Layout.leftMargin: axis.width + Kirigami.Units.smallSpacing // align with the plot
        implicitHeight: fm.height
        readonly property var positions: {
            fm.font; // Track font changes as well as chart dimensions.
            const result = [];
            const gap = Kirigami.Units.smallSpacing;
            let nextLeft = width + gap;
            // Start at the latest labelled period so it remains visible.
            for (let i = chart.bars.length - 1; i >= 0; --i) {
                const text = chart.bars[i].label;
                if (!text || width <= 0)
                    continue;
                const labelWidth = Math.min(width, Math.ceil(fm.advanceWidth(text)));
                const center = i * (chart.slotWidth + chart.slotSpacing) + chart.slotWidth / 2;
                const left = Math.max(0, Math.min(width - labelWidth, center - labelWidth / 2));
                if (left + labelWidth + gap <= nextLeft) {
                    result[i] = {x: left, width: labelWidth};
                    nextLeft = left;
                }
            }
            return result;
        }
        Repeater {
            objectName: "historyLabels"
            model: chart.bars
            PlasmaComponents3.Label {
                required property var modelData
                required property int index
                readonly property var geometry: labels.positions[index]
                visible: geometry !== undefined
                x: geometry?.x ?? 0
                width: geometry?.width ?? 0
                text: modelData.label
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font: fm.font
                opacity: 0.7
            }
        }
    }
}
