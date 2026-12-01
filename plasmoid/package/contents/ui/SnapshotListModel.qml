// SPDX-License-Identifier: GPL-2.0-or-later
import QtQml.Models

ListModel {
    // A hidden view has no pending snapshot. Keep its rows and scroll state.
    // An application snapshot can contain long histories that list rows never display.
    property var payloadFields: null
    property var rows: null
    onRowsChanged: if (rows !== null) reconcile()

    function adjacentItemIndex(index, step, accepts = null) {
        for (let next = index + step; next >= 0 && next < count; next += step) {
            const row = JSON.parse(get(next).payload);
            if (!row.isHeader && (!accepts || accepts(row)))
                return next;
        }
        return index;
    }

    function reconcile() {
        const nextKeys = new Set(rows.map(row => row.id));
        const keys = [];
        for (let i = count - 1; i >= 0; --i) {
            const key = get(i).key;
            if (nextKeys.has(key))
                keys.push(key);
            else
                remove(i);
        }
        keys.reverse();

        for (let i = 0; i < rows.length; ++i) {
            const row = rows[i];
            // A string role preserves optional and null fields and lets us
            // skip notifications for rows repeated in consecutive snapshots.
            const payload = JSON.stringify(row, payloadFields);
            const from = keys.indexOf(row.id, i);
            if (from === -1) {
                insert(i, { key: row.id, payload: payload });
                keys.splice(i, 0, row.id);
            } else {
                if (from !== i) {
                    move(from, i, 1);
                    keys.splice(from, 1);
                    keys.splice(i, 0, row.id);
                }
                if (get(i).payload !== payload)
                    setProperty(i, "payload", payload);
            }
        }
    }
}
