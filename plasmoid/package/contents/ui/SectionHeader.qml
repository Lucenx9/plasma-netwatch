// SPDX-License-Identifier: GPL-2.0-or-later
// Bold section title with an optional link on the right ("All 10 →").
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

RowLayout {
    id: sh
    property alias title: t.text
    property string link: ""
    signal linkActivated()

    Layout.fillWidth: true
    spacing: Kirigami.Units.smallSpacing

    PlasmaComponents3.Label {
        id: t
        Layout.fillWidth: true
        font.weight: Font.DemiBold
        elide: Text.ElideRight
    }
    PlasmaComponents3.Label {
        visible: sh.link !== ""
        text: sh.link + " →"
        font: Kirigami.Theme.smallFont
        color: Kirigami.Theme.linkColor
        Accessible.role: Accessible.Link
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: sh.linkActivated()
        }
    }
}
