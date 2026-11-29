// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import org.kde.notification

import "Fmt.js" as Fmt

PlasmoidItem {
    id: root

    Backend {
        id: backend
        accent: Kirigami.Theme.highlightColor
    }

    readonly property bool idle: backend.available && backend.dl + backend.ul < 1000

    Plasmoid.icon: backend.unavailable ? "network-disconnect" : "network-workgroup"
    Plasmoid.status: {
        // The data limit warning is a one-off notification; only a broken
        // service keeps asking for attention.
        if (backend.unavailable)
            return PlasmaCore.Types.NeedsAttentionStatus;
        if (Plasmoid.configuration.hideWhenIdle && idle && !root.expanded)
            return PlasmaCore.Types.PassiveStatus;
        return PlasmaCore.Types.ActiveStatus;
    }

    toolTipMainText: i18n("NetWatch")
    toolTipSubText: {
        if (backend.unavailable)
            return i18n("Network statistics unavailable");
        const net = backend.live && backend.live.network ? backend.live.network : {};
        let s = i18n("↓ %1   ↑ %2", Fmt.rate(backend.dl, backend.units), Fmt.rate(backend.ul, backend.units));
        if (net.iface)
            s += "\n" + (net.name ? net.name + " · " : "") + net.iface;
        if (backend.paused)
            s += "\n" + i18n("Updates paused");
        else if (backend.limited)
            s += "\n" + i18n("Limited monitoring coverage");
        return s;
    }

    switchWidth: Kirigami.Units.gridUnit * 16
    switchHeight: Kirigami.Units.gridUnit * 16

    compactRepresentation: CompactRepresentation {
        backend: backend
        plasmoidItem: root
    }

    fullRepresentation: FullRepresentation {
        backend: backend
        plasmoidItem: root
    }

    // Monthly data limit warning, once per billing cycle.
    Connections {
        target: backend
        function onHistoryChanged() {
            const lim = backend.history ? backend.history.limit : null;
            const cfg = Plasmoid.configuration;
            if (!lim || !lim.enabled || !lim.warn || !cfg.notifyLimit)
                return;
            const key = String(lim.start);
            if (cfg.lastLimitNotice === key)
                return;
            cfg.lastLimitNotice = key;
            limitNote.text = i18n("%1 of your %2 monthly data limit is used (%3%). The cycle resets on %4.",
                                  Fmt.bytes(lim.used), Fmt.bytes(lim.limit),
                                  Math.round(lim.used / lim.limit * 100),
                                  Qt.formatDate(new Date(lim.end * 1000), "d MMM"));
            limitNote.sendEvent();
        }
    }

    Notification {
        id: limitNote
        componentName: "plasma_workspace"
        eventId: "notification"
        title: i18n("Data limit almost reached")
        iconName: "network-workgroup"
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: backend.paused ? i18n("Resume Updates") : i18n("Pause Updates")
            icon.name: backend.paused ? "media-playback-start" : "media-playback-pause"
            onTriggered: backend.togglePause()
        },
        PlasmaCore.Action {
            text: i18n("Open System Monitor")
            icon.name: "utilities-system-monitor"
            onTriggered: backend.launch("plasma-systemmonitor")
        }
    ]
}
