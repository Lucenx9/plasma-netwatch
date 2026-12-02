// SPDX-License-Identifier: GPL-2.0-or-later
// Overview: current rates, recent-traffic graph, top applications.
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

import "Fmt.js" as Fmt

PlasmaComponents3.ScrollView {
    id: page
    required property var backend
    signal openApp(string id)
    signal showApps()
    signal configure()
    signal restoreTabFocus(int reason)

    readonly property int gutter: Kirigami.Units.smallSpacing * 3
    readonly property string units: backend.units
    readonly property var topApps: backend.apps.slice().sort((a, b) =>
        (b.dl + b.ul) - (a.dl + a.ul) || a.id.localeCompare(b.id)).slice(0, 4)
    readonly property real topMax: Fmt.maxOf(topApps.map(a => a.dl + a.ul), 1)

    contentWidth: availableWidth
    PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff

    ColumnLayout {
        width: page.availableWidth
        spacing: page.height < Kirigami.Units.gridUnit * 20 ? Kirigami.Units.smallSpacing : Kirigami.Units.largeSpacing

        GridLayout {
            Layout.fillWidth: true
            Layout.margins: page.gutter
            Layout.bottomMargin: 0
            columns: 2
            columnSpacing: page.gutter

            Repeater {
                model: 2
                ColumnLayout {
                    id: metric
                    required property int index
                    readonly property bool download: index === 0
                    readonly property real peak: Fmt.maxOf(download ? page.backend.dlHist : page.backend.ulHist, 0)
                    readonly property real today: (download ? page.backend.live?.todayRx : page.backend.live?.todayTx) ?? 0
                    readonly property string peakText: Fmt.rate(peak, page.units)
                    readonly property string todayText: Fmt.bytes(today, page.units)
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.alignment: Qt.AlignTop
                    spacing: 0
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing
                        Swatch { color: metric.download ? page.backend.dlColor : page.backend.ulColor }
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: metric.download ? i18n("Download") : i18n("Upload")
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                    }
                    LiveRate {
                        units: page.units
                        text: Fmt.rate(metric.download ? page.backend.dl : page.backend.ul, page.units)
                    }
                    MetricDetail { text: i18n("Peak %1", metric.peakText) }
                    MetricDetail { text: i18n("Today %1", metric.todayText) }
                }
            }
        }

        RateChart {
            Layout.fillWidth: true
            Layout.leftMargin: page.gutter
            Layout.rightMargin: page.gutter
            showLegend: false
            sampleStart: page.backend.live?.hist?.sampleStart ?? 0
            sampleEnd: page.backend.live?.hist?.sampleEnd ?? 0
            sampleOffsets: page.backend.live?.hist?.sampleOffsets ?? []
            plotHeight: Math.max(Kirigami.Units.gridUnit * 4.4, Math.min(Kirigami.Units.gridUnit * 8,
                                 page.height * 0.28))
            dl: page.backend.dlHist
            ul: page.backend.ulHist
            dlColor: page.backend.dlColor
            ulColor: page.backend.ulColor
            units: page.units
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: page.gutter
            Layout.rightMargin: page.gutter
            Layout.bottomMargin: page.gutter
            spacing: 0
            visible: page.backend.perApp

            SectionHeader {
                title: i18n("Top applications")
                link: page.backend.apps.length ? i18n("View all") : ""
                onLinkActivated: page.showApps()
                Layout.bottomMargin: Kirigami.Units.smallSpacing
            }

            SnapshotRepeater {
                view: page
                onFocusFallback: reason => page.restoreTabFocus(reason)
                model: SnapshotListModel {
                    rows: page.visible ? page.topApps : null
                    payloadFields: ["id", "name", "icon", "dl", "ul", "unattributed"]
                }
                PlasmaComponents3.ItemDelegate {
                    id: row
                    required property string payload
                    readonly property var modelData: JSON.parse(payload)
                    Layout.fillWidth: true
                    enabled: !modelData.unattributed
                    activeFocusOnTab: !modelData.unattributed
                    hoverEnabled: !modelData.unattributed
                    onActiveFocusChanged: {
                        if (!activeFocus)
                            return;
                        const viewport = page.contentItem;
                        const top = mapToItem(viewport, 0, 0).y;
                        const bottom = top + Math.min(height, viewport.height);
                        viewport.contentY += Math.min(top, 0) + Math.max(bottom - viewport.height, 0);
                    }
                    Keys.onReturnPressed: clicked()
                    Keys.onEnterPressed: clicked()
                    onClicked: if (!modelData.unattributed) page.openApp(modelData.id)
                    text: modelData.name
                    Accessible.role: modelData.unattributed ? Accessible.StaticText : Accessible.ListItem
                    Accessible.description: i18n("Download %1, upload %2", Fmt.rate(modelData.dl, page.units), Fmt.rate(modelData.ul, page.units))
                    contentItem: RowLayout {
                        spacing: Kirigami.Units.smallSpacing * 2
                        AppIcon {
                            iconName: row.modelData.icon || ""
                            Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                            Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: Kirigami.Units.smallSpacing
                            RowLayout {
                                Layout.fillWidth: true
                                PlasmaComponents3.Label {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: row.modelData.name
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    color: Kirigami.Theme.textColor
                                }
                                ColumnLayout {
                                    spacing: 0
                                    RateValue {
                                        units: page.units
                                        value: Fmt.rate(row.modelData.dl, units)
                                        direction: "↓"
                                        directionColor: page.backend.dlColor
                                    }
                                    RateValue {
                                        units: page.units
                                        value: Fmt.rate(row.modelData.ul, units)
                                        direction: "↑"
                                        directionColor: page.backend.ulColor
                                    }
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

        AttributionDisabled {
            visible: !page.backend.perApp
            Layout.fillWidth: true
            Layout.margins: page.gutter
            compact: true
            onConfigure: page.configure()
        }
    }

    component MetricDetail: PlasmaComponents3.Label {
        Layout.fillWidth: true
        font.family: Kirigami.Theme.smallFont.family
        font.pointSize: Kirigami.Theme.smallFont.pointSize
        font.features: { "tnum": 1 }
        opacity: 0.85
        elide: Text.ElideRight
    }
}
