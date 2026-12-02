// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick

Repeater {
    id: rows
    required property Item view
    signal focusFallback(int reason)

    function restoreFocus(index, reason) {
        const focused = view.Window.window?.activeFocusItem;
        if (!view.visible || (focused && focused !== view))
            return;
        for (let offset = 0; offset < count; ++offset) {
            for (const candidate of [itemAt(index + offset), itemAt(index - offset - 1)]) {
                if (candidate?.activeFocusOnTab && candidate.visible && candidate.enabled) {
                    candidate.forceActiveFocus(reason);
                    return;
                }
            }
        }
        focusFallback(reason);
    }

    onItemRemoved: (index, item) => {
        if (item.activeFocus)
            Qt.callLater(restoreFocus, index, item.focusReason);
    }
}
