// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import "../../package/contents/ui" as NetWatch

Item {
    id: host
    width: 720
    height: 600

    function i18n(message, ...args) {
        return args.reduce((text, arg) => text.arg(arg), message);
    }
    function i18nc(context, message, ...args) { return i18n(message, ...args); }

    Component { id: appearance; NetWatch.ConfigAppearance {} }
    Component { id: history; NetWatch.ConfigHistory { function refresh() {} } }
    Component { id: monitoring; NetWatch.ConfigMonitoring { cfg_attribution: "app" } }
    Component { id: updates; NetWatch.ConfigUpdates { function request(action) {} } }

    TestCase {
        name: "SettingsLayout"
        when: windowShown

        function labelWithText(item, prefix, textOnly = false) {
            if (item.visible && typeof item.text === "string" && item.text.startsWith(prefix)
                && (!textOnly || typeof item.truncated === "boolean"))
                return item;
            for (const child of item.children) {
                const match = labelWithText(child, prefix, textOnly);
                if (match)
                    return match;
            }
            return null;
        }

        function test_narrowHelpTextFits_data() {
            return [
                { tag: "appearance", component: appearance, prefix: "In the system tray" },
                { tag: "sampling-interval", component: monitoring, prefix: "Applies to all NetWatch widgets" },
                { tag: "monitoring", component: monitoring, prefix: "When you turn this off" },
                { tag: "updates", component: updates, prefix: "Update failed." }
            ];
        }

        function test_narrowHelpTextFits(data) {
            failOnWarning(/FormData.buddyFor must be a direct child/);
            const page = createTemporaryObject(data.component, host, { width: 360, height: host.height });
            verify(page);
            if (data.component === updates) {
                page.state = { direct: true, automatic: true, result: "error",
                    detail: "The release could not be downloaded. Check your connection and try again." };
            }
            const label = labelWithText(page, data.prefix);
            verify(label);
            verify(waitForPolish(page.Window.window));
            tryVerify(() => label.mapToItem(page.flickable, label.width, 0).x <= page.flickable.width,
                1000, "Help text exceeds viewport");
        }

        function test_compoundSpinBoxFitsLargeText_data() {
            return [
                {tag: "chart-scale", component: appearance, label: "Fixed maximum", spin: "fixedMaximum",
                    properties: {cfg_panelDisplay: "two", cfg_autoScale: false, cfg_fixedMaximumMB: 100}},
                {tag: "limit-warning", component: history, label: "When usage reaches", spin: "warningThreshold",
                    properties: {cfg_limitEnabled: true, cfg_notifyLimit: true, cfg_warnPercent: 90}}
            ];
        }

        function test_compoundSpinBoxFitsLargeText(data) {
            const page = createTemporaryObject(data.component, host,
                Object.assign({width: 360, height: host.height}, data.properties));
            const label = labelWithText(page, data.label);
            const spin = findChild(page, data.spin);
            verify(label && spin);
            label.font.pixelSize = 21;
            spin.font.pixelSize = 21;
            const percent = data.component === history ? labelWithText(page, spin.locale.percent) : null;
            if (data.component === history) {
                verify(percent);
                percent.font.pixelSize = 21;
            }
            verify(waitForPolish(page.Window.window));
            for (const control of [label, spin, percent].filter(Boolean)) {
                tryVerify(() => control.mapToItem(page.flickable, control.width, 0).x <= page.flickable.width,
                    300, (control.text || data.spin) + " must fit the settings viewport");
            }
        }

        function test_smallForwardSkewKeepsCollectorStatusFresh() {
            const page = createTemporaryObject(monitoring, host, { width: 500, height: host.height });
            const now = Date.now() / 1000;
            compare(page.sourceFromSnapshot({ ts: now + 1, interval: 1, appCollector: "cgroup" }), "cgroup");
            compare(page.sourceFromSnapshot({ ts: now + 120, interval: 1, appCollector: "cgroup" }), "stale");
            compare(page.sourceFromSnapshot({ ts: now - 120, interval: 1, appCollector: "cgroup" }), "stale");
        }

        function test_samplingIntervalTypingUsesSeconds() {
            const page = createTemporaryObject(monitoring, host, { width: 500, height: host.height,
                cfg_updateInterval: 1 });
            const interval = findChild(page, "samplingInterval");
            verify(interval);
            interval.locale = Qt.locale("de_DE");
            const editor = interval.contentItem;
            editor.forceActiveFocus(Qt.TabFocusReason);
            editor.selectAll();
            keyClick(Qt.Key_Backspace);
            compare(page.cfg_updateInterval, 1);
            keyClick(Qt.Key_2);
            compare(page.cfg_updateInterval, 2);
            keyClick(Qt.Key_Return);
            compare(page.cfg_updateInterval, 2);

            editor.selectAll();
            keyClick(Qt.Key_Backspace);
            for (const character of "2,5")
                keyClick(character);
            compare(page.cfg_updateInterval, 2.5);
            keyClick(Qt.Key_Return);
            compare(page.cfg_updateInterval, 2.5);
        }

        function test_typeFixedMaximum() {
            const page = createTemporaryObject(appearance, host, { width: 500, height: host.height,
                cfg_panelDisplay: "two", cfg_autoScale: false, cfg_fixedMaximumMB: 100 });
            const maximum = findChild(page, "fixedMaximum");
            const editor = maximum.contentItem;
            editor.forceActiveFocus(Qt.TabFocusReason);
            editor.selectAll();
            for (const digit of "1250")
                keyClick(digit);
            compare(page.cfg_fixedMaximumMB, 1250);
            keyClick(Qt.Key_Return);
            compare(page.cfg_fixedMaximumMB, 1250);
        }

        function test_fixedMaximumMiddleEditKeepsCaret() {
            failOnWarning(/Binding loop detected for property ".*text/);
            const page = createTemporaryObject(appearance, host, {width: 500, height: host.height,
                cfg_panelDisplay: "two", cfg_autoScale: false, cfg_fixedMaximumMB: 125});
            const maximum = findChild(page, "fixedMaximum");
            maximum.locale = Qt.locale("en_US");
            const editor = maximum.contentItem;
            editor.forceActiveFocus(Qt.TabFocusReason);
            editor.cursorPosition = 1;
            keyClick(Qt.Key_0);
            compare(page.cfg_fixedMaximumMB, 1025);
            compare(editor.cursorPosition, 2);
            keyClick(Qt.Key_Delete);
            keyClick(Qt.Key_9);
            compare(page.cfg_fixedMaximumMB, 1095);
        }

        function test_connectionNameOptionsFitNarrowSettings() {
            const page = createTemporaryObject(monitoring, host, {width: 360, height: host.height});
            for (const prefix of ["Look up", "Show service names"]) {
                const control = labelWithText(page, prefix);
                verify(control);
                control.font.pixelSize = 24;
                verify(waitForPolish(page.Window.window));
                tryVerify(() => control.mapToItem(page.flickable, control.width, 0).x <= page.flickable.width,
                          300, control.text + " exceeds the viewport");
                const label = labelWithText(control.contentItem, prefix, true);
                verify(label && !label.truncated, control.text + " is truncated");
            }
        }
    }
}
