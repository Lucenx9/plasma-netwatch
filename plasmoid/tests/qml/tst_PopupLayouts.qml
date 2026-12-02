// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import "../../package/contents/ui" as NetWatch

Item {
    width: 1000
    height: 640

    QtObject {
        id: monitor
        property string units: "binary"
        property bool perApp: true
        property bool available: true
        property int activeConnectionCount: 0
        property real now: 1730000000
        property color dlColor: "blue"
        property color ulColor: "green"
        property var live: null
        property var connections: []
        property var apps: [{ id: "browser", name: "Browser", dl: 1000, ul: 2000 }]
        property var history: ({
            interfaces: [],
            limit: { enabled: true, used: 100e9, limit: 250e9, end: 1730505600, warnPercent: 90 },
            data: { all: { month: {
                start: 1727827200, end: 1730505600,
                bars: [{ t: 1730000000, rx: 112 * 1024**3, tx: 28 * 1024**3 }]
            } } }
        })
    }

    NetWatch.HistoryPage {
        id: historyPage
        width: 360
        height: parent.height
        range: "month"
        backend: monitor
    }

    NetWatch.AdvancedView {
        id: advanced
        width: 864
        height: parent.height
        visible: false
        updating: visible
        backend: monitor
    }

    SignalSpy { id: openApp; target: advanced; signalName: "openApp" }

    Component {
        id: appDetail
        NetWatch.AppDetailPage { backend: monitor; appId: "browser" }
    }

    Component {
        id: overview
        NetWatch.OverviewPage { backend: monitor; width: 360; height: 600 }
    }

    Component {
        id: rateValue
        NetWatch.RateValue { units: "bits"; value: "9.0 kbit/s"; direction: "↓" }
    }

    Component {
        id: liveRate
        NetWatch.LiveRate { units: "bits"; text: "9.0 kbit/s"; width: 102 }
    }

    TestCase {
        name: "PopupLayouts"
        when: windowShown

        function test_liveRatesKeepTheirAlignmentAndSize() {
            const row = createTemporaryObject(rateValue, historyPage.parent);
            const headline = createTemporaryObject(liveRate, historyPage.parent);
            verify(row && headline);
            verify(waitForPolish(row.Window.window));
            const arrow = row.children[0].children.find(child => child.text === "↓");
            verify(arrow);
            const arrowX = arrow.mapToItem(row, 0, 0).x;
            const size = headline.font.pointSize;
            for (const value of ["99.9 Mbit/s", "8.88 Gbit/s", "0 kbit/s"]) {
                row.value = value;
                headline.text = value;
                verify(waitForPolish(row.Window.window));
                compare(arrow.mapToItem(row, 0, 0).x, arrowX);
                compare(headline.font.pointSize, size);
            }
        }

        function test_historySummaryAtTwoWidths() {
            advanced.visible = false;
            historyPage.visible = true;
            const period = findChild(historyPage, "historyPeriod");
            const legend = findChild(historyPage, "historyLegend");
            // Force the wrap even when the installed font fits on one line at 360 px.
            historyPage.width = Math.min(360, period.implicitWidth + legend.implicitWidth);
            tryVerify(() => legend.y >= period.y + period.height);
            verify(!period.truncated);
            const usage = findChild(historyPage, "limitUsage").text;
            verify(usage.includes("100 GB") && usage.includes("250 GB"), usage);
            historyPage.width = 760;
            tryVerify(() => Math.abs(legend.y - period.y) < period.height / 2);
        }

        function textLabel(item, prefix) {
            if (item.visible && typeof item.contentWidth === "number" && typeof item.text === "string"
                && item.text.startsWith(prefix))
                return item;
            for (const child of item.children) {
                const label = textLabel(child, prefix);
                if (label)
                    return label;
            }
            return null;
        }

        function test_monthlyLimitTextFitsNarrowPopup() {
            const previous = monitor.history;
            historyPage.visible = true;
            historyPage.width = 360;
            monitor.history = Object.assign({}, previous, {limit: Object.assign({}, previous.limit, {used: 225e9})});
            try {
                for (const prefix of ["Monthly data limit", "225 GB of 250 GB used"]) {
                    const label = textLabel(historyPage, prefix);
                    verify(label);
                    tryVerify(() => label.contentWidth <= label.width + 0.5 && !label.truncated,
                              300, label.text + " exceeds the label");
                }
            } finally {
                monitor.history = previous;
            }
        }

        function test_overviewAppNameFitsNarrowPopup() {
            const previous = monitor.apps;
            const units = monitor.units;
            monitor.apps = [{id: "browser", name: "Mozilla Firefox", dl: 6250000, ul: 1250000}];
            monitor.units = "bits";
            try {
                const page = createTemporaryObject(overview, historyPage.parent);
                tryVerify(() => {
                    const name = textLabel(page, "Mozilla Firefox");
                    return name?.contentWidth > 0 && !name.truncated;
                }, 300);
            } finally {
                monitor.apps = previous;
                monitor.units = units;
            }
        }

        function test_historyTotalsFitLargeText() {
            const previous = monitor.history;
            advanced.visible = false;
            historyPage.visible = true;
            historyPage.width = 360;
            const month = previous.data.all.month;
            monitor.history = { data: { all: { month, totals: {
                today: { rx: 999.9 * 1024**2, tx: 999.9 * 1024**2 },
                week: { rx: 0, tx: 0 }, month: { rx: 0, tx: 0, start: month.start }
            } } } };
            try {
                const row = findChild(historyPage, "historyTodayTotals");
                verify(row);
                const numbers = row.children[0].children.filter(label => label.text === "1000 MiB");
                compare(numbers.length, 2);
                tryVerify(() => numbers.every(label => label.contentWidth <= label.width + 0.5 && !label.truncated));
            } finally {
                monitor.history = previous;
            }
        }

        function test_missingHistoryInterfaceShowsOverallLimit() {
            const previous = monitor.history;
            historyPage.visible = true;
            advanced.visible = false;
            monitor.history = Object.assign({}, previous, { interfaces: [{ name: "wg0" }] });
            historyPage.iface = "wg0";
            try {
                const usage = findChild(historyPage, "limitUsage");
                verify(!usage.visible);
                monitor.history = previous;
                tryCompare(usage, "visible", true);
            } finally {
                historyPage.iface = "all";
                monitor.history = previous;
            }
        }

        function test_lastHourlyTooltipStopsAtEndOfDay() {
            const previous = monitor.history;
            const previousRange = historyPage.range;
            const advancedWasVisible = advanced.visible;
            const end = new Date(2024, 9, 7).getTime() / 1000;
            // A 30-minute clock change can leave a short final bucket.
            const start = end - 5400;
            monitor.history = { data: { all: { day: {
                start, end, bars: [
                    { t: start, rx: 100, tx: 0 },
                    { t: start + 3600, rx: 25, tx: 0 }
                ]
            } } } };
            historyPage.range = "day";
            advanced.visible = true;
            try {
                const lastStart = new Date((start + 3600) * 1000).toLocaleTimeString(Qt.locale(), Locale.ShortFormat);
                const midnight = new Date(end * 1000).toLocaleTimeString(Qt.locale(), Locale.ShortFormat);
                const expected = lastStart + " – " + midnight;
                compare(historyPage.bars[1].tip, expected);
                const strip = findChild(advanced, "hourlyBars");
                const tooltip = Array.from(strip.children[1].data).find(item => typeof item.text === "string");
                compare(tooltip.text.split("\n")[0], expected);
            } finally {
                advanced.visible = advancedWasVisible;
                historyPage.range = previousRange;
                monitor.history = previous;
            }
        }

        function test_disabledMonitoringClearsCachedApplicationDetails() {
            const previous = monitor.apps;
            const detail = createTemporaryObject(appDetail, historyPage.parent);
            verify(detail.app !== null);
            try {
                monitor.apps = [];
                verify(detail.app !== null);
                monitor.perApp = false;
                compare(detail.app, null);
                monitor.perApp = true;
                compare(detail.app, null);
            } finally {
                monitor.perApp = true;
                monitor.apps = previous;
            }
        }

        function test_advancedSearchIncludesProtocol() {
            const previous = monitor.connections;
            monitor.connections = [
                { id: "tcp", proto: "TCP", dl: 0, ul: 0 },
                { id: "quic", proto: "QUIC", dl: 0, ul: 0 }
            ];
            try {
                advanced.search = " QUIC ";
                compare(advanced.connectionRows().map(c => c.id), ["quic"]);
            } finally {
                monitor.connections = previous;
                advanced.search = "";
            }
        }

        function test_advancedSidebarArrowSkipsApplicationsHeading() {
            historyPage.visible = false;
            advanced.visible = true;
            const all = findChild(advanced, "sidebar-all");
            verify(all !== null);
            all.forceActiveFocus();
            keyClick(Qt.Key_Down);
            tryCompare(findChild(advanced, "sidebar-browser"), "activeFocus", true);
        }

        function test_advancedDownContinuesFromFocusedConnection() {
            historyPage.visible = false;
            advanced.visible = true;
            monitor.connections = Array.from({ length: 3 }, (_, i) => ({
                id: "row" + i, app: "browser", appName: "Browser", ip: "192.0.2.1",
                proto: "TCP", state: "Established", port: 443, dl: 3 - i, ul: 0, rx: 100
            }));
            try {
                tryVerify(() => findChild(advanced, "advanced-connection-row1") !== null);
                findChild(advanced, "advanced-connection-row1").forceActiveFocus(Qt.TabFocusReason);
                keyClick(Qt.Key_Down);
                compare(advanced.Window.window.activeFocusItem.objectName, "advanced-connection-row2");
                keyClick(Qt.Key_Up);
                compare(advanced.Window.window.activeFocusItem.objectName, "advanced-connection-row1");
            } finally {
                monitor.connections = [];
            }
        }

        function test_removedFocusedConnectionCannotOpenApplication() {
            historyPage.visible = false;
            advanced.visible = true;
            openApp.clear();
            monitor.connections = [{
                id: "browser", app: "browser", appName: "Browser", ip: "192.0.2.1",
                proto: "TCP", state: "Established", port: 443, dl: 1, ul: 0, rx: 100
            }];
            tryVerify(() => findChild(advanced, "advanced-connection-browser") !== null);
            const row = findChild(advanced, "advanced-connection-browser");
            row.forceActiveFocus(Qt.TabFocusReason);
            const list = row.ListView.view;
            monitor.connections = [];
            tryCompare(list, "count", 0);
            verify(waitForPolish(advanced.Window.window));
            keyClick(Qt.Key_Return);
            compare(openApp.count, 0);
            const focused = advanced.Window.window.activeFocusItem;
            verify(focused && focused !== row && focused.visible);
        }

        function test_hourlyTimelineInMirroredPopup() {
            const history = monitor.history;
            const bars = Array.from({ length: 24 }, (_, i) => ({
                t: 1730000000 + i * 3600, rx: i < 12 ? 100 : 0, tx: 0, future: i >= 12
            }));
            monitor.history = { interfaces: [], data: { all: { day: { end: bars[0].t + 86400, bars } } } };
            advanced.LayoutMirroring.enabled = true;
            advanced.LayoutMirroring.childrenInherit = true;
            advanced.visible = true;
            try {
                verify(waitForPolish(advanced.Window.window));
                const strip = findChild(advanced, "hourlyBars");
                const first = strip.children[0];
                const last = strip.children[bars.length - 1];
                verify(first.x < last.x);
                compare(strip.firstFutureIndex, 12);
            } finally {
                advanced.LayoutMirroring.enabled = false;
                monitor.history = history;
            }
        }

        function test_advancedFocusAndEmptyChart() {
            historyPage.visible = false;
            advanced.visible = true;
            tryVerify(() => findChild(advanced, "sidebar-browser") !== null);
            const browser = findChild(advanced, "sidebar-browser");
            openApp.clear();
            verify(browser.activeFocusOnTab);
            browser.forceActiveFocus();
            monitor.apps = [{ id: "browser", name: "Browser", dl: 5000, ul: 9000 }];
            verify(waitForPolish(advanced.Window.window));
            verify(browser.activeFocus);
            keyClick(Qt.Key_Return);
            compare(openApp.count, 1);
            compare(openApp.signalArguments[0][0], "browser");

            const bars = findChild(advanced, "hourlyBars");
            const labels = findChild(advanced, "hourlyLabels");
            verify(labels.mapToItem(advanced, 0, 0).y >= bars.mapToItem(advanced, 0, bars.height).y);
        }
    }
}
