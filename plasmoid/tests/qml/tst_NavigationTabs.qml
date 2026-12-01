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

        function test_narrowLocalizedTabsFit() {
            const oldWidth = tabs.width;
            const labels = Array.from({ length: tabs.count }, (_, i) => tabs.itemAt(i).text);
            try {
                tabs.width = 200;
                ["Übersicht", "Netzwerkanwendungen", "Netzwerkverbindungen", "Verlauf"].forEach((label, i) => {
                    tabs.itemAt(i).text = label;
                });
                verify(tabs.naturalWidth > tabs.roomForTabs);
                const last = tabs.itemAt(tabs.count - 1);
                tryVerify(() => last.x + last.width <= tabs.availableWidth + 0.5);
            } finally {
                tabs.width = oldWidth;
                labels.forEach((label, i) => { tabs.itemAt(i).text = label; });
            }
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
