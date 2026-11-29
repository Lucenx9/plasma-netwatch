// SPDX-License-Identifier: GPL-2.0-or-later
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasmoid

import "Fmt.js" as Fmt

ColumnLayout {
    id: chart

    required property var dl
    required property var ul
    required property color dlColor
    required property color ulColor
    required property string units
    property real sampleStart: 0
    property real sampleEnd: 0
    property bool showLegend: true
    property real fixedMaximum: Plasmoid.configuration.autoScale ? 0 : Plasmoid.configuration.fixedMaximumMB * 1e6
    property real plotHeight: Kirigami.Units.gridUnit * 4

    readonly property bool hasWindow: sampleStart > 0 && sampleEnd > sampleStart
    readonly property var downloadRates: dl ?? []
    readonly property var uploadRates: ul ?? []
    readonly property int sampleCount: Math.max(downloadRates.length, uploadRates.length)
    readonly property var scale: Fmt._scale(units)
    readonly property real roundedMaximum: {
        const peak = Math.max(Fmt.maxOf(downloadRates), Fmt.maxOf(uploadRates));
        if (peak <= 0)
            return scale.base / scale.mul;
        const unitIndex = displayUnit(peak);
        const unit = Math.pow(scale.base, unitIndex);
        const target = Math.max(2, peak * scale.mul) / unit;
        const magnitude = Math.pow(10, Math.floor(Math.log10(target)));
        const steps = [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10];
        const ceiling = steps.find(step => step * magnitude >= target) * magnitude;
        const rounded = unitIndex < scale.names.length - 1 ? Math.min(ceiling, scale.base) : ceiling;
        return Math.max(peak, rounded * unit / scale.mul);
    }

    function displayUnit(rate) {
        let value = rate * scale.mul;
        let index = 0;
        while (value >= scale.base && index < scale.names.length - 1) {
            value /= scale.base;
            index++;
        }
        return index;
    }

    function rateLabel(rate, unitIndex) {
        if (!Number.isFinite(rate))
            return "—";
        const value = rate * scale.mul / Math.pow(scale.base, unitIndex);
        const places = value < 10 ? 2 : value < 100 ? 1 : 0;
        const rounded = Number(value.toFixed(places));
        const decimals = String(rounded).split(".")[1]?.length ?? 0;
        return rounded.toLocaleString(Qt.locale(), "f", decimals) + " " + scale.names[unitIndex] + "/s";
    }

    function clockLabel(timestamp) {
        const format = Math.floor(sampleStart) === Math.floor(sampleEnd) ? "HH:mm:ss.zzz" : "HH:mm:ss";
        return Qt.formatTime(new Date(timestamp * 1000), format);
    }

    function plotRates(rates) {
        // One measured interval has a single average rate across the window.
        return rates.length === 1 ? [rates[0], rates[0]] : rates;
    }

    function hoverRateLabel(rates, fraction) {
        const rate = rates[Math.round(fraction * (rates.length - 1))];
        return rateLabel(rate, displayUnit(rate));
    }

    spacing: Kirigami.Units.smallSpacing

    RowLayout {
        Layout.fillWidth: true
        visible: chart.showLegend
        spacing: Kirigami.Units.smallSpacing * 3

        SeriesKey { swatchColor: chart.dlColor; text: i18n("Download") }
        SeriesKey { swatchColor: chart.ulColor; text: i18n("Upload") }
    }

    ViewBox {
        id: frame
        Layout.fillWidth: true
        Layout.preferredHeight: chart.plotHeight
        Layout.minimumHeight: 2 * (maximum.implicitHeight + Kirigami.Units.smallSpacing)

        // The plot always runs from oldest on the left to newest on the right.
        LayoutMirroring.enabled: false
        LayoutMirroring.childrenInherit: true

        readonly property real inset: Kirigami.Units.smallSpacing * 2
        readonly property real verticalInset: Math.ceil(maximum.implicitHeight / 2) + Kirigami.Units.smallSpacing
        readonly property real labelWidth: Math.max(maximum.implicitWidth, midpoint.implicitWidth, baseline.implicitWidth)
        readonly property color axisColor: Qt.alpha(Kirigami.Theme.textColor, 0.18)
        readonly property int axisUnit: chart.displayUnit(graph.maxValue)

        TrafficGraph {
            id: graph
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                bottom: parent.bottom
                leftMargin: frame.labelWidth + frame.inset * 2
                rightMargin: frame.inset
                topMargin: frame.verticalInset
                bottomMargin: frame.verticalInset
            }
            dl: chart.plotRates(chart.downloadRates)
            ul: chart.plotRates(chart.uploadRates)
            dlColor: chart.dlColor
            ulColor: chart.ulColor
            fixedMax: chart.fixedMaximum > 0 ? chart.fixedMaximum : chart.roundedMaximum
            gridLines: midpoint.visible ? 1 : 0
            lineWidth: 2
            fillOpacity: 0.17

            Accessible.role: Accessible.Chart
            Accessible.name: i18n("Recent download and upload rates")
            Accessible.description: chart.hasWindow
                ? i18n("Samples from %1 to %2. Scale from zero to %3.",
                       chart.clockLabel(chart.sampleStart), chart.clockLabel(chart.sampleEnd), maximum.text)
                : i18n("Oldest samples on the left, latest on the right. Scale from zero to %1.", maximum.text)

            readonly property real hoverFraction: Math.max(0, Math.min(1, hover.point.position.x / Math.max(1, width)))
            readonly property int hoverIndex: Math.round(hoverFraction * (chart.sampleCount - 1))
            readonly property real hoverSample: chart.sampleCount > 1 ? hoverIndex / (chart.sampleCount - 1) : hoverFraction
            readonly property bool inspecting: hover.hovered && chart.sampleCount > 0

            HoverHandler { id: hover }

            Rectangle {
                visible: graph.inspecting
                x: Math.min(graph.width - width, Math.round(graph.hoverSample * graph.width))
                width: 1
                height: graph.height
                color: Qt.alpha(Kirigami.Theme.textColor, 0.45)
            }

            PlasmaComponents3.ToolTip {
                visible: graph.inspecting
                x: Math.max(0, Math.min(graph.width - implicitWidth, graph.hoverSample * graph.width - implicitWidth / 2))
                text: i18n("Download %1\nUpload %2",
                    chart.hoverRateLabel(chart.downloadRates, graph.hoverSample),
                    chart.hoverRateLabel(chart.uploadRates, graph.hoverSample))
            }
        }

        Rectangle {
            anchors.left: graph.left
            anchors.right: graph.right
            anchors.top: graph.top
            height: 1
            color: frame.axisColor
        }
        Rectangle {
            anchors.left: graph.left
            anchors.right: graph.right
            anchors.bottom: graph.bottom
            height: 1
            color: frame.axisColor
        }

        AxisLabel {
            id: maximum
            anchors.verticalCenter: graph.top
            text: chart.rateLabel(graph.maxValue, frame.axisUnit)
        }
        AxisLabel {
            id: midpoint
            anchors.verticalCenter: graph.verticalCenter
            visible: graph.height >= 2 * (implicitHeight + Kirigami.Units.smallSpacing)
            text: chart.rateLabel(graph.maxValue / 2, frame.axisUnit)
        }
        AxisLabel {
            id: baseline
            anchors.verticalCenter: graph.bottom
            text: i18nc("Zero on the network rate chart", "0")
        }
    }

    Item {
        Layout.fillWidth: true
        implicitHeight: timeLabels.implicitHeight
        visible: chart.sampleCount > 0
        LayoutMirroring.enabled: false
        LayoutMirroring.childrenInherit: true

        RowLayout {
            id: timeLabels
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: frame.labelWidth + frame.inset * 2
            anchors.rightMargin: frame.inset
            layoutDirection: Qt.LeftToRight

            ChartLabel {
                text: chart.hasWindow ? chart.clockLabel(chart.sampleStart)
                    : i18nc("Oldest sample on the network rate chart", "Oldest")
                font.features: { "tnum": 1 }
            }
            Item { Layout.fillWidth: true }
            ChartLabel {
                text: chart.hasWindow ? chart.clockLabel(chart.sampleEnd)
                    : i18nc("Latest sample on the network rate chart", "Latest")
                font.features: { "tnum": 1 }
            }
        }
    }

    component ChartLabel: PlasmaComponents3.Label {
        font: Kirigami.Theme.smallFont
        opacity: 0.85
    }

    component AxisLabel: ChartLabel {
        anchors.right: graph.left
        anchors.rightMargin: frame.inset
        font.features: { "tnum": 1 }
    }

    component SeriesKey: RowLayout {
        id: key
        property color swatchColor
        property alias text: label.text

        spacing: Kirigami.Units.smallSpacing
        Swatch { color: key.swatchColor }
        ChartLabel { id: label }
    }
}
