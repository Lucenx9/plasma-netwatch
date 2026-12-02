// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support

import "Fmt.js" as Fmt

SettingsPage {
    id: page

    property int cfg_historyRetentionDays
    property int cfg_minuteResolutionHours
    property alias cfg_perAppHistory: perApp.checked
    property alias cfg_countVirtual: countVirtual.checked
    property var cfg_excludedInterfaces: []
    property var cfg_includedInterfaces: []
    property alias cfg_limitEnabled: limitEnabled.checked
    property alias cfg_limitGB: limitGB.value
    property alias cfg_cycleDay: cycleDay.value
    property alias cfg_notifyLimit: notify.checked
    property alias cfg_warnPercent: warnPct.value

    property var interfaces: []
    property var db: null
    property bool clearingHistory: false
    property string clearError: ""

    readonly property string script: decodeURIComponent(Qt.resolvedUrl("../code/netwatchd.py").toString().replace(/^file:\/\//, ""))
    readonly property string runDir: '"${XDG_RUNTIME_DIR:-/tmp/netwatch-$(id -u)}/netwatch"'
    readonly property string liveCommand: "cat " + runDir + "/live.json"
    readonly property string historyCommand: "cat " + runDir + "/history.json"
    readonly property string clearCommand: "python3 '" + script.replace(/'/g, "'\\''") + "' clear-history"
    readonly property real hintWidth: maximumHintWidth(20)

    component LimitSpinBox: QQC2.SpinBox {
        id: control
        editable: true

        // Inserting group separators during a correction moves the caret to the end.
        textFromValue: (value, locale) => value.toLocaleString(locale, "f", 0).split(locale.groupSeparator).join("")
        valueFromText: (text, locale) => {
            const digits = text.split(locale.groupSeparator).join("").trim();
            try {
                return digits ? Number.fromLocaleString(locale, digits) : control.value;
            } catch (error) {
                return control.value;
            }
        }
        // Publish valid edits to Plasma without running the live validator's formatting pass.
        Connections {
            target: control.contentItem
            function onTextEdited() {
                if (target.acceptableInput)
                    control.value = control.valueFromText(target.text, control.locale);
            }
        }
        // Desktop styles can leave an empty editor when committing preserves the same value.
        onDisplayTextChanged: {
            if (displayText.length && contentItem && !contentItem.text.length)
                contentItem.insert(0, displayText);
        }
    }

    function setExcluded(name, excluded) {
        const list = (cfg_excludedInterfaces || []).filter(n => n !== name);
        if (excluded)
            list.push(name);
        cfg_excludedInterfaces = list;
    }

    P5Support.DataSource {
        id: exec
        objectName: "historyCommands"
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            const out = data["stdout"] || "";
            if (source === page.clearCommand) {
                page.clearingHistory = false;
                if (data["exit code"] === 0) {
                    disconnectSource(page.historyCommand);
                    page.db = null;
                    refreshTimer.restart();
                } else {
                    const detail = (data["stderr"] || out).trim().split("\n").pop();
                    page.clearError = [i18n("Could not clear history."), detail].filter(Boolean).join("\n");
                }
                return;
            }
            if (source === page.historyCommand && data["exit code"] !== 0) {
                page.db = null;
                return;
            }
            try {
                if (source === page.liveCommand)
                    page.interfaces = JSON.parse(out).interfaces.filter(i => i.kind !== "loopback");
                else if (source === page.historyCommand)
                    page.db = JSON.parse(out).db;
            } catch (e) {}
        }
    }

    function refresh() {
        exec.connectSource(liveCommand);
        exec.connectSource(historyCommand);
    }

    Component.onCompleted: refresh()

    function ifaceIcon(kind) {
        return { wifi: "network-wireless", ethernet: "network-wired", mobile: "network-mobile", vpn: "network-vpn" }[kind] || "network-wired";
    }
    function ifaceKind(kind) {
        return { wifi: i18n("Wi-Fi"), ethernet: i18n("Ethernet"), mobile: i18n("Mobile broadband"), vpn: i18n("VPN") }[kind] || i18n("virtual");
    }

    Kirigami.FormLayout {
        RowLayout {
            Kirigami.FormData.label: i18n("Keep history for:")
            Kirigami.FormData.buddyFor: retention
            QQC2.ComboBox {
                id: retention
                Accessible.name: parent.Kirigami.FormData.label
                readonly property var keys: [30, 90, 365, 730, 0]
                model: [i18n("30 days"), i18n("90 days"), i18n("1 year"), i18n("2 years"), i18n("Forever")]
                implicitContentWidthPolicy: QQC2.ComboBox.WidestText
                currentIndex: Math.max(0, keys.indexOf(page.cfg_historyRetentionDays))
                onActivated: index => page.cfg_historyRetentionDays = keys[index]
            }
        }

        ColumnLayout {
            Kirigami.FormData.label: i18n("Resolution:")
            Kirigami.FormData.buddyFor: resolution
            QQC2.ComboBox {
                id: resolution
                Accessible.name: parent.Kirigami.FormData.label
                readonly property var keys: [24, 48, 168]
                model: [i18n("Per minute for 24 hours"), i18n("Per minute for 48 hours"), i18n("Per minute for 7 days")]
                implicitContentWidthPolicy: QQC2.ComboBox.WidestText
                Layout.maximumWidth: page.hintWidth
                currentIndex: Math.max(0, keys.indexOf(page.cfg_minuteResolutionHours))
                onActivated: index => page.cfg_minuteResolutionHours = keys[index]
            }
            QQC2.Label {
                text: i18n("Older data is kept as hourly, then daily totals.")
                Layout.maximumWidth: page.hintWidth
                wrapMode: Text.Wrap
                font: Kirigami.Theme.smallFont
                opacity: 0.7
            }
        }

        QQC2.CheckBox {
            id: perApp
            Kirigami.FormData.label: i18n("Track per application:")
            text: i18n("Store daily totals for each application")
        }

        ColumnLayout {
            Kirigami.FormData.label: i18n("Count interfaces:")
            Kirigami.FormData.buddyFor: physicalInterfaces.count ? physicalInterfaces.itemAt(0) || countVirtual : countVirtual
            Repeater {
                id: physicalInterfaces
                model: page.interfaces.filter(i => i.kind !== "virtual" && i.kind !== "vpn")
                QQC2.CheckBox {
                    required property var modelData
                    text: modelData.name + "  —  " + page.ifaceKind(modelData.kind)
                    icon.name: page.ifaceIcon(modelData.kind)
                    checked: (page.cfg_excludedInterfaces || []).indexOf(modelData.name) < 0
                    onToggled: page.setExcluded(modelData.name, !checked)
                }
            }
            QQC2.CheckBox {
                id: countVirtual
                objectName: "countVirtual"
                readonly property var virt: page.interfaces.filter(i => i.kind === "virtual" || i.kind === "vpn").map(i => i.name)
                text: i18n("Virtual and VPN interfaces")
                Accessible.description: interfaceNames.text
            }
            QQC2.Label {
                id: interfaceNames
                objectName: "virtualInterfaceNames"
                Layout.maximumWidth: page.hintWidth
                text: countVirtual.virt.length ? countVirtual.virt.join(", ") : i18n("Includes bridges, containers and tunnels.")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font: Kirigami.Theme.smallFont
                opacity: 0.7
            }
            QQC2.Label {
                id: pppHint
                objectName: "pppCountingHint"
                visible: pppLinks.count > 0 && !countVirtual.checked
                Layout.maximumWidth: page.hintWidth
                text: i18n("Select a direct PPP modem link. For PPPoE or a PPP-based VPN, count the underlying interface.")
                wrapMode: Text.Wrap
                font: Kirigami.Theme.smallFont
            }
            Repeater {
                id: pppLinks
                model: page.interfaces.filter(i => i.kind === "vpn" && i.name.startsWith("ppp"))
                QQC2.CheckBox {
                    required property var modelData
                    objectName: "count-" + modelData.name
                    text: i18n("Count %1 (PPP)", modelData.name)
                    Accessible.description: pppHint.text
                    enabled: !countVirtual.checked
                    checked: countVirtual.checked || (page.cfg_includedInterfaces || []).includes(modelData.name)
                    onToggled: {
                        const others = (page.cfg_includedInterfaces || []).filter(name => name !== modelData.name);
                        page.cfg_includedInterfaces = checked ? others.concat(modelData.name) : others;
                    }
                }
            }
            QQC2.Label {
                visible: page.interfaces.length === 0
                text: i18n("Interfaces appear here once NetWatch is running.")
                Layout.maximumWidth: page.hintWidth
                wrapMode: Text.Wrap
                font: Kirigami.Theme.smallFont
                opacity: 0.7
            }
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Data limit")
        }

        QQC2.CheckBox { id: limitEnabled; text: i18n("Track a monthly data limit") }

        LimitSpinBox {
            id: limitGB
            objectName: "monthlyLimit"
            Kirigami.FormData.label: i18n("Limit (GB):")
            Accessible.name: Kirigami.FormData.label
            enabled: limitEnabled.checked
            from: 1
            to: 100000
            stepSize: 10
        }
        QQC2.SpinBox {
            id: cycleDay
            Kirigami.FormData.label: i18n("Cycle starts on day:")
            Accessible.name: Kirigami.FormData.label
            enabled: limitEnabled.checked
            from: 1
            to: 28
        }
        RowLayout {
            Kirigami.FormData.label: i18n("Notify:")
            Kirigami.FormData.buddyFor: notify
            enabled: limitEnabled.checked
            QQC2.CheckBox { id: notify; text: i18n("When usage reaches") }
            LimitSpinBox {
                id: warnPct
                objectName: "warningThreshold"
                enabled: notify.checked
                Accessible.name: i18n("Warning threshold (percent)")
                from: 50
                to: 100
                stepSize: 5
            }
            QQC2.Label {
                text: warnPct.locale.percent
                Accessible.ignored: true
                enabled: notify.checked
            }
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Storage")
        }

        RowLayout {
            Kirigami.FormData.label: i18n("Database:")
            QQC2.Label {
                text: page.db ? (page.db.since ? i18n("%1 · since %2", Fmt.bytes(page.db.size), (new Date(page.db.since * 1000)).toLocaleDateString(Qt.locale(), Locale.ShortFormat))
                                               : Fmt.bytes(page.db.size))
                              : i18n("Not available")
                opacity: 0.75
            }
            QQC2.Button {
                icon.name: "edit-delete"
                text: i18n("Clear History…")
                enabled: !page.clearingHistory
                onClicked: confirmClear.open()
            }
        }
        QQC2.Label {
            objectName: "clearHistoryFeedback"
            visible: text.length > 0
            text: page.clearError
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            Layout.maximumWidth: page.hintWidth
        }
    }

    Kirigami.PromptDialog {
        id: confirmClear
        title: i18n("Clear History")
        subtitle: i18n("Delete all saved traffic totals, including per-application history? This cannot be undone.")
        standardButtons: Kirigami.Dialog.NoButton
        customFooterActions: [
            Kirigami.Action {
                text: i18n("Clear History")
                icon.name: "edit-delete"
                onTriggered: {
                    page.clearError = "";
                    page.clearingHistory = true;
                    exec.connectSource(page.clearCommand);
                    confirmClear.close();
                }
            },
            Kirigami.Action {
                text: i18n("Cancel")
                icon.name: "dialog-cancel"
                onTriggered: confirmClear.close()
            }
        ]
    }

    Timer {
        id: refreshTimer
        interval: 2500
        onTriggered: page.refresh()
    }
}
