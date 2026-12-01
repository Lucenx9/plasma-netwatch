// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

ColumnLayout {
    id: coverageInfo
    required property var live
    required property bool limited
    required property bool socketFallback
    readonly property bool expanded: detailsButton.checked
    readonly property bool hasDetails: limited || socketFallback
    signal configure()

    visible: hasDetails
    onHasDetailsChanged: if (!hasDetails) detailsButton.checked = false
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
        Kirigami.InlineMessage {
            objectName: "coverageSummary"
            Layout.fillWidth: true
            visible: coverageInfo.limited
            type: coverageInfo.coverage != null ? Kirigami.MessageType.Information : Kirigami.MessageType.Warning
            text: coverageInfo.coverage != null
                ? i18n("%1% of traffic matched to apps", Math.round(coverageInfo.coverage * 100))
                : i18n("App coverage could not be calculated")
        }
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: !coverageInfo.limited
            font: Kirigami.Theme.smallFont
            text: i18n("TCP socket counters")
            wrapMode: Text.Wrap
        }
        PlasmaComponents3.ToolButton {
            id: detailsButton
            objectName: "coverageDetails"
            checkable: true
            icon.name: checked ? "go-up-symbolic" : "go-down-symbolic"
            text: checked ? i18n("Hide coverage details") : i18n("Show coverage details")
            display: PlasmaComponents3.AbstractButton.IconOnly
            PlasmaComponents3.ToolTip.text: text
            PlasmaComponents3.ToolTip.visible: hovered || visualFocus
            PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
        }
    }
    PlasmaComponents3.Label {
        Layout.fillWidth: true
        visible: coverageInfo.expanded && coverageInfo.limited
        wrapMode: Text.Wrap
        text: coverageInfo.details
    }
    PlasmaComponents3.Label {
        Layout.fillWidth: true
        objectName: "collectorHint"
        visible: coverageInfo.expanded && coverageInfo.socketFallback
        wrapMode: Text.Wrap
        text: i18n("NetWatch checks TCP socket counters. These counters do not include UDP or QUIC traffic. The optional IP collector can count this traffic for applications.")
    }
    PlasmaComponents3.Button {
        objectName: "coverageSettings"
        visible: coverageInfo.expanded
        text: i18n("Configure monitoring…")
        icon.name: "configure"
        onClicked: coverageInfo.configure()
    }
}
