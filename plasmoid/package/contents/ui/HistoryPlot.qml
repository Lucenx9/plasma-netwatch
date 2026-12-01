// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick

Item {
    id: plot

    required property var periods
    required property var describePeriod

    readonly property int lastRecordedIndex: {
        const firstFuture = periods.findIndex(period => period.future);
        return (firstFuture < 0 ? periods.length : firstFuture) - 1;
    }
    property int keyboardIndex: -1
    readonly property int selectedIndex: activeFocus
        ? (keyboardIndex < 0 ? lastRecordedIndex : Math.min(keyboardIndex, lastRecordedIndex)) : -1

    activeFocusOnTab: lastRecordedIndex >= 0
    Accessible.role: Accessible.Chart
    Accessible.name: i18n("Traffic history")
    Accessible.focusable: activeFocusOnTab
    Accessible.description: selectedIndex >= 0 ? describePeriod(selectedIndex)
        : i18n("Use the arrow keys to inspect each period.")

    onActiveFocusChanged: if (!activeFocus) keyboardIndex = -1
    Keys.onLeftPressed: if (lastRecordedIndex >= 0) keyboardIndex = Math.max(0, selectedIndex - 1)
    Keys.onRightPressed: if (lastRecordedIndex >= 0) keyboardIndex = Math.min(lastRecordedIndex, selectedIndex + 1)
    Keys.onPressed: event => {
        if (lastRecordedIndex >= 0 && (event.key === Qt.Key_Home || event.key === Qt.Key_End)) {
            keyboardIndex = event.key === Qt.Key_Home ? 0 : lastRecordedIndex;
            event.accepted = true;
        }
    }
}
