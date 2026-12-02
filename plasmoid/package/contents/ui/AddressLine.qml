// SPDX-License-Identifier: GPL-2.0-or-later
// "173.194.182.73:443 · QUIC · Firefox": address in monospace, details in the UI font.
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

RowLayout {
    property alias address: addr.text
    property alias details: rest.text
    spacing: 0
    opacity: 0.7

    PlasmaComponents3.Label {
        id: addr
        font.family: "monospace"
        font.pointSize: Kirigami.Theme.smallFont.pointSize
        textFormat: Text.PlainText
        color: Kirigami.Theme.textColor
        // shrinks (with an ellipsis) only after the details are gone
        Layout.fillWidth: true
        Layout.minimumWidth: Math.min(implicitWidth, Kirigami.Units.gridUnit * 6)
        Layout.maximumWidth: implicitWidth
        elide: Text.ElideRight
    }
    PlasmaComponents3.Label {
        id: rest
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredWidth: 0
        visible: text !== ""
        text: ""
        font: Kirigami.Theme.smallFont
        textFormat: Text.PlainText
        color: Kirigami.Theme.textColor
        elide: Text.ElideRight
    }
}
