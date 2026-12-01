// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import "../../package/contents/ui" as NetWatch

TestCase {
    name: "SnapshotClock"

    function i18n(message, value) { return message.arg(value); }

    NetWatch.Backend {
        id: monitor
        property real nextTimestamp: Math.floor(Date.now() / 1000) - 5
        property var nextHistory: null
        property string restartError: ""
        function run(cmd, callback) {
            if (cmd.endsWith("/live.json"))
                callback(JSON.stringify({ ts: nextTimestamp, interval: 60, dl: 0, ul: 0, historyTs: nextHistory?.ts }));
            else if (cmd.endsWith("/history.json") && nextHistory)
                callback(JSON.stringify(nextHistory), "", 0);
            else if (cmd.endsWith(" restart"))
                callback("", restartError, 1);
        }
    }

    function test_failedRestartReturnsToUnavailableImmediately_data() {
        return [{ tag: "error", message: "The daemon did not start." }, { tag: "no-output", message: "" }];
    }

    function test_failedRestartReturnsToUnavailableImmediately(data) {
        const previous = monitor.nextTimestamp;
        monitor.nextTimestamp = previous - 600;
        monitor.restartError = data.message;
        try {
            monitor.poll();
            monitor.restart();
            compare(monitor.starting, false);
            compare(monitor.unavailable, true);
            if (data.message)
                compare(monitor.lastError, data.message);
            else
                verify(monitor.lastError.includes("1"));
        } finally {
            monitor.nextTimestamp = previous;
            monitor.poll();
        }
    }

    function test_latestSampleRefreshesHistoryWhenDaemonWritesIt() {
        monitor.history = { ts: 100, limit: { enabled: false } };
        monitor.nextHistory = { ts: 102, limit: { enabled: true } };
        const previous = monitor.nextTimestamp;
        ++monitor.nextTimestamp;
        try {
            monitor.poll();
            compare(monitor.history.ts, 102);
            compare(monitor.history.limit.enabled, true);
        } finally {
            monitor.nextTimestamp = previous;
            monitor.nextHistory = null;
        }
    }

    function test_clockRewindDoesNotKeepAbandonedSnapshotAvailable() {
        const previous = monitor.nextTimestamp;
        monitor.poll();
        verify(monitor.available);
        try {
            monitor.nextTimestamp = Math.floor(Date.now() / 1000) + 600;
            monitor.poll();
            verify(monitor.unavailable);
        } finally {
            monitor.nextTimestamp = previous;
            monitor.poll();
        }
        verify(monitor.available);
    }

    function test_pauseAndReopen() {
        monitor.poll();
        const shown = monitor.now;
        monitor.togglePause();
        monitor.nextTimestamp += 1;
        monitor.poll();
        monitor.detailsVisible = false;
        monitor.detailsVisible = true;
        compare(monitor.now, shown);
        monitor.togglePause();
        compare(monitor.now, monitor.nextTimestamp);
    }

    function test_pauseWaitsForFirstSample() {
        monitor._latest = null;
        monitor.live = null;
        monitor.starting = true;
        verify(monitor.waitingForSample);
        monitor.togglePause();
        verify(!monitor.paused);

        monitor.poll();
        verify(!monitor.waitingForSample);
        monitor.togglePause();
        verify(monitor.paused);
        monitor.togglePause();
    }
}
