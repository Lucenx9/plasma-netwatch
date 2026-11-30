// SPDX-License-Identifier: GPL-2.0-or-later
import org.kde.kcmutils as KCM
import org.kde.kirigami as Kirigami

KCM.SimpleKCM {
    function maximumHintWidth(gridUnits) {
        const viewportWidth = flickable ? flickable.width : width;
        return Math.min(Kirigami.Units.gridUnit * gridUnits, Math.max(0, viewportWidth - leftPadding - rightPadding));
    }
}
