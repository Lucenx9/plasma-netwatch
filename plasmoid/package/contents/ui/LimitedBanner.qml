// SPDX-License-Identifier: GPL-2.0-or-later
// "Limited monitoring coverage" message above the popup pages: a one-line
// summary with the attributed share; the reasons expand on demand beneath it.
// Only the summary is the message text, so Kirigami keeps the actions on the
// summary row instead of wrapping them onto a row of their own.
import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami

Kirigami.InlineMessage {
    id: banner
    required property var backend
    signal configure()

    readonly property bool expanded: detailsAction.checked
    readonly property bool narrow: width < Kirigami.Units.gridUnit * 30

    type: Kirigami.MessageType.Warning
    position: Kirigami.InlineMessage.Position.Inline
    showCloseButton: false

    // Reasons sit in the bottom padding, aligned with the summary text.
    bottomPadding: topPadding + (details.visible ? details.implicitHeight + Kirigami.Units.smallSpacing : 0)

    readonly property var reasons: backend.live && backend.live.limitedReasons ? backend.live.limitedReasons : []
    readonly property var coverage: backend.live ? backend.live.coverage : null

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

    readonly property string scopeText: i18n("Interface totals include unattributed traffic.")
    readonly property string summary: coverage != null
        ? i18n("%1% of traffic matched to apps", Math.round(coverage * 100))
        : i18n("Limited app coverage")

    text: "<b>" + summary + "</b>"

    // Screen readers get the reasons without expanding.
    Accessible.name: summary
    Accessible.description: scopeText + "\n" + reasonText

    QQC2.Label {
        id: details
        visible: banner.expanded && !!banner.reasonText
        x: banner.leftPadding + Kirigami.Units.iconSizes.smallMedium + Kirigami.Units.smallSpacing + Kirigami.Units.largeSpacing
        y: banner.height - banner.bottomPadding + Kirigami.Units.smallSpacing
        width: banner.width - x - banner.rightPadding - Kirigami.Units.smallSpacing
        wrapMode: Text.Wrap
        text: banner.scopeText + "\n" + banner.reasonText
        Accessible.ignored: true
    }

    actions: [
        Kirigami.Action {
            id: detailsAction
            checkable: true
            text: banner.expanded ? i18n("Hide Details") : i18n("Details")
            tooltip: text
            icon.name: "documentinfo"
            visible: !!banner.reasonText
            displayHint: banner.narrow ? Kirigami.DisplayHint.IconOnly : Kirigami.DisplayHint.NoPreference
        },
        Kirigami.Action {
            text: i18n("Configure…")
            tooltip: i18n("Configure monitoring")
            icon.name: "configure"
            displayHint: banner.narrow ? Kirigami.DisplayHint.IconOnly : Kirigami.DisplayHint.NoPreference
            onTriggered: banner.configure()
        }
    ]
}
