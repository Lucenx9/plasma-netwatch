// SPDX-License-Identifier: GPL-2.0-or-later
// Shown when netwatchd is not producing data.
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras

Item {
    id: page
    required property var backend
    property bool showDetails: false

    ColumnLayout {
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.gridUnit * 4
        spacing: Kirigami.Units.largeSpacing

        PlasmaExtras.PlaceholderMessage {
            Layout.fillWidth: true
            iconName: "network-disconnect"
            text: i18n("Network statistics unavailable")
            explanation: page.backend.lastError
                ? i18n("NetWatch could not start its netwatchd service: %1", page.backend.lastError.trim())
                : i18n("NetWatch can't read traffic counters because the <tt>netwatchd</tt> service stopped. Interface totals and history are paused.")
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: Kirigami.Units.smallSpacing
            PlasmaComponents3.Button {
                icon.name: "view-refresh"
                text: i18n("Restart Service")
                onClicked: page.backend.restart()
            }
            PlasmaComponents3.ToolButton {
                icon.name: "help-about"
                text: i18n("Details")
                checkable: true
                checked: page.showDetails
                onToggled: {
                    page.showDetails = checked;
                    if (checked)
                        page.backend.fetchStatus();
                }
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
                text: page.backend.statusLog || i18n("Loading…")
            }
        }
    }
}
