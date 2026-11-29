// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import "../../package/contents/ui" as NetWatch

Item {
    width: 420
    height: 400

    NetWatch.ConnectionsPage {
        id: page
        anchors.fill: parent
        updating: true
        backend: QtObject {
            property real now: 1234
            property string units: "bytes"
            property bool perApp: true
            property var connections: [
                { id: "one", app: "mail-1", appName: "Mail", host: "example.org", proto: "TCP", port: 443, state: "Established", rx: null, since: 1200 },
                { id: "two", app: "mail-2", appName: "Mail", host: "mail.example.org", proto: "TCP", port: 443, state: "Established", rx: null, since: 1200 }
            ]
        }
    }

    TestCase {
        name: "ConnectionFilters"
        when: windowShown

        function connections() {
            return page.connectionRows().filter(row => !row.isHeader).map(row => row.id);
        }

        function test_arrowScrollsToConnectionAndEnterExpandsIt() {
            const initial = page.backend.connections;
            page.backend.connections = Array.from({ length: 24 }, (_, i) =>
                Object.assign({}, initial[0], { id: "row" + i, host: "host" + i }));
            try {
                tryVerify(() => findChild(page, "connection-row0") !== null);
                const first = findChild(page, "connection-row0");
                first.forceActiveFocus();
                for (let i = 1; i <= 12; i++) {
                    keyClick(Qt.Key_Down);
                    verify(waitForPolish(page.Window.window));
                    const button = page.Window.window.activeFocusItem;
                    compare(button.objectName, "connection-row" + i);
                    const y = button.mapToItem(page, 0, 0).y;
                    verify(y >= 0 && y + button.height <= page.height + 1);
                }
                keyClick(Qt.Key_Enter);
                compare(page.expandedId, "row12");
                keyClick(Qt.Key_Return);
                compare(page.expandedId, "");
            } finally {
                page.backend.connections = initial;
            }
        }

        function test_viewAllAndEditSearch() {
            page.setFilter("Mail", "mail-1");
            compare(connections(), ["one"]);
            page.setFilter("Mail", "mail-2");
            compare(connections(), ["two"]);

            const search = findChild(page, "connectionSearch");
            search.forceActiveFocus();
            keyClick(Qt.Key_A, Qt.ControlModifier);
            keyClick(Qt.Key_M);
            compare(connections(), ["one", "two"]);
            search.clear();
            compare(page.filter, "");
            compare(connections(), ["one", "two"]);
        }

        function test_whitespaceDoesNotCountAsFilter() {
            page.setFilter("", "");
            const unfiltered = page.connectionRows()[0].note;
            page.setFilter("   ", "");
            compare(page.connectionRows()[0].note, unfiltered);
        }

        function test_arrowKeysSkipConnectionHeadings() {
            const initial = page.backend.connections;
            page.setFilter("", "");
            page.backend.connections = [initial[0], Object.assign({}, initial[1], { closedAt: 1220 })];
            try {
                const first = findChild(page, "connection-one");
                first.forceActiveFocus();
                keyClick(Qt.Key_Up);
                compare(page.Window.window.activeFocusItem, first);
                keyClick(Qt.Key_Down);
                compare(page.Window.window.activeFocusItem.objectName, "connection-two");
            } finally {
                page.backend.connections = initial;
            }
        }
    }
}
