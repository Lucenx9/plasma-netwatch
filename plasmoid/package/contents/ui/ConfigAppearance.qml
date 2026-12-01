// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kquickcontrols as KQuickControls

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
    property alias cfg_downloadColor: dlColor.color
    property alias cfg_uploadColor: ulColor.color
    property alias cfg_useAccentColor: accent.checked

    Kirigami.FormLayout {
        QQC2.ButtonGroup { id: displayGroup }

        Repeater {
            model: [
                ["two", i18n("Two-line rates"), "↓ 2.41 MB/s  ↑ 318 KB/s"],
                ["graph", i18n("Graph with rate"), "▁▃▅▂▆  2.4M"],
                ["line", i18n("Single line"), "↓2.4M ↑318K"],
                ["icon", i18n("Icon only"), i18n("rates in tooltip")]
            ]
            RowLayout {
                required property var modelData
                required property int index
                Kirigami.FormData.label: index === 0 ? i18n("Panel display:") : ""
                QQC2.RadioButton {
                    text: modelData[1]
                    checked: page.cfg_panelDisplay === modelData[0]
                    onToggled: if (checked) page.cfg_panelDisplay = modelData[0]
                    QQC2.ButtonGroup.group: displayGroup
                    Layout.minimumWidth: Kirigami.Units.gridUnit * 8
                }
                QQC2.Label {
                    text: modelData[2]
                    font: Kirigami.Theme.smallFont
                    opacity: 0.7
                    leftPadding: Kirigami.Units.smallSpacing * 2
                    rightPadding: Kirigami.Units.smallSpacing * 2
                    topPadding: 2
                    bottomPadding: 2
                    background: Rectangle {
                        color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.06)
                        border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)
                        radius: 3
                    }
                }
            }
        }
        QQC2.Label {
            text: i18n("In the system tray, NetWatch switches to short rates or an icon when space is limited. On a vertical panel outside the tray, it shows a graph with short rates.")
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
            currentIndex: Math.max(0, keys.indexOf(page.cfg_units))
            onActivated: index => page.cfg_units = keys[index]
        }

        ColumnLayout {
            Kirigami.FormData.label: i18n("Sampling interval:")
            Kirigami.FormData.buddyFor: interval
            QQC2.SpinBox {
                id: interval
                from: 5
                to: 100
                stepSize: 5
                value: Math.round(page.cfg_updateInterval * 10)
                onValueModified: page.cfg_updateInterval = value / 10
                textFromValue: (v, locale) => i18nc("seconds", "%1 s", Number(v / 10).toLocaleString(locale, "f", v % 10 ? 1 : 0))
                valueFromText: (text, locale) => Math.round(Number.fromLocaleString(locale, text.replace(/[^\d.,]/g, "")) * 10)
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
                text: i18n("Fixed maximum:")
                checked: !page.cfg_autoScale
                onToggled: if (checked) page.cfg_autoScale = false
                QQC2.ButtonGroup.group: scaleGroup
            }
            QQC2.SpinBox {
                id: fixedMax
                enabled: !page.cfg_autoScale
                from: 1
                to: 10000
                textFromValue: (v) => i18nc("megabytes per second", "%1 MB/s", v)
                valueFromText: (text) => parseInt(text)
            }
        }

        RowLayout {
            Kirigami.FormData.label: i18n("Colors:")
            spacing: Kirigami.Units.largeSpacing
            RowLayout {
                KQuickControls.ColorButton { id: dlColor; enabled: !accent.checked; dialogTitle: i18n("Download color") }
                QQC2.Label { text: i18n("Download") }
            }
            RowLayout {
                KQuickControls.ColorButton { id: ulColor; dialogTitle: i18n("Upload color") }
                QQC2.Label { text: i18n("Upload") }
            }
        }
        QQC2.CheckBox { id: accent; text: i18n("Use accent color for download") }
    }
}
