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
    signal focusFallback(int reason)

    Layout.fillWidth: true
    spacing: Kirigami.Units.smallSpacing

    PlasmaComponents3.Label {
        id: t
        Layout.fillWidth: true
        font.weight: Font.DemiBold
        elide: Text.ElideRight
    }
    PlasmaComponents3.ToolButton {
        id: linkButton
        visible: sh.link !== ""
        onVisibleChanged: if (!visible && activeFocus && sh.visible) sh.focusFallback(focusReason)
        text: sh.link
        flat: true
        font: Kirigami.Theme.smallFont
        topPadding: 0
        bottomPadding: 0
        implicitHeight: implicitContentHeight + Kirigami.Units.smallSpacing
        Accessible.name: sh.title + " · " + text
        onClicked: sh.linkActivated()

        contentItem: RowLayout {
            spacing: Kirigami.Units.smallSpacing
            PlasmaComponents3.Label {
                text: linkButton.text
                font: linkButton.font
            }
            Kirigami.Icon {
                source: linkButton.mirrored ? "go-previous-symbolic" : "go-next-symbolic"
                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                Layout.preferredHeight: Kirigami.Units.iconSizes.small
            }
        }
    }
}
