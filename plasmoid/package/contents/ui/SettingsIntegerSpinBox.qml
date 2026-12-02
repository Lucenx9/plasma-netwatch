// SPDX-License-Identifier: GPL-2.0-or-later
import QtQuick
import QtQuick.Controls as QQC2

QQC2.SpinBox {
    id: control
    editable: true

    // Inserting group separators during a correction moves the caret to the end.
    textFromValue: (value, locale) => value.toLocaleString(locale, "f", 0).split(locale.groupSeparator).join("")
    valueFromText: (text, locale) => {
        const digits = text.split(locale.groupSeparator).join("").trim();
        try {
            return digits ? Number.fromLocaleString(locale, digits) : control.value;
        } catch (error) {
            return control.value;
        }
    }
    // Publish valid edits to Plasma without running the live validator's formatting pass.
    Connections {
        target: control.contentItem
        function onTextEdited() {
            if (target.acceptableInput)
                control.value = control.valueFromText(target.text, control.locale);
        }
    }
    // Desktop styles can leave an empty editor when committing preserves the same value.
    onDisplayTextChanged: {
        if (displayText.length && contentItem && !contentItem.text.length)
            contentItem.insert(0, displayText);
    }
}
