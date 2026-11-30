// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support

ColumnLayout {
    id: root
    required property bool receiving
    property var collectorState: null
    property string buildJob: ""
    property bool cancelling: false
    property string pending: ""
    property string feedback: ""
    readonly property string script: decodeURIComponent(Qt.resolvedUrl("../code/collectorctl.py").toString().replace(/^file:\/\//, ""))
    readonly property bool configured: !!(collectorState?.enabled || collectorState?.active || collectorState?.running)
    readonly property bool ready: !!(collectorState?.enabled && collectorState?.active)
    readonly property bool buildLocally: !!collectorState?.localBuild && !collectorState?.provider
    readonly property bool aptArchiveGuide: !!collectorState?.aptArchiveSupported && !collectorState.aptUpdates
        && !collectorState.legacy && !collectorState.incomplete && !collectorState.needsReinstall
    readonly property bool guideNeeded: collectorState ? !collectorState.manageable && !collectorState.provider && !buildLocally : !pending

    function request(verb) {
        if (pending)
            return;
        pending = verb;
        if (verb !== "status")
            feedback = "";
        if (verb === "build") {
            buildJob = Date.now().toString(16) + "-" + Math.floor(Math.random() * 0x100000000).toString(16);
            cancelling = false;
        }
        exec.connectSource("/usr/bin/python3 -I '" + script.replace(/'/g, "'\\''") + "' " + verb + (verb === "build" ? " " + buildJob : ""));
    }

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            if (source.includes(" cancel-build "))
                return;
            const verb = root.pending;
            let reply;
            try {
                reply = JSON.parse(data.stdout);
            } catch (err) {
                reply = {result: "error", detail: data.stderr || ""};
            }
            root.pending = "";
            if (verb === "build") root.buildJob = "";
            if (verb === "status")
                root.collectorState = reply.state || null;
            if (reply.result === "cancelled")
                root.feedback = verb === "build" ? i18n("Setup cancelled.") : i18n("Authorization cancelled.");
            else if (reply.result === "timeout")
                root.feedback = i18n("The system took too long to respond. Try again.")
            else if (reply.result === "error")
                root.feedback = i18n("Could not complete the operation. %1", reply.detail || "");
            else if (reply.result === "unavailable")
                root.feedback = i18n("The collector configuration has changed. Check the available actions below.");
            if (verb !== "status")
                root.request("status");
        }
    }

    function cancelBuild() {
        if (!buildJob || cancelling)
            return;
        cancelling = true;
        exec.connectSource("/usr/bin/python3 -I '" + script.replace(/'/g, "'\\''") + "' cancel-build " + buildJob);
    }

    Component.onDestruction: if (buildJob && exec) cancelBuild()
    Component.onCompleted: if (visible) request("status")
    onVisibleChanged: if (visible && exec) request("status")

    QQC2.Label {
        Layout.maximumWidth: Kirigami.Units.gridUnit * 22
        wrapMode: Text.Wrap
        text: {
            if (!root.collectorState)
                return root.pending ? i18n("Checking collector…") : i18n("Collector status unavailable.")
            if (root.collectorState.needsReinstall)
                return i18n("Reinstall the collector from its package repository or from a trusted .deb file. Then reopen these settings.")
            if (root.collectorState.legacy)
                return i18n("System units for this collector are managed outside the package.")
            if (root.collectorState.incomplete)
                return i18n("The collector installation did not finish. Uninstall the collector and try again.")
            if (root.receiving)
                return i18n("Supplying IP traffic counts for this account.")
            if (root.ready)
                return i18n("Enabled for this account. NetWatch will use the collector when per-application samples are available.")
            if (root.collectorState.manageable)
                return root.configured ? i18n("Activation is incomplete for this account.") : i18n("Installed. Enable it for this account to count UDP and QUIC traffic.")
            if (root.buildLocally)
                return i18n("Compile the sources included with this widget. Cargo may download dependencies. You will authorize a locally built system package from your account and enable it for this account.")
            if (root.collectorState.provider)
                return i18n("Count UDP, QUIC and short-lived connections. Installation requires administrator authorization.")
            return root.collectorState.installed ? i18n("The installed package needs attention.") : i18n("Use the setup guide to install the collector on this system.")
        }
    }

    QQC2.Label {
        visible: root.buildLocally && (root.collectorState?.buildTools?.length ?? 0) > 0
        Layout.maximumWidth: Kirigami.Units.gridUnit * 22
        wrapMode: Text.Wrap
        text: visible ? i18n("Build tools to install: %1", root.collectorState.buildTools.join(", ")) : ""
    }
    QQC2.Label {
        visible: !!root.collectorState?.installed && !!root.collectorState?.aptUpdates
        text: i18n("APT manages collector updates.")
        Layout.maximumWidth: Kirigami.Units.gridUnit * 22
        wrapMode: Text.Wrap
    }
    QQC2.Button {
        visible: root.aptArchiveGuide
        text: i18n("Set up the NetWatch update repository…")
        icon.name: "help-contents"
        onClicked: Qt.openUrlExternally("https://github.com/Lucenx9/plasma-netwatch/blob/main/collector/README.md#updates-on-ubuntu-and-kubuntu")
    }
    QQC2.Button {
        visible: !!(root.buildLocally || root.collectorState?.provider || (root.collectorState?.manageable && !root.ready))
        enabled: !root.pending
        text: root.collectorState?.installed ? i18n("Enable for this account")
              : root.buildLocally ? i18n("Build and enable locally…") : i18n("Install and enable…")
        onClicked: root.request(root.buildLocally ? "build" : (root.collectorState.installed ? "enable" : "install"))
    }
    QQC2.Button {
        visible: !!root.collectorState?.manageable && root.configured
        enabled: !root.pending
        text: i18n("Disable for this account")
        onClicked: root.request("disable")
    }
    QQC2.Button {
        visible: !!root.collectorState?.removable
        enabled: !root.pending
        text: i18n("Uninstall collector…")
        onClicked: removeDialog.open()
    }
    QQC2.Button {
        visible: root.collectorState?.manager === "dnf" && !root.collectorState.installed
                 && !root.collectorState.legacy && !root.collectorState.provider
        enabled: !root.pending
        text: i18n("Check repositories for the collector")
        onClicked: root.request("refresh")
    }
    QQC2.Button {
        visible: root.guideNeeded && !root.aptArchiveGuide
        text: i18n("Open collector setup guide")
        icon.name: "help-contents"
        onClicked: Qt.openUrlExternally("https://github.com/Lucenx9/plasma-netwatch/blob/main/collector/README.md#install-the-collector-for-one-user")
    }
    QQC2.Label {
        visible: root.pending !== "" && root.pending !== "status" || root.feedback !== ""
        text: root.pending === "build" ? i18n("Building, installing and enabling the collector…")
              : root.pending && root.pending !== "status" ? i18n("Waiting for the system…") : root.feedback
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 22
    }
    QQC2.Button {
        visible: root.pending === "build"
        enabled: !root.cancelling
        text: i18n("Cancel setup")
        onClicked: root.cancelBuild()
    }
    QQC2.Button {
        visible: !root.collectorState && !root.pending
        text: i18n("Retry")
        onClicked: { root.feedback = ""; root.request("status"); }
    }
    Kirigami.PromptDialog {
        id: removeDialog
        title: i18n("Uninstall collector for all accounts?")
        subtitle: i18n("This stops IP collection for every account and removes the system package. NetWatch keeps saved traffic history and can use TCP socket counters.")
        standardButtons: Kirigami.Dialog.Cancel
        customFooterActions: [
            Kirigami.Action {
                text: i18n("Uninstall")
                icon.name: "edit-delete"
                onTriggered: { removeDialog.close(); root.request("remove"); }
            }
        ]
    }
}
