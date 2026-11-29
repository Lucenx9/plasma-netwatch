// SPDX-License-Identifier: GPL-2.0-or-later
// Overview: current rates, 60 s graph, top applications.
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras

import "Fmt.js" as Fmt

PlasmaComponents3.ScrollView {
    id: page
    required property var backend
    signal openApp(string id)
    signal showApps()

    readonly property string units: backend.units
    readonly property var topApps: backend.apps.slice().sort((a, b) => b.dl - a.dl).slice(0, 4)
    readonly property real topMax: Fmt.maxOf(topApps.map(a => a.dl + a.ul), 1)

    contentWidth: availableWidth

    ColumnLayout {
        width: page.availableWidth
        spacing: Kirigami.Units.largeSpacing

        GridLayout {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.largeSpacing
            Layout.bottomMargin: 0
            columns: 2
            columnSpacing: Kirigami.Units.largeSpacing

            Repeater {
                model: [
                    { label: i18n("Download"), color: page.backend.dlColor, value: page.backend.dl,
                      peak: Fmt.maxOf(page.backend.dlHist, 0), today: page.backend.live ? page.backend.live.todayRx : 0 },
                    { label: i18n("Upload"), color: page.backend.ulColor, value: page.backend.ul,
                      peak: Fmt.maxOf(page.backend.ulHist, 0), today: page.backend.live ? page.backend.live.todayTx : 0 }
                ]
                ColumnLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    spacing: 0
                    RowLayout {
                        spacing: Kirigami.Units.smallSpacing
                        Swatch { color: modelData.color }
                        PlasmaComponents3.Label { text: modelData.label; font: Kirigami.Theme.smallFont; opacity: 0.75 }
                    }
                    PlasmaComponents3.Label {
                        text: Fmt.rate(modelData.value, page.units)
                        font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.7
                        font.weight: Font.Light
                        font.features: { "tnum": 1 }
                    }
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        text: i18n("Peak %1 · Today %2", Fmt.rate(modelData.peak, page.units), Fmt.bytes(modelData.today, page.units))
                        font: Kirigami.Theme.smallFont
                        opacity: 0.75
                        elide: Text.ElideRight
                    }
                }
            }
        }

        ViewBox {
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.largeSpacing
            Layout.rightMargin: Kirigami.Units.largeSpacing
            Layout.preferredHeight: Kirigami.Units.gridUnit * 6.5

            TrafficGraph {
                id: graph
                anchors.fill: parent
                dl: page.backend.dlHist
                ul: page.backend.ulHist
                dlColor: page.backend.dlColor
                ulColor: page.backend.ulColor
            }
            GraphLabel { anchors.left: parent.left; anchors.top: parent.top; text: Fmt.rate(graph.maxValue, page.units) }
            GraphLabel { anchors.right: parent.right; anchors.top: parent.top; text: i18n("last 60 s") }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.largeSpacing
            Layout.rightMargin: Kirigami.Units.largeSpacing
            Layout.bottomMargin: Kirigami.Units.largeSpacing
            spacing: 0
            visible: page.backend.perApp

            SectionHeader {
                title: i18n("Top applications")
                link: page.backend.apps.length ? i18n("All %1", page.backend.apps.length) : ""
                onLinkActivated: page.showApps()
                Layout.bottomMargin: Kirigami.Units.smallSpacing
            }

            Repeater {
                model: page.topApps
                PlasmaComponents3.ItemDelegate {
                    id: row
                    required property var modelData
                    Layout.fillWidth: true
                    hoverEnabled: !modelData.unattributed
                    onClicked: if (!modelData.unattributed) page.openApp(modelData.id)
                    contentItem: RowLayout {
                        spacing: Kirigami.Units.smallSpacing * 2
                        Kirigami.Icon {
                            source: row.modelData.icon
                            fallback: "application-x-executable"
                            Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                            Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3
                            RowLayout {
                                Layout.fillWidth: true
                                PlasmaComponents3.Label {
                                    Layout.fillWidth: true
                                    text: row.modelData.name
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    color: Kirigami.Theme.textColor
                                }
                                PlasmaComponents3.Label {
                                    text: "↓ " + Fmt.rate(row.modelData.dl, page.units) + "   ↑ " + Fmt.rate(row.modelData.ul, page.units)
                                    font: Kirigami.Theme.smallFont
                                    opacity: 0.75
                                    color: Kirigami.Theme.textColor
                                }
                            }
                            StackedBar {
                                Layout.fillWidth: true
                                dlFraction: row.modelData.dl / page.topMax
                                ulFraction: row.modelData.ul / page.topMax
                                dlColor: page.backend.dlColor
                                ulColor: page.backend.ulColor
                            }
                        }
                    }
                }
            }

            PlasmaComponents3.Label {
                visible: page.topApps.length === 0
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.largeSpacing
                horizontalAlignment: Text.AlignHCenter
                text: i18n("No application is using the network right now.")
                opacity: 0.6
                wrapMode: Text.Wrap
            }
        }

        PlasmaExtras.PlaceholderMessage {
            visible: !page.backend.perApp
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.gridUnit
            iconName: "network-workgroup"
            text: i18n("Per-application monitoring is off")
            explanation: i18n("NetWatch only counts interface totals. Turn on per-application attribution in the Monitoring settings.")
        }
    }

    component GraphLabel: PlasmaComponents3.Label {
        anchors.margins: Kirigami.Units.smallSpacing
        font: Kirigami.Theme.smallFont
        opacity: 0.75
        leftPadding: 3
        rightPadding: 3
        background: Rectangle {
            Kirigami.Theme.colorSet: Kirigami.Theme.View
            Kirigami.Theme.inherit: false
            color: Kirigami.Theme.backgroundColor
            radius: 2
            opacity: 0.85
        }
    }
}
