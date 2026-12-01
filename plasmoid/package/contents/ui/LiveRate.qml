// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

import "Fmt.js" as Fmt

PlasmaComponents3.Label {
    id: rate
    required property string units
    property real scaleFactor: 1.7
    property real minimumRateSize: Kirigami.Theme.defaultFont.pointSize

    Layout.fillWidth: true
    Layout.minimumWidth: 0
    elide: Text.ElideRight
    font.features: { "tnum": 1 }
    // Fit the whole range of values at one size so live updates stay steady.
    font.pointSize: Math.max(minimumRateSize, sample.font.pointSize * Math.min(1, width / Math.max(1, sample.advanceWidth)))

    TextMetrics {
        id: sample
        font.family: rate.font.family
        font.pointSize: Kirigami.Theme.defaultFont.pointSize * rate.scaleFactor
        font.features: rate.font.features
        text: Fmt.rateWidthSample(rate.units)
    }
}
