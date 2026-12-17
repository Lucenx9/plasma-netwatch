// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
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
        property int restartRequests: 0
        function run(cmd, callback) {
            if (cmd.endsWith(" restart"))
                ++restartRequests;
        }
    }
    NetWatch.FullRepresentation {
        id: popup
        anchors.fill: parent
        backend: monitor
        plasmoidItem: applet
    }
    Component {
        id: shortOverview
        NetWatch.OverviewPage {
            width: 540
            height: 300
            backend: monitor
        }
    }
    Component {
        id: minimumPopup
        NetWatch.FullRepresentation {
            width: Layout.minimumWidth
            height: Layout.minimumHeight
            backend: monitor
            plasmoidItem: applet
        }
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
            popup.endTemporaryCompact();
            Plasmoid.configuration.advancedView = false;
            popup.view = "apps";
        }
        function focusControl(text, container = popup) {
            const first = container.nextItemInFocusChain();
            let control = first;
            do {
                if (control.text === text) {
                    control.forceActiveFocus(Qt.TabFocusReason);
                    verify(control.visualFocus);
                    return control;
                }
                control = control.nextItemInFocusChain();
            } while (control !== first);
            fail("Missing control: " + text);
        }

        function tabTo(text, key) {
            for (let step = 0; step < 20; ++step) {
                keyClick(key);
                const focused = popup.Window.window.activeFocusItem;
                if (focused?.text === text)
                    return focused;
            }
            fail("Cannot reach control with Tab: " + text);
        }

        function verifyFocusInViewport(control, viewport) {
            verify(control.visualFocus);
            tryVerify(() => {
                const bounds = control.mapToItem(viewport, 0, 0, control.width, control.height);
                return bounds.y >= -1 && bounds.y + bounds.height <= viewport.height + 1;
            }, 300, control.text + " should be visible in the viewport");
        }

        function test_serviceAvailabilityKeepsFocusVisible() {
            focusControl("Browser");
            monitor._latest = null;
            tryVerify(() => popup.Window.window.activeFocusItem?.text === "Restart Service"
                && popup.Window.window.activeFocusItem.visible && popup.Window.window.activeFocusItem.visualFocus);
            const restart = popup.Window.window.activeFocusItem;

            snapshot([{id: "browser", name: "Browser", dl: 1000, ul: 100}], []);
            tryVerify(() => popup.Window.window.activeFocusItem?.text === "Applications"
                && popup.Window.window.activeFocusItem.visible && popup.Window.window.activeFocusItem.visualFocus);
            verify(!restart.activeFocus);
            const requests = monitor.restartRequests;
            keyClick(Qt.Key_Space);
            compare(monitor.restartRequests, requests);
        }

        function test_restartMovesFocusOffHiddenButton() {
            monitor._latest = null;
            const restart = focusControl("Restart Service");
            monitor.restartRequests = 0;
            keyClick(Qt.Key_Space);
            compare(monitor.restartRequests, 1);
            verify(monitor.waitingForSample);
            tryVerify(() => popup.Window.window.activeFocusItem?.visible);
            verify(!restart.activeFocus);
        }

        function test_enablingAttributionMovesFocusOffHiddenConfigureButton() {
            const apps = monitor.apps;
            monitor.live = Object.assign({}, monitor.live, {attribution: "totals", apps: []});
            const configure = focusControl("Configure monitoring…");
            snapshot(apps, []);
            tryVerify(() => popup.Window.window.activeFocusItem?.text === "Applications"
                && popup.Window.window.activeFocusItem.visible && popup.Window.window.activeFocusItem.visualFocus);
            verify(!configure.activeFocus);
            const requests = Plasmoid.configureRequests;
            keyClick(Qt.Key_Space);
            compare(Plasmoid.configureRequests, requests);
        }

        function test_removedOverviewAppKeepsVisibleFocus() {
            const mail = {id: "mail", name: "Mail", dl: 500, ul: 10, procs: 1, conns: 1};
            snapshot(monitor.apps.concat(mail), []);
            popup.view = "overview";
            verify(waitForPolish(popup.Window.window));
            focusControl("Browser");
            snapshot([mail], []);
            tryVerify(() => popup.Window.window.activeFocusItem?.text === "Mail");
            verify(popup.Window.window.activeFocusItem.visualFocus);
            snapshot([], []);
            tryVerify(() => popup.Window.window.activeFocusItem?.text === "Overview");
            verify(popup.Window.window.activeFocusItem.visualFocus);
        }

        function test_overviewScrollsFocusedApplicationIntoView() {
            snapshot(["Browser", "Mail", "Music", "Chat"].map((name, index) =>
                ({id: name.toLowerCase(), name: name, dl: 1000 - index, ul: 100})), []);
            const overview = createTemporaryObject(shortOverview, popup.parent, {height: 180});
            verify(overview !== null);
            verify(waitForPolish(overview));
            const viewport = overview.contentItem;
            overview.forceActiveFocus(Qt.TabFocusReason);
            const row = overview.nextItemInFocusChain();
            row.forceActiveFocus(Qt.TabFocusReason);
            const focusedRow = () => overview.Window.window.activeFocusItem;
            for (let index = 0; index < 5 && focusedRow().text !== "Chat"; ++index)
                keyClick(Qt.Key_Tab);
            compare(focusedRow().text, "Chat");
            verify(focusedRow().visualFocus);
            tryVerify(() => focusedRow().mapToItem(viewport, 0, focusedRow().height).y <= viewport.height);
            keyClick(Qt.Key_Backtab);
            compare(focusedRow().text, "Music");
            tryVerify(() => focusedRow().mapToItem(viewport, 0, 0).y >= 0);
            verifyFocusInViewport(tabTo("View all", Qt.Key_Backtab), viewport);
        }

        function test_focusedAppStaysInViewWhenRatesChangeOrder() {
            const apps = ["Browser", "Mail", "Music", "Chat"].map((name, index) =>
                ({id: name.toLowerCase(), name: name, dl: 1000 - index, ul: 100}));
            snapshot(apps, []);
            const overview = createTemporaryObject(shortOverview, popup.parent, {height: 180});
            verify(waitForPolish(overview));
            const row = focusControl("Browser", overview);
            verifyFocusInViewport(row, overview.contentItem);
            const previousY = row.y;
            snapshot([Object.assign({}, apps[0], {dl: 0}), ...apps.slice(1)], []);
            tryVerify(() => row.y > previousY);
            verifyFocusInViewport(row, overview.contentItem);
        }

        function test_hiddenViewAllReturnsFocus_data() {
            return [{tag: "overview", view: "overview", target: "Overview"},
                    {tag: "connections", view: "app", target: "Back to Applications"}];
        }

        function test_hiddenViewAllReturnsFocus(data) {
            if (data.view === "app") {
                snapshot(monitor.apps, [{id: "c1", app: "browser", ip: "192.0.2.1",
                    port: 443, proto: "TCP", state: "Established", dl: 100, ul: 10, rx: 100}]);
                popup.openApp("browser");
            } else {
                popup.view = "overview";
            }
            verify(waitForPolish(popup.Window.window));
            const link = focusControl("View all");
            snapshot([], []);
            tryVerify(() => !link.visible && !link.activeFocus);
            const focused = popup.Window.window.activeFocusItem;
            compare(focused.text, data.target);
            verify(focused.visible && focused.visualFocus);
            if (data.view === "app") {
                keyClick(Qt.Key_Escape);
                compare(popup.view, "apps");
            }
        }

        function test_appDetailsScrollToFocusedConnection() {
            const browser = Object.assign({}, monitor.apps[0], {unknown: true, exe: "/usr/bin/browser",
                comm: "browser", cmd: "/usr/bin/browser --new-window", user: "demo", started: monitor._now - 300,
                todayRx: 1000, todayTx: 100, hist: {dl: [500, 1000], ul: [50, 100]}});
            snapshot([browser], [{id: "c1", app: "browser", host: "example.org", ip: "192.0.2.1",
                port: 443, proto: "TCP", state: "Established", dl: 100, ul: 10, rx: 100}]);
            const small = createTemporaryObject(minimumPopup, popup.parent, {width: 400, height: 300});
            small.openApp("browser");
            verify(waitForPolish(small.Window.window));
            verifyFocusInViewport(tabTo("example.org", Qt.Key_Tab), small.contentItem);
            verifyFocusInViewport(tabTo("Back to Applications", Qt.Key_Backtab), small.contentItem);
            keyClick(Qt.Key_Escape);
            compare(small.view, "apps");
        }

        function test_historyScrollsToFocusedSettings() {
            const range = {start: monitor._now - 3600, end: monitor._now + 3600,
                bars: [{t: monitor._now - 3600, rx: 10, tx: 5}, {t: monitor._now, rx: 20, tx: 10}]};
            monitor.history = {interfaces: [], limit: {enabled: false, used: 50e9, limit: 250e9,
                end: monitor._now + 86400, warnPercent: 90}, data: {all: {week: range, totals: {
                    today: {rx: 20, tx: 10}, week: {rx: 30, tx: 15}, month: {rx: 30, tx: 15, start: monitor._now}
                }}}};
            try {
                const small = createTemporaryObject(minimumPopup, popup.parent,
                    {width: 400, height: 300, view: "history"});
                verify(waitForPolish(small.Window.window));
                focusControl("History", small);
                const settings = tabTo("Configure History…", Qt.Key_Tab);
                verifyFocusInViewport(settings, small.contentItem);
                const previousY = settings.y;
                monitor.history = Object.assign({}, monitor.history, {
                    limit: Object.assign({}, monitor.history.limit, {enabled: true})
                });
                tryVerify(() => settings.y > previousY);
                verifyFocusInViewport(settings, small.contentItem);
            } finally {
                monitor.history = null;
            }
        }

        function test_removedAppDetailConnectionKeepsVisibleFocus() {
            const first = {id: "c0", app: "browser", host: "first.example.org", ip: "1.1.1.1", port: 443,
                proto: "TCP", state: "Established", rx: 100, dl: 100, ul: 10};
            const second = Object.assign({}, first, {id: "c1", host: "second.example.org"});
            snapshot(monitor.apps, [first, second]);
            popup.openApp("browser");
            verify(waitForPolish(popup.Window.window));
            focusControl(first.host);
            snapshot(monitor.apps, [second]);
            tryVerify(() => popup.Window.window.activeFocusItem?.text === second.host);
            verify(popup.Window.window.activeFocusItem.visualFocus);
            snapshot(monitor.apps, []);
            tryVerify(() => popup.Window.window.activeFocusItem?.text === "Back to Applications");
            verify(popup.Window.window.activeFocusItem.visualFocus);
        }

        function test_escapeFromAppRateGraphRestoresVisibleFocus() {
            const browser = Object.assign({}, monitor.apps[0], {hist: {dl: [100], ul: [10]}});
            snapshot([browser], []);
            popup.openApp("browser");
            verify(waitForPolish(popup.Window.window));
            keyClick(Qt.Key_Tab);
            compare(popup.Window.window.activeFocusItem.lastIndex, 0);
            keyClick(Qt.Key_Escape);
            compare(popup.view, "apps");
            const target = popup.Window.window.activeFocusItem;
            compare(target.objectName, "app-browser");
            verify(target.visualFocus);
        }

        function test_escapeFromAdvancedAppRestoresSidebarFocus() {
            Plasmoid.configuration.advancedView = true;
            tryVerify(() => findChild(popup, "sidebar-browser") !== null);
            const row = findChild(popup, "sidebar-browser");
            row.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            compare(popup.Window.window.activeFocusItem?.text, "Back to Applications");
            verify(Plasmoid.configuration.advancedView);
            keyClick(Qt.Key_Escape);
            tryVerify(() => row.visible && row.activeFocus && row.visualFocus);
        }

        function test_advancedAppCanReturnViaApplications_data() {
            return [{tag: "applications-tab", overview: false}, {tag: "overview-link", overview: true}];
        }

        function test_advancedAppCanReturnViaApplications(data) {
            Plasmoid.configuration.advancedView = true;
            tryVerify(() => findChild(popup, "sidebar-browser")?.visible);
            const row = findChild(popup, "sidebar-browser");
            row.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            compare(popup.view, "app");
            try {
                if (data.overview) {
                    focusControl("Overview");
                    keyClick(Qt.Key_Space);
                    compare(popup.view, "overview");
                    focusControl("View all");
                } else {
                    popup.showConnections("Browser", "browser");
                    compare(popup.view, "conns");
                    focusControl("Applications");
                }
                keyClick(Qt.Key_Space);
                tryVerify(() => popup.advanced && row.visible && row.activeFocus && row.visualFocus, 300);
            } finally {
                popup.showConnections("");
            }
        }

        function test_disablingAttributionKeepsFocusVisible_data() {
            return [
                {tag: "apps", advanced: false, view: "apps", row: "app-browser"},
                {tag: "app-sort", advanced: false, view: "apps", row: "applicationSort"},
                {tag: "connections", advanced: false, view: "conns", row: "connection-c1"},
                {tag: "connection-search", advanced: false, view: "conns", row: "connectionSearch"},
                {tag: "advanced", advanced: true, view: "conns", row: "advanced-connection-c1"},
                {tag: "advanced-sidebar", advanced: true, view: "conns", row: "sidebar-browser"},
                {tag: "advanced-search", advanced: true, view: "conns", row: "advancedSearch"}
            ];
        }

        function test_disablingAttributionKeepsFocusVisible(data) {
            Plasmoid.configuration.advancedView = data.advanced;
            popup.view = data.view;
            snapshot(monitor.apps, [{id: "c1", app: "browser", appName: "Browser", ip: "192.0.2.1",
                port: 443, proto: "TCP", state: "Established", dl: 100, ul: 10, rx: 100}]);
            verify(waitForPolish(popup.Window.window));
            tryVerify(() => findChild(popup, data.row)?.visible);
            const control = findChild(popup, data.row);
            control.forceActiveFocus(Qt.TabFocusReason);
            verify(control.activeFocus);

            monitor.live = Object.assign({}, monitor.live, {attribution: "totals", apps: [], connections: []});
            tryVerify(() => {
                const focus = popup.Window.window.activeFocusItem;
                return focus?.visible && focus.visualFocus && focus.text === "Configure monitoring…";
            }, 300);
        }

        function test_unattributedTrafficHasNoPressFeedback() {
            snapshot(monitor.apps.concat({id: "unattributed", name: "Unattributed traffic",
                dl: 500, ul: 10, unattributed: true}), []);
            tryVerify(() => findChild(popup, "app-unattributed") !== null);
            const browser = findChild(popup, "app-browser");
            const unattributed = findChild(popup, "app-unattributed");
            verify(browser && unattributed);
            browser.forceActiveFocus(Qt.TabFocusReason);
            mousePress(unattributed);
            const pressed = unattributed.pressed;
            mouseRelease(unattributed);
            verify(!pressed);
            verify(browser.activeFocus);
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
        function test_sidebarRemovalKeepsFocusOnInteractiveRow_data() {
            return [
                { tag: "keyboard", reason: Qt.TabFocusReason, visualFocus: true },
                { tag: "mouse", reason: Qt.MouseFocusReason, visualFocus: false }
            ];
        }
        function test_sidebarRemovalKeepsFocusOnInteractiveRow(data) {
            Plasmoid.configuration.advancedView = true;
            tryVerify(() => findChild(popup, "sidebar-browser") !== null);
            const browser = findChild(popup, "sidebar-browser");
            browser.forceActiveFocus(data.reason);
            compare(browser.visualFocus, data.visualFocus);
            snapshot([], []);
            const replacement = findChild(popup, "sidebar-all");
            tryVerify(() => replacement.activeFocus);
            wait(0);
            compare(replacement.visualFocus, data.visualFocus);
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
        function test_removedConnectionKeepsVisibleFocus() {
            const active = {id: "active", app: "browser", ip: "1.1.1.1", port: 443,
                            proto: "TCP", state: "Established", rx: 100, dl: 100, ul: 10};
            const replacement = Object.assign({}, active, {id: "replacement", ip: "9.9.9.9"});
            const closed = {id: "closed", app: "browser", ip: "8.8.8.8", port: 443,
                            proto: "TCP", state: "Closed", closedAt: monitor._now - 5, rx: 100, dl: 0, ul: 0};
            snapshot(monitor.apps, [active, replacement, closed]);
            popup.view = "conns";
            tryVerify(() => findChild(popup, "connection-active") !== null);
            const button = findChild(popup, "connection-active");
            button.forceActiveFocus(Qt.TabFocusReason);
            verify(button.visualFocus);

            snapshot(monitor.apps, [replacement, closed]);
            tryVerify(() => findChild(popup, "connection-replacement")?.visualFocus);

            snapshot(monitor.apps, [closed]);
            tryVerify(() => findChild(popup, "connection-closed")?.visualFocus);

            snapshot(monitor.apps, []);
            tryVerify(() => findChild(popup, "connectionSearch")?.activeFocus);
        }
        function test_longIpv6AddressKeepsRateInMinimumPopup() {
            const narrow = createTemporaryObject(minimumPopup, popup.parent, {view: "conns"});
            verify(narrow);
            const units = Plasmoid.configuration.units;
            try {
                Plasmoid.configuration.units = "bits";
                snapshot(monitor.apps, [{id: "ipv6", app: "browser", appName: "Browser",
                    host: "very-long-subdomain.example.org", ip: "2001:0db8:85a3:0000:0000:8a2e:0370:7334", port: 443,
                    proto: "QUIC", state: "Established", rx: 1000000, dl: 98765432, ul: 12345678}]);
                tryVerify(() => findChild(narrow, "connection-ipv6") !== null);
                const row = findChild(narrow, "connection-ipv6").contentItem;
                const rate = row.children[3];
                tryVerify(() => rate.mapToItem(narrow, rate.width, 0).x <= narrow.width,
                    1000, "The connection rate must fit within the popup");
            } finally {
                Plasmoid.configuration.units = units;
            }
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
