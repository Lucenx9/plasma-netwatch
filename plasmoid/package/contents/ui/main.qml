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
        id: monitor
        accent: Kirigami.Theme.highlightColor
        detailsVisible: root.fullRepresentationItem?.showing ?? false
    }

    readonly property bool idle: monitor.available && monitor.dl + monitor.ul < 1000

    Plasmoid.icon: monitor.unavailable ? "network-disconnect" : "network-workgroup"
    Plasmoid.status: {
        // The data limit warning is a one-off notification; only a broken
        // service keeps asking for attention.
        if (monitor.unavailable)
            return PlasmaCore.Types.NeedsAttentionStatus;
        if (Plasmoid.configuration.hideWhenIdle && idle && !root.expanded)
            return PlasmaCore.Types.PassiveStatus;
        return PlasmaCore.Types.ActiveStatus;
    }

    toolTipMainText: i18n("NetWatch")
    toolTipSubText: {
        if (monitor.waitingForSample)
            return i18n("Waiting for the first traffic sample…");
        if (monitor.unavailable)
            return i18n("Network statistics unavailable");
        const net = monitor.live && monitor.live.network ? monitor.live.network : {};
        let s = i18n("↓ %1   ↑ %2", Fmt.rate(monitor.dl, monitor.units), Fmt.rate(monitor.ul, monitor.units));
        if (net.iface)
            s += "\n" + (net.name ? net.name + " · " : "") + net.iface;
        if (monitor.paused)
            s += "\n" + i18n("Updates paused");
        if (monitor.canTogglePause)
            s += "\n" + (monitor.paused ? i18n("Middle-click to resume updates") : i18n("Middle-click to pause updates"));
        return s;
    }

    switchWidth: Kirigami.Units.gridUnit * 16
    switchHeight: Kirigami.Units.gridUnit * 16

    compactRepresentation: CompactRepresentation {
        backend: monitor
        plasmoidItem: root
    }

    fullRepresentation: FullRepresentation {
        backend: monitor
        plasmoidItem: root
    }

    // Monthly data limit warning, once per billing cycle.
    Connections {
        target: monitor
        function onHistoryChanged() {
            const lim = monitor.history ? monitor.history.limit : null;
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
            text: monitor.paused ? i18n("Resume Updates") : i18n("Pause Updates")
            icon.name: monitor.paused ? "media-playback-start" : "media-playback-pause"
            enabled: monitor.canTogglePause
            onTriggered: monitor.togglePause()
        },
        PlasmaCore.Action {
            text: i18n("Open System Monitor")
            icon.name: "utilities-system-monitor"
            onTriggered: monitor.launch("plasma-systemmonitor")
        }
    ]
}
