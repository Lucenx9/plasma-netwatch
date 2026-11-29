// SPDX-License-Identifier: GPL-2.0-or-later
// Download/upload graph over the recent samples.

import QtQuick
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

import "Fmt.js" as Fmt

Canvas {
    id: graph

    property var dl: []
    property var ul: []
    property var samplePositions: []
    property color dlColor: "#3daee9"
    property color ulColor: "#9b59b6"
    property bool filled: Plasmoid.configuration?.graphStyle !== "line"
    property bool showUpload: true
    property bool showDownload: true
    property real fixedMax: Plasmoid.configuration?.autoScale === false ? Plasmoid.configuration.fixedMaximumMB * 1e6 : 0
    property int gridLines: 3
    property bool drawGrid: true
    property real lineWidth: 1.5
    property real fillOpacity: 0.22
    property real headroom: 1.15

    readonly property real maxValue: {
        if (fixedMax > 0)
            return fixedMax;
        const m = Math.max(showDownload ? Fmt.maxOf(dl) : 0, showUpload ? Fmt.maxOf(ul) : 0);
        return Math.max(1000, m * headroom);
    }

    onDlChanged: requestPaint()
    onUlChanged: requestPaint()
    onSamplePositionsChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onDlColorChanged: requestPaint()
    onUlColorChanged: requestPaint()
    onFilledChanged: requestPaint()
    onMaxValueChanged: requestPaint()
    onShowDownloadChanged: requestPaint()
    onShowUploadChanged: requestPaint()
    onDrawGridChanged: requestPaint()
    onGridLinesChanged: requestPaint()
    onLineWidthChanged: requestPaint()
    onFillOpacityChanged: requestPaint()
    // Paints requested while hidden (e.g. on another page, or nothing new
    // arriving while paused) must still show up; so must theme changes.
    onVisibleChanged: if (visible) requestPaint()
    onAvailableChanged: requestPaint()
    readonly property color gridColor: Kirigami.Theme.textColor
    onGridColorChanged: requestPaint()

    function rateY(rate) {
        const inset = Math.min(height, lineWidth);
        return height - Math.max(0, Math.min(1, rate / maxValue)) * (height - inset) - inset / 2;
    }

    function _series(ctx, data, color, fill) {
        const n = data.length;
        if (n === 0)
            return;
        const w = width, h = height;
        const sampleX = i => w * (samplePositions[i] ?? (n === 1 ? 1 : i / (n - 1)));
        const trace = () => {
            ctx.beginPath();
            ctx.moveTo(0, rateY(data[0]));
            for (let i = 0; i < n; i++)
                ctx.lineTo(sampleX(i), rateY(data[i]));
        };
        trace();
        if (fill) {
            ctx.save();
            ctx.lineTo(sampleX(n - 1), h);
            ctx.lineTo(0, h);
            ctx.closePath();
            ctx.globalAlpha = fillOpacity;
            ctx.fillStyle = color;
            ctx.fill();
            ctx.restore();
            trace();
        }
        ctx.lineWidth = lineWidth;
        ctx.strokeStyle = color;
        ctx.lineJoin = "round";
        ctx.stroke();
    }

    onPaint: {
        const ctx = getContext("2d");
        ctx.reset();
        ctx.clearRect(0, 0, width, height);
        if (drawGrid && gridLines > 0) {
            ctx.save();
            ctx.strokeStyle = gridColor;
            ctx.globalAlpha = 0.12;
            ctx.lineWidth = 1;
            ctx.setLineDash([3, 3]);
            for (let g = 1; g <= gridLines; g++) {
                const gy = Math.round(height * g / (gridLines + 1)) + 0.5;
                ctx.beginPath();
                ctx.moveTo(0, gy);
                ctx.lineTo(width, gy);
                ctx.stroke();
            }
            ctx.restore();
        }
        if (showDownload)
            _series(ctx, dl, dlColor, filled);
        if (showUpload)
            _series(ctx, ul, ulColor, filled);
    }
}
