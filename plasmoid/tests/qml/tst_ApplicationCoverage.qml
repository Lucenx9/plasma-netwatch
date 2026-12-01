// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import "../../package/contents/ui" as NetWatch

Item {
    width: 320
    height: 400

    QtObject {
        id: monitor
        property bool perApp: true
        property bool available: true
        property bool paused: false
        property var live
        readonly property var cfg: ({ appSort: "download" })
        readonly property bool limited: available && live?.limited === true
        property var apps: []
        readonly property string units: "bytes"
        readonly property color dlColor: "blue"
        readonly property color ulColor: "green"
    }

    NetWatch.AppsPage {
        id: page
        anchors.fill: parent
        backend: monitor
    }

    SignalSpy { id: opened; target: page; signalName: "openApp" }
    SignalSpy { id: settingsRequest; target: page; signalName: "configure" }

    TestCase {
        name: "ApplicationCoverage"
        when: windowShown

        readonly property var toggle: findChild(page, "coverageDetails")
        readonly property var hint: findChild(page, "collectorHint")
        readonly property var summary: findChild(page, "coverageSummary")
        readonly property var settings: findChild(page, "coverageSettings")

        function init() {
            monitor.perApp = true;
            monitor.available = true;
            monitor.paused = false;
            monitor.live = { appCollector: "socket", coverage: 1 };
            toggle.checked = false;
            monitor.apps = [];
            settingsRequest.clear();
            opened.clear();
        }

        function test_clickSurvivesRateUpdate() {
            const app = { id: "browser", name: "Browser", dl: 100, ul: 0, procs: 1, conns: 1 };
            monitor.apps = [app];
            tryVerify(() => findChild(page, "app-browser") !== null);
            const row = findChild(page, "app-browser");
            verify(waitForPolish(page.Window.window));
            const point = row.mapToItem(page, row.width / 2, row.height / 2);
            mousePress(page, point.x, point.y);
            monitor.apps = [Object.assign({}, app, { dl: 120 })];
            verify(waitForPolish(page.Window.window));
            mouseRelease(page, point.x, point.y);
            compare(opened.count, 1);
            compare(opened.signalArguments[0][0], app.id);
        }

        function test_tabScrollsToAppAndReturnOpensIt() {
            monitor.apps = Array.from({ length: 24 }, (_, i) => ({
                id: "app" + i, name: "App " + i, dl: 24 - i, ul: 0, procs: 1, conns: 1
            }));
            verify(page.focusApp("app0", Qt.TabFocusReason));
            for (let i = 1; i <= 12; i++) {
                keyClick(Qt.Key_Tab);
                const row = page.Window.window.activeFocusItem;
                compare(row.objectName, "app-app" + i);
                const list = row.ListView.view;
                verify(waitForPolish(page.Window.window));
                const y = row.mapToItem(list, 0, 0).y;
                verify(y >= -1 && y + row.height <= list.height + 1);
            }
            keyClick(Qt.Key_Return);
            compare(opened.count, 1);
            compare(opened.signalArguments[0][0], "app12");
        }

        function test_settingsRequireExplicitAction() {
            verify(toggle.visible);
            verify(!summary.visible);
            verify(!settings.visible);
            verify(!hint.visible);
            verify(waitForPolish(page.Window.window));
            mouseClick(toggle);
            tryCompare(settings, "visible", true);
            verify(hint.visible);
            compare(settingsRequest.count, 0);
            verify(waitForPolish(page.Window.window));
            mouseClick(settings);
            compare(settingsRequest.count, 1);
        }

        function test_changeSourceWhileExpanded() {
            monitor.live = { appCollector: "socket", limited: true, coverage: 0.7 };
            verify(summary.visible);
            mouseClick(toggle);
            verify(hint.visible);
            monitor.live = { appCollector: "cgroup", limited: true, coverage: 0.7 };
            verify(!hint.visible);
            verify(summary.visible);
            verify(settings.visible);
            monitor.live = { appCollector: "cgroup", coverage: 1 };
            verify(!toggle.visible);
            verify(!settings.visible);
            monitor.live = { appCollector: "socket", coverage: 1 };
            verify(toggle.visible);
            verify(!toggle.checked);
            verify(!hint.visible);
        }

        function test_keyboardDisclosure() {
            toggle.forceActiveFocus();
            keyClick(Qt.Key_Space);
            tryCompare(hint, "visible", true);
            keyClick(Qt.Key_Space);
            tryCompare(hint, "visible", false);
            compare(settingsRequest.count, 0);
        }

        function test_noSuggestion_data() {
            return [
                { tag: "paused", paused: true },
                { tag: "unavailable", unavailable: true },
                { tag: "totals", totals: true },
                { tag: "unknown", live: {} },
                { tag: "missing", live: null }
            ];
        }

        function test_noSuggestion(data) {
            toggle.checked = true;
            if ("live" in data)
                monitor.live = data.live;
            monitor.paused = !!data.paused;
            monitor.available = !data.unavailable;
            monitor.perApp = !data.totals;
            verify(!toggle.visible);
            verify(!hint.visible);
        }
    }
}
