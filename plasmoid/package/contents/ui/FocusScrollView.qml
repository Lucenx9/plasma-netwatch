// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import org.kde.plasma.components as PlasmaComponents3

PlasmaComponents3.ScrollView {
    id: view

    function revealFocusedControl() {
        const viewport = contentItem;
        const focused = Window.window?.activeFocusItem;
        if (!visible || !focused?.visible || !viewport || viewport.height <= 0)
            return;

        let parent = focused.parent;
        while (parent && parent !== viewport.contentItem)
            parent = parent.parent;
        if (!parent)
            return;

        const top = focused.mapToItem(viewport, 0, 0).y;
        const bottom = top + Math.min(focused.height, viewport.height);
        const offset = Math.min(top, 0) + Math.max(bottom - viewport.height, 0);
        if (offset)
            viewport.contentY += offset;
    }

    Connections {
        target: view.Window.window
        function onActiveFocusItemChanged() { Qt.callLater(view.revealFocusedControl); }
    }

    // A snapshot can reorder rows without changing the focused item.
    Connections {
        target: view.activeFocus ? view.Window.window?.activeFocusItem ?? null : null
        function onYChanged() {
            if (target?.visualFocus)
                Qt.callLater(view.revealFocusedControl);
        }
    }
}
