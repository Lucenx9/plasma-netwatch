// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest

import "../../package/contents/ui" as NetWatch

Item {
    id: fixture
    width: 300
    height: 200
    property bool updating: true
    property var snapshot: []

    NetWatch.ConnectionListModel {
        id: connections
        rows: fixture.updating ? fixture.snapshot : null
    }

    ListView {
        id: list
        anchors.fill: parent
        model: connections
        delegate: Item {
            required property string payload
            readonly property var connection: JSON.parse(payload)
            width: list.width
            height: 20
        }
    }

    TestCase {
        name: "ConnectionListModel"
        when: windowShown

        function cleanup() {
            fixture.snapshot = [];
            fixture.updating = true;
            list.forceLayout();
        }

        function test_rateUpdateKeepsClosedDelegate() {
            fixture.snapshot = [
                { id: "live", dl: 10, rx: null },
                { id: "closed", closedAt: 100, dl: 0 }
            ];
            tryVerify(() => list.itemAtIndex(1) !== null);
            const liveDelegate = list.itemAtIndex(0);
            const closedDelegate = list.itemAtIndex(1);

            fixture.snapshot = [
                { id: "live", dl: 20, rx: 40 },
                { id: "closed", closedAt: 100, dl: 0 }
            ];
            list.forceLayout();

            compare(list.itemAtIndex(0), liveDelegate);
            compare(list.itemAtIndex(1), closedDelegate);
            compare(liveDelegate.connection.dl, 20);
            compare(liveDelegate.connection.rx, 40);
            compare(closedDelegate.connection.closedAt, 100);
        }

        function test_hiddenViewKeepsRowsUntilNextSnapshot() {
            fixture.snapshot = [{ id: "live", dl: 10 }];
            tryVerify(() => list.itemAtIndex(0) !== null);
            const liveDelegate = list.itemAtIndex(0);

            fixture.updating = false;
            fixture.snapshot = [{ id: "live", dl: 20 }, { id: "closed", closedAt: 100 }];
            list.forceLayout();
            compare(list.count, 1);
            compare(list.itemAtIndex(0), liveDelegate);
            compare(liveDelegate.connection.dl, 10);

            fixture.updating = true;
            list.forceLayout();
            compare(list.count, 2);
            compare(list.itemAtIndex(0), liveDelegate);
            compare(liveDelegate.connection.dl, 20);
        }

        function test_sortAndExpiryKeepSurvivingDelegate() {
            fixture.snapshot = [
                { id: "first", dl: 20 },
                { id: "second", dl: 10 },
                { id: "expired", closedAt: 100 }
            ];
            tryVerify(() => list.itemAtIndex(2) !== null);
            const secondDelegate = list.itemAtIndex(1);

            fixture.snapshot = [
                { id: "second", dl: 30 },
                { id: "first", dl: 0, closedAt: 200 },
                { id: "new", closedAt: 190 }
            ];
            list.forceLayout();

            compare(list.count, 3);
            compare(list.itemAtIndex(0), secondDelegate);
            compare(secondDelegate.connection.dl, 30);
            compare(list.itemAtIndex(1).connection.closedAt, 200);
            compare(list.itemAtIndex(2).connection.id, "new");
        }
    }
}
