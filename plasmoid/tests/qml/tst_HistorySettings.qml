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

        function test_clearHistoryFailureShowsFeedback() {
            const history = createTemporaryObject(historyPage, host, {db: {size: 1024, since: 1730000000}});
            findChild(history, "historyCommands").newData(history.clearCommand, {"exit code": 1, "stderr": "Permission denied"});
            const feedback = findChild(history, "clearHistoryFeedback");
            verify(feedback !== null && feedback.visible);
            verify(feedback.text.includes("Permission denied"));
            compare(history.db.size, 1024);
        }

        function test_missingHistorySnapshotClearsDatabaseInformation() {
            const history = createTemporaryObject(historyPage, host, {db: {size: 1024, since: 1730000000}});
            findChild(history, "historyCommands").newData(history.historyCommand, {"exit code": 1});
            compare(history.db, null);
        }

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
            const history = createTemporaryObject(historyPage, host, {width: data.width, height: 420});
            const names = Array.from({length: 12}, (_, i) => "br-1234567890" + i);
            history.interfaces = names.map(name => ({name, kind: "virtual"}));
            const label = findChild(history, "virtualInterfaceNames");
            tryVerify(() => label.visible && label.lineCount > 1);
            verify(label.text.includes(names[names.length - 1]));
            tryVerify(() => label.mapToItem(history.flickable, label.width, 0).x <= history.flickable.width - history.rightPadding);
        }

        function test_correctMiddleDigit() {
            const history = createTemporaryObject(historyPage, host, {cfg_limitGB: 12345});
            const control = findChild(history, "monthlyLimit");
            control.locale = Qt.locale("en_US");
            const editor = control.contentItem;
            editor.forceActiveFocus();
            editor.cursorPosition = editor.text.indexOf("4") + 1;
            keyClick(Qt.Key_Backspace);
            keyClick(Qt.Key_8);
            compare(history.cfg_limitGB, 12385);
            keyClick(Qt.Key_Return);
            compare(history.cfg_limitGB, 12385);
        }

        function test_emptyEditor_data() {
            return [
                {tag: "limit-enter", name: "monthlyLimit", value: 250, enter: true},
                {tag: "limit-tab", name: "monthlyLimit", value: 250, enter: false},
                {tag: "threshold-enter", name: "warningThreshold", value: 90, enter: true},
                {tag: "threshold-tab", name: "warningThreshold", value: 90, enter: false}
            ];
        }

        function test_emptyEditor(data) {
            const history = createTemporaryObject(historyPage, host, {cfg_notifyLimit: true, cfg_warnPercent: 90});
            const control = findChild(history, data.name);
            const editor = control.contentItem;
            editor.forceActiveFocus();
            editor.selectAll();
            keyClick(Qt.Key_Backspace);
            compare(editor.text, "");
            keyClick(data.enter ? Qt.Key_Return : Qt.Key_Tab);
            compare(control.value, data.value);
            compare(editor.text, control.textFromValue(data.value, control.locale));
            verify(editor.acceptableInput);
        }

        function test_virtualInterfaceFallbackFits() {
            const history = createTemporaryObject(historyPage, host, {width: 320});
            const label = findChild(history, "virtualInterfaceNames");
            history.interfaces = [{name: "wg0", kind: "vpn"}];
            tryCompare(label, "text", "wg0");
            history.interfaces = [{name: "eth0", kind: "ethernet"}];
            const checkBox = findChild(history, "countVirtual");
            tryVerify(() => checkBox.mapToItem(history, checkBox.width, 0).x <= history.width);
            tryVerify(() => label.mapToItem(history, label.width, 0).x <= history.width);
            verify(label.visible);
            verify(label.text.includes("bridges"));
            compare(checkBox.Accessible.description, label.text);
            checkBox.forceActiveFocus();
            keyClick(Qt.Key_Space);
            verify(history.cfg_countVirtual);
        }

        function test_countIndividualPppInterface() {
            const history = createTemporaryObject(historyPage, host, {width: 360});
            history.interfaces = [{name: "ppp0", kind: "vpn"}, {name: "tun0", kind: "vpn"}];
            const ppp = findChild(history, "count-ppp0");
            const hint = findChild(history, "pppCountingHint");
            verify(ppp !== null && ppp.enabled && !ppp.checked);
            verify(hint?.visible && hint.text.includes("PPPoE"));
            tryVerify(() => hint.mapToItem(history.flickable, hint.width, 0).x <= history.flickable.width);
            ppp.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Space);
            verify(ppp.checked);
            compare(history.cfg_includedInterfaces, ["ppp0"]);
            verify(!history.cfg_countVirtual);

            const allVirtual = findChild(history, "countVirtual");
            allVirtual.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Space);
            verify(ppp.checked && !ppp.enabled);
            verify(!hint.visible);
            keyClick(Qt.Key_Space);
            verify(ppp.checked && ppp.enabled);
            ppp.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Space);
            compare(history.cfg_includedInterfaces, []);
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
