// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import org.kde.plasma.configuration

ConfigModel {
    ConfigCategory {
        name: i18n("Monitoring")
        icon: "network-workgroup"
        source: "ConfigMonitoring.qml"
    }
    ConfigCategory {
        name: i18n("Appearance")
        icon: "preferences-desktop-theme-global"
        source: "ConfigAppearance.qml"
    }
    ConfigCategory {
        name: i18n("History")
        icon: "view-history"
        source: "ConfigHistory.qml"
    }
    ConfigCategory {
        name: i18n("Updates")
        icon: "system-software-update"
        source: "ConfigUpdates.qml"
    }
}
