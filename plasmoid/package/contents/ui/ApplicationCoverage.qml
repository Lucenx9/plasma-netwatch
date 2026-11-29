// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

ColumnLayout {
    id: coverageInfo
    required property var live
    signal configure()

    spacing: Kirigami.Units.smallSpacing
    readonly property var reasons: live?.limitedReasons ?? []
    readonly property var coverage: live?.coverage

    readonly property string reasonText: {
        const map = {
            handoff: i18n("The accounting source changed during this sample."),
            interfaces: i18n("Socket counters also cover excluded interfaces."),
            udp: i18n("UDP and QUIC lack per-socket byte counts."),
            foreign: i18n("Some processes belong to other users or system services."),
            nocounters: i18n("The kernel does not report per-socket byte counts."),
            overhead: i18n("Some traffic could not be matched to a monitored application.")
        };
        return reasons.map(r => map[r]).filter(Boolean).join("\n");
    }

    readonly property string details: [i18n("Interface totals include unattributed traffic."), reasonText].filter(Boolean).join("\n")

    RowLayout {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            font: Kirigami.Theme.smallFont
            wrapMode: Text.Wrap
            text: coverageInfo.coverage != null
                ? i18n("%1% of traffic matched to apps", Math.round(coverageInfo.coverage * 100))
                : i18n("App coverage could not be calculated")
        }
        PlasmaComponents3.ToolButton {
            id: detailsButton
            checkable: true
            icon.name: "documentinfo"
            text: checked ? i18n("Hide coverage details") : i18n("Show coverage details")
            display: PlasmaComponents3.AbstractButton.IconOnly
            PlasmaComponents3.ToolTip.text: text
            PlasmaComponents3.ToolTip.visible: hovered
            PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
        }
    }
    PlasmaComponents3.Label {
        Layout.fillWidth: true
        visible: detailsButton.checked
        wrapMode: Text.Wrap
        text: coverageInfo.details
    }
    PlasmaComponents3.Button {
        visible: detailsButton.checked
        text: i18n("Configure monitoring…")
        icon.name: "configure"
        onClicked: coverageInfo.configure()
    }
}
