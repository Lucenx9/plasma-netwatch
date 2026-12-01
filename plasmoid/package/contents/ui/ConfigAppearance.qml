// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore
import org.kde.kquickcontrols as KQuickControls

import "Fmt.js" as Fmt

SettingsPage {
    id: page

    property string cfg_panelDisplay
    property alias cfg_showDownload: showDl.checked
    property alias cfg_showUpload: showUl.checked
    property alias cfg_hideWhenIdle: hideIdle.checked
    property string cfg_units
    property real cfg_updateInterval
    property string cfg_graphStyle
    property bool cfg_autoScale
    property alias cfg_fixedMaximumMB: fixedMax.value
    property alias cfg_downloadColor: downloadColor.color
    property alias cfg_uploadColor: uploadColor.color
    property alias cfg_useAccentColor: accent.checked

    component PanelDisplayOption: QQC2.RadioButton {
        required property string mode
        Layout.column: 0
        checked: page.cfg_panelDisplay === mode
        onToggled: if (checked) page.cfg_panelDisplay = mode
        QQC2.ButtonGroup.group: displayGroup
    }

    Kirigami.FormLayout {
        QQC2.ButtonGroup { id: displayGroup }

        GridLayout {
            id: panelOptions
            Kirigami.FormData.label: i18n("Panel display:")
            Kirigami.FormData.buddyFor: twoLineOption
            Layout.fillWidth: true
            Layout.maximumWidth: page.maximumHintWidth(20)
            columnSpacing: Kirigami.Units.largeSpacing * 2
            rowSpacing: Kirigami.Units.smallSpacing
            columns: width < optionWidth + previewGroup.implicitWidth + columnSpacing ? 1 : 2
            readonly property real optionWidth: Math.max(twoLineOption.implicitWidth, graphOption.implicitWidth,
                lineOption.implicitWidth, iconOption.implicitWidth)

            PanelDisplayOption {
                id: twoLineOption
                Layout.row: 0
                mode: "two"
                text: i18n("Two-line rates")
            }
            PanelDisplayOption {
                id: graphOption
                Layout.row: 1
                mode: "graph"
                text: i18n("Graph with rates")
            }
            PanelDisplayOption {
                id: lineOption
                Layout.row: 2
                mode: "line"
                text: i18n("Single line")
            }
            PanelDisplayOption {
                id: iconOption
                Layout.row: 3
                mode: "icon"
                text: i18n("Icon only")
                Accessible.description: i18n("Rates are shown in the tooltip.")
            }

            ColumnLayout {
                id: previewGroup
                Layout.row: panelOptions.columns === 2 ? 0 : 4
                Layout.column: panelOptions.columns - 1
                Layout.rowSpan: panelOptions.columns === 2 ? 4 : 1
                Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
                spacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    text: i18n("Preview")
                    font: Kirigami.Theme.smallFont
                }
                QQC2.Frame {
                    padding: Kirigami.Units.smallSpacing
                    implicitWidth: preview.width + leftPadding + rightPadding
                    implicitHeight: preview.height + topPadding + bottomPadding
                    Accessible.ignored: true

                    CompactRepresentation {
                        id: preview
                        acceptedButtons: Qt.NoButton
                        hoverEnabled: false
                        width: Layout.preferredWidth
                        height: Kirigami.Units.gridUnit * 2
                        plasmoidItem: QtObject {
                            readonly property bool expanded: false
                            readonly property QtObject plasmoid: QtObject {
                                readonly property int formFactor: PlasmaCore.Types.Horizontal
                                readonly property int containmentDisplayHints: 0
                                readonly property QtObject configuration: QtObject {
                                    readonly property string panelDisplay: page.cfg_panelDisplay || "two"
                                    readonly property bool showDownload: page.cfg_showDownload
                                    readonly property bool showUpload: page.cfg_showUpload
                                    readonly property string graphStyle: page.cfg_graphStyle
                                }
                            }
                        }
                        backend: QtObject {
                            readonly property bool available: true
                            readonly property bool unavailable: false
                            readonly property bool paused: false
                            readonly property string units: page.cfg_units
                            readonly property color dlColor: accent.checked ? Kirigami.Theme.highlightColor : page.cfg_downloadColor
                            readonly property color ulColor: page.cfg_uploadColor
                            readonly property real dl: 2410000
                            readonly property real ul: 318000
                            readonly property var dlHist: [380000, 920000, 650000, 1800000, 1100000, dl]
                            readonly property var ulHist: [70000, 110000, 280000, 160000, 340000, ul]
                        }
                    }
                }
            }
        }

        QQC2.Label {
            text: i18n("In the system tray, NetWatch switches to short rates or an icon when space is limited. Vertical panels show a graph with short rates unless you choose Icon only.")
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            wrapMode: Text.Wrap
            Layout.maximumWidth: page.maximumHintWidth(20)
        }

        Item { Kirigami.FormData.isSection: true }

        QQC2.CheckBox { id: showDl; enabled: !checked || showUl.checked; Kirigami.FormData.label: i18n("Show:"); text: i18n("Download rate") }
        QQC2.CheckBox { id: showUl; enabled: !checked || showDl.checked; text: i18n("Upload rate") }
        QQC2.CheckBox { id: hideIdle; text: i18n("Hide when idle (below 1 KB/s)") }

        QQC2.ComboBox {
            Kirigami.FormData.label: i18n("Units:")
            readonly property var keys: ["bytes", "binary", "bits"]
            model: [i18n("Bytes per second (MB/s)"), i18n("Binary bytes per second (MiB/s)"), i18n("Bits per second (Mbit/s)")]
            implicitContentWidthPolicy: QQC2.ComboBox.WidestText
            Layout.maximumWidth: page.maximumHintWidth(20)
            currentIndex: Math.max(0, keys.indexOf(page.cfg_units))
            onActivated: index => page.cfg_units = keys[index]
        }

        ColumnLayout {
            Kirigami.FormData.label: i18n("Sampling interval (seconds):")
            Kirigami.FormData.buddyFor: interval
            QQC2.SpinBox {
                id: interval
                objectName: "samplingInterval"
                from: 5
                to: 100
                stepSize: 5
                editable: true
                value: Math.round(page.cfg_updateInterval * 10)
                onValueModified: page.cfg_updateInterval = value / 10
                validator: DoubleValidator {
                    locale: interval.locale.name
                    bottom: interval.from / 10
                    top: interval.to / 10
                    decimals: 1
                    notation: DoubleValidator.StandardNotation
                }
                textFromValue: (v, locale) => Fmt.decimal(v / 10, v % 10 ? 1 : 0, locale)
                valueFromText: (text, locale) => {
                    try {
                        return text.trim() ? Math.round(Number.fromLocaleString(locale, text) * 10) : interval.value;
                    } catch (error) {
                        return interval.value;
                    }
                }
            }
            QQC2.Label {
                text: i18n("Applies to all NetWatch widgets for this user.")
                font: Kirigami.Theme.smallFont
                opacity: 0.75
                wrapMode: Text.Wrap
                Layout.maximumWidth: page.maximumHintWidth(20)
            }
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Graph")
        }

        QQC2.ComboBox {
            Kirigami.FormData.label: i18n("Style:")
            readonly property var keys: ["area", "line"]
            model: [i18n("Filled area"), i18n("Line")]
            implicitContentWidthPolicy: QQC2.ComboBox.WidestText
            currentIndex: Math.max(0, keys.indexOf(page.cfg_graphStyle))
            onActivated: index => page.cfg_graphStyle = keys[index]
        }

        QQC2.ButtonGroup { id: scaleGroup }
        QQC2.RadioButton {
            Kirigami.FormData.label: i18n("Vertical scale:")
            text: i18n("Automatic")
            checked: page.cfg_autoScale
            onToggled: if (checked) page.cfg_autoScale = true
            QQC2.ButtonGroup.group: scaleGroup
        }
        RowLayout {
            QQC2.RadioButton {
                text: i18n("Fixed maximum (MB/s):")
                checked: !page.cfg_autoScale
                onToggled: if (checked) page.cfg_autoScale = false
                QQC2.ButtonGroup.group: scaleGroup
            }
            QQC2.SpinBox {
                id: fixedMax
                enabled: !page.cfg_autoScale
                from: 1
                to: 10000
                Accessible.name: i18n("Maximum chart rate in MB/s")
            }
        }

        RowLayout {
            Kirigami.FormData.label: i18n("Colors:")
            spacing: Kirigami.Units.largeSpacing
            RowLayout {
                KQuickControls.ColorButton { id: downloadColor; enabled: !accent.checked; dialogTitle: i18n("Download color") }
                QQC2.Label { text: i18n("Download") }
            }
            RowLayout {
                KQuickControls.ColorButton { id: uploadColor; dialogTitle: i18n("Upload color") }
                QQC2.Label { text: i18n("Upload") }
            }
        }
        QQC2.CheckBox { id: accent; text: i18n("Use accent color for download") }
    }
}
