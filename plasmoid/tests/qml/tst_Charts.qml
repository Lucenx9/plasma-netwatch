// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import org.kde.kirigami as Kirigami
import "../../package/contents/ui" as NetWatch

Item {
    id: root
    width: 440
    height: 400

    function i18n(message, ...args) {
        return args.reduce((text, arg) => text.arg(arg), message);
    }

    Component {
        id: rateChart
        NetWatch.RateChart {
            width: 400
            dl: [100, 900, 200]
            ul: [200, 400, 300]
            dlColor: "red"
            ulColor: "blue"
            units: "bytes"
            fixedMaximum: 1000
            sampleStart: 100
            sampleEnd: 110
        }
    }

    Component {
        id: trafficGraph
        NetWatch.TrafficGraph {
            width: 100
            height: 50
            dl: [500]
            dlColor: "red"
            fixedMax: 1000
            lineWidth: 2
            filled: false
            drawGrid: false
        }
    }

    Component {
        id: barChart
        NetWatch.BarChart {
            width: 70
            height: 100
            dlColor: "red"
            ulColor: "blue"
        }
    }

    Component {
        id: stackedBar
        NetWatch.StackedBar {
            width: 100
            height: 4
            dlFraction: 0.6
            ulFraction: 0.4
            dlColor: "red"
            ulColor: "blue"
        }
    }

    TestCase {
        name: "Charts"
        when: windowShown

        function canvasPixel(graph, x, y) {
            // Canvas readback uses native pixels while graph geometry is logical.
            const dpr = graph.Screen.devicePixelRatio;
            const ctx = graph.getContext("2d");
            return ctx.getImageData(Math.floor(x * dpr), Math.floor(y * dpr), 1, 1).data;
        }

        function test_rateInspectionUsesTimeAxis() {
            const chart = createTemporaryObject(rateChart, root, { sampleOffsets: [-9000, -8000, 0] });
            const graph = chart.children[1].children[0];
            verify(graph.width > 100);
            mouseMove(graph, Math.round(graph.width * 0.22), Math.round(graph.height / 2));
            tryCompare(graph, "selectedIndex", 1);
            fuzzyCompare(graph.sampleX, graph.width * 0.2, 0.001);

            mouseMove(root, root.width - 1, root.height - 1);
            tryCompare(graph, "selectedIndex", 2);
            graph.forceActiveFocus();
            keyClick(Qt.Key_Home);
            compare(graph.selectedIndex, 0);
            fuzzyCompare(graph.sampleX, graph.width * 0.1, 0.001);
            keyClick(Qt.Key_End);
            compare(graph.selectedIndex, 2);
            compare(graph.sampleX, graph.width);

            chart.sampleOffsets = [];
            keyClick(Qt.Key_Left);
            compare(graph.selectedIndex, 1);
            compare(graph.sampleX, graph.width / 2);
        }

        function test_rateTimeFormatting_data() {
            return [
                { tag: "quoted hour", short: "HH 'h' mm", precise: "HH 'h' mm:ss" },
                { tag: "quoted seconds", short: "'s' HH:mm:ss", precise: "'s' HH:mm:ss,zzz", milliseconds: true },
                { tag: "quoted minutes and seconds", short: "'ms' HH:mm", precise: "'ms' HH:mm:ss,zzz", milliseconds: true },
                { tag: "dotted separator", short: "H.mm", precise: "H.mm.ss" },
                { tag: "twelve hour", short: "h:mm AP", precise: "h:mm:ss AP" }
            ];
        }

        function test_rateTimeFormatting(data) {
            const chart = createTemporaryObject(rateChart, root);
            const date = new Date(2026, 0, 1, 14, 13, 9, 125);
            const locale = { decimalPoint: ",", timeFormat: () => data.short };
            compare(chart.formatTime(date.getTime() / 1000, !!data.milliseconds, locale),
                Qt.formatTime(date, data.precise));
        }

        function test_singleSampleRepaintsAndClears() {
            const graph = createTemporaryObject(trafficGraph, root);
            tryVerify(() => graph.available);
            const alpha = (x, y) => canvasPixel(graph, x, y)[3];
            tryVerify(() => alpha(95, 25) > 0);
            graph.width = 150;
            tryVerify(() => alpha(145, 25) > 0);
            graph.dl = [];
            tryVerify(() => alpha(145, 25) === 0);
        }

        function test_gridRepaintsWithThemeAndVisibility() {
            const graph = createTemporaryObject(trafficGraph, root, { dl: [], drawGrid: true, gridLines: 1 });
            tryVerify(() => graph.available);
            const pixel = () => canvasPixel(graph, 1, 25.5);
            graph.Kirigami.Theme.textColor = "red";
            tryVerify(() => pixel()[0] > pixel()[2]);
            graph.visible = false;
            graph.Kirigami.Theme.textColor = "blue";
            graph.visible = true;
            tryVerify(() => pixel()[2] > pixel()[0]);
        }

        function test_historyLabelsFollowBarsInMirroredPopup() {
            const chart = createTemporaryObject(barChart, root, {
                width: 400,
                bars: ["08:00", "09:00", "10:00"].map((label, i) => ({ label, tip: label, rx: i + 1, tx: 0 }))
            });
            root.LayoutMirroring.childrenInherit = true;
            root.LayoutMirroring.enabled = true;
            try {
                verify(waitForPolish(root.Window.window));
                const slots = findChild(chart, "historyBars");
                const labels = findChild(chart, "historyLabels");
                for (let i = 0; i < slots.count; i++) {
                    const bar = slots.itemAt(i);
                    const label = labels.itemAt(i);
                    fuzzyCompare(bar.mapToItem(chart, bar.width / 2, 0).x,
                                 label.mapToItem(chart, label.width / 2, 0).x, 1);
                }
            } finally {
                root.LayoutMirroring.enabled = false;
            }
        }

        function test_historyLabelsFitAndKeepTheLastLabelAtNarrowWidths() {
            const chart = createTemporaryObject(barChart, root, {
                width: 280,
                bars: ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Today"]
                    .map(label => ({ label, tip: label, rx: 5, tx: 1 }))
            });
            const labels = findChild(chart, "historyLabels");
            verify(waitForPolish(root.Window.window));
            let right = 0;
            let visible = 0;
            for (let i = 0; i < labels.count; ++i) {
                const label = labels.itemAt(i);
                if (!label.visible)
                    continue;
                verify(label.x >= right, label.text + " overlaps its preceding label");
                right = label.x + label.width;
                verify(right <= label.parent.width);
                ++visible;
            }
            verify(visible > 1 && visible < labels.count);
            verify(labels.itemAt(labels.count - 1).visible);
            chart.width = 920;
            verify(waitForPolish(root.Window.window));
            for (let i = 0; i < labels.count; ++i)
                verify(labels.itemAt(i).visible);
        }

        function test_historyKeyboardStopsAtLastRecordedPeriod() {
            const chart = createTemporaryObject(barChart, root, {
                width: 400,
                bars: [
                    { label: "08:00", tip: "08:00", rx: 100, tx: 10 },
                    { label: "09:00", tip: "09:00", rx: 200, tx: 20 },
                    { label: "10:00", tip: "10:00", rx: 0, tx: 0, future: true }
                ]
            });
            const plot = findChild(chart, "historyPlot");
            verify(plot.activeFocusOnTab);
            plot.forceActiveFocus(Qt.TabFocusReason);
            compare(plot.selectedIndex, 1);
            keyClick(Qt.Key_Home);
            compare(plot.selectedIndex, 0);
            keyClick(Qt.Key_Right);
            keyClick(Qt.Key_Right);
            compare(plot.selectedIndex, 1);
            keyClick(Qt.Key_Left);
            compare(plot.selectedIndex, 0);
            keyClick(Qt.Key_End);
            compare(plot.selectedIndex, 1);
        }

        function test_historyInspectionFollowsLastInput() {
            const chart = createTemporaryObject(barChart, root, {
                width: 400,
                barSpacing: 10,
                bars: [
                    { label: "08:00", tip: "08:00", rx: 100, tx: 10 },
                    { label: "09:00", tip: "09:00", rx: 200, tx: 20 }
                ]
            });
            const plot = findChild(chart, "historyPlot");
            const slots = findChild(chart, "historyBars");
            const earlier = slots.itemAt(0);
            const later = slots.itemAt(1);
            const earlierTip = Array.from(earlier.data).find(item => item.text?.startsWith("08:00"));
            const laterTip = Array.from(later.data).find(item => item.text?.startsWith("09:00"));

            mouseMove(root, root.width - 1, root.height - 1);
            plot.forceActiveFocus(Qt.TabFocusReason);
            tryCompare(laterTip, "visible", true);
            mouseMove(earlier, earlier.width / 2, earlier.height / 2);
            tryCompare(earlierTip, "visible", true);
            compare(laterTip.visible, false);
            verify(plot.activeFocus);
            keyClick(Qt.Key_End);
            tryCompare(laterTip, "visible", true);
            compare(earlierTip.visible, false);
            mouseMove(earlier, earlier.width / 2 + 5, earlier.height / 2);
            tryCompare(earlierTip, "visible", true);
            mouseMove(plot, plot.periodWidth + chart.barSpacing / 2, plot.height / 2);
            tryCompare(laterTip, "visible", true);
            compare(earlierTip.visible, false);

            mouseMove(later, later.width / 2, later.height / 2);
            keyClick(Qt.Key_Home);
            tryCompare(earlierTip, "visible", true);
            mouseMove(later, later.width / 2 + 5, later.height / 2);
            tryCompare(laterTip, "visible", true);
            compare(plot.selectedIndex, 0);
        }

        function test_narrowBarsAndByteTicks() {
            const bars = Array.from({ length: 31 }, () => ({ label: "", tip: "", rx: 5, tx: 1 }));
            const chart = createTemporaryObject(barChart, root, { bars: bars });
            tryVerify(() => chart.slotWidth > 0);
            for (const tick of chart.scale.ticks)
                verify(Number.isInteger(tick));
            verify(chart.maxValue >= 5);
            chart.bars = [{ label: "", tip: "", rx: 1, tx: 0 }];
            compare(chart.scale.ticks, [1]);
        }

        function test_binaryScaleAtUnitBoundary() {
            const mib = 1024 * 1024;
            const chart = createTemporaryObject(barChart, root, {
                units: "binary", bars: [{ label: "", tip: "", rx: 1010 * mib, tx: 0 }]
            });
            compare(chart.maxValue, 1024 * mib);
            compare(chart.scale.ticks.map(v => chart.tickText(v)), ["512 MiB", "1 GiB"]);
        }

        function test_stackedBarPreservesProportions() {
            const bar = createTemporaryObject(stackedBar, root);
            const segments = bar.children[0].children;
            const download = segments[0];
            const upload = segments[1];
            fuzzyCompare(upload.x + upload.width, bar.width, 0.001);
            fuzzyCompare(download.width / (download.width + upload.width), 0.6, 0.001);

            bar.width = 2;
            tryVerify(() => Math.abs(upload.x + upload.width - bar.width) < 0.001);
            verify(upload.width > 0);
        }
    }
}
