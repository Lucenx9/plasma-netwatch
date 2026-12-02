// SPDX-License-Identifier: GPL-2.0-or-later
// Connections: searchable, expandable rows; recently closed ones dimmed.
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras

import "Fmt.js" as Fmt

ColumnLayout {
    id: page
    required property var backend
    required property bool updating
    readonly property alias filter: search.text
    readonly property string queryText: filter.trim()
    readonly property bool filtered: queryText !== "" || applicationId !== ""
    property string applicationId: ""
    property string expandedId: ""
    signal openApp(string id)
    signal configure()

    readonly property bool showClosed: Plasmoid.configuration.showClosed && Plasmoid.configuration.keepClosed
    readonly property string units: backend.units

    function setFilter(text, appId) {
        search.text = text;
        applicationId = appId;
    }

    function focusSearch(reason) {
        if (backend.perApp)
            search.forceActiveFocus(reason);
        else
            attributionDisabled.focusConfigure(reason);
    }

    function connectionRows() {
        if (!backend.perApp)
            return [];
        const f = queryText.toLowerCase();
        const matches = c => {
            if (applicationId)
                return c.app === applicationId;
            return !f || [c.host, c.ip, c.appName, c.svc, c.proto, String(c.port)]
                .some(x => x && String(x).toLowerCase().indexOf(f) >= 0);
        };
        const connections = backend.connections;
        const allActive = connections.filter(c => !c.closedAt);
        const active = allActive.filter(matches);
        const closed = showClosed ? connections.filter(c => c.closedAt && matches(c)) : [];
        if (!active.length && !closed.length)
            return [];
        const r = [{ id: "active-header", isHeader: true, title: i18n("Active"),
                     note: filtered ? i18n("%1 of %2", active.length, allActive.length)
                                  : i18np("%1 connection", "%1 connections", active.length) }];
        for (const c of active) r.push(c);
        if (closed.length) {
            r.push({ id: "closed-header", isHeader: true, title: i18n("Recently closed"),
                     note: i18np("kept for %1 min", "kept for %1 min", Plasmoid.configuration.keepClosedMinutes) });
            for (const c of closed) r.push(c);
        }
        return r;
    }

    SnapshotListModel {
        id: rowModel
        rows: page.updating ? page.connectionRows() : null
    }

    spacing: Kirigami.Units.smallSpacing

    RowLayout {
        visible: page.backend.perApp
        Layout.fillWidth: true
        Layout.margins: Kirigami.Units.smallSpacing * 3
        Layout.bottomMargin: 0
        PlasmaExtras.SearchField {
            id: search
            Layout.fillWidth: true
            placeholderText: i18n("Search domains, IPs, apps…")
            objectName: "connectionSearch"
            // Editing or clearing the app name returns to a free-text search.
            onTextChanged: page.applicationId = ""
        }
        PlasmaComponents3.CheckBox {
            text: i18n("Show closed")
            visible: Plasmoid.configuration.keepClosed
            checked: Plasmoid.configuration.showClosed
            onToggled: Plasmoid.configuration.showClosed = checked
        }
    }

    PlasmaComponents3.ScrollView {
        visible: page.backend.perApp
        Layout.fillWidth: true
        Layout.fillHeight: true
        PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff

        ListView {
            id: list
            model: rowModel
            clip: true
            leftMargin: Kirigami.Units.smallSpacing * 3
            rightMargin: Kirigami.Units.smallSpacing * 3
            bottomMargin: Kirigami.Units.smallSpacing
            spacing: 1

            function moveFocus(index, step) {
                const next = rowModel.adjacentItemIndex(index, step);
                if (next !== index)
                    focusConnection(next);
            }

            function focusConnection(index) {
                currentIndex = index;
                positionViewAtIndex(index, ListView.Contain);
                forceLayout();
                itemAtIndex(index)?.item?.focusButton?.();
            }

            function restoreConnectionFocus() {
                if (!activeFocus || !page.visible)
                    return;
                if (!page.backend.perApp) {
                    attributionDisabled.focusConfigure(Qt.TabFocusReason);
                    return;
                }
                const focused = list.Window.window?.activeFocusItem;
                // ListView's automatic replacement uses OtherFocusReason.
                const implicitRowFocus = focused === currentItem?.item?.button && focused?.focusReason === Qt.OtherFocusReason;
                if (focused !== list && focused !== currentItem && !implicitRowFocus)
                    return;
                if (count === 0) {
                    page.focusSearch(Qt.TabFocusReason);
                    return;
                }
                let next = currentIndex;
                if (next < 0 || currentItem?.row.isHeader) {
                    next = rowModel.adjacentItemIndex(currentIndex, 1);
                    if (next === currentIndex)
                        next = rowModel.adjacentItemIndex(currentIndex, -1);
                }
                focusConnection(next);
            }

            onCurrentItemChanged: if (activeFocus) Qt.callLater(restoreConnectionFocus)
            onVisibleChanged: if (!visible && page.visible && !page.backend.perApp) Qt.callLater(restoreConnectionFocus)

            delegate: Loader {
                required property int index
                required property string payload
                width: ListView.view.width - ListView.view.leftMargin - ListView.view.rightMargin
                sourceComponent: row.isHeader ? headerComp : connComp
                readonly property var row: JSON.parse(payload)
            }

            PlasmaExtras.PlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width - Kirigami.Units.gridUnit * 4
                visible: list.count === 0
                iconName: page.filtered ? "edit-none" : "network-disconnect"
                text: page.queryText ? i18n("No connections match “%1”", page.queryText) : i18n("No open connections")
            }
        }
    }

    AttributionDisabled {
        id: attributionDisabled
        visible: !page.backend.perApp
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.margins: Kirigami.Units.gridUnit
        onConfigure: page.configure()
    }

    Component {
        id: headerComp
        RowLayout {
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing * 2
                Layout.leftMargin: Kirigami.Units.smallSpacing * 2
                text: row.title
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                font.weight: Font.DemiBold
                opacity: 0.75
            }
            PlasmaComponents3.Label {
                Layout.topMargin: Kirigami.Units.smallSpacing * 2
                Layout.rightMargin: Kirigami.Units.smallSpacing * 2
                text: row.note
                font: Kirigami.Theme.smallFont
                opacity: 0.75
            }
        }
    }

    Component {
        id: connComp
        Rectangle {
            id: card
            readonly property alias button: connectionButton
            readonly property var c: row
            readonly property bool expanded: page.expandedId === c.id
            onHeightChanged: if (expanded) Qt.callLater(() => {
                if (index >= 0) {
                    list.forceLayout();
                    list.positionViewAtIndex(index, ListView.Contain);
                }
            })
            readonly property bool closed: !!c.closedAt
            function focusButton() {
                connectionButton.forceActiveFocus(Qt.TabFocusReason);
                connectionButton.focusReason = Qt.TabFocusReason;
            }
            Keys.onEscapePressed: event => {
                if (!card.expanded) {
                    event.accepted = false;
                    return;
                }
                page.expandedId = "";
                card.focusButton();
            }
            implicitHeight: col.implicitHeight
            radius: Kirigami.Units.cornerRadius / 2
            color: expanded ? Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.04) : "transparent"
            border.width: expanded ? 1 : 0
            border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)

            ColumnLayout {
                id: col
                width: parent.width
                spacing: 0

                PlasmaComponents3.ItemDelegate {
                    id: connectionButton
                    objectName: "connection-" + card.c.id
                    focus: true
                    activeFocusOnTab: true
                    onActiveFocusChanged: if (activeFocus) {
                        list.currentIndex = index;
                        list.positionViewAtIndex(index, ListView.Contain);
                    }
                    Layout.fillWidth: true
                    Keys.onReturnPressed: clicked()
                    Keys.onEnterPressed: clicked()
                    Keys.onUpPressed: list.moveFocus(index, -1)
                    Keys.onDownPressed: list.moveFocus(index, 1)
                    onClicked: page.expandedId = card.expanded ? "" : card.c.id
                    text: card.c.host || Fmt.ipPort(card.c.ip, card.c.port)
                    Accessible.description: (card.c.appName ? card.c.appName + " · " : "") + card.c.proto
                                            + (card.closed ? " · " + i18n("closed") : "")
                                            + " · " + (card.expanded ? i18n("Collapse") : i18n("Expand"))
                    contentItem: RowLayout {
                        spacing: Kirigami.Units.smallSpacing * 2
                        Kirigami.Icon {
                            source: card.expanded ? "go-down-symbolic" : (connectionButton.mirrored ? "go-previous-symbolic" : "go-next-symbolic")
                            Layout.preferredWidth: Kirigami.Units.iconSizes.small
                            Layout.preferredHeight: Kirigami.Units.iconSizes.small
                            opacity: 0.7
                        }
                        AppIcon {
                            iconName: card.c.icon || "network-workgroup"
                            Layout.preferredWidth: Kirigami.Units.iconSizes.small
                            Layout.preferredHeight: Kirigami.Units.iconSizes.small
                            opacity: card.closed ? 0.8 : 1
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            PlasmaComponents3.Label {
                                Layout.fillWidth: true
                                text: card.c.host || i18n("No reverse DNS")
                                opacity: card.closed || !card.c.host ? 0.75 : 1
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                color: Kirigami.Theme.textColor
                            }
                            AddressLine {
                                Layout.fillWidth: true
                                address: Fmt.ipPort(card.c.ip, card.c.port)
                                details: " · " + card.c.proto + " · "
                                         + (card.c.appName || (card.c.user ? i18n("user %1", card.c.user) : i18n("Unknown process")))
                            }
                        }
                        RateValue {
                            units: page.units
                            value: card.closed || card.c.rx === null ? "—" : Fmt.rate(card.c.dl + card.c.ul, units)
                        }
                    }
                }

                ColumnLayout {
                    visible: card.expanded
                    Layout.fillWidth: true
                    Layout.leftMargin: Kirigami.Units.iconSizes.small * 2 + Kirigami.Units.smallSpacing * 6
                    Layout.rightMargin: Kirigami.Units.smallSpacing * 2
                    Layout.bottomMargin: Kirigami.Units.smallSpacing * 2
                    spacing: Kirigami.Units.smallSpacing * 2

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: Kirigami.Units.largeSpacing
                        rowSpacing: 2
                        Key { text: i18n("Remote host") }
                        Val { text: card.c.host || i18n("No reverse DNS") }
                        Key { text: i18n("Remote address") }
                        Val { text: Fmt.ipPort(card.c.ip, card.c.port) + (card.c.svc ? " · " + card.c.svc : ""); mono: true }
                        Key { text: i18n("Local address") }
                        Val { text: Fmt.ipPort(card.c.local, card.c.localPort); mono: true }
                        Key { text: i18n("State") }
                        Val {
                            text: card.closed ? card.c.state + " · " + i18n("%1 ago", Fmt.duration(page.backend.now - card.c.closedAt, i18nc))
                                              : card.c.state + (card.c.lan ? " · " + i18n("local network") : "")
                        }
                        Key { text: i18n("Duration") }
                        Val {
                            readonly property real end: card.closed ? card.c.closedAt : page.backend.now
                            readonly property string duration: Fmt.duration(end - card.c.since, i18nc)
                            text: (card.c.sinceApprox ? i18nc("duration is at least", "at least %1", duration) : duration)
                        }
                        Key { text: i18n("Transferred") }
                        Val {
                            textFormat: card.c.rx === null ? Text.PlainText : Text.StyledText
                            text: card.c.rx === null ? i18n("Not available for %1", card.c.proto)
                                 : Fmt.directionPair(Fmt.bytes(card.c.rx, page.units), Fmt.bytes(card.c.tx, page.units),
                                                     page.backend.dlColor, page.backend.ulColor)
                        }
                        Key { text: i18n("Process") }
                        Val {
                            text: card.c.pid ? (card.c.exe ? card.c.exe.split("/").pop() : card.c.appName) + " " + i18n("(PID %1)", String(card.c.pid))
                                             : (card.c.user ? i18n("Owned by %1, not visible to NetWatch", card.c.user)
                                                            : i18n("Not visible to NetWatch"))
                        }
                    }

                    // wraps, and buttons shrink, instead of overflowing a narrow popup
                    Flow {
                        id: actions
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing
                        PlasmaComponents3.Button {
                            width: Math.min(implicitWidth, actions.width)
                            icon.name: "edit-copy"
                            text: i18n("Copy Address")
                            onClicked: page.backend.copy(card.c.host ? card.c.host : Fmt.ipPort(card.c.ip, card.c.port))
                        }
                        PlasmaComponents3.Button {
                            visible: !!card.c.app
                            width: Math.min(implicitWidth, actions.width)
                            icon.name: mirrored ? "go-previous-symbolic" : "go-next-symbolic"
                            text: i18n("%1 details", card.c.appName || "")
                            onClicked: page.openApp(card.c.app)
                        }
                    }
                }
            }
        }
    }

    component Key: PlasmaComponents3.Label {
        Layout.alignment: Qt.AlignRight | Qt.AlignTop
        font: Kirigami.Theme.smallFont
        opacity: 0.75
    }
    component Val: PlasmaComponents3.Label {
        property bool mono: false
        Layout.fillWidth: true
        font.family: mono ? "monospace" : Kirigami.Theme.smallFont.family
        font.pointSize: Kirigami.Theme.smallFont.pointSize
        Layout.minimumWidth: 0
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
    }
}
