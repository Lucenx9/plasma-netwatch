// SPDX-License-Identifier: GPL-2.0-or-later
// Applications using the network.
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras

import "Fmt.js" as Fmt

ColumnLayout {
    id: page
    required property var backend
    signal openApp(string id)
    signal configure()

    function focusApp(id, reason) {
        const index = apps.findIndex(app => app.id === id);
        if (index < 0)
            return false;
        list.currentIndex = index;
        list.forceActiveFocus(reason);
        return true;
    }

    readonly property bool socketFallback: backend.perApp && backend.available && !backend.paused
                                           && backend.live?.appCollector === "socket"
    readonly property string sortKey: backend.cfg.appSort
    readonly property var apps: {
        const a = backend.apps.slice();
        if (sortKey === "upload")
            a.sort((x, y) => y.ul - x.ul);
        else if (sortKey === "name")
            a.sort((x, y) => (x.unattributed ? 1 : 0) - (y.unattributed ? 1 : 0) || x.name.localeCompare(y.name));
        else
            a.sort((x, y) => y.dl - x.dl);
        return a;
    }

    spacing: Kirigami.Units.smallSpacing

    RowLayout {
        visible: page.backend.perApp
        Layout.fillWidth: true
        Layout.margins: Kirigami.Units.smallSpacing * 3
        Layout.bottomMargin: 0
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            text: i18np("%1 application", "%1 applications",
                        page.apps.filter(a => !a.unattributed).length)
            font: Kirigami.Theme.smallFont
            opacity: 0.75
            elide: Text.ElideRight
        }
        PlasmaComponents3.ToolButton {
            id: detailsButton
            objectName: "coverageDetails"
            readonly property bool hasDetails: page.backend.perApp && (page.backend.limited || page.socketFallback)
            visible: hasDetails
            onHasDetailsChanged: if (!hasDetails) checked = false
            checkable: true
            icon.name: "documentinfo"
            text: checked ? i18n("Hide coverage details") : i18n("Show coverage details")
            display: PlasmaComponents3.AbstractButton.IconOnly
            PlasmaComponents3.ToolTip.text: text
            PlasmaComponents3.ToolTip.visible: hovered || visualFocus
            PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
        }
        PlasmaComponents3.ComboBox {
            id: sortBox
            implicitWidth: implicitContentWidth + leftPadding + rightPadding
            model: [i18nc("@item:inlistbox sort by", "Sort: Download"), i18nc("@item:inlistbox sort by", "Sort: Upload"),
                    i18nc("@item:inlistbox sort by", "Sort: Name")]
            currentIndex: ["download", "upload", "name"].indexOf(page.sortKey)
            onActivated: index => page.backend.cfg.appSort = ["download", "upload", "name"][index]
        }
    }

    ApplicationCoverage {
        Layout.fillWidth: true
        Layout.leftMargin: Kirigami.Units.smallSpacing * 3
        Layout.rightMargin: Kirigami.Units.smallSpacing * 3
        visible: detailsButton.hasDetails && (limited || expanded)
        live: page.backend.live
        limited: page.backend.limited
        socketFallback: page.socketFallback
        expanded: detailsButton.checked
        onConfigure: page.configure()
    }

    PlasmaComponents3.ScrollView {
        visible: page.backend.perApp
        Layout.fillWidth: true
        Layout.fillHeight: true
        PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff

        ListView {
            id: list
            model: SnapshotListModel {
                rows: page.visible ? page.apps : null
                payloadFields: ["id", "name", "icon", "dl", "ul", "unattributed", "idle",
                                "procs", "conns", "unknown", "group", "pid"]
            }
            clip: true
            topMargin: Kirigami.Units.smallSpacing
            bottomMargin: Kirigami.Units.smallSpacing
            leftMargin: Kirigami.Units.smallSpacing * 3
            rightMargin: Kirigami.Units.smallSpacing * 3
            reuseItems: true

            delegate: PlasmaComponents3.ItemDelegate {
                id: row
                required property int index
                required property string payload
                readonly property var modelData: JSON.parse(payload)
                property bool pooled: false
                objectName: "app-" + modelData.id
                width: ListView.view.width - ListView.view.leftMargin - ListView.view.rightMargin
                onActiveFocusChanged: if (activeFocus && !pooled && index >= 0) {
                    list.currentIndex = index;
                    list.positionViewAtIndex(index, ListView.Contain);
                }
                activeFocusOnTab: !pooled && !modelData.unattributed
                hoverEnabled: !modelData.unattributed
                Keys.onReturnPressed: clicked()
                Keys.onEnterPressed: clicked()
                Keys.onUpPressed: moveFocus(-1)
                Keys.onDownPressed: moveFocus(1)
                Keys.onTabPressed: event => event.accepted = moveFocus(1)
                Keys.onBacktabPressed: event => event.accepted = moveFocus(-1)
                function moveFocus(step) {
                    const next = list.model.adjacentItemIndex(index, step, app => !app.unattributed);
                    if (next === index)
                        return false;
                    list.currentIndex = next;
                    list.positionViewAtIndex(next, ListView.Contain);
                    list.forceLayout();
                    const target = list.itemAtIndex(next);
                    if (!target)
                        return false;
                    target.forceActiveFocus(Qt.TabFocusReason);
                    target.focusReason = Qt.TabFocusReason;
                    return true;
                }
                ListView.onPooled: {
                    if (activeFocus)
                        sortBox.forceActiveFocus(focusReason);
                    pooled = true;
                }
                ListView.onReused: pooled = false
                onClicked: if (!pooled && index >= 0 && !modelData.unattributed) page.openApp(modelData.id)
                text: modelData.name
                Accessible.description: sub + " · " + i18n("Download %1, upload %2", Fmt.rate(modelData.dl, page.backend.units), Fmt.rate(modelData.ul, page.backend.units))

                readonly property string sub: {
                    const a = modelData;
                    if (a.unattributed)
                        return i18n("Traffic without an identified application");
                    if (a.idle)
                        return i18n("Recently closed connections only");
                    if (!a.procs && !a.conns)
                        return i18n("Traffic recorded between connection samples");
                    if (a.unknown && !a.group)
                        return i18n("Unknown application · PID %1", String(a.pid));
                    return i18np("%1 connection", "%1 connections", a.conns) + " · "
                         + i18np("%1 process", "%1 processes", a.procs);
                }

                contentItem: RowLayout {
                    spacing: Kirigami.Units.smallSpacing * 2
                    AppIcon {
                        iconName: row.modelData.icon || ""
                        Layout.preferredWidth: Kirigami.Units.iconSizes.medium
                        Layout.preferredHeight: Kirigami.Units.iconSizes.medium
                        opacity: row.modelData.idle ? 0.6 : 1
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: row.modelData.name
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            color: Kirigami.Theme.textColor
                        }
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: row.sub
                            font: Kirigami.Theme.smallFont
                            opacity: 0.75
                            elide: Text.ElideRight
                            color: Kirigami.Theme.textColor
                        }
                    }
                    ColumnLayout {
                        spacing: 0
                        RateValue {
                            units: page.backend.units
                            value: Fmt.rate(row.modelData.dl, units)
                            direction: "↓"
                            directionColor: page.backend.dlColor
                        }
                        RateValue {
                            units: page.backend.units
                            value: Fmt.rate(row.modelData.ul, units)
                            direction: "↑"
                            directionColor: page.backend.ulColor
                        }
                    }
                    Kirigami.Icon {
                        source: row.mirrored ? "go-previous-symbolic" : "go-next-symbolic"
                        visible: !row.modelData.unattributed
                        Layout.preferredWidth: Kirigami.Units.iconSizes.small
                        Layout.preferredHeight: Kirigami.Units.iconSizes.small
                        opacity: 0.6
                    }
                    Item {
                        visible: !!row.modelData.unattributed
                        Layout.preferredWidth: Kirigami.Units.iconSizes.small
                    }
                }
            }

            PlasmaExtras.PlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width - Kirigami.Units.gridUnit * 4
                visible: list.count === 0
                iconName: "network-workgroup"
                text: i18n("No applications are using the network")
            }
        }
    }

    PlasmaExtras.PlaceholderMessage {
        visible: !page.backend.perApp
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.margins: Kirigami.Units.gridUnit
        iconName: "network-workgroup"
        text: i18n("Per-application monitoring is off")
        explanation: i18n("Turn on per-application attribution in the Monitoring settings.")
    }
}
