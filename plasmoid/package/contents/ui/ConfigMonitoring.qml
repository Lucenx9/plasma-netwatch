// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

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

    header: Kirigami.InlineMessage {
        visible: page.cfg_attribution === "app"
        position: Kirigami.InlineMessage.Position.Header
        type: Kirigami.MessageType.Warning
        text: "<b>" + i18n("Limited monitoring coverage") + "</b><br/>"
              + i18n("NetWatch runs without special privileges, so it only sees processes in your session and byte counts of TCP connections. UDP and QUIC traffic, other users and system services are counted as unattributed traffic.")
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
