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
        if (!squareCell)
            return vertical ? "vertical" : cfg.panelDisplay;
        if (cfg.panelDisplay === "icon")
            return "icon";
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
    readonly property bool dim: backend.paused || backend.unavailable
    readonly property string dlText: backend.unavailable ? "—" : Fmt.rate(backend.dl, backend.units)
    readonly property string ulText: backend.unavailable ? "—" : Fmt.rate(backend.ul, backend.units)
    readonly property string dlShort: backend.unavailable ? "—" : Fmt.short(backend.dl, backend.units)
    readonly property string ulShort: backend.unavailable ? "—" : Fmt.short(backend.ul, backend.units)
    readonly property color fg: dim ? Kirigami.Theme.disabledTextColor : Kirigami.Theme.textColor

    // Status glyph shown in front of the rates: paused / unavailable.
    readonly property string statusIcon: backend.unavailable ? "network-disconnect" : backend.paused ? "media-playback-pause" : ""

    clip: squareCell
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
    onClicked: mouse => {
        if (mouse.button === Qt.MiddleButton)
            backend.togglePause();
        else
            compact.plasmoidItem.expanded = !compact.plasmoidItem.expanded;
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
    Layout.preferredHeight: !squareCell && vertical ? verticalMode.implicitHeight + 2 * Kirigami.Units.smallSpacing : -1
    Layout.minimumHeight: Layout.preferredHeight

    // Keep the width stable while digits change: values get the width of
    // the widest text they can show.
    TextMetrics {
        id: rateMetrics
        font.pixelSize: compact.twoLineSize
        font.features: { "tnum": 1 }
        text: compact.backend.units === "binary" ? "8888 MiB/s"
              : compact.backend.units === "bits" ? "8888 Mbit/s" : "8888 MB/s"
    }
    TextMetrics {
        id: shortTwoMetrics
        font.pixelSize: compact.twoLineSize
        font.features: { "tnum": 1 }
        text: "8888M"
    }
    TextMetrics {
        id: shortLineMetrics
        font.pixelSize: compact.lineSize
        font.features: { "tnum": 1 }
        text: "8888M"
    }

    readonly property real twoLineSize: Math.max(8, Math.min(Kirigami.Theme.smallFont.pixelSize * 1.05, height * 0.33))
    readonly property real lineSize: Math.max(8, Math.min(Kirigami.Theme.defaultFont.pixelSize, height * 0.5))

    Item {
        anchors.fill: parent

        // Hover background, as the system tray draws it.
        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: Kirigami.Units.cornerRadius
            color: Kirigami.Theme.highlightColor
            opacity: compact.containsMouse ? 0.14 : (compact.plasmoidItem.expanded ? 0.2 : 0)
            visible: compact.inPanel && !compact.squareCell
            Behavior on opacity { NumberAnimation { duration: Kirigami.Units.shortDuration } }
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
            spacing: Kirigami.Units.smallSpacing * 2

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
                PlasmaComponents3.Label {
                    text: compact.dlShort
                    visible: compact.showDl
                    font.pixelSize: compact.twoLineSize
                    font.features: { "tnum": 1 }
                    color: compact.fg
                    Layout.minimumWidth: Math.ceil(shortTwoMetrics.advanceWidth)
                }
                PlasmaComponents3.Label {
                    text: compact.ulShort
                    visible: compact.showUl
                    font.pixelSize: compact.twoLineSize
                    font.features: { "tnum": 1 }
                    color: Kirigami.Theme.disabledTextColor
                    Layout.minimumWidth: Math.ceil(shortTwoMetrics.advanceWidth)
                }
            }
            LimitedBadge {
                visible: compact.backend.limited && !compact.dim
                Layout.alignment: Qt.AlignTop
            }
        }

        // ---- C · single line -----------------------------------------------
        RowLayout {
            id: lineMode
            visible: compact.mode === "line"
            anchors.centerIn: parent
            spacing: Kirigami.Units.largeSpacing

            Kirigami.Icon {
                visible: compact.statusIcon !== ""
                source: compact.statusIcon
                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                opacity: 0.7
            }
            RateLabel {
                arrow: "↓"
                arrowColor: compact.backend.dlColor
                text: compact.dlShort
                visible: compact.showDl
                pixelSize: compact.lineSize
                dim: compact.dim
                valueWidth: Math.ceil(shortLineMetrics.advanceWidth)
            }
            RateLabel {
                arrow: "↑"
                arrowColor: compact.backend.ulColor
                text: compact.ulShort
                visible: compact.showUl
                pixelSize: compact.lineSize
                dim: compact.dim
                valueWidth: Math.ceil(shortLineMetrics.advanceWidth)
            }
            LimitedBadge { visible: compact.backend.limited && !compact.dim }
        }

        // ---- D · icon only -------------------------------------------------
        Item {
            visible: compact.mode === "icon"
            anchors.centerIn: parent
            width: Math.min(compact.width, compact.height) * 0.8
            height: width

            Kirigami.Icon {
                anchors.fill: parent
                visible: compact.statusIcon !== ""
                source: compact.statusIcon
                opacity: 0.7
            }
            Canvas {
                id: arrows
                anchors.fill: parent
                visible: compact.statusIcon === ""
                property color c1: compact.backend.dlColor
                property color c2: compact.backend.ulColor
                property real a1: compact.backend.dl > 1000 ? 1 : 0.45
                property real a2: compact.backend.ul > 1000 ? 1 : 0.45
                onC1Changed: requestPaint()
                onC2Changed: requestPaint()
                onA1Changed: requestPaint()
                onA2Changed: requestPaint()
                onWidthChanged: requestPaint()
                onVisibleChanged: if (visible) requestPaint()
                onPaint: {
                    const ctx = getContext("2d");
                    ctx.reset();
                    const s = width / 22;
                    ctx.scale(s, s);
                    ctx.lineWidth = 2;
                    ctx.lineCap = "round";
                    ctx.lineJoin = "round";
                    ctx.globalAlpha = a1;
                    ctx.strokeStyle = c1;
                    ctx.beginPath();
                    ctx.moveTo(7, 4); ctx.lineTo(7, 16);
                    ctx.moveTo(3.5, 12.5); ctx.lineTo(7, 16); ctx.lineTo(10.5, 12.5);
                    ctx.stroke();
                    ctx.globalAlpha = a2;
                    ctx.strokeStyle = c2;
                    ctx.beginPath();
                    ctx.moveTo(15, 18); ctx.lineTo(15, 6);
                    ctx.moveTo(11.5, 9.5); ctx.lineTo(15, 6); ctx.lineTo(18.5, 9.5);
                    ctx.stroke();
                }
            }
            LimitedBadge {
                visible: compact.backend.limited && !compact.dim
                anchors.left: parent.left
                anchors.top: parent.top
                width: Math.min(implicitWidth, parent.width / 2)
                height: width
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
            }
            Kirigami.Icon {
                visible: compact.statusIcon !== ""
                Layout.alignment: Qt.AlignHCenter
                source: compact.statusIcon
                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                Layout.preferredHeight: Kirigami.Units.iconSizes.small
            }
            LimitedBadge {
                visible: compact.backend.limited && !compact.dim
                Layout.alignment: Qt.AlignHCenter
            }
            VerticalRate { arrow: "↓"; arrowColor: compact.backend.dlColor; rate: compact.dlShort; visible: compact.showDl }
            VerticalRate { arrow: "↑"; arrowColor: compact.backend.ulColor; rate: compact.ulShort; visible: compact.showUl }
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
            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
        }
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            horizontalAlignment: Text.AlignHCenter
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: 1
            text: verticalRate.rate
            color: compact.fg
            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
            font.features: { "tnum": 1 }
        }
    }

    component StackedRates: RowLayout {
        id: stack
        required property string download
        required property string upload
        property real arrowSpacing: Math.round(compact.twoLineSize * 0.4)
        property real valueWidth: 0
        spacing: Kirigami.Units.smallSpacing
        Kirigami.Icon {
            visible: compact.statusIcon !== ""
            source: compact.statusIcon
            Layout.preferredWidth: Kirigami.Units.iconSizes.small
            Layout.preferredHeight: Kirigami.Units.iconSizes.small
            opacity: 0.7
        }
        LimitedBadge {
            visible: compact.backend.limited && !compact.dim
            Layout.alignment: Qt.AlignVCenter
        }
        ColumnLayout {
            spacing: 0
            RateLabel {
                arrow: "↓"
                arrowColor: compact.backend.dlColor
                text: stack.download
                visible: compact.showDl
                pixelSize: compact.twoLineSize
                dim: compact.dim
                valueWidth: stack.valueWidth
                spacing: stack.arrowSpacing
            }
            RateLabel {
                arrow: "↑"
                arrowColor: compact.backend.ulColor
                text: stack.upload
                visible: compact.showUl
                pixelSize: compact.twoLineSize
                dim: compact.dim
                valueWidth: stack.valueWidth
                spacing: stack.arrowSpacing
            }
        }
    }

    component RateLabel: RowLayout {
        property string arrow
        property color arrowColor
        property alias text: value.text
        property real pixelSize
        property bool dim: false
        property real valueWidth: 0
        spacing: Math.round(pixelSize * 0.4)
        PlasmaComponents3.Label {
            text: parent.arrow
            color: parent.dim ? Kirigami.Theme.disabledTextColor : parent.arrowColor
            font.bold: true
            font.pixelSize: parent.pixelSize
        }
        PlasmaComponents3.Label {
            id: value
            Layout.minimumWidth: parent.valueWidth
            color: parent.dim ? Kirigami.Theme.disabledTextColor : Kirigami.Theme.textColor
            font.pixelSize: parent.pixelSize
            font.features: { "tnum": 1 }
        }
    }

    component LimitedBadge: Kirigami.Icon {
        source: "dialog-warning"
        implicitWidth: Kirigami.Units.iconSizes.small * 0.75
        implicitHeight: implicitWidth
        width: implicitWidth
        height: implicitWidth
    }
}
