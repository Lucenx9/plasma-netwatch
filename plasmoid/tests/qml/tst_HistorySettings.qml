// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import "../../package/contents/ui" as NetWatch

Item {
    id: host
    width: 640
    height: 820

    // The Plasma shell normally supplies this context function.
    function i18n(message, ...args) {
        return args.reduce((text, arg) => text.arg(arg), message);
    }

    Component {
        id: historyPage
        NetWatch.ConfigHistory {
            width: host.width
            height: host.height
            cfg_historyRetentionDays: 365
            cfg_minuteResolutionHours: 48
            cfg_limitEnabled: true
            cfg_limitGB: 250
            // Each test supplies its own interfaces, independent of the running daemon.
            function refresh() {}
        }
    }

    TestCase {
        name: "HistorySettings"
        when: windowShown

        function test_warningThresholdUsesEditorLocale() {
            const history = createTemporaryObject(historyPage, host, {cfg_notifyLimit: true, cfg_warnPercent: 90});
            const threshold = findChild(history, "warningThreshold");
            threshold.locale = Qt.locale("ar_EG");
            threshold.contentItem.forceActiveFocus();
            threshold.contentItem.clear();
            threshold.contentItem.insert(0, "٧٥");
            keyClick(Qt.Key_Return);
            compare(history.cfg_warnPercent, 75);
            verify(threshold.contentItem.acceptableInput);
        }

        function test_virtualInterfacesFit_data() {
            return [{ tag: "narrow", width: 360 }, { tag: "wide", width: 760 }];
        }

        function test_virtualInterfacesFit(data) {
            const history = createTemporaryObject(historyPage, host, {width: data.width});
            const names = Array.from({length: 12}, (_, i) => "br-1234567890" + i);
            history.interfaces = names.map(name => ({name, kind: "virtual"}));
            const label = findChild(history, "virtualInterfaceNames");
            tryVerify(() => label.visible && label.lineCount > 1);
            verify(label.text.includes(names[names.length - 1]));
            tryVerify(() => label.mapToItem(history, label.width, 0).x <= history.width);
            history.interfaces = [];
            tryCompare(label, "visible", false);
        }

        function test_monthlyLimit_data() {
            return [
                { tag: "Italian", localeName: "it_IT", input: "12.500", expected: 12500 },
                { tag: "English", localeName: "en_US", input: "12,500", expected: 12500 },
                { tag: "Ungrouped", localeName: "en_US", input: "9100", expected: 9100 },
                { tag: "Over maximum", localeName: "en_US", input: "100001", expected: 100000, checkOnCommit: true },
                { tag: "Cleared", localeName: "it_IT", input: "", expected: 250, checkOnCommit: true }
            ];
        }

        function test_monthlyLimit(data) {
            failOnWarning(/Binding loop/);
            const history = createTemporaryObject(historyPage, host);
            verify(history);
            const control = findChild(history, "monthlyLimit");
            control.locale = Qt.locale(data.localeName);
            // Use the editor and commit the value as a user would.
            control.contentItem.forceActiveFocus();
            control.contentItem.selectAll();
            keyClick(Qt.Key_Backspace);
            for (const c of data.input)
                keyClick(c);
            // Plasma enables Apply as soon as the config property changes.
            if (!data.checkOnCommit)
                compare(history.cfg_limitGB, data.expected);
            keyClick(Qt.Key_Return);
            compare(history.cfg_limitGB, data.expected);
            compare(control.valueFromText(control.displayText, control.locale), data.expected);
        }
    }
}
