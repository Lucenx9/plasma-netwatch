// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import QtTest
import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore
import "../../package/contents/ui" as NetWatch

Item {
    width: 240
    height: 160

    QtObject {
        id: config
        property string panelDisplay: "two"
        property bool showDownload: true
        property bool showUpload: true
        property string graphStyle: "area"
    }

    QtObject {
        id: applet
        property var configuration: config
        property int containmentDisplayHints: PlasmaCore.Types.ContainmentForcesSquarePlasmoids
        property int formFactor: PlasmaCore.Types.Horizontal
    }

    QtObject {
        id: monitor
        property bool limited: false
        property bool paused: false
        property bool unavailable: false
        property bool waitingForSample: false
        readonly property bool available: !unavailable && !waitingForSample
        property real dl: 999500
        property real ul: 3100
        property string units: "bytes"
        property color dlColor: "blue"
        property color ulColor: "green"
        property var dlHist: []
        property var ulHist: []
    }

    NetWatch.CompactRepresentation {
        id: compact
        width: 22
        height: 24
        plasmoidItem: QtObject {
            property var plasmoid: applet
            property bool expanded: false
        }
        backend: monitor
    }

    TestCase {
        name: "CompactRepresentation"
        when: windowShown

        function labels(item) {
            let result = [];
            for (const child of item.children) {
                if (!child.visible)
                    continue;
                if (child.font !== undefined && child.text)
                    result.push(child);
                result = result.concat(labels(child));
            }
            return result;
        }

        function verifyBounds() {
            for (const label of labels(compact)) {
                const box = label.mapToItem(compact, 0, 0, label.width, label.height);
                verify(box.x >= -0.5 && box.y >= -0.5
                       && box.x + box.width <= compact.width + 0.5
                       && box.y + box.height <= compact.height + 0.5,
                       label.text + " outside " + compact.width + "×" + compact.height + " at " + box);
                verify(label.contentWidth <= label.width + 1, label.text + " exceeds its label");
            }
        }

        function test_trayResize_data() {
            const rows = [];
            for (const form of [PlasmaCore.Types.Horizontal, PlasmaCore.Types.Vertical]) {
                for (const mode of ["two", "line", "graph", "icon"])
                    rows.push({ tag: form + "-" + mode, form, mode });
            }
            return rows;
        }

        function test_trayResize(data) {
            applet.formFactor = data.form;
            config.panelDisplay = data.mode;
            compact.width = 22;
            compact.height = 24;
            verify(waitForPolish(compact.Window.window));
            verifyBounds();
            compare(compact.mode, "icon");

            compact.width = 80;
            compact.height = 48;
            verify(waitForPolish(compact.Window.window));
            verifyBounds();
            compare(labels(compact).length > 0, data.mode !== "icon");

            compact.width = 240;
            verify(waitForPolish(compact.Window.window));
            compare(compact.mode, data.mode);
            verifyBounds();

            compact.width = 22;
            compact.height = 24;
            verify(waitForPolish(compact.Window.window));
            compare(compact.mode, "icon");
        }

        function test_trayStaysStableAsTrafficChanges_data() {
            const rows = [];
            for (const units of ["bytes", "bits"]) {
                for (const size of [22, 48, 64])
                    rows.push({ tag: size + "px-" + units, size, units });
            }
            return rows;
        }

        function test_trayStaysStableAsTrafficChanges(data) {
            config.panelDisplay = "two";
            monitor.units = data.units;
            compact.width = data.size;
            compact.height = data.size;
            verify(waitForPolish(compact.Window.window));
            const initialMode = compact.mode;
            // Just below 10M, rounding keeps one decimal place and yields 10.0M.
            const unitsPerByte = data.units === "bits" ? 8 : 1;
            for (const dl of [0, 5000, 9.98e6, 10e6, 123e6, 999.99e6, 0]) {
                monitor.dl = dl / unitsPerByte;
                monitor.ul = 0;
                verify(waitForPolish(compact.Window.window));
                compare(compact.mode, initialMode);
                verifyBounds();
            }
        }

        function test_firstSample_data() {
            return [
                { tag: "horizontal", width: 140, height: 36, vertical: false, tray: false },
                { tag: "vertical", width: 36, height: 90, vertical: true, tray: false },
                { tag: "tray-rates", width: 128, height: 60, vertical: false, tray: true },
                { tag: "tray-icon", width: 22, height: 22, vertical: false, tray: true }
            ];
        }

        function test_firstSample(data) {
            compact.width = data.width;
            compact.height = data.height;
            applet.formFactor = data.vertical ? PlasmaCore.Types.Vertical : PlasmaCore.Types.Horizontal;
            applet.containmentDisplayHints = data.tray ? PlasmaCore.Types.ContainmentForcesSquarePlasmoids : 0;
            if (data.vertical)
                compact.height = Qt.binding(() => compact.Layout.preferredHeight);
            monitor.dl = 0;
            monitor.ul = 0;
            monitor.waitingForSample = true;
            verify(waitForPolish(compact.Window.window));
            const mode = compact.mode;
            const rateLabels = labels(compact).filter(label => label.text !== "↓" && label.text !== "↑");
            if (data.tag === "tray-icon") {
                compare(mode, "icon");
                compare(rateLabels.length, 0);
            } else {
                compare(rateLabels.map(label => label.text), ["—", "—"]);
            }
            const positions = rateLabels.map(label => label.mapToItem(compact, 0, 0));
            monitor.waitingForSample = false;
            verify(waitForPolish(compact.Window.window));
            compare(compact.mode, mode);
            for (let i = 0; i < rateLabels.length; i++) {
                verify(rateLabels[i].text.startsWith("0"));
                compare(rateLabels[i].mapToItem(compact, 0, 0), positions[i]);
            }
            verifyBounds();
        }

        function test_graphFitsLargeSquare() {
            config.panelDisplay = "graph";
            const size = Math.max(128, Math.ceil(Kirigami.Theme.smallFont.pixelSize * 8));
            compact.width = size;
            compact.height = size;
            verify(waitForPolish(compact.Window.window));
            compare(compact.mode, "graph");
            verifyBounds();
        }

        function test_shortRatesFollowDirectionAndStatus() {
            config.panelDisplay = "graph";
            compact.width = 240;
            compact.height = 48;
            config.showDownload = false;
            monitor.limited = true;
            verify(waitForPolish(compact.Window.window));
            compare(compact.mode, "graph");
            // The graph's minimum width depends on the Plasma theme and font.
            while (compact.mode === "graph" && compact.width > 22) {
                compact.width -= 4;
                verify(waitForPolish(compact.Window.window));
            }
            compare(compact.mode, "short");
            compare(labels(compact).map(label => label.text).join(" "), "↑ 3K");
            verifyBounds();

            monitor.limited = false;
            monitor.paused = true;
            verify(waitForPolish(compact.Window.window));
            compare(compact.mode, "short");
            verifyBounds();
        }

        function test_standaloneVertical() {
            applet.containmentDisplayHints = 0;
            applet.formFactor = PlasmaCore.Types.Vertical;
            compact.width = 24;
            compact.height = Qt.binding(() => compact.Layout.preferredHeight);
            verify(waitForPolish(compact.Window.window));
            compare(compact.mode, "vertical");
            const size = compact.verticalRateSize;
            monitor.dl = 999.99e6;
            monitor.ul = 123e6;
            verify(waitForPolish(compact.Window.window));
            compare(compact.verticalRateSize, size);
            verifyBounds();
        }

        function test_iconOnlyFitsOneVerticalPanelCell() {
            applet.containmentDisplayHints = 0;
            applet.formFactor = PlasmaCore.Types.Vertical;
            compact.width = 48;
            compact.height = Qt.binding(() => compact.Layout.preferredHeight);
            config.panelDisplay = "icon";
            tryCompare(compact, "mode", "icon");
            tryCompare(compact, "height", 48);
            compare(labels(compact), []);
        }

        function test_verticalStatusKeepsPanelHeight() {
            applet.containmentDisplayHints = 0;
            applet.formFactor = PlasmaCore.Types.Vertical;
            compact.width = 48;
            compact.height = Qt.binding(() => compact.Layout.preferredHeight);
            try {
                verify(waitForPolish(compact.Window.window));
                const height = compact.height;
                monitor.paused = true;
                verify(waitForPolish(compact.Window.window));
                compare(compact.height, height);
                monitor.paused = false;
                monitor.unavailable = true;
                verify(waitForPolish(compact.Window.window));
                compare(compact.height, height);
            } finally {
                monitor.paused = false;
                monitor.unavailable = false;
            }
        }

        function test_clickClosesPopupAfterFocusChanges() {
            compact.plasmoidItem.expanded = true;
            mousePress(compact);
            // Plasma can close the popup while it transfers focus to the panel.
            compact.plasmoidItem.expanded = false;
            mouseRelease(compact);
            verify(!compact.plasmoidItem.expanded);
            mouseClick(compact);
            verify(compact.plasmoidItem.expanded);
        }

        function test_graphLabelsShowDirection() {
            config.panelDisplay = "graph";
            compact.width = 160;
            compact.height = 44;
            config.showDownload = false;
            verify(waitForPolish(compact.Window.window));
            compare(compact.mode, "graph");
            compare(labels(compact).map(label => label.text).join(" "), "↑ 3K");
        }

        function test_standaloneHorizontal_data() {
            return ["two", "line", "graph", "icon"].map(mode => ({ tag: mode, mode }));
        }

        function test_standaloneHorizontal(data) {
            applet.containmentDisplayHints = 0;
            config.panelDisplay = data.mode;
            compact.height = 30;
            compact.width = Qt.binding(() => compact.Layout.preferredWidth);
            verify(waitForPolish(compact.Window.window));
            const initialWidth = compact.width;
            monitor.paused = true;
            verify(waitForPolish(compact.Window.window));
            compare(compact.width, initialWidth);
            monitor.paused = false;
            monitor.unavailable = true;
            verify(waitForPolish(compact.Window.window));
            compare(compact.width, initialWidth);
            monitor.unavailable = false;
            for (const dl of [5000, 123e6, 999.99e6]) {
                monitor.dl = dl;
                verify(waitForPolish(compact.Window.window));
                compare(compact.mode, data.mode);
                compare(compact.width, initialWidth);
                verifyBounds();
            }
        }

        function init() {
            failOnWarning(/Binding loop/);
            compact.width = 22;
            compact.height = 24;
            config.panelDisplay = "two";
            applet.formFactor = PlasmaCore.Types.Horizontal;
            config.showDownload = true;
            monitor.dl = 999500;
            monitor.ul = 3100;
            monitor.units = "bytes";
            monitor.limited = false;
            monitor.waitingForSample = false;
            monitor.paused = false;
            monitor.unavailable = false;
            compact.plasmoidItem.expanded = false;
            applet.containmentDisplayHints = PlasmaCore.Types.ContainmentForcesSquarePlasmoids;
        }
    }
}
