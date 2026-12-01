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
    property var sampleOffsets: []
    property bool showLegend: true
    property real fixedMaximum: Plasmoid.configuration?.autoScale === false ? Plasmoid.configuration.fixedMaximumMB * 1e6 : 0
    property real plotHeight: Kirigami.Units.gridUnit * 4

    readonly property bool hasWindow: sampleStart > 0 && sampleEnd > sampleStart
    readonly property var downloadRates: dl ?? []
    readonly property var uploadRates: ul ?? []
    readonly property int sampleCount: Math.max(downloadRates.length, uploadRates.length)
    readonly property var samplePositions: {
        const startMs = Math.trunc(sampleStart * 1000);
        const endMs = Math.trunc(sampleEnd * 1000);
        const duration = endMs - startMs;
        if (hasWindow && duration > 0 && sampleOffsets?.length === sampleCount
                && sampleOffsets[sampleCount - 1] === 0
                && sampleOffsets.every((offset, i) => Number.isSafeInteger(offset)
                    && offset >= -duration && (i === 0 || offset >= sampleOffsets[i - 1])))
            return sampleOffsets.map(offset => (duration + offset) / duration);
        return Array.from({ length: sampleCount }, (_, i) => sampleCount === 1 ? 1 : i / (sampleCount - 1));
    }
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
        return formatTime(timestamp, Math.floor(sampleStart) === Math.floor(sampleEnd));
    }

    function formatTime(timestamp, milliseconds, locale = Qt.locale()) {
        const shortTime = locale.timeFormat(Locale.ShortFormat);
        // Mask literals while retaining token offsets into the original format.
        const fields = shortTime.replace(/''|'[^']*'/g, literal => "x".repeat(literal.length));
        const seconds = fields.match(/s+/);
        const token = seconds ?? fields.match(/m+/);
        const date = new Date(timestamp * 1000);
        if (!token)
            return Qt.formatTime(date, shortTime);

        const separator = fields.match(/[hH]+([^a-zA-Z]+)m+/)?.[1] ?? ":";
        const wholeSeconds = seconds ? "" : separator + "ss";
        const fraction = milliseconds ? locale.decimalPoint + "zzz" : "";
        const end = token.index + token[0].length;
        return Qt.formatTime(date, shortTime.slice(0, end) + wholeSeconds + fraction + shortTime.slice(end));
    }

    function nearestSample(fraction) {
        for (let i = 0; i < samplePositions.length - 1; i++) {
            if (fraction < (samplePositions[i] + samplePositions[i + 1]) / 2)
                return i;
        }
        return samplePositions.length - 1;
    }

    function sampleRateLabel(rates, index) {
        const rate = rates[index];
        return rateLabel(rate, displayUnit(rate));
    }

    function sampleTimeLabel(index) {
        if (index < 0 || !Number.isFinite(sampleEnd) || sampleEnd <= 0)
            return i18n("Time unavailable");
        // Older snapshots only know the last interval's end.
        const offset = index === sampleCount - 1 ? 0
            : sampleOffsets?.length === sampleCount ? sampleOffsets[index] : undefined;
        if (!Number.isSafeInteger(offset))
            return i18n("Time unavailable");
        const endMs = Math.trunc(sampleEnd * 1000);
        const second = Math.floor((endMs + offset) / 1000);
        const sharesSecond = [index - 1, index + 1].some(i =>
            Number.isSafeInteger(sampleOffsets?.[i]) && Math.floor((endMs + sampleOffsets[i]) / 1000) === second);
        return formatTime((endMs + offset) / 1000, sharesSecond);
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
        clip: false
        Layout.preferredHeight: Math.round(chart.plotHeight) + captionSpace
        Layout.minimumHeight: 2 * (maximum.implicitHeight + Kirigami.Units.smallSpacing) + captionSpace
        border.color: graph.activeFocus && chart.sampleCount > 0
            ? Kirigami.Theme.focusColor : Qt.alpha(Kirigami.Theme.textColor, 0.12)

        // The plot always runs from oldest on the left to newest on the right.
        LayoutMirroring.enabled: false
        LayoutMirroring.childrenInherit: true

        readonly property real inset: Kirigami.Units.smallSpacing * 2
        readonly property real captionSpace: caption.visible ? caption.implicitHeight + Kirigami.Units.smallSpacing : 0
        readonly property real verticalInset: Math.ceil(maximum.implicitHeight / 2) + Kirigami.Units.smallSpacing
        readonly property real labelWidth: Math.ceil(Math.max(axisSample.advanceWidth, maximum.implicitWidth))
        readonly property color axisColor: Qt.alpha(Kirigami.Theme.textColor, 0.18)
        readonly property int axisUnit: chart.displayUnit(graph.maxValue)

        TextMetrics {
            id: axisSample
            font: maximum.font
            text: Fmt.rateWidthSample(chart.units)
        }

        TrafficGraph {
            id: graph
            z: 1
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                bottom: parent.bottom
                leftMargin: frame.labelWidth + frame.inset * 2
                rightMargin: frame.inset
                topMargin: frame.verticalInset
                bottomMargin: frame.verticalInset + frame.captionSpace
            }
            dl: chart.downloadRates
            ul: chart.uploadRates
            samplePositions: chart.samplePositions
            dlColor: chart.dlColor
            ulColor: chart.ulColor
            fixedMax: chart.fixedMaximum > 0 ? chart.fixedMaximum : chart.roundedMaximum
            gridLines: midpoint.visible ? 1 : 0
            lineWidth: 2
            fillOpacity: 0.17
            activeFocusOnTab: chart.sampleCount > 0

            Accessible.role: Accessible.Chart
            Accessible.name: i18n("Recent download and upload rates")
            Accessible.focusable: activeFocusOnTab
            Accessible.description: {
                if (inspecting)
                    return readout.fullText;
                if (chart.hasWindow)
                    return i18n("Samples from %1 to %2. Scale from zero to %3.",
                        chart.clockLabel(chart.sampleStart), chart.clockLabel(chart.sampleEnd), maximum.text);
                return i18n("Oldest samples on the left, latest on the right. Scale from zero to %1.", maximum.text);
            }

            property int keyboardIndex: -1
            readonly property int lastIndex: chart.sampleCount - 1
            readonly property real hoverFraction: Math.max(0, Math.min(1, hover.point.position.x / Math.max(1, width)))
            readonly property int selectedIndex: activeFocus && keyboardIndex >= 0 ? Math.min(keyboardIndex, lastIndex)
                : hover.hovered ? chart.nearestSample(hoverFraction) : lastIndex
            readonly property bool inspecting: chart.sampleCount > 0 && (hover.hovered || activeFocus)
            readonly property real sampleX: width * (chart.samplePositions[selectedIndex] ?? 0)

            function selectSample(index) {
                keyboardIndex = Math.max(0, Math.min(index, lastIndex));
            }

            Keys.onLeftPressed: graph.selectSample(graph.selectedIndex - 1)
            Keys.onRightPressed: graph.selectSample(graph.selectedIndex + 1)
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Home || event.key === Qt.Key_End) {
                    graph.selectSample(event.key === Qt.Key_Home ? 0 : graph.lastIndex);
                    event.accepted = true;
                }
            }
            onActiveFocusChanged: if (!activeFocus) keyboardIndex = -1

            HoverHandler {
                id: hover
                onPointChanged: graph.keyboardIndex = -1
            }

            Rectangle {
                id: crosshair
                visible: graph.inspecting
                x: Math.max(0, Math.min(graph.width - width, Math.floor(graph.sampleX)))
                width: 1
                height: graph.height
                color: Qt.alpha(Kirigami.Theme.textColor, 0.45)
            }

            SampleMarker {
                rate: chart.uploadRates[graph.selectedIndex]
                color: "transparent"
                border.color: chart.ulColor
                border.width: 2
                width: 10
                radius: width / 2
            }

            SampleMarker {
                rate: chart.downloadRates[graph.selectedIndex]
                color: chart.dlColor
                border.color: Kirigami.Theme.textColor
                width: 8
                radius: width / 2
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

        Item {
            id: caption
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Kirigami.Units.smallSpacing
            implicitHeight: oldest.implicitHeight
            visible: chart.sampleCount > 0
            LayoutMirroring.enabled: false
            LayoutMirroring.childrenInherit: true

            RowLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: frame.labelWidth + frame.inset * 2
                anchors.rightMargin: frame.inset
                layoutDirection: Qt.LeftToRight
                // Keep the time range in view whenever it clears the centered sample readout.
                visible: !graph.inspecting || (readout.textLeft >= x + oldest.implicitWidth + spacing
                    && readout.textRight <= x + width - latest.implicitWidth - spacing)

                ChartLabel {
                    id: oldest
                    text: chart.hasWindow ? chart.clockLabel(chart.sampleStart)
                        : i18nc("Oldest sample on the network rate chart", "Oldest")
                    font.features: { "tnum": 1 }
                }
                Item { Layout.fillWidth: true }
                ChartLabel {
                    id: latest
                    text: chart.hasWindow ? chart.clockLabel(chart.sampleEnd)
                        : i18nc("Latest sample on the network rate chart", "Latest")
                    font.features: { "tnum": 1 }
                }
            }

            ChartLabel {
                id: readout
                anchors.fill: parent
                anchors.leftMargin: frame.inset
                anchors.rightMargin: frame.inset
                visible: graph.inspecting
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                font.features: { "tnum": 1 }
                Accessible.ignored: true

                readonly property real textLeft: x + (width - implicitWidth) / 2
                readonly property real textRight: textLeft + implicitWidth
                readonly property string time: chart.sampleTimeLabel(graph.selectedIndex)
                readonly property string download: chart.sampleRateLabel(chart.downloadRates, graph.selectedIndex)
                readonly property string upload: chart.sampleRateLabel(chart.uploadRates, graph.selectedIndex)
                readonly property string fullText: i18n("%1 · Download %2 · Upload %3", time, download, upload)
                text: fullMetrics.advanceWidth <= width ? fullText
                    : i18nc("Chart sample time and rates, with arrows for download and upload", "%1 · ↓ %2 · ↑ %3",
                        time, download, upload)

                TextMetrics {
                    id: fullMetrics
                    font: readout.font
                    text: readout.fullText
                }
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

    component SampleMarker: Rectangle {
        required property var rate

        visible: graph.inspecting && Number.isFinite(rate)
        x: graph.sampleX - width / 2
        y: visible ? graph.rateY(rate) - height / 2 : 0
        height: width
        border.width: 1
        border.color: Kirigami.Theme.textColor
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
