// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import org.kde.ki18n
import "../../package/contents/ui" as NetWatch

Item {
    id: host
    width: 640
    height: 820

    KI18nContext { id: translations; translationDomain: "plasma_applet_org.kde.plasma.netwatch" }
    function i18n(...args) { return translations.i18n(...args); }
    function i18nc(...args) { return translations.i18nc(...args); }

    Component {
        id: historyPage
        NetWatch.ConfigHistory {
            anchors.fill: parent
            cfg_historyRetentionDays: 365
            cfg_minuteResolutionHours: 48
            cfg_limitEnabled: true
            cfg_limitGB: 250
        }
    }

    TestCase {
        name: "HistorySettings"
        when: windowShown

        function test_groupedLimit_data() {
            return [
                { tag: "Italian", localeName: "it_IT", input: "12.500" },
                { tag: "English", localeName: "en_US", input: "12,500" }
            ];
        }

        function test_groupedLimit(data) {
            failOnWarning(/Binding loop/);
            const history = createTemporaryObject(historyPage, host);
            verify(history);
            const control = findChild(history, "monthlyLimit");
            control.locale = Qt.locale(data.localeName);
            compare(control.valueFromText(data.input, control.locale), 12500);
            // Use the editor and commit the value as a user would.
            control.contentItem.forceActiveFocus();
            control.contentItem.selectAll();
            for (const c of data.input)
                keyClick(c);
            keyClick(Qt.Key_Return);
            compare(history.cfg_limitGB, 12500);
            compare(control.valueFromText(control.displayText, control.locale), 12500);
        }
    }
}
