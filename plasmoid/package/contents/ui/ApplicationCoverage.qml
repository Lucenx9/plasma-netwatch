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
    required property bool expanded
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

    PlasmaComponents3.Label {
        Layout.fillWidth: true
        objectName: "coverageSummary"
        visible: coverageInfo.limited
        font: Kirigami.Theme.smallFont
        wrapMode: Text.Wrap
        text: coverageInfo.coverage != null
            ? i18n("%1% of traffic matched to apps", Math.round(coverageInfo.coverage * 100))
            : i18n("App coverage could not be calculated")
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
