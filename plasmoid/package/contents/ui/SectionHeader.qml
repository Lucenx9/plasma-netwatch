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
    PlasmaComponents3.ToolButton {
        id: linkBtn
        visible: sh.link !== ""
        flat: true
        topPadding: 2
        bottomPadding: 2
        leftPadding: Kirigami.Units.smallSpacing
        rightPadding: Kirigami.Units.smallSpacing
        implicitHeight: contentItem.implicitHeight + topPadding + bottomPadding
        text: sh.link + " →"
        font: Kirigami.Theme.smallFont
        Accessible.role: Accessible.Link
        onClicked: sh.linkActivated()

        HoverHandler {
            cursorShape: Qt.PointingHandCursor
        }

        contentItem: PlasmaComponents3.Label {
            text: linkBtn.text
            font: linkBtn.font
            color: Kirigami.Theme.linkColor
            horizontalAlignment: Text.AlignRight
            verticalAlignment: Text.AlignVCenter
        }
    }
}
