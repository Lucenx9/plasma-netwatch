// SPDX-License-Identifier: GPL-2.0-or-later
// Panel representation. Modes (Appearance → Panel display):
//   two   – two-line rates (default)
//   graph – mini graph with short rates
//   line  – single line, short units
//   icon  – icon only, rates in the tooltip
// A standalone vertical panel stacks the graph and short rates.

import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

import "Fmt.js" as Fmt

MouseArea {
    id: compact

    required property var backend
    required property var plasmoidItem

    readonly property var cfg: plasmoidItem.plasmoid.configuration
    readonly property bool vertical: plasmoidItem.plasmoid.formFactor === PlasmaCore.Types.Vertical
    readonly property bool inPanel: plasmoidItem.plasmoid.formFactor === PlasmaCore.Types.Horizontal || vertical
    readonly property bool squareCell: (plasmoidItem.plasmoid.containmentDisplayHints
                                        & PlasmaCore.Types.ContainmentForcesSquarePlasmoids) !== 0
    // A tray delegate owns both dimensions. Measure the candidates independently
    // of the displayed mode so resizing the cell can restore a richer view.
    readonly property string mode: {
        if (cfg.panelDisplay === "icon")
            return "icon";
        if (!squareCell)
            return vertical ? "vertical" : cfg.panelDisplay;
        const layout = cfg.panelDisplay === "graph" ? graphMode : cfg.panelDisplay === "line" ? lineMode : twoLine;
        if (fitsCell(layout))
            return cfg.panelDisplay;
        // The tray already spaces its cells, so the fallback can use the full width.
        return fitsCell(shortRates, 0) ? "short" : "icon";
    }

    function fitsCell(layout, padding = Kirigami.Units.smallSpacing) {
        return layout.implicitWidth + 2 * padding <= width
            && layout.implicitHeight <= height;
    }

    readonly property bool showDl: cfg.showDownload || !cfg.showUpload
    readonly property bool showUl: cfg.showUpload
    readonly property bool dim: backend.paused || !backend.available
    readonly property string dlText: backend.available ? Fmt.rate(backend.dl, backend.units) : "—"
    readonly property string ulText: backend.available ? Fmt.rate(backend.ul, backend.units) : "—"
    readonly property string dlShort: backend.available ? Fmt.short(backend.dl, backend.units) : "—"
    readonly property string ulShort: backend.available ? Fmt.short(backend.ul, backend.units) : "—"
    readonly property color fg: backend.available ? Kirigami.Theme.textColor : Kirigami.Theme.disabledTextColor

    // Status glyph shown in front of the rates: paused / unavailable.
    readonly property string statusIcon: backend.unavailable ? "network-disconnect" : backend.paused ? "media-playback-pause" : ""

    clip: squareCell
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
    property bool expandedAtPress: false
    onPressed: expandedAtPress = plasmoidItem.expanded
    onClicked: mouse => {
        if (mouse.button === Qt.MiddleButton)
            backend.togglePause();
        else
            compact.plasmoidItem.expanded = !compact.expandedAtPress;
    }

    Layout.preferredWidth: {
        if (squareCell || vertical)
            return -1;
        const padding = Kirigami.Units.smallSpacing * 2;
        switch (mode) {
        case "two": return twoLine.implicitWidth + padding;
        case "graph": return graphMode.implicitWidth + padding;
        case "line": return lineMode.implicitWidth + padding;
        default: return height;
        }
    }
    Layout.minimumWidth: Layout.preferredWidth
    Layout.maximumWidth: squareCell || vertical ? Infinity : Layout.preferredWidth
    Layout.preferredHeight: {
        if (squareCell || !vertical)
            return -1;
        return cfg.panelDisplay === "icon" ? width : verticalMode.implicitHeight + 2 * Kirigami.Units.smallSpacing;
    }
    Layout.minimumHeight: Layout.preferredHeight

    // Keep the width stable while digits change: values get the width of
    // the widest text they can show.
    TextMetrics {
        id: rateMetrics
        font.pixelSize: compact.twoLineSize
        font.features: { "tnum": 1 }
        text: Fmt.rateWidthSample(compact.backend.units)
    }
    TextMetrics {
        id: shortTwoMetrics
        font.pixelSize: compact.twoLineSize
        font.features: { "tnum": 1 }
        text: Fmt.shortWidthSample(compact.backend.units)
    }
    TextMetrics {
        id: shortLineMetrics
        font.pixelSize: compact.lineSize
        font.features: { "tnum": 1 }
        text: Fmt.shortWidthSample(compact.backend.units)
    }

    TextMetrics {
        id: verticalMetrics
        font.family: Kirigami.Theme.smallFont.family
        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
        font.features: { "tnum": 1 }
        text: Fmt.shortWidthSample(compact.backend.units)
    }
    readonly property int verticalRateSize: Math.max(1, Math.floor(verticalMetrics.font.pixelSize
        * Math.min(1, width / Math.max(1, verticalMetrics.advanceWidth))))

    readonly property real twoLineSize: Math.max(8, Math.min(Kirigami.Theme.smallFont.pixelSize * 1.05, height * 0.33))
    readonly property real lineSize: Math.max(8, Math.min(Kirigami.Theme.defaultFont.pixelSize, height * 0.5))

    Item {
        anchors.fill: parent

        // Plasma draws its own expanded indicator.
        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: Kirigami.Units.cornerRadius
            color: Kirigami.Theme.highlightColor
            opacity: compact.pressed ? 0.18 : (compact.containsMouse && !compact.plasmoidItem.expanded ? 0.1 : 0)
            visible: compact.inPanel && !compact.squareCell
        }

        // ---- A · two-line rates --------------------------------------------
        StackedRates {
            id: twoLine
            visible: compact.mode === "two"
            anchors.centerIn: parent
            download: compact.dlText
            upload: compact.ulText
            valueWidth: Math.ceil(rateMetrics.advanceWidth)
        }
        StackedRates {
            id: shortRates
            visible: compact.mode === "short"
            anchors.centerIn: parent
            download: compact.dlShort
            upload: compact.ulShort
            arrowSpacing: 1
            valueWidth: Math.ceil(shortTwoMetrics.advanceWidth)
        }

        // ---- B · graph with inline rate ------------------------------------
        RowLayout {
            id: graphMode
            visible: compact.mode === "graph"
            anchors.centerIn: parent
            spacing: Kirigami.Units.smallSpacing

            Rectangle {
                Layout.preferredWidth: compact.squareCell ? Kirigami.Units.gridUnit * 2 : Math.round(compact.height * 1.75)
                Layout.preferredHeight: compact.squareCell ? Math.min(compact.height, Math.round(Layout.preferredWidth * 0.56))
                                                          : Math.round(compact.height * 0.72)
                radius: 3
                color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.08)
                clip: true
                opacity: compact.dim ? 0.5 : 1
                TrafficGraph {
                    anchors.fill: parent
                    dl: compact.backend.dlHist
                    ul: compact.backend.ulHist
                    dlColor: compact.backend.dlColor
                    ulColor: compact.backend.ulColor
                    showDownload: compact.showDl
                    showUpload: compact.showUl
                    filled: compact.cfg.graphStyle !== "line"
                    drawGrid: false
                    fillOpacity: 0.3
                    fixedMax: 0
                }
                Kirigami.Icon {
                    visible: compact.statusIcon !== ""
                    anchors.centerIn: parent
                    source: compact.statusIcon
                    width: Kirigami.Units.iconSizes.small
                    height: width
                }
            }
            ColumnLayout {
                spacing: 0
                RateLabel {
                    arrow: "↓"
                    arrowColor: compact.backend.dlColor
                    text: compact.dlShort
                    visible: compact.showDl
                    pixelSize: compact.twoLineSize
                    spacing: 1
                    valueWidth: Math.ceil(shortTwoMetrics.advanceWidth)
                }
                RateLabel {
                    arrow: "↑"
                    arrowColor: compact.backend.ulColor
                    text: compact.ulShort
                    visible: compact.showUl
                    pixelSize: compact.twoLineSize
                    spacing: 1
                    valueWidth: Math.ceil(shortTwoMetrics.advanceWidth)
                }
            }
        }

        // ---- C · single line -----------------------------------------------
        RowLayout {
            id: lineMode
            visible: compact.mode === "line"
            anchors.centerIn: parent
            spacing: Kirigami.Units.largeSpacing

            RateLabel {
                arrow: "↓"
                statusIcon: compact.statusIcon
                arrowColor: compact.backend.dlColor
                text: compact.dlShort
                visible: compact.showDl
                pixelSize: compact.lineSize
                valueWidth: Math.ceil(shortLineMetrics.advanceWidth)
            }
            RateLabel {
                arrow: "↑"
                statusIcon: compact.showDl ? "" : compact.statusIcon
                arrowColor: compact.backend.ulColor
                text: compact.ulShort
                visible: compact.showUl
                pixelSize: compact.lineSize
                valueWidth: Math.ceil(shortLineMetrics.advanceWidth)
            }
        }

        // ---- D · icon only -------------------------------------------------
        Item {
            visible: compact.mode === "icon"
            anchors.centerIn: parent
            width: Math.floor(Math.min(compact.width, compact.height) * (compact.squareCell ? 1 : 0.8))
            height: width

            Kirigami.Icon {
                anchors.fill: parent
                visible: compact.statusIcon !== ""
                source: compact.statusIcon
            }
            Canvas {
                id: arrows
                anchors.fill: parent
                visible: compact.statusIcon === ""
                readonly property color foreground: Kirigami.Theme.textColor
                readonly property color downloadInk: Kirigami.ColorUtils.linearInterpolation(compact.backend.dlColor, foreground, 0.4)
                readonly property color uploadInk: Kirigami.ColorUtils.linearInterpolation(compact.backend.ulColor, foreground, 0.4)
                readonly property bool downloading: compact.backend.dl > 1000
                readonly property bool uploading: compact.backend.ul > 1000
                onForegroundChanged: requestPaint()
                onDownloadInkChanged: requestPaint()
                onUploadInkChanged: requestPaint()
                onDownloadingChanged: requestPaint()
                onUploadingChanged: requestPaint()
                onWidthChanged: requestPaint()
                onVisibleChanged: if (visible) requestPaint()
                Connections {
                    target: compact
                    function onShowDlChanged() { arrows.requestPaint(); }
                    function onShowUlChanged() { arrows.requestPaint(); }
                }
                onPaint: {
                    const ctx = getContext("2d");
                    ctx.reset();
                    ctx.clearRect(0, 0, width, height);
                    const s = width / 22;
                    ctx.scale(s, s);
                    ctx.lineCap = "round";
                    ctx.lineJoin = "round";
                    if (compact.showDl)
                        drawArrow(ctx, compact.showUl ? 7 : 11, 4, 16, downloadInk, downloading);
                    if (compact.showUl)
                        drawArrow(ctx, compact.showDl ? 15 : 11, 18, 6, uploadInk, uploading);
                }

                function drawArrow(ctx, x, start, end, color, active) {
                    const wing = end - Math.sign(end - start) * 3.5;
                    ctx.lineWidth = active ? 2 : 1.6;
                    ctx.globalAlpha = active ? 1 : 0.75;
                    ctx.strokeStyle = active ? color : foreground;
                    ctx.beginPath();
                    ctx.moveTo(x, start); ctx.lineTo(x, end);
                    ctx.moveTo(x - 3.5, wing); ctx.lineTo(x, end); ctx.lineTo(x + 3.5, wing);
                    ctx.stroke();
                }
            }
        }

        // ---- E · vertical panel --------------------------------------------
        ColumnLayout {
            id: verticalMode
            visible: compact.mode === "vertical"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            spacing: Kirigami.Units.smallSpacing
            width: compact.width
            readonly property bool fitsInline: verticalRates.implicitWidth <= width - Kirigami.Units.smallSpacing

            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: Math.max(0, Math.min(parent.width - 2 * Kirigami.Units.smallSpacing, Kirigami.Units.gridUnit * 2))
                Layout.preferredHeight: Math.round(Layout.preferredWidth * 0.56)
                radius: 2
                clip: true
                color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.08)
                opacity: compact.dim ? 0.5 : 1
                TrafficGraph {
                    anchors.fill: parent
                    dl: compact.backend.dlHist
                    ul: compact.backend.ulHist
                    dlColor: compact.backend.dlColor
                    ulColor: compact.backend.ulColor
                    showDownload: compact.showDl
                    showUpload: compact.showUl
                    filled: compact.cfg.graphStyle !== "line"
                    drawGrid: false
                    lineWidth: 1.2
                    fillOpacity: 0.35
                    fixedMax: 0
                }
                Kirigami.Icon {
                    visible: compact.statusIcon !== ""
                    anchors.centerIn: parent
                    source: compact.statusIcon
                    width: Math.min(Kirigami.Units.iconSizes.small, parent.width, parent.height)
                    height: width
                }
            }
            StackedRates {
                id: verticalRates
                visible: verticalMode.fitsInline
                Layout.alignment: Qt.AlignHCenter
                download: compact.dlShort
                upload: compact.ulShort
                pixelSize: verticalMetrics.font.pixelSize
                valueWidth: Math.ceil(verticalMetrics.advanceWidth)
                arrowSpacing: Kirigami.Units.smallSpacing / 2
                showStatus: false
            }
            VerticalRate { arrow: "↓"; arrowColor: compact.backend.dlColor; rate: compact.dlShort; visible: compact.showDl && !verticalMode.fitsInline }
            VerticalRate { arrow: "↑"; arrowColor: compact.backend.ulColor; rate: compact.ulShort; visible: compact.showUl && !verticalMode.fitsInline }
        }
    }

    component VerticalRate: ColumnLayout {
        id: verticalRate
        required property string arrow
        required property color arrowColor
        required property string rate
        spacing: 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        PlasmaComponents3.Label {
            Layout.alignment: Qt.AlignHCenter
            text: verticalRate.arrow
            color: compact.dim ? Kirigami.Theme.disabledTextColor : verticalRate.arrowColor
            font.bold: true
            font.pixelSize: compact.verticalRateSize
        }
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            horizontalAlignment: Text.AlignHCenter
            text: verticalRate.rate
            color: compact.fg
            font.family: verticalMetrics.font.family
            font.pixelSize: compact.verticalRateSize
            font.features: { "tnum": 1 }
        }
    }

    component StackedRates: ColumnLayout {
        id: stack
        required property string download
        required property string upload
        property real pixelSize: compact.twoLineSize
        property bool showStatus: true
        property real arrowSpacing: Math.round(pixelSize * 0.4)
        property real valueWidth: 0
        spacing: 0
        RateLabel {
            arrow: "↓"
            statusIcon: stack.showStatus ? compact.statusIcon : ""
            arrowColor: compact.backend.dlColor
            text: stack.download
            visible: compact.showDl
            pixelSize: stack.pixelSize
            valueWidth: stack.valueWidth
            spacing: stack.arrowSpacing
        }
        RateLabel {
            arrow: "↑"
            statusIcon: stack.showStatus && !compact.showDl ? compact.statusIcon : ""
            arrowColor: compact.backend.ulColor
            text: stack.upload
            visible: compact.showUl
            pixelSize: stack.pixelSize
            valueWidth: stack.valueWidth
            spacing: stack.arrowSpacing
        }
    }

    component RateLabel: RowLayout {
        id: rateLabel
        property string statusIcon: ""
        property string arrow
        property color arrowColor
        property alias text: value.text
        property real pixelSize
        property real valueWidth: 0
        spacing: Math.round(pixelSize * 0.4)
        Item {
            // The status symbol uses the same space as the first direction arrow.
            implicitWidth: Math.max(direction.implicitWidth, Math.ceil(rateLabel.pixelSize))
            implicitHeight: direction.implicitHeight
            PlasmaComponents3.Label {
                id: direction
                anchors.centerIn: parent
                visible: rateLabel.statusIcon === ""
                text: rateLabel.arrow
                color: compact.dim ? Kirigami.Theme.disabledTextColor : rateLabel.arrowColor
                font.bold: true
                font.pixelSize: rateLabel.pixelSize
            }
            Kirigami.Icon {
                anchors.centerIn: parent
                visible: rateLabel.statusIcon !== ""
                source: rateLabel.statusIcon
                width: Math.min(parent.width, parent.height)
                height: width
            }
        }
        PlasmaComponents3.Label {
            id: value
            Layout.preferredWidth: rateLabel.valueWidth
            Layout.minimumWidth: rateLabel.valueWidth
            horizontalAlignment: compact.mode === "line" ? Text.AlignLeft : Text.AlignRight
            color: compact.fg
            font.pixelSize: parent.pixelSize
            font.features: { "tnum": 1 }
        }
    }
}
