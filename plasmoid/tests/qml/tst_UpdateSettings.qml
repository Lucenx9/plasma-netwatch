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

        function test_updateErrorKeepsRetryAvailable_data() {
            return [
                { tag: "process-error", stdout: "", stderr: "The updater could not start." },
                { tag: "json-error", stdout: '{"result":"error","detail":"Cache is unavailable."}', stderr: "" }
            ];
        }

        function test_updateErrorKeepsRetryAvailable(data) {
            const page = createTemporaryObject(updatesPage, host);
            const commands = findChild(page, "updateCommands");
            const updateButton = findChild(page, "checkNow");
            commands.newData("status", { stdout: '{"direct":true,"version":"1.0.0","automatic":true}' });
            page.pending = "update";
            commands.newData("update", { stdout: data.stdout, stderr: data.stderr });
            compare(page.state.result, "error");
            compare(page.state.version, "1.0.0");
            verify(updateButton.visible && updateButton.enabled);
            updateButton.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Space);
            compare(page.lastAction, "update");
        }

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
