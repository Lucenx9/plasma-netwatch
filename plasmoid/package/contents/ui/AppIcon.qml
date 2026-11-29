// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import org.kde.kirigami as Kirigami

Item {
    id: appIcon
    required property string iconName

    Kirigami.Icon {
        id: symbolic
        anchors.fill: parent
        // Use the icon theme's small, foreground-aware variant when available.
        source: appIcon.width > 0 && appIcon.width <= Kirigami.Units.iconSizes.small
                && appIcon.iconName && !appIcon.iconName.includes("/") && appIcon.iconName !== "application-x-executable"
              ? (appIcon.iconName.endsWith("-symbolic") ? appIcon.iconName : appIcon.iconName + "-symbolic") : ""
        fallback: ""
        readonly property bool ready: status === Kirigami.Icon.Ready
        visible: ready
        isMask: true
    }

    Kirigami.Icon {
        anchors.fill: parent
        visible: !symbolic.ready
        fallback: /(?:firefox|chromium|google-chrome|brave-browser|vivaldi|microsoft-edge)/i.test(appIcon.iconName)
                  ? "internet-web-browser" : "applications-other"
        source: symbolic.ready ? "" : (appIcon.iconName && appIcon.iconName !== "application-x-executable" ? appIcon.iconName : fallback)
    }
}
