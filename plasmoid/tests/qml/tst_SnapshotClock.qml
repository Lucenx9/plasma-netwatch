// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtTest
import "../../package/contents/ui" as NetWatch

TestCase {
    name: "SnapshotClock"

    NetWatch.Backend {
        id: monitor
        property real nextTimestamp: Math.floor(Date.now() / 1000) - 5
        function run(cmd, callback) {
            if (cmd.endsWith("/live.json"))
                callback(JSON.stringify({ ts: nextTimestamp, interval: 60, dl: 0, ul: 0 }));
        }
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
}
