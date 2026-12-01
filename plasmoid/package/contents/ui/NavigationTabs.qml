// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

PlasmaComponents3.TabBar {
    id: tabs

    required property string view
    property bool hasConnectionFilter: false
    signal navigate(string destination)

    readonly property string activeTab: view === "app" ? "apps" : view
    readonly property var destinations: ["overview", "apps", "conns", "history"]
    currentIndex: destinations.indexOf(activeTab)
    position: PlasmaComponents3.TabBar.Header

    // Arrow keys change the tab index without clicking a tab button.
    onCurrentIndexChanged: {
        const destination = destinations[currentIndex];
        if (destination && destination !== activeTab)
            navigate(destination);
    }

    readonly property real naturalWidth: overviewTab.implicitWidth + appsTab.implicitWidth
        + connsTab.implicitWidth + historyTab.implicitWidth
    readonly property real roomForTabs: Math.max(0, availableWidth - spacing * (destinations.length - 1))

    PageTab { id: overviewTab; text: i18n("Overview") }
    PageTab { id: appsTab; text: i18n("Applications"); onClicked: if (tabs.view === "app") tabs.navigate("apps") }
    PageTab { id: connsTab; text: i18n("Connections"); onClicked: if (tabs.hasConnectionFilter) tabs.navigate("conns") }
    PageTab { id: historyTab; text: i18n("History") }

    component PageTab: PlasmaComponents3.TabButton {
        width: tabs.roomForTabs < tabs.naturalWidth
            ? implicitWidth * tabs.roomForTabs / tabs.naturalWidth
            : implicitWidth + (tabs.roomForTabs - tabs.naturalWidth) / tabs.destinations.length
        PlasmaComponents3.ToolTip.text: text
        PlasmaComponents3.ToolTip.visible: width < implicitWidth && (hovered || visualFocus)
        PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
    }
}
