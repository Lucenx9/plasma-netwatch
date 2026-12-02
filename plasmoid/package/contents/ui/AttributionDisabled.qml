// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

ColumnLayout {
    id: message
    property bool compact: false
    signal configure()

    function focusConfigure(reason) {
        configureButton.forceActiveFocus(reason);
    }

    spacing: compact ? Kirigami.Units.smallSpacing : Kirigami.Units.largeSpacing

    Kirigami.Icon {
        visible: !message.compact
        Layout.alignment: Qt.AlignHCenter
        Layout.preferredWidth: Kirigami.Units.iconSizes.large
        Layout.preferredHeight: Kirigami.Units.iconSizes.large
        source: "network-workgroup"
    }
    Kirigami.Heading {
        Layout.fillWidth: true
        level: message.compact ? 3 : 2
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: i18n("Per-application monitoring is off")
    }
    PlasmaComponents3.Label {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: i18n("NetWatch counts interface totals. To see traffic by application, select Per application in Monitoring.")
    }
    PlasmaComponents3.Button {
        id: configureButton
        Layout.alignment: Qt.AlignHCenter
        text: i18n("Configure monitoring…")
        icon.name: "configure"
        onClicked: message.configure()
    }
}
