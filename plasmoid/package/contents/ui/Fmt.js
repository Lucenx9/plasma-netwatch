// SPDX-License-Identifier: GPL-2.0-or-later
.pragma library

// units: "bytes" (KB/s, decimal), "binary" (KiB/s), "bits" (kbit/s)

function _scale(units) {
    if (units === "binary")
        return { base: 1024, mul: 1, names: ["B", "KiB", "MiB", "GiB", "TiB"] };
    if (units === "bits")
        return { base: 1000, mul: 8, names: ["bit", "kbit", "Mbit", "Gbit", "Tbit"] };
    return { base: 1000, mul: 1, names: ["B", "KB", "MB", "GB", "TB"] };
}

function _num(v) {
    if (v < 10)
        return v.toFixed(v < 1 && v > 0 ? 1 : (v >= 1 ? 2 : 0)).replace(/\.00$/, "");
    if (v < 100)
        return v.toFixed(1);
    return Math.round(v).toString();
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
function rate(bytesPerSec, units) {
    if (bytesPerSec === undefined || bytesPerSec === null || isNaN(bytesPerSec))
        return "—";
    const s = _scale(units);
    const amount = _displayAmount(bytesPerSec * s.mul / s.base, s, 1);
    const v = amount.value, i = amount.index;
    let txt;
    if (i === 1)
        txt = v < 10 ? v.toFixed(1) : Math.round(v).toString();
    else
        txt = v < 10 ? v.toFixed(2) : v < 100 ? v.toFixed(1) : Math.round(v).toString();
    return txt + " " + s.names[i] + "/s";
}

// Both values are numeric labels produced by rate() or bytes().
function directionPair(received, sent, dlColor, ulColor) {
    return "<font color='" + dlColor + "'>↓</font> " + received
        + " · <font color='" + ulColor + "'>↑</font> " + sent;
}

// Short rate for the panel, e.g. "2.4M", "318K"
function short(bytesPerSec, units) {
    if (bytesPerSec === undefined || bytesPerSec === null || isNaN(bytesPerSec))
        return "—";
    const s = _scale(units);
    const amount = _displayAmount(bytesPerSec * s.mul / s.base, s, 1);
    const v = amount.value;
    const txt = v < 10 && amount.index > 1 ? v.toFixed(1) : Math.round(v).toString();
    return txt + ["K", "M", "G", "T"][amount.index - 1];
}

// Amount of data, e.g. "6.3 GB", "712 MB". Bits mode still shows bytes:
// transferred volume is conventionally given in bytes.
function bytes(n, units) {
    if (n === undefined || n === null || isNaN(n))
        return "—";
    const s = _scale(units === "binary" ? "binary" : "bytes");
    const amount = _displayAmount(n, s, 0);
    const v = amount.value, i = amount.index;
    if (i === 0)
        return Math.round(v) + " " + s.names[0];
    return _num(v) + " " + s.names[i];
}

// "12 min", "1 h 02 min", "8 s"
function duration(sec) {
    sec = Math.max(0, Math.round(sec));
    if (sec < 60)
        return sec + " s";
    const m = Math.floor(sec / 60);
    if (m < 60)
        return m + " min";
    const h = Math.floor(m / 60);
    const mm = m % 60;
    if (h < 48)
        return h + " h " + (mm < 10 ? "0" : "") + mm + " min";
    return Math.floor(h / 24) + " d " + (h % 24) + " h";
}

// "40 s ago", "3 min ago"
function ago(sec) {
    return duration(sec) + " ago";
}

function hourlyRange(day, index) {
    const start = day.bars[index].t;
    const end = day.bars[index + 1]?.t ?? day.end;
    return Qt.formatTime(new Date(start * 1000), "HH:mm") + " – "
        + Qt.formatTime(new Date(end * 1000), "HH:mm");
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
