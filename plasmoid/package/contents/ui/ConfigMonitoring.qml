// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support

import "Fmt.js" as Fmt

SettingsPage {
    id: page

    property real cfg_updateInterval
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
    readonly property real hintWidth: maximumHintWidth(22)

    function sourceFromSnapshot(snapshot) {
        if (!Number.isFinite(snapshot?.ts) || !Number.isFinite(snapshot.interval) || snapshot.interval <= 0)
            return "";
        const age = Math.abs(Date.now() / 1000 - snapshot.ts);
        if (age >= Math.max(6, snapshot.interval * 5))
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
        ColumnLayout {
            Kirigami.FormData.label: i18n("Sampling interval:")
            Kirigami.FormData.buddyFor: intervalRow
            RowLayout {
                id: intervalRow
                QQC2.SpinBox {
                    id: interval
                    objectName: "samplingInterval"
                    Accessible.name: i18n("Sampling interval in seconds")
                    Accessible.description: intervalHint.text
                    from: 5
                    to: 100
                    stepSize: 5
                    editable: true
                    value: Math.round(page.cfg_updateInterval * 10)
                    onValueModified: page.cfg_updateInterval = value / 10
                    validator: DoubleValidator {
                        locale: interval.locale.name
                        bottom: interval.from / 10
                        top: interval.to / 10
                        decimals: 1
                        notation: DoubleValidator.StandardNotation
                    }
                    textFromValue: (v, locale) => Fmt.decimal(v / 10, v % 10 ? 1 : 0, locale)
                    valueFromText: (text, locale) => {
                        try {
                            return text.trim() ? Math.round(Number.fromLocaleString(locale, text) * 10) : interval.value;
                        } catch (error) {
                            return interval.value;
                        }
                    }
                    // Enable Plasma's Apply button as soon as the edit is valid.
                    Connections {
                        target: interval.contentItem
                        function onTextEdited() {
                            if (target.acceptableInput)
                                page.cfg_updateInterval = interval.valueFromText(target.text, interval.locale) / 10;
                        }
                    }
                }
                QQC2.Label { text: i18nc("Unit symbol for seconds", "s"); Accessible.ignored: true }
            }
            QQC2.Label {
                id: intervalHint
                text: i18n("Applies to all NetWatch widgets for this user.")
                font: Kirigami.Theme.smallFont
                opacity: 0.85
                wrapMode: Text.Wrap
                Layout.maximumWidth: page.hintWidth
            }
        }

        QQC2.ButtonGroup { id: attrGroup }
        QQC2.RadioButton {
            Kirigami.FormData.label: i18n("Attribute traffic:")
            text: i18n("Per application")
            checked: page.cfg_attribution === "app"
            onToggled: if (checked) page.cfg_attribution = "app"
            QQC2.ButtonGroup.group: attrGroup
        }
        QQC2.RadioButton {
            text: i18n("Interface totals only")
            Accessible.description: i18n("Uses fewer system resources.")
            checked: page.cfg_attribution === "totals"
            onToggled: if (checked) page.cfg_attribution = "totals"
            QQC2.ButtonGroup.group: attrGroup
        }

        ColumnLayout {
            Kirigami.FormData.label: i18n("Current source:")
            Kirigami.FormData.buddyFor: sourceLabel
            visible: page.cfg_attribution === "app"
            QQC2.Label {
                id: sourceLabel
                Layout.maximumWidth: page.hintWidth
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
        }

        CollectorSettings {
            Kirigami.FormData.label: i18n("Optional IP collector:")
            receiving: page.liveSource === "cgroup"
            hintWidth: page.hintWidth
        }

        ColumnLayout {
            Kirigami.FormData.label: i18n("Unknown processes:")
            Kirigami.FormData.buddyFor: unknownProcesses
            enabled: page.cfg_attribution === "app"
            QQC2.ComboBox {
                id: unknownProcesses
                readonly property var keys: ["exe", "group", "hide"]
                model: [i18n("Show by executable name"), i18n("Group as “Other processes”"), i18n("Count as unattributed")]
                implicitContentWidthPolicy: QQC2.ComboBox.WidestText
                Layout.maximumWidth: page.hintWidth
                currentIndex: Math.max(0, keys.indexOf(page.cfg_unknownProcesses))
                onActivated: index => page.cfg_unknownProcesses = keys[index]
            }
            QQC2.Label {
                text: i18n("Processes without a desktop entry, such as scripts.")
                Layout.maximumWidth: page.hintWidth
                wrapMode: Text.Wrap
                font: Kirigami.Theme.smallFont
                opacity: 0.7
            }
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Connections")
        }

        QQC2.CheckBox {
            id: resolve
            Kirigami.FormData.label: i18n("Name resolution:")
            Layout.maximumWidth: page.hintWidth
            text: i18n("Look up domain names for remote addresses")
        }
        QQC2.CheckBox {
            id: services
            Layout.maximumWidth: page.hintWidth
            text: i18n("Show service names for well-known ports")
        }

        QQC2.CheckBox {
            id: keepClosed
            Kirigami.FormData.label: i18n("Closed connections:")
            text: i18n("Keep in the list")
            Accessible.name: i18n("Keep closed connections")
        }
        QQC2.SpinBox {
            id: keepMinutes
            Kirigami.FormData.label: i18n("Keep for:")
            Accessible.name: i18n("Minutes to keep closed connections")
            enabled: keepClosed.checked
            from: 1
            to: 60
            textFromValue: (v, locale) => i18nc("minutes", "%1 min", Fmt.decimal(v, 0, locale))
        }
        QQC2.CheckBox {
            id: lan
            Kirigami.FormData.label: i18n("Local traffic:")
            text: i18n("Include local network devices")
        }
        QQC2.CheckBox { id: loopback; text: i18n("Include loopback (127.0.0.1, ::1)") }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Privacy")
        }

        ColumnLayout {
            QQC2.CheckBox { id: domains; text: i18n("Store remote hosts in history") }
            QQC2.Label {
                Layout.maximumWidth: page.hintWidth
                text: i18n("When you turn this off, NetWatch deletes saved host records. It can still show remote hosts in the live view.")
                font: Kirigami.Theme.smallFont
                opacity: 0.7
                wrapMode: Text.Wrap
            }
        }
    }
}
