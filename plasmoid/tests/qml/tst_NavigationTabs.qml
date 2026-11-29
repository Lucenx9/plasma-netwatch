// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import "../../package/contents/ui" as NetWatch

Item {
    width: 420
    height: 70

    NetWatch.NavigationTabs {
        id: tabs
        width: parent.width
        view: "overview"
        onNavigate: destination => {
            if (destination === "conns")
                hasConnectionFilter = false;
            view = destination;
        }
    }

    SignalSpy { id: navigation; target: tabs; signalName: "navigate" }

    TestCase {
        name: "NavigationTabs"
        when: windowShown

        function test_arrowKeysSelectPage() {
            tabs.view = "overview";
            tabs.itemAt(0).forceActiveFocus();
            keyClick(Qt.Key_Right);
            compare(tabs.view, "apps");
            keyClick(Qt.Key_Right);
            compare(tabs.view, "conns");
            keyClick(Qt.Key_Left);
            compare(tabs.view, "apps");
        }

        function test_connectionsClickClearsFilterOnce() {
            tabs.view = "overview";
            tabs.hasConnectionFilter = true;
            navigation.clear();
            mouseClick(tabs.itemAt(2));
            compare(tabs.view, "conns");
            compare(navigation.count, 1);
            tabs.hasConnectionFilter = true;
            mouseClick(tabs.itemAt(2));
            verify(!tabs.hasConnectionFilter);
            compare(navigation.count, 2);
        }

        function test_appDetailKeepsApplicationsTab() {
            tabs.view = "history";
            tabs.view = "app";
            compare(tabs.currentIndex, 1);
            compare(tabs.view, "app");
            mouseClick(tabs.itemAt(1));
            compare(tabs.view, "apps");
        }
    }
}
