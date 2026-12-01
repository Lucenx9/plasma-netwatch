// SPDX-License-Identifier: GPL-2.0-or-later
.pragma library
.import QtQml 2.15 as Qml

// units: "bytes" (KB/s, decimal), "binary" (KiB/s), "bits" (kbit/s)

function _scale(units) {
    if (units === "binary")
        return { base: 1024, mul: 1, names: ["B", "KiB", "MiB", "GiB", "TiB"] };
    if (units === "bits")
        return { base: 1000, mul: 8, names: ["bit", "kbit", "Mbit", "Gbit", "Tbit"] };
    return { base: 1000, mul: 1, names: ["B", "KB", "MB", "GB", "TB"] };
}

function decimal(value, places, locale = Qt.locale()) {
    return value.toLocaleString(locale, "f", places).split(locale.groupSeparator).join("");
}

function _num(v, locale) {
    if (v < 1)
        return decimal(v, v > 0 ? 1 : 0, locale);
    if (v < 10)
        return decimal(v, v.toFixed(2).endsWith(".00") ? 0 : 2, locale);
    return decimal(v, v < 100 ? 1 : 0, locale);
}

// All formats round to whole numbers near a unit boundary.
function _displayAmount(value, scale, unit) {
    while (Math.round(value) >= scale.base && unit < scale.names.length - 1) {
        value = Math.max(1, value / scale.base);
        unit++;
    }
    return { value: value, index: unit };
}

// Rate, e.g. "2.41 MB/s", "318 KB/s". Never smaller than the K unit.
function rate(bytesPerSec, units, locale = Qt.locale()) {
    if (!Number.isFinite(bytesPerSec))
        return "—";
    const s = _scale(units);
    const amount = _displayAmount(bytesPerSec * s.mul / s.base, s, 1);
    const v = amount.value, i = amount.index;
    const places = i === 1 ? (v < 10 ? 1 : 0) : (v < 10 ? 2 : v < 100 ? 1 : 0);
    return decimal(v, places, locale) + " " + s.names[i] + "/s";
}

// A fixed measurement sample for rate columns that share space with controls.
function rateWidthSample(units) {
    return decimal(88.88, 2) + " " + _scale(units).names[2] + "/s";
}

// Both values are numeric labels produced by rate() or bytes().
function directionPair(received, sent, dlColor, ulColor) {
    return "<font color='" + dlColor + "'>↓</font> " + received
        + " · <font color='" + ulColor + "'>↑</font> " + sent;
}

// Short rate for the panel, e.g. "2.4M", "318K"
function short(bytesPerSec, units, locale = Qt.locale()) {
    if (!Number.isFinite(bytesPerSec))
        return "—";
    const s = _scale(units);
    const amount = _displayAmount(bytesPerSec * s.mul / s.base, s, 1);
    const v = amount.value;
    const txt = decimal(v, v < 10 && amount.index > 1 ? 1 : 0, locale);
    return txt + ["K", "M", "G", "T"][amount.index - 1];
}

function shortWidthSample(units) {
    return units === "binary" ? "8888M" : decimal(88.8, 1) + "M";
}

// Amount of data, e.g. "6.3 GB", "712 MB". Bits mode still shows bytes:
// transferred volume is conventionally given in bytes.
function bytes(n, units, locale = Qt.locale()) {
    if (!Number.isFinite(n))
        return "—";
    const s = _scale(units === "binary" ? "binary" : "bytes");
    const amount = _displayAmount(n, s, 0);
    const v = amount.value, i = amount.index;
    if (i === 0)
        return decimal(v, 0, locale) + " " + s.names[0];
    return _num(v, locale) + " " + s.names[i];
}

// "12 min", "1 h 02 min", "8 s"
function duration(sec, i18nc) {
    sec = Math.max(0, Math.round(sec));
    if (sec < 60)
        return i18nc("duration in seconds", "%1 s", decimal(sec, 0));
    const m = Math.floor(sec / 60);
    if (m < 60)
        return i18nc("duration in minutes", "%1 min", decimal(m, 0));
    const h = Math.floor(m / 60);
    const mm = m % 60;
    if (h < 48)
        return i18nc("duration in hours and minutes", "%1 h %2 min", decimal(h, 0), decimal(mm, 0));
    return i18nc("duration in days and hours", "%1 d %2 h", decimal(Math.floor(h / 24), 0), decimal(h % 24, 0));
}

function hourlyRange(day, index) {
    const start = day.bars[index].t;
    const end = day.bars[index + 1]?.t ?? day.end;
    return time(start) + " – " + time(end);
}

function time(timestamp) {
    return new Date(timestamp * 1000).toLocaleTimeString(Qt.locale(), Qml.Locale.ShortFormat);
}

// "nice" axis maximum for a value
function niceMax(v) {
    if (!(v > 0))
        return 1;
    const p = Math.pow(10, Math.floor(Math.log10(v)));
    const n = v / p;
    const step = n <= 1 ? 1 : n <= 2 ? 2 : n <= 2.5 ? 2.5 : n <= 5 ? 5 : 10;
    return step * p;
}

function isPrivate(ip) {
    return /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|fe80:|fd|fc)/i.test(ip || "");
}

function ipPort(ip, port) {
    return (ip && ip.indexOf(":") >= 0 ? "[" + ip + "]" : ip) + ":" + port;
}

// Largest value of an array, at least `init`. (Avoids spread syntax, which
// some Qt 6 QML compilers choke on in bindings.)
function maxOf(arr, init) {
    let m = init === undefined ? 0 : init;
    if (!arr)
        return m;
    for (let i = 0; i < arr.length; i++)
        if (arr[i] > m)
            m = arr[i];
    return m;
}
