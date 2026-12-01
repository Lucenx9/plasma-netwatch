// SPDX-License-Identifier: GPL-2.0-or-later
import QtTest
import "../../package/contents/ui/Fmt.js" as Fmt

TestCase {
    name: "Format"

    function test_unitBoundary_data() {
        return [
            { tag: "decimal below", value: 999499, units: "bytes", rate: "999 KB/s", shortRate: "999K", volume: "999 KB" },
            { tag: "decimal carry", value: 999500, units: "bytes", rate: "1.00 MB/s", shortRate: "1.0M", volume: "1 MB" },
            { tag: "binary carry", value: 1023.5 * 1024, units: "binary", rate: "1.00 MiB/s", shortRate: "1.0M", volume: "1 MiB" },
            { tag: "bits carry", value: 124960, units: "bits", rate: "1.00 Mbit/s", shortRate: "1.0M", volume: "125 KB" }
        ];
    }

    function test_unitBoundary(data) {
        const locale = Qt.locale("C");
        compare(Fmt.rate(data.value, data.units, locale), data.rate);
        compare(Fmt.short(data.value, data.units, locale), data.shortRate);
        compare(Fmt.bytes(data.value, data.units, locale), data.volume);
    }

    function test_localizedDecimals() {
        const locale = Qt.locale("it_IT");
        compare(Fmt.rate(2410000, "bytes", locale), "2,41 MB/s");
        compare(Fmt.short(2410000, "bytes", locale), "2,4M");
        compare(Fmt.bytes(2410000, "bytes", locale), "2,41 MB");
    }
}
