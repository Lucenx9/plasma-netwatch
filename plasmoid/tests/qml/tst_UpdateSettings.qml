// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import "../../package/contents/ui" as NetWatch

Item {
    id: host
    width: 500
    height: 500
    function i18n(message, ...args) {
        return args.reduce((text, arg) => text.arg(arg), message);
    }
    Component {
        id: updatesPage
        NetWatch.ConfigUpdates {
            width: host.width
            height: host.height
            property string lastAction: ""
            function request(action) { lastAction = action; }
        }
    }
    TestCase {
        name: "UpdateSettings"
        when: windowShown
        function test_updateControlsFollowInstallationChannel() {
            const page = createTemporaryObject(updatesPage, host);
            compare(page.lastAction, "status");
            const automatic = findChild(page, "automaticUpdates");
            const checkNow = findChild(page, "checkNow");
            page.state = {direct: false, version: "1.0.0"};
            verify(!automatic.visible && !checkNow.visible);
            page.state = {direct: true, automatic: true, version: "1.0.0"};
            verify(automatic.visible && automatic.checked);
            automatic.forceActiveFocus();
            keyClick(Qt.Key_Space);
            compare(page.lastAction, "off");
            page.state = {direct: true, automatic: false, version: "1.0.0"};
            verify(checkNow.enabled);
            checkNow.forceActiveFocus();
            keyClick(Qt.Key_Space);
            compare(page.lastAction, "update");
            page.pending = "update";
            verify(!automatic.enabled && !checkNow.enabled);
        }
    }
}
