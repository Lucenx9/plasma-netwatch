// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.plasma.plasma5support as P5Support

import "Fmt.js" as Fmt

KCM.SimpleKCM {
    id: page

    property int cfg_historyRetentionDays
    property int cfg_minuteResolutionHours
    property alias cfg_perAppHistory: perApp.checked
    property alias cfg_countVirtual: countVirtual.checked
    property var cfg_excludedInterfaces: []
    property alias cfg_limitEnabled: limitEnabled.checked
    property alias cfg_limitGB: limitGB.value
    property alias cfg_cycleDay: cycleDay.value
    property alias cfg_notifyLimit: notify.checked
    property alias cfg_warnPercent: warnPct.value

    property var interfaces: []
    property var db: null

    readonly property string script: decodeURIComponent(Qt.resolvedUrl("../code/netwatchd.py").toString().replace(/^file:\/\//, ""))
    readonly property string runDir: '"${XDG_RUNTIME_DIR:-/tmp/netwatch-$(id -u)}/netwatch"'

    function setExcluded(name, excluded) {
        const list = (cfg_excludedInterfaces || []).filter(n => n !== name);
        if (excluded)
            list.push(name);
        cfg_excludedInterfaces = list;
    }

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            const out = data["stdout"] || "";
            try {
                if (source.indexOf("live.json") >= 0)
                    page.interfaces = JSON.parse(out).interfaces.filter(i => i.kind !== "loopback");
                else if (source.indexOf("history.json") >= 0)
                    page.db = JSON.parse(out).db;
            } catch (e) {}
        }
    }

    function refresh() {
        exec.connectSource("cat " + runDir + "/live.json");
        exec.connectSource("cat " + runDir + "/history.json");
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
                readonly property var keys: [30, 90, 365, 730, 0]
                model: [i18n("30 days"), i18n("90 days"), i18n("1 year"), i18n("2 years"), i18n("Forever")]
                currentIndex: Math.max(0, keys.indexOf(page.cfg_historyRetentionDays))
                onActivated: index => page.cfg_historyRetentionDays = keys[index]
            }
        }

        ColumnLayout {
            Kirigami.FormData.label: i18n("Resolution:")
            QQC2.ComboBox {
                readonly property var keys: [24, 48, 168]
                model: [i18n("Per minute for 24 hours"), i18n("Per minute for 48 hours"), i18n("Per minute for 7 days")]
                currentIndex: Math.max(0, keys.indexOf(page.cfg_minuteResolutionHours))
                onActivated: index => page.cfg_minuteResolutionHours = keys[index]
            }
            QQC2.Label {
                text: i18n("Older data is kept as hourly, then daily totals.")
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
            Kirigami.FormData.buddyFor: countVirtual
            Repeater {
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
                readonly property var virt: page.interfaces.filter(i => i.kind === "virtual" || i.kind === "vpn").map(i => i.name)
                text: virt.length ? i18n("Virtual and VPN interfaces (%1)", virt.join(", ")) : i18n("Virtual and VPN interfaces (bridges, containers, tunnels)")
            }
            QQC2.Label {
                visible: page.interfaces.length === 0
                text: i18n("Interfaces appear here once NetWatch is running.")
                font: Kirigami.Theme.smallFont
                opacity: 0.7
            }
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Data limit")
        }

        QQC2.CheckBox { id: limitEnabled; text: i18n("Track a monthly data limit") }

        QQC2.SpinBox {
            id: limitGB
            objectName: "monthlyLimit"
            Kirigami.FormData.label: i18n("Limit (GB):")
            enabled: limitEnabled.checked
            from: 1
            to: 100000
            stepSize: 10
            editable: true
        }
        QQC2.SpinBox {
            id: cycleDay
            Kirigami.FormData.label: i18n("Cycle starts on day:")
            enabled: limitEnabled.checked
            from: 1
            to: 28
        }
        RowLayout {
            Kirigami.FormData.label: i18n("Notify:")
            enabled: limitEnabled.checked
            QQC2.CheckBox { id: notify; text: i18n("When usage reaches") }
            QQC2.SpinBox {
                id: warnPct
                enabled: notify.checked
                from: 50
                to: 100
                stepSize: 5
                textFromValue: v => i18nc("percent", "%1 %", v)
                valueFromText: t => parseInt(t)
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
                onClicked: confirmClear.open()
            }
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
                    exec.connectSource("python3 '" + page.script.replace(/'/g, "'\\''") + "' clear-history");
                    confirmClear.close();
                    refreshTimer.start();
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
