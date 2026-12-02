// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick

Item {
    id: plot

    required property var periods
    required property var describePeriod
    property real periodSpacing: 0

    readonly property real periodWidth: Math.max(0,
        (width - periodSpacing * Math.max(0, periods.length - 1)) / Math.max(1, periods.length))
    readonly property int hoveredIndex: {
        if (!pointer.hovered || periodWidth <= 0)
            return -1;
        const x = pointer.point.position.x;
        const stride = periodWidth + periodSpacing;
        const index = Math.floor(x / stride);
        return index >= 0 && index < periods.length && x - index * stride < periodWidth ? index : -1;
    }
    readonly property int lastRecordedIndex: {
        const firstFuture = periods.findIndex(period => period.future);
        return (firstFuture < 0 ? periods.length : firstFuture) - 1;
    }
    property int keyboardIndex: -1
    property bool keyboardInspecting: false
    readonly property int selectedIndex: activeFocus
        ? (keyboardIndex < 0 ? lastRecordedIndex : Math.min(keyboardIndex, lastRecordedIndex)) : -1
    readonly property int inspectedIndex: activeFocus && keyboardInspecting ? selectedIndex
        : hoveredIndex >= 0 ? hoveredIndex : selectedIndex

    activeFocusOnTab: lastRecordedIndex >= 0
    Accessible.role: Accessible.Chart
    Accessible.name: i18n("Traffic history")
    Accessible.focusable: activeFocusOnTab
    Accessible.description: selectedIndex >= 0 ? describePeriod(selectedIndex)
        : i18n("Use the arrow keys to inspect each period.")

    HoverHandler {
        id: pointer
        property point previousPosition: Qt.point(-1, -1)
        onPointChanged: {
            const position = point.scenePosition;
            if (position.x !== previousPosition.x || position.y !== previousPosition.y) {
                previousPosition = position;
                plot.keyboardInspecting = false;
            }
        }
    }

    function inspectPeriod(index) {
        keyboardIndex = Math.max(0, Math.min(index, lastRecordedIndex));
        keyboardInspecting = true;
    }

    onActiveFocusChanged: if (!activeFocus) {
        keyboardIndex = -1;
        keyboardInspecting = false;
    }
    Keys.onLeftPressed: if (lastRecordedIndex >= 0) inspectPeriod(selectedIndex - 1)
    Keys.onRightPressed: if (lastRecordedIndex >= 0) inspectPeriod(selectedIndex + 1)
    Keys.onPressed: event => {
        if (lastRecordedIndex >= 0 && (event.key === Qt.Key_Home || event.key === Qt.Key_End)) {
            inspectPeriod(event.key === Qt.Key_Home ? 0 : lastRecordedIndex);
            event.accepted = true;
        }
    }
}
