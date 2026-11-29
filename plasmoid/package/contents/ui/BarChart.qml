// SPDX-License-Identifier: GPL-2.0-or-later
// Paired download/upload bars for the history view.

import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

import "Fmt.js" as Fmt

ColumnLayout {
    id: chart

    // [{label, tip, rx, tx, future}]
    property var bars: []
    property color dlColor
    property color ulColor
    property string units: "bytes"
    property real barSpacing: bars.length > 14 ? 2 : 6
    property bool paired: true

    readonly property real maxValue: {
        let m = 0;
        for (let i = 0; i < bars.length; i++)
            m = Math.max(m, bars[i].rx, paired ? bars[i].tx : 0);
        return Fmt.niceMax(m * 1.05);
    }

    spacing: Kirigami.Units.smallSpacing

    Item {
        Layout.fillWidth: true
        Layout.fillHeight: true

        Repeater {
            model: [0, 0.5]
            Rectangle {
                required property real modelData
                x: 0
                width: parent.width
                y: Math.round(parent.height * modelData)
                height: 1
                color: "transparent"
                Canvas {
                    anchors.fill: parent
                    readonly property color lineColor: Kirigami.Theme.textColor
                    onLineColorChanged: requestPaint()
                    onVisibleChanged: if (visible) requestPaint()
                    onAvailableChanged: requestPaint()
                    onPaint: {
                        const c = getContext("2d");
                        c.reset();
                        c.strokeStyle = lineColor;
                        c.globalAlpha = 0.12;
                        c.setLineDash([3, 3]);
                        c.beginPath();
                        c.moveTo(0, 0.5);
                        c.lineTo(width, 0.5);
                        c.stroke();
                    }
                    onWidthChanged: requestPaint()
                }
            }
        }

        PlasmaComponents3.Label {
            z: 2
            text: Fmt.bytes(chart.maxValue, chart.units)
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            y: -height / 2 + 1
            leftPadding: 0
            rightPadding: Kirigami.Units.smallSpacing
            background: Rectangle {
                color: Kirigami.Theme.backgroundColor
            }
        }

        Row {
            id: row
            anchors.fill: parent
            spacing: chart.barSpacing

            Repeater {
                model: chart.bars
                Item {
                    id: slot
                    required property var modelData
                    width: (row.width - row.spacing * (chart.bars.length - 1)) / Math.max(1, chart.bars.length)
                    height: row.height
                    opacity: modelData.future ? 0.35 : 1

                    Row {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: parent.height
                        spacing: chart.paired ? 1 : 0
                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: chart.paired ? (parent.width - 1) / 2 : parent.width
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
                            width: (parent.width - 1) / 2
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

                    MouseArea {
                        id: hover
                        anchors.fill: parent
                        hoverEnabled: true
                    }
                    PlasmaComponents3.ToolTip {
                        visible: hover.containsMouse
                        text: slot.modelData.tip + "\n↓ " + Fmt.bytes(slot.modelData.rx, chart.units)
                              + "   ↑ " + Fmt.bytes(slot.modelData.tx, chart.units)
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

    Item {
        id: labels
        Layout.fillWidth: true
        implicitHeight: Kirigami.Theme.smallFont.pixelSize * 1.6
        readonly property real slot: (width - chart.barSpacing * (chart.bars.length - 1)) / Math.max(1, chart.bars.length)
        Repeater {
            model: chart.bars
            PlasmaComponents3.Label {
                required property var modelData
                required property int index
                readonly property real center: index * (labels.slot + chart.barSpacing) + labels.slot / 2
                // centred under its bar, but kept inside the chart
                x: Math.max(0, Math.min(labels.width - implicitWidth, center - implicitWidth / 2))
                text: modelData.label
                font: Kirigami.Theme.smallFont
                opacity: 0.7
            }
        }
    }
}
