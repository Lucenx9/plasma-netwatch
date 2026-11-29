// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.plasma.plasma5support as P5Support

KCM.SimpleKCM {
    id: page

    property string cfg_attribution
    property string cfg_unknownProcesses
    property alias cfg_resolveNames: resolve.checked
    property alias cfg_serviceNames: services.checked
    property alias cfg_keepClosed: keepClosed.checked
    property alias cfg_keepClosedMinutes: keepMinutes.value
    property alias cfg_includeLan: lan.checked
    property alias cfg_includeLoopback: loopback.checked
    property alias cfg_storeDomains: domains.checked

    property string liveSource: ""
    readonly property bool socketFallback: liveSource === "socket" || liveSource === "nocounters"

    function sourceFromSnapshot(snapshot) {
        if (!Number.isFinite(snapshot?.ts) || !Number.isFinite(snapshot.interval) || snapshot.interval <= 0)
            return "";
        const age = Date.now() / 1000 - snapshot.ts;
        if (age < 0 || age >= Math.max(6, snapshot.interval * 5))
            return "stale";
        if (snapshot.appCollector === "socket")
            return snapshot.limitedReasons?.includes("nocounters") ? "nocounters" : "socket";
        return ["cgroup", "off"].includes(snapshot.appCollector) ? snapshot.appCollector : "";
    }

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            try {
                page.liveSource = page.sourceFromSnapshot(JSON.parse(data.stdout));
            } catch (e) {
                page.liveSource = "";
            }
        }
    }

    Timer {
        interval: 2000
        running: page.visible && page.cfg_attribution === "app"
        repeat: true
        triggeredOnStart: true
        onTriggered: exec.connectSource('cat "${XDG_RUNTIME_DIR:-/tmp/netwatch-$(id -u)}/netwatch/live.json"')
        onRunningChanged: if (!running) page.liveSource = ""
    }

    Kirigami.FormLayout {
        QQC2.ButtonGroup { id: attrGroup }
        QQC2.RadioButton {
            Kirigami.FormData.label: i18n("Attribute traffic:")
            text: i18n("Per application")
            checked: page.cfg_attribution === "app"
            onToggled: if (checked) page.cfg_attribution = "app"
            QQC2.ButtonGroup.group: attrGroup
        }
        RowLayout {
            QQC2.RadioButton {
                text: i18n("Interface totals only")
                checked: page.cfg_attribution === "totals"
                onToggled: if (checked) page.cfg_attribution = "totals"
                QQC2.ButtonGroup.group: attrGroup
            }
            QQC2.Label { text: i18n("(lowest overhead)"); opacity: 0.7 }
        }

        ColumnLayout {
            Kirigami.FormData.label: i18n("Current source:")
            Kirigami.FormData.buddyFor: sourceLabel
            visible: page.cfg_attribution === "app"
            QQC2.Label {
                id: sourceLabel
                Layout.maximumWidth: Kirigami.Units.gridUnit * 22
                wrapMode: Text.Wrap
                text: {
                    switch (page.liveSource) {
                    case "cgroup":
                        return i18n("Linux IP collector (TCP, UDP and QUIC)")
                    case "socket":
                        return i18n("TCP socket counters (fallback)")
                    case "nocounters":
                        return i18n("TCP socket fallback (byte counts unavailable)")
                    case "off":
                        return i18n("Interface totals only. Apply the per-application setting to enable attribution.")
                    case "stale":
                        return i18n("The last sample is out of date.")
                    default:
                        return i18n("No current source information from NetWatch.")
                    }
                }
            }
            QQC2.Label {
                visible: page.socketFallback
                Layout.maximumWidth: Kirigami.Units.gridUnit * 22
                wrapMode: Text.Wrap
                font: Kirigami.Theme.smallFont
                opacity: 0.7
                text: i18n("Enable the recommended Linux IP collector to count UDP, QUIC and short-lived connections.")
            }
            QQC2.Button {
                visible: page.socketFallback
                icon.name: "help-contents"
                text: i18n("Configure UDP/QUIC monitoring…")
                QQC2.ToolTip.text: i18n("Opens the setup guide on GitHub. Repository access is required.")
                QQC2.ToolTip.visible: hovered || visualFocus
                QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                onClicked: Qt.openUrlExternally("https://github.com/Lucenx9/plasma-netwatch/blob/main/collector/README.md#install-the-collector-for-one-user")
            }
        }

        ColumnLayout {
            Kirigami.FormData.label: i18n("Unknown processes:")
            enabled: page.cfg_attribution === "app"
            QQC2.ComboBox {
                readonly property var keys: ["exe", "group", "hide"]
                model: [i18n("Show by executable name"), i18n("Group as “Other processes”"), i18n("Count as unattributed")]
                currentIndex: Math.max(0, keys.indexOf(page.cfg_unknownProcesses))
                onActivated: index => page.cfg_unknownProcesses = keys[index]
            }
            QQC2.Label {
                text: i18n("Processes without a desktop entry, such as scripts.")
                font: Kirigami.Theme.smallFont
                opacity: 0.7
            }
        }

        QQC2.CheckBox {
            id: resolve
            Kirigami.FormData.label: i18n("Name resolution:")
            text: i18n("Look up domain names for remote addresses")
        }
        QQC2.CheckBox { id: services; text: i18n("Show service names for well-known ports") }

        RowLayout {
            Kirigami.FormData.label: i18n("Connections:")
            QQC2.CheckBox { id: keepClosed; text: i18n("Keep closed connections for") }
            QQC2.SpinBox {
                id: keepMinutes
                enabled: keepClosed.checked
                from: 1
                to: 60
                textFromValue: v => i18nc("minutes", "%1 min", v)
                valueFromText: t => parseInt(t)
            }
        }
        QQC2.CheckBox { id: lan; text: i18n("Include local network devices") }
        QQC2.CheckBox { id: loopback; text: i18n("Include loopback (127.0.0.1, ::1)") }

        ColumnLayout {
            Kirigami.FormData.label: i18n("Privacy:")
            QQC2.CheckBox { id: domains; text: i18n("Store remote hosts in history") }
            QQC2.Label {
                Layout.maximumWidth: Kirigami.Units.gridUnit * 22
                text: i18n("When you turn this off, NetWatch deletes saved host records. It can still show remote hosts in the live view.")
                font: Kirigami.Theme.smallFont
                opacity: 0.7
                wrapMode: Text.Wrap
            }
        }
    }
}
