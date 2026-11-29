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
        readonly property real download: Math.max(0, bar.dlFraction)
        readonly property real upload: Math.max(0, bar.ulFraction)
        readonly property real total: download + upload
        readonly property real availableWidth: bar.width * Math.min(1, total) - spacing

        height: parent.height
        spacing: download > 0 && upload > 0 ? Math.min(1, bar.width * Math.min(download, upload) / 2) : 0
        Rectangle { height: parent.height; width: parent.total > 0 ? parent.availableWidth * parent.download / parent.total : 0; color: bar.dlColor }
        Rectangle { height: parent.height; width: parent.total > 0 ? parent.availableWidth * parent.upload / parent.total : 0; color: bar.ulColor }
    }
}
