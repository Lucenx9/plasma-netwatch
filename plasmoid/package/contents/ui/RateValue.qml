// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

import "Fmt.js" as Fmt

Item {
    id: rate
    required property string units
    required property string value
    property string direction: ""
    property color directionColor: Kirigami.Theme.textColor
    property real pointSize: Kirigami.Theme.smallFont.pointSize

    implicitWidth: Math.ceil(sample.advanceWidth) + (direction ? arrow.implicitWidth + readout.spacing : 0)
    implicitHeight: readout.implicitHeight

    RowLayout {
        id: readout
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Kirigami.Units.smallSpacing

        PlasmaComponents3.Label {
            id: arrow
            visible: rate.direction !== ""
            text: rate.direction
            font.family: number.font.family
            font.pointSize: rate.pointSize
            font.bold: true
            color: rate.directionColor
        }

        PlasmaComponents3.Label {
            id: number
            Layout.preferredWidth: Math.ceil(sample.advanceWidth)
            horizontalAlignment: rate.direction ? Text.AlignLeft : Text.AlignRight
            text: rate.value
            textFormat: Text.PlainText
            font.family: Kirigami.Theme.smallFont.family
            font.pointSize: rate.pointSize
            font.features: { "tnum": 1 }
            color: Kirigami.Theme.textColor
            elide: Text.ElideRight
        }
    }

    TextMetrics {
        id: sample
        font: number.font
        text: Fmt.rateWidthSample(rate.units)
    }
}
