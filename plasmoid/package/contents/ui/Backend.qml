// SPDX-License-Identifier: GPL-2.0-or-later
//
// Talks to netwatchd (contents/code/netwatchd.py): starts it, hands it the
// configuration, and reads the JSON snapshots it writes.

import QtQuick
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as P5Support

Item {
    id: backend
    visible: false

    // ---- public state -----------------------------------------------------
    property var live: null           // last snapshot shown (frozen while paused)
    property var history: null
    property bool paused: false
    property bool starting: true      // until the first snapshot arrives
    property string lastError: ""
    property string statusLog: ""
    property real now: Date.now() / 1000

    readonly property var cfg: Plasmoid.configuration
    readonly property string units: cfg.units
    readonly property real interval: Math.max(0.5, cfg.updateInterval)
    readonly property bool available: _latest !== null && (now - _latest.ts) < Math.max(6, interval * 5)
    readonly property bool unavailable: !available && !starting
    readonly property bool limited: available && live !== null && live.limited === true
    readonly property bool perApp: cfg.attribution === "app"

    readonly property color dlColor: cfg.useAccentColor ? accent : cfg.downloadColor
    readonly property color ulColor: cfg.uploadColor
    property color accent: "#3daee9"

    readonly property real dl: available && live ? live.dl : 0
    readonly property real ul: available && live ? live.ul : 0
    readonly property var dlHist: live && live.hist ? live.hist.dl : []
    readonly property var ulHist: live && live.hist ? live.hist.ul : []

    readonly property var apps: live && live.apps ? live.apps : []
    readonly property var connections: live && live.connections ? live.connections : []
    readonly property var activeConnections: connections.filter(c => !c.closedAt)
    readonly property var closedConnections: connections.filter(c => !!c.closedAt)

    property var _latest: null

    // ---- helpers ----------------------------------------------------------
    readonly property string script: Qt.resolvedUrl("../code/netwatchd.py").toString().replace(/^file:\/\//, "")
    readonly property string runDir: "${XDG_RUNTIME_DIR:-/tmp/netwatch-$(id -u)}/netwatch"

    function shq(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function daemonConfig() {
        return {
            interval: interval,
            attribution: cfg.attribution,
            unknownProcesses: cfg.unknownProcesses,
            resolveNames: cfg.resolveNames,
            serviceNames: cfg.serviceNames,
            keepClosed: cfg.keepClosed ? cfg.keepClosedMinutes * 60 : 0,
            includeLan: cfg.includeLan,
            includeLoopback: cfg.includeLoopback,
            storeDomains: cfg.storeDomains,
            perAppHistory: cfg.perAppHistory,
            retentionDays: cfg.historyRetentionDays,
            minuteHours: cfg.minuteResolutionHours,
            countVirtual: cfg.countVirtual,
            excludedInterfaces: cfg.excludedInterfaces || [],
            limitEnabled: cfg.limitEnabled,
            limitBytes: cfg.limitGB * 1e9,
            cycleDay: cfg.cycleDay,
            warnPercent: cfg.warnPercent
        };
    }

    function _daemonCmd(verb) {
        return "python3 " + shq(script) + " " + verb + " --config " + shq(JSON.stringify(daemonConfig()));
    }

    function ensure() {
        run(_daemonCmd("ensure"), function (out, err, code) {
            if (code !== 0)
                lastError = err || out || i18n("netwatchd could not be started (exit code %1)", code);
            else
                lastError = "";
        });
    }

    function restart() {
        starting = true;
        startGrace.restart();
        run(_daemonCmd("restart"), function (out, err, code) {
            lastError = code !== 0 ? (err || out) : "";
            poll();
            fetchHistory();
        });
    }

    function fetchStatus() {
        run("python3 " + shq(script) + " status", function (out, err) {
            try {
                const s = JSON.parse(out);
                statusLog = (s.pid ? i18n("netwatchd is running (PID %1).", s.pid) : i18n("netwatchd is not running."))
                        + "\n" + s.log.trim();
            } catch (e) {
                statusLog = err || out || i18n("No status available. Is python3 installed?");
            }
        });
    }

    function clearHistory() {
        run("python3 " + shq(script) + " clear-history", function () {
            historyRefresh.restart();
        });
    }

    function poll() {
        run("cat " + runDir + "/live.json", function (out) {
            backend.now = Date.now() / 1000;
            if (!out)
                return;
            let d;
            try {
                d = JSON.parse(out);
            } catch (e) {
                return; // torn read; next poll will do
            }
            if (_latest && d.ts === _latest.ts)
                return;
            _latest = d;
            starting = false;
            if (!paused)
                live = d;
        });
    }

    function fetchHistory() {
        run("cat " + runDir + "/history.json", function (out) {
            if (!out)
                return;
            try {
                history = JSON.parse(out);
            } catch (e) {}
        });
    }

    function launch(cmd) {
        run("setsid -f " + cmd + " >/dev/null 2>&1");
    }

    function copy(text) {
        clip.text = text;
        clip.selectAll();
        clip.copy();
        clip.text = "";
    }

    function togglePause() {
        paused = !paused;
        if (!paused && _latest)
            live = _latest;
    }

    // ---- process runner ---------------------------------------------------
    property var _callbacks: ({})

    function run(cmd, cb) {
        if (_callbacks[cmd] !== undefined)
            return; // still running
        _callbacks[cmd] = cb || null;
        exec.connectSource(cmd);
    }

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            const cb = backend._callbacks[source];
            delete backend._callbacks[source];
            disconnectSource(source);
            if (cb)
                cb(data["stdout"] || "", data["stderr"] || "", data["exit code"]);
        }
    }

    TextEdit {
        id: clip
        visible: false
    }

    Timer {
        id: livePoll
        interval: backend.interval * 1000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: backend.poll()
    }

    Timer {
        id: historyRefresh
        interval: 30000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: backend.fetchHistory()
    }

    Timer {
        // keeps the daemon's heartbeat fresh and restarts it after a crash
        interval: 60000
        running: true
        repeat: true
        onTriggered: backend.ensure()
    }

    Timer {
        id: startGrace
        interval: 8000
        onTriggered: backend.starting = false
    }

    Timer {
        // configuration changes arrive one key at a time; batch them
        id: configPush
        interval: 300
        onTriggered: {
            backend.ensure();
            historyRefresh.restart();
        }
    }

    // Configuration keys the daemon cares about; UI-only keys (advancedView,
    // showClosed, appSort, colours…) don't need a round-trip.
    readonly property var daemonKeys: ["updateInterval", "attribution", "unknownProcesses", "resolveNames", "serviceNames",
        "keepClosed", "keepClosedMinutes", "includeLan", "includeLoopback", "storeDomains", "perAppHistory",
        "historyRetentionDays", "minuteResolutionHours", "countVirtual", "excludedInterfaces", "limitEnabled",
        "limitGB", "cycleDay", "warnPercent"]

    Connections {
        target: Plasmoid.configuration
        function onValueChanged(key, value) {
            if (backend.daemonKeys.indexOf(key) >= 0)
                configPush.restart();
        }
    }

    Component.onCompleted: {
        ensure();
        startGrace.start();
    }
}
