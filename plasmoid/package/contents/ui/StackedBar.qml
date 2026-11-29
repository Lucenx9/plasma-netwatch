// SPDX-License-Identifier: GPL-2.0-or-later
// Thin download+upload share bar.
import QtQuick
import org.kde.kirigami as Kirigami

Rectangle {
    id: bar
    property real dlFraction: 0
    property real ulFraction: 0
    property color dlColor
    property color ulColor

    implicitHeight: 3
    radius: height / 2
    color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.08)
    clip: true

    Row {
        height: parent.height
        spacing: bar.dlFraction > 0 && bar.ulFraction > 0 ? 1 : 0
        Rectangle { height: parent.height; width: bar.width * Math.min(1, bar.dlFraction); color: bar.dlColor }
        Rectangle { height: parent.height; width: bar.width * Math.min(1, bar.ulFraction); color: bar.ulColor }
    }
}
