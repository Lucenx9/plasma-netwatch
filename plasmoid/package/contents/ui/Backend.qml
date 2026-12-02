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
    readonly property real now: _details?.ts ?? _now
    property bool detailsVisible: true

    readonly property var cfg: Plasmoid.configuration
    readonly property string units: cfg.units
    readonly property real interval: _latest ? _latest.interval : Math.max(0.5, cfg.updateInterval)
    readonly property bool available: _latest !== null && Math.abs(_now - _latest.ts) < Math.max(6, interval * 5)
    readonly property bool waitingForSample: starting && !available
    readonly property bool unavailable: !available && !starting
    readonly property bool canTogglePause: available || paused
    readonly property bool limited: available && live !== null && live.limited === true
    readonly property bool perApp: (live ? live.attribution : cfg.attribution) === "app"

    readonly property color dlColor: cfg.useAccentColor ? accent : cfg.downloadColor
    readonly property color ulColor: cfg.uploadColor
    property color accent: "#3daee9"

    readonly property real dl: available && live ? live.dl : 0
    readonly property real ul: available && live ? live.ul : 0
    readonly property var dlHist: live && live.hist ? live.hist.dl : []
    readonly property var ulHist: live && live.hist ? live.hist.ul : []

    readonly property var apps: _details?.apps ?? []
    readonly property var connections: _details?.connections ?? []
    readonly property int activeConnectionCount: connections.reduce((count, c) => count + (c.closedAt ? 0 : 1), 0)

    property var _latest: null
    property var _details: null
    property real _now: Date.now() / 1000

    // Publish popup data on demand while the panel continues to use live.
    onLiveChanged: if (detailsVisible) _details = live
    onDetailsVisibleChanged: {
        if (detailsVisible)
            _details = live;
    }

    // ---- helpers ----------------------------------------------------------
    readonly property string script: decodeURIComponent(Qt.resolvedUrl("../code/netwatchd.py").toString().replace(/^file:\/\//, ""))
    readonly property string updater: decodeURIComponent(Qt.resolvedUrl("../code/widgetupdate.py").toString().replace(/^file:\/\//, ""))
    readonly property string runDir: '"${XDG_RUNTIME_DIR:-/tmp/netwatch-$(id -u)}/netwatch"'

    function shq(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function daemonConfig() {
        return {
            interval: cfg.updateInterval,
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
            includedInterfaces: cfg.includedInterfaces || [],
            limitEnabled: cfg.limitEnabled,
            limitBytes: cfg.limitGB * 1e9,
            cycleDay: cfg.cycleDay,
            warnPercent: cfg.warnPercent
        };
    }

    function _daemonCmd(verb, configFlag) {
        const cmd = "python3 " + shq(script) + " " + verb;
        return configFlag ? cmd + " " + configFlag + " " + shq(configJson) : cmd;
    }

    function daemonStartError(out, err, code) {
        return err || out || i18n("netwatchd could not be started (exit code %1)", code);
    }

    function ensure(configFlag) {
        run(_daemonCmd("ensure", configFlag), function (out, err, code) {
            lastError = code === 0 ? "" : daemonStartError(out, err, code);
        });
    }

    function restart() {
        starting = true;
        startGrace.restart();
        run(_daemonCmd("restart"), function (out, err, code) {
            lastError = code === 0 ? "" : daemonStartError(out, err, code);
            if (code !== 0) {
                startGrace.stop();
                starting = false;
            }
            poll();
            fetchHistory();
        });
    }

    function fetchStatus() {
        run("python3 " + shq(script) + " status", function (out, err) {
            try {
                const s = JSON.parse(out);
                statusLog = (s.pid ? i18n("netwatchd is running (PID %1).", String(s.pid)) : i18n("netwatchd is not running."))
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
            backend._now = Date.now() / 1000;
            if (!out)
                return;
            let d;
            try {
                d = JSON.parse(out);
            } catch (e) {
                return; // torn read; next poll will do
            }
            if (d.historyTs > 0 && d.historyTs !== history?.ts)
                fetchHistory();
            if (_latest && d.ts === _latest.ts)
                return;
            _latest = d;
            if (available)
                starting = false;
            if (!paused)
                live = d;
        });
    }

    function fetchHistory() {
        run("cat " + runDir + "/history.json", function (out, err, code) {
            if (code !== 0) {
                history = null;
                return;
            }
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
        if (!canTogglePause)
            return;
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
        interval: 3600000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: backend.run("/usr/bin/python3 -I " + backend.shq(backend.updater) + " tick")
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
        onTriggered: backend.ensure("--config")
    }

    readonly property string configJson: JSON.stringify(daemonConfig())
    property bool initialized: false
    onConfigJsonChanged: if (initialized) configPush.restart()

    Component.onCompleted: {
        ensure("--initial-config");
        initialized = true;
        startGrace.start();
    }
}
