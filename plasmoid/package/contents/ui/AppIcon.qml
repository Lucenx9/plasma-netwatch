// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import org.kde.kirigami as Kirigami

Kirigami.Icon {
    required property string iconName
    // A missing application icon is common in remote or sandboxed sessions.
    fallback: /(?:firefox|chromium|google-chrome|brave-browser|vivaldi|microsoft-edge)/i.test(iconName)
              ? "internet-web-browser" : "applications-other"
    source: iconName && iconName !== "application-x-executable" ? iconName : fallback
}
