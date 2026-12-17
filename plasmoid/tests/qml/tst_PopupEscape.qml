// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Controls as QQC2
import QtTest
import org.kde.plasma.plasmoid
import "../../package/contents/ui" as NetWatch

Item {
    id: host
    width: 900
    height: 620
    property bool escapeReachedHost: false
    Keys.onEscapePressed: escapeReachedHost = true

    QtObject {
        id: applet
        property bool expanded: true
        property bool hideOnWindowDeactivate: true
    }

    NetWatch.Backend {
        id: monitor
        property int statusRequests: 0
        property int historyRequests: 0
        function run(cmd, callback) {
            if (cmd.endsWith(" status"))
                ++statusRequests;
            if (cmd.endsWith("/history.json"))
                ++historyRequests;
        }
    }

    NetWatch.FullRepresentation {
        id: popup
        anchors.fill: parent
        backend: monitor
        plasmoidItem: applet
    }

    QQC2.Button { id: keyboardTrigger }

    TestCase {
        name: "PopupEscape"
        when: windowShown

        function activateControl(start, text) {
            let link = start.nextItemInFocusChain();
            while (link !== start && link.text !== text)
                link = link.nextItemInFocusChain();
            compare(link.text, text);
            link.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Space);
        }

        function test_escapeOnlyReturnsFromVisibleAppDetails_data() {
            return [
                { tag: "app-details", advanced: false, available: true, closesPopup: false },
                { tag: "advanced", advanced: true, available: true, closesPopup: true },
                { tag: "unavailable", advanced: false, available: false, closesPopup: true }
            ];
        }

        function test_escapeOnlyReturnsFromVisibleAppDetails(data) {
            host.escapeReachedHost = false;
            monitor._latest = data.available ? { ts: monitor._now, interval: 1 } : null;
            monitor.starting = false;
            Plasmoid.configuration.advancedView = data.advanced;
            popup.view = "app";
            if (data.advanced)
                tryVerify(() => findChild(popup, "sidebar-all") !== null);
            const target = data.advanced ? findChild(popup, "sidebar-all") : popup;
            target.forceActiveFocus();
            keyClick(Qt.Key_Escape);
            compare(host.escapeReachedHost, data.closesPopup);
            compare(popup.view, data.closesPopup ? "app" : "apps");
            if (data.closesPopup)
                verify(target.activeFocus);
        }

        function test_reopenedServiceDetailsRefreshLog() {
            const page = findChild(popup, "unavailablePage");
            monitor._latest = null;
            monitor.starting = false;
            monitor.statusRequests = 0;
            page.showDetails = true;
            compare(monitor.statusRequests, 1);
            monitor.starting = true;
            monitor.starting = false;
            compare(monitor.statusRequests, 2);
            page.showDetails = false;
        }

        function test_advancedHeaderWaitsForFirstSample() {
            const previous = monitor._latest;
            const wasStarting = monitor.starting;
            const wasAdvanced = Plasmoid.configuration.advancedView;
            try {
                Plasmoid.configuration.advancedView = true;
                monitor._latest = null;
                monitor.starting = true;
                const search = findChild(popup, "advancedSearch");
                const rates = findChild(popup, "advancedHeaderRates");
                verify(!search.visible);
                verify(!rates.visible);
                monitor._latest = { ts: monitor._now, interval: 1 };
                verify(search.visible);
                verify(rates.visible);
            } finally {
                monitor._latest = previous;
                monitor.starting = wasStarting;
                Plasmoid.configuration.advancedView = wasAdvanced;
            }
        }

        function test_missingAppFocusesBackButton_data() {
            return [{ tag: "space", key: Qt.Key_Space }, { tag: "escape", key: Qt.Key_Escape }];
        }

        function test_missingAppFocusesBackButton(data) {
            const previous = monitor._latest;
            const previousLive = monitor.live;
            Plasmoid.configuration.advancedView = false;
            monitor._latest = { ts: monitor._now, interval: 1, attribution: "app", dl: 0, ul: 0 };
            monitor.live = monitor._latest;
            try {
                host.escapeReachedHost = false;
                keyboardTrigger.forceActiveFocus(Qt.TabFocusReason);
                popup.openApp("missing");
                const focused = host.Window.window.activeFocusItem;
                verify(focused && focused.visible && focused.visualFocus);
                compare(focused.text, "Back to Applications");
                keyClick(data.key);
                compare(popup.view, "apps");
                verify(!host.escapeReachedHost);
                verify(host.Window.window.activeFocusItem?.visualFocus);
            } finally {
                popup.view = "overview";
                monitor._latest = previous;
                monitor.live = previousLive;
            }
        }

        function test_disablingAttributionKeepsTheDetailsBackButtonFocused() {
            const previous = monitor._latest;
            const previousLive = monitor.live;
            Plasmoid.configuration.advancedView = false;
            monitor._latest = {
                ts: monitor._now, interval: 1, attribution: "app",
                dl: 0, ul: 0,
                apps: [{ id: "browser", name: "Browser", dl: 0, ul: 0 }]
            };
            monitor.live = monitor._latest;
            try {
                keyboardTrigger.forceActiveFocus(Qt.TabFocusReason);
                popup.openApp("browser");
                const oldBackButton = host.Window.window.activeFocusItem;
                compare(oldBackButton.text, "Back to Applications");
                verify(oldBackButton.visualFocus);

                monitor._latest = { ts: monitor._now, interval: 1, attribution: "totals", dl: 0, ul: 0 };
                monitor.live = monitor._latest;
                verify(!oldBackButton.visible);
                tryVerify(() => host.Window.window.activeFocusItem?.visualFocus
                    && host.Window.window.activeFocusItem.visible, 250, "The visible back button should have keyboard focus");
                compare(host.Window.window.activeFocusItem.text, "Back to Applications");
                host.escapeReachedHost = false;
                keyClick(Qt.Key_Escape);
                compare(popup.view, "apps");
                verify(!host.escapeReachedHost);
            } finally {
                popup.view = "overview";
                monitor._latest = previous;
                monitor.live = previousLive;
            }
        }

        function test_viewAllConnectionsMovesKeyboardFocusToSearch() {
            Plasmoid.configuration.advancedView = false;
            const previous = monitor._latest;
            const previousLive = monitor.live;
            monitor._latest = {
                ts: monitor._now, interval: 1, attribution: "app", dl: 0, ul: 0,
                apps: [{ id: "browser", name: "Browser", dl: 0, ul: 0 }],
                connections: [{ id: "one", app: "browser", host: "example.org", since: monitor._now }]
            };
            monitor.live = monitor._latest;
            try {
                popup.openApp("browser");
                activateControl(host.Window.window.activeFocusItem, "View all");
                compare(popup.view, "conns");
                const search = findChild(popup, "connectionSearch");
                compare(search.text, "Browser");
                verify(search.activeFocus);
            } finally {
                popup.view = "overview";
                monitor._latest = previous;
                monitor.live = previousLive;
            }
        }

        function test_viewAllApplicationsMovesKeyboardFocusToApplications() {
            Plasmoid.configuration.advancedView = false;
            const previous = monitor._latest;
            const previousLive = monitor.live;
            monitor._latest = {
                ts: monitor._now, interval: 1, attribution: "app", dl: 0, ul: 0,
                apps: [{ id: "browser", name: "Browser", dl: 0, ul: 0 }]
            };
            monitor.live = monitor._latest;
            try {
                popup.view = "overview";
                popup.forceActiveFocus();
                activateControl(popup, "View all");
                compare(popup.view, "apps");
                const focused = host.Window.window.activeFocusItem;
                verify(focused && focused.visible);
                compare(focused.objectName, "app-browser");
            } finally {
                popup.view = "overview";
                monitor._latest = previous;
                monitor.live = previousLive;
            }
        }

        function test_totalsOnlyOffersMonitoringSettings() {
            const previous = monitor._latest;
            const previousLive = monitor.live;
            Plasmoid.configuration.advancedView = false;
            monitor._latest = { ts: monitor._now, interval: 1, attribution: "totals", dl: 0, ul: 0 };
            monitor.live = monitor._latest;
            try {
                compare(findChild(popup, "popupStatus").text, "Interface totals only");
                for (const view of ["overview", "apps", "conns"]) {
                    popup.view = view;
                    popup.forceActiveFocus();
                    verify(waitForPolish(popup.Window.window));
                    const requests = Plasmoid.configureRequests;
                    activateControl(popup, "Configure monitoring…");
                    compare(Plasmoid.configureRequests, requests + 1);
                }
                verify(!findChild(popup, "connectionSearch").visible);
            } finally {
                popup.view = "overview";
                monitor._latest = previous;
                monitor.live = previousLive;
            }
        }

        function test_shownFullViewUsesConnectionsAndFetchesHistory() {
            Plasmoid.configuration.advancedView = false;
            const previous = monitor._latest;
            const previousLive = monitor.live;
            monitor._latest = { ts: monitor._now, interval: 1, attribution: "app", dl: 0, ul: 0, connections: [] };
            monitor.live = monitor._latest;
            applet.expanded = false;
            try {
                popup.view = "conns";
                verify(findChild(popup, "connectionsPage").updating);
                const requests = monitor.historyRequests;
                popup.view = "history";
                compare(monitor.historyRequests, requests + 1);
                popup.visible = false;
                popup.view = "conns";
                verify(!findChild(popup, "connectionsPage").updating);
            } finally {
                popup.visible = true;
                popup.view = "overview";
                applet.expanded = true;
                monitor._latest = previous;
                monitor.live = previousLive;
            }
        }
    }
}
