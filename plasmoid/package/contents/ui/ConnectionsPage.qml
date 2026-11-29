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
    property string filter: ""
    property string expandedId: ""
    signal filterEdited(string text)
    signal openApp(string id)

    readonly property bool showClosed: Plasmoid.configuration.showClosed && Plasmoid.configuration.keepClosed
    readonly property string units: backend.units

    function matches(c) {
        const f = filter.trim().toLowerCase();
        if (!f)
            return true;
        return [c.host, c.ip, c.appName, c.svc, c.proto, String(c.port)].some(x => x && String(x).toLowerCase().indexOf(f) >= 0);
    }

    readonly property var active: backend.activeConnections.filter(matches)
    readonly property var closed: backend.closedConnections.filter(matches)
    readonly property var rows: {
        if (!active.length && (!showClosed || !closed.length))
            return [];
        const r = [{ isHeader: true, title: i18n("Active"),
                     note: filter ? i18n("%1 of %2", active.length, backend.activeConnections.length)
                                  : i18np("%1 connection", "%1 connections", active.length) }];
        for (const c of active) r.push(c);
        if (showClosed && closed.length) {
            r.push({ isHeader: true, title: i18n("Recently closed"),
                     note: i18np("kept for %1 min", "kept for %1 min", Plasmoid.configuration.keepClosedMinutes) });
            for (const c of closed) r.push(c);
        }
        return r;
    }

    spacing: Kirigami.Units.smallSpacing

    RowLayout {
        Layout.fillWidth: true
        Layout.margins: Kirigami.Units.smallSpacing * 2
        Layout.bottomMargin: 0
        PlasmaExtras.SearchField {
            id: search
            Layout.fillWidth: true
            placeholderText: i18n("Search domains, IPs, apps…")
            text: page.filter
            // textChanged, not textEdited: the clear button calls clear(),
            // which emits no textEdited.
            onTextChanged: if (text !== page.filter) page.filterEdited(text)
        }
        PlasmaComponents3.CheckBox {
            text: i18n("Show closed")
            visible: Plasmoid.configuration.keepClosed
            checked: Plasmoid.configuration.showClosed
            onToggled: Plasmoid.configuration.showClosed = checked
        }
    }

    PlasmaComponents3.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff

        ListView {
            id: list
            model: page.rows
            clip: true
            leftMargin: Kirigami.Units.smallSpacing * 2
            rightMargin: Kirigami.Units.smallSpacing * 2
            bottomMargin: Kirigami.Units.smallSpacing
            spacing: 1

            delegate: Loader {
                required property var modelData
                width: ListView.view.width - ListView.view.leftMargin - ListView.view.rightMargin
                sourceComponent: modelData.isHeader ? headerComp : connComp
                property var row: modelData
            }

            PlasmaExtras.PlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width - Kirigami.Units.gridUnit * 4
                visible: page.active.length === 0 && (!page.showClosed || page.closed.length === 0)
                iconName: page.filter ? "edit-none" : "network-disconnect"
                text: page.filter ? i18n("No connections match “%1”", page.filter) : i18n("No open connections")
            }
        }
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
            readonly property var c: row
            readonly property bool expanded: page.expandedId === c.id
            readonly property bool closed: !!c.closedAt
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
                    Layout.fillWidth: true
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
                        Kirigami.Icon {
                            source: card.c.icon || "network-workgroup"
                            fallback: "application-x-executable"
                            Layout.preferredWidth: Kirigami.Units.iconSizes.small
                            Layout.preferredHeight: Kirigami.Units.iconSizes.small
                            opacity: card.closed ? 0.6 : 1
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            opacity: card.closed ? 0.6 : 1
                            PlasmaComponents3.Label {
                                Layout.fillWidth: true
                                text: card.c.host || i18n("No reverse DNS")
                                opacity: card.c.host ? 1 : 0.7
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
                        PlasmaComponents3.Label {
                            Layout.minimumWidth: Kirigami.Units.gridUnit * 3.5
                            horizontalAlignment: Text.AlignRight
                            text: card.closed || card.c.rx === null ? "—" : Fmt.rate(card.c.dl + card.c.ul, page.units)
                            font.pointSize: Kirigami.Theme.smallFont.pointSize * 1.05
                            font.features: { "tnum": 1 }
                            opacity: 0.75
                            color: Kirigami.Theme.textColor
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
                        Key { text: i18n("Address") }
                        Val { text: card.c.ip; mono: true }
                        Key { text: i18n("Port") }
                        Val { text: card.c.svc ? card.c.port + " · " + card.c.svc : String(card.c.port) }
                        Key { text: i18n("Local") }
                        Val { text: Fmt.ipPort(card.c.local, card.c.localPort); mono: true }
                        Key { text: i18n("State") }
                        Val {
                            text: card.closed ? card.c.state + " · " + Fmt.ago(page.backend.now - card.c.closedAt)
                                              : card.c.state + (card.c.lan ? " · " + i18n("local network") : "")
                        }
                        Key { text: i18n("Duration") }
                        Val {
                            readonly property real end: card.closed ? card.c.closedAt : page.backend.now
                            text: (card.c.sinceApprox ? i18nc("duration is at least", "at least %1", Fmt.duration(end - card.c.since))
                                                      : Fmt.duration(end - card.c.since))
                        }
                        Key { text: i18n("Transferred") }
                        Val {
                            text: card.c.rx === null ? i18n("Not available for %1", card.c.proto)
                                                     : "↓ " + Fmt.bytes(card.c.rx, page.units) + " · ↑ " + Fmt.bytes(card.c.tx, page.units)
                        }
                        Key { text: i18n("Process") }
                        Val {
                            text: card.c.pid ? (card.c.exe ? card.c.exe.split("/").pop() : card.c.appName) + " " + i18n("(PID %1)", card.c.pid)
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
                            readonly property string appIcon: card.c.icon || "application-x-executable"
                            // .desktop files may give an absolute path instead of a theme name
                            icon.name: appIcon.startsWith("/") ? "" : appIcon
                            icon.source: appIcon.startsWith("/") ? "file://" + appIcon : ""
                            text: i18n("Show %1", card.c.appName || "")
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
        elide: Text.ElideRight
        textFormat: Text.PlainText
    }
}
