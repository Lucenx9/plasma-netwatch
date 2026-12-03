// SPDX-License-Identifier: GPL-2.0-or-later
// Shown when netwatchd is not producing data.
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras

PlasmaComponents3.ScrollView {
    id: page
    required property var backend
    property bool showDetails: false
    readonly property bool detailsDisplayed: visible && showDetails
    onDetailsDisplayedChanged: if (detailsDisplayed) backend.fetchStatus()

    function focusRestart(reason) {
        restartButton.forceActiveFocus(reason);
    }

    contentWidth: availableWidth
    contentHeight: message.implicitHeight + 2 * Kirigami.Units.largeSpacing
    QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

    Item {
        width: page.availableWidth
        height: Math.max(page.availableHeight, page.contentHeight)

        ColumnLayout {
            id: message
            anchors.centerIn: parent
            width: parent.width - Kirigami.Units.gridUnit * 2
            spacing: Kirigami.Units.largeSpacing

            PlasmaExtras.PlaceholderMessage {
                Layout.fillWidth: true
                iconName: "network-disconnect"
                text: i18n("Network statistics unavailable")
                explanation: page.backend.lastError
                    ? i18n("NetWatch could not start the monitoring service. Select Details to see the error.")
                    : i18n("NetWatch has not received a recent traffic sample.")
            }

            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: Kirigami.Units.smallSpacing
                PlasmaComponents3.Button {
                    id: restartButton
                    icon.name: "view-refresh"
                    text: i18n("Restart Service")
                    onClicked: page.backend.restart()
                }
                PlasmaComponents3.ToolButton {
                    icon.name: "help-about"
                    text: i18n("Details")
                    checkable: true
                    checked: page.showDetails
                    onToggled: page.showDetails = checked
                }
            }

            PlasmaComponents3.ScrollView {
                visible: page.showDetails
                Layout.fillWidth: true
                Layout.preferredHeight: Kirigami.Units.gridUnit * 7
                PlasmaComponents3.TextArea {
                    readOnly: true
                    wrapMode: Text.Wrap
                    font.family: "monospace"
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    textFormat: TextEdit.PlainText
                    text: [(page.backend.lastError || "").trim(), page.backend.statusLog || i18n("Loading…")].filter(Boolean).join("\n")
                }
            }
        }
    }
}
