// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import org.kde.plasma.plasmoid
import "../../package/contents/ui" as NetWatch

Item {
    width: 900
    height: 620
    QtObject {
        id: applet
        property bool expanded: true
        property bool hideOnWindowDeactivate: true
    }
    NetWatch.Backend {
        id: monitor
        function run(cmd, callback) {}
    }
    NetWatch.FullRepresentation {
        id: popup
        anchors.fill: parent
        backend: monitor
        plasmoidItem: applet
    }
    TestCase {
        name: "DynamicFocus"
        when: windowShown
        function snapshot(apps, connections) {
            monitor._latest = {ts: monitor._now, interval: 1, attribution: "app", dl: 1000, ul: 100, apps: apps, connections: connections};
            monitor.live = monitor._latest;
            monitor.starting = false;
        }
        function init() {
            Plasmoid.configuration.advancedView = false;
            popup.view = "apps";
            snapshot([{id: "browser", name: "Browser", dl: 1000, ul: 100, procs: 1, conns: 1}], []);
        }
        function cleanup() {
            Plasmoid.configuration.advancedView = false;
            popup.view = "apps";
        }
        function test_removedApplicationCannotBeActivated() {
            tryVerify(() => findChild(popup, "app-browser") !== null);
            const row = findChild(popup, "app-browser");
            row.forceActiveFocus(Qt.TabFocusReason);
            verify(row.activeFocus);
            snapshot([], []);
            tryVerify(() => row.index === -1);
            tryVerify(() => !row.activeFocus);
            keyClick(Qt.Key_Return);
            compare(popup.view, "apps");
        }
        function test_sidebarRemovalKeepsFocusOnInteractiveRow() {
            Plasmoid.configuration.advancedView = true;
            tryVerify(() => findChild(popup, "sidebar-browser") !== null);
            findChild(popup, "sidebar-browser").forceActiveFocus(Qt.TabFocusReason);
            snapshot([], []);
            tryVerify(() => findChild(popup, "sidebar-all").activeFocus);
        }
        function test_arrowNavigationKeepsVisualFocus_data() {
            return [
                { tag: "connections", advanced: false, first: "connection-c0", second: "connection-c1" },
                { tag: "sidebar", advanced: true, first: "sidebar-all", second: "sidebar-browser" },
                { tag: "advanced-connections", advanced: true, first: "advanced-connection-c0", second: "advanced-connection-c2" }
            ];
        }
        function test_arrowNavigationKeepsVisualFocus(data) {
            const connections = Array.from({length: 3}, (_, i) => ({
                id: "c" + i, app: i === 1 ? "" : "browser", appName: i === 1 ? "" : "Browser",
                ip: "8.8.8.8", port: 443, proto: "TCP", state: "Established", local: "192.168.1.2",
                localPort: 50000, rx: 10000, tx: 1000, since: monitor._now, dl: 1000 - i, ul: 100
            }));
            snapshot(monitor.apps, connections);
            Plasmoid.configuration.advancedView = data.advanced;
            popup.view = "conns";
            tryVerify(() => findChild(popup, data.second)?.visible);
            const first = findChild(popup, data.first);
            const second = findChild(popup, data.second);
            first.forceActiveFocus(Qt.TabFocusReason);
            verify(first.visualFocus);
            keyClick(Qt.Key_Down);
            verify(second.activeFocus && second.visualFocus);
            keyClick(Qt.Key_Up);
            verify(first.activeFocus && first.visualFocus);
        }
        function test_expandedConnectionStaysInViewport() {
            const connections = [];
            for (let i = 0; i < 20; ++i)
                connections.push({id: "c" + i, app: "browser", appName: "Browser", ip: "8.8.8.8",
                                  port: 443, proto: "TCP", state: "ESTABLISHED", local: "192.168.1.2", localPort: 50000,
                                  rx: 10000, tx: 1000, since: monitor._now, dl: 1000, ul: 100});
            snapshot(monitor.apps, connections);
            popup.view = "conns";
            tryVerify(() => findChild(popup, "connection-c0") !== null);
            findChild(popup, "connection-c0").forceActiveFocus(Qt.TabFocusReason);
            for (let i = 0; i < 12; ++i)
                keyClick(Qt.Key_Down);
            const button = findChild(popup, "connection-c12");
            verify(button.activeFocus);
            const card = button.parent.parent;
            let list = card.parent;
            while (list && typeof list.positionViewAtIndex !== "function")
                list = list.parent;
            verify(list !== null);
            keyClick(Qt.Key_Return);
            tryVerify(() => card.expanded);
            tryVerify(() => card.mapToItem(list, 0, card.height).y <= list.height + 1);
            keyClick(Qt.Key_Escape);
            verify(!card.expanded);
            verify(button.activeFocus && button.visualFocus);
        }
    }
}
