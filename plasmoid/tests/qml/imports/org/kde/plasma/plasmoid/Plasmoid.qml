// SPDX-License-Identifier: GPL-2.0-or-later
pragma Singleton
import QtQuick

// Plasma supplies this configuration when it hosts the applet.
QtObject {
    property int configureRequests: 0
    function internalAction(name) { return ({ text: "Configure", trigger: () => ++configureRequests }); }

    readonly property QtObject configuration: QtObject {
        property bool advancedView: false
        property string appSort: "download"
        property string attribution: "app"
        property string units: "bytes"
        property real updateInterval: 1
        property color downloadColor: "blue"
        property color uploadColor: "green"
        property bool autoScale: true
        property string graphStyle: "area"
        property bool keepClosed: true
        property bool showClosed: true
        property int keepClosedMinutes: 10
    }
}
