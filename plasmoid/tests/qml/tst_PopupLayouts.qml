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

    TestCase {
        name: "PopupLayouts"
        when: windowShown

        function test_historySummaryAtTwoWidths() {
            advanced.visible = false;
            historyPage.visible = true;
            historyPage.width = 360;
            const period = findChild(historyPage, "historyPeriod");
            const legend = findChild(historyPage, "historyLegend");
            tryVerify(() => legend.y >= period.y + period.height);
            verify(!period.truncated);
            const usage = findChild(historyPage, "limitUsage").text;
            verify(usage.includes("100 GB") && usage.includes("250 GB"), usage);
            historyPage.width = 760;
            tryVerify(() => Math.abs(legend.y - period.y) < period.height / 2);
        }

        function test_advancedFocusAndEmptyChart() {
            historyPage.visible = false;
            advanced.visible = true;
            tryVerify(() => findChild(advanced, "sidebar-browser") !== null);
            const browser = findChild(advanced, "sidebar-browser");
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
