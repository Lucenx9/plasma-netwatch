// SPDX-License-Identifier: GPL-2.0-or-later
// Overview: current rates, recent-traffic graph, top applications.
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
    signal configure()

    readonly property int gutter: Kirigami.Units.smallSpacing * 3
    readonly property string units: backend.units
    readonly property var topApps: backend.apps.slice().sort((a, b) => b.dl - a.dl).slice(0, 4)
    readonly property real topMax: Fmt.maxOf(topApps.map(a => a.dl + a.ul), 1)

    contentWidth: availableWidth
    PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff

    ColumnLayout {
        width: page.availableWidth
        spacing: page.height < Kirigami.Units.gridUnit * 20 ? Kirigami.Units.smallSpacing : Kirigami.Units.largeSpacing

        LimitedBanner {
            id: coverageBanner
            Layout.fillWidth: true
            Layout.leftMargin: page.gutter
            Layout.rightMargin: page.gutter
            Layout.topMargin: page.gutter
            backend: page.backend
            visible: page.backend.limited
            onConfigure: page.configure()
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.margins: page.gutter
            Layout.bottomMargin: 0
            Layout.topMargin: page.backend.limited ? 0 : page.gutter
            columns: 2
            columnSpacing: page.gutter

            Repeater {
                model: 2
                ColumnLayout {
                    id: metric
                    required property int index
                    readonly property bool download: index === 0
                    readonly property real peak: Fmt.maxOf(download ? page.backend.dlHist : page.backend.ulHist, 0)
                    readonly property real today: page.backend.live
                        ? (download ? page.backend.live.todayRx : page.backend.live.todayTx) : 0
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
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        text: Fmt.rate(metric.download ? page.backend.dl : page.backend.ul, page.units)
                        // shrink rather than overflow in a narrow popup
                        fontSizeMode: Text.HorizontalFit
                        minimumPointSize: Kirigami.Theme.defaultFont.pointSize
                        font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.7
                        font.features: { "tnum": 1 }
                    }
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        text: width >= summary.advanceWidth
                            ? summary.text : i18n("Peak %1\nToday %2", metric.peakText, metric.todayText)
                        font: Kirigami.Theme.smallFont
                        opacity: 0.75
                        elide: Text.ElideRight
                    }
                    TextMetrics {
                        id: summary
                        text: i18n("Peak %1 · Today %2", metric.peakText, metric.todayText)
                        font: Kirigami.Theme.smallFont
                    }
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
            plotHeight: Math.max(Kirigami.Units.gridUnit * 4.4, Math.min(Kirigami.Units.gridUnit * 6.5,
                                 (page.height - (coverageBanner.visible ? coverageBanner.height : 0)) * 0.24))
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
                link: page.backend.apps.length ? i18n("View all %1", page.backend.apps.length) : ""
                onLinkActivated: page.showApps()
                Layout.bottomMargin: Kirigami.Units.smallSpacing
            }

            Repeater {
                model: page.topApps
                PlasmaComponents3.ItemDelegate {
                    id: row
                    required property var modelData
                    Layout.fillWidth: true
                    activeFocusOnTab: !modelData.unattributed
                    hoverEnabled: !modelData.unattributed
                    onClicked: if (!modelData.unattributed) page.openApp(modelData.id)
                    text: modelData.name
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
                                    textFormat: Text.StyledText
                                    text: Fmt.directionPair(Fmt.rate(row.modelData.dl, page.units), Fmt.rate(row.modelData.ul, page.units),
                                                            page.backend.dlColor, page.backend.ulColor)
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
}
