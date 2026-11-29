// SPDX-License-Identifier: GPL-2.0-or-later
// Section title and optional navigation action.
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
    PlasmaComponents3.ToolButton {
        visible: sh.link !== ""
        text: sh.link
        icon.name: mirrored ? "go-previous-symbolic" : "go-next-symbolic"
        icon.width: Kirigami.Units.iconSizes.small
        icon.height: Kirigami.Units.iconSizes.small
        flat: true
        font: Kirigami.Theme.smallFont
        topPadding: 0
        bottomPadding: 0
        implicitHeight: implicitContentHeight + Kirigami.Units.smallSpacing
        Accessible.name: sh.title + " · " + text
        onClicked: sh.linkActivated()
    }
}
