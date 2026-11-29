// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import org.kde.kirigami as Kirigami

Item {
    id: appIcon
    required property string iconName

    // A small palette-backed tile separates fine icon details from dense rows.
    Rectangle {
        anchors.fill: parent
        anchors.margins: -1
        visible: appIcon.width > 0 && appIcon.width <= Kirigami.Units.iconSizes.small
        radius: Kirigami.Units.cornerRadius / 2
        readonly property bool dark: Kirigami.Theme.backgroundColor.hslLightness < Kirigami.Theme.textColor.hslLightness
        color: Qt.tint(Kirigami.Theme.backgroundColor, Qt.alpha(Kirigami.Theme.textColor, dark ? 0.20 : 0.06))
        border.color: Qt.alpha(Kirigami.Theme.textColor, 0.18)
    }

    Kirigami.Icon {
        anchors.fill: parent
        fallback: /(?:firefox|chromium|google-chrome|brave-browser|vivaldi|microsoft-edge)/i.test(appIcon.iconName)
                  ? "internet-web-browser" : "applications-other"
        source: appIcon.iconName && appIcon.iconName !== "application-x-executable" ? appIcon.iconName : fallback
    }
}
