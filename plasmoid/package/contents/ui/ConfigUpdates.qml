// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support

SettingsPage {
    id: page
    property var state: null
    property string pending: ""
    readonly property string script: decodeURIComponent(Qt.resolvedUrl("../code/widgetupdate.py").toString().replace(/^file:\/\//, ""))

    function request(action) {
        if (pending)
            return;
        pending = action;
        exec.connectSource("/usr/bin/python3 -I '" + script.replace(/'/g, "'\\''") + "' " + action);
    }
    Component.onCompleted: request("status")
    P5Support.DataSource {
        id: exec
        objectName: "updateCommands"
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            page.pending = "";
            let reply;
            try {
                reply = JSON.parse(data.stdout);
            } catch (error) {
                reply = {result: "error", detail: (data.stderr || data.stdout || "").trim()};
            }
            page.state = reply?.result === "error" ? Object.assign({}, page.state, reply) : reply;
        }
    }
    Kirigami.FormLayout {
        QQC2.Label {
            Kirigami.FormData.label: i18n("Widget version:")
            text: page.state?.version || "—"
        }
        QQC2.CheckBox {
            objectName: "automaticUpdates"
            visible: !!page.state?.direct
            enabled: !page.pending
            checked: !!page.state?.automatic
            text: i18n("Install stable updates automatically")
            onClicked: page.request(checked ? "on" : "off")
        }
        QQC2.Button {
            objectName: "checkNow"
            visible: !!page.state?.direct
            enabled: !page.pending
            text: i18n("Check and update now")
            onClicked: page.request("update")
        }
        QQC2.Label {
            Layout.maximumWidth: page.maximumHintWidth(24)
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: {
                if (page.pending === "update") return i18n("Checking for updates…")
                if (page.pending) return i18n("Reading update settings…")
                if (page.state?.result === "error") return i18n("Update failed. %1", page.state.detail)
                if (!page.state?.direct) return i18n("Use the original installation channel to update this copy.")
                if (page.state.result === "busy") return i18n("An update check is already running.")
                if (page.state.result === "updated") return i18n("Update installed. Plasma loads the new widget at your next sign-in.")
                if (page.state.result === "current") return i18n("This version is up to date.")
                return i18n("Automatic updates check GitHub once a day while NetWatch is running.")
            }
        }
    }
}
