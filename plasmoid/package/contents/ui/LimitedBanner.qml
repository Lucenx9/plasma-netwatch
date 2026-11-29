// SPDX-License-Identifier: GPL-2.0-or-later
// "Limited monitoring coverage" message above the popup pages.
import QtQuick
import org.kde.kirigami as Kirigami

Kirigami.InlineMessage {
    id: banner
    required property var backend
    signal configure()

    type: Kirigami.MessageType.Warning
    position: Kirigami.InlineMessage.Position.Inline
    showCloseButton: false

    readonly property var reasons: backend.live && backend.live.limitedReasons ? backend.live.limitedReasons : []

    function reasonText() {
        const map = {
            interfaces: i18n("socket counters include traffic on excluded interfaces"),
            udp: i18n("UDP and QUIC traffic has no per-socket counters"),
            foreign: i18n("processes of other users and system services can't be inspected"),
            nocounters: i18n("the kernel doesn't provide per-socket byte counters"),
            overhead: i18n("protocol overhead and very short connections can't be attributed")
        };
        const parts = reasons.map(r => map[r]).filter(x => !!x);
        if (!parts.length)
            return "";
        const s = parts.join("; ");
        return s.charAt(0).toUpperCase() + s.slice(1) + ". ";
    }

    text: "<b>" + i18n("Limited monitoring coverage") + "</b><br/>" + reasonText()
          + (backend.live && backend.live.coverage != null
             ? i18n("%1% of traffic is shown as unattributed.", Math.round((1 - backend.live.coverage) * 100)) : "")

    actions: [
        Kirigami.Action {
            text: i18n("Configure…")
            icon.name: "configure"
            onTriggered: banner.configure()
        }
    ]
}
