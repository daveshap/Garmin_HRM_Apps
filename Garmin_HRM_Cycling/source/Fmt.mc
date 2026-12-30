import Toybox.Lang;
import Toybox.Math;

// High-contrast pure-black AMOLED palette calibrated for Forerunner 965 (454x454).
module Pal {
    const BG = 0x000000;
    const CARD_BG = 0x0B1018;
    const CARD_HI = 0x121B28;
    const CARD_BORDER = 0x263244;

    const INK = 0xF4F7FB;
    const DIM = 0xD2DCE8;
    const SUBTLE = 0x98A8BC;
    const TRACK = 0x1E2634;

    // External HRM connection state accents
    const HRM_OK = 0x19F08C;       // Packet-verified external strap active
    const HRM_OK_BG = 0x08291A;
    const HRM_SEARCH = 0xFFB830;   // Initial search or active reconnect sweep
    const HRM_SEARCH_BG = 0x2B1E06;
    const HRM_DROP = 0xFF384C;     // Disconnected / dropped alert banner
    const HRM_DROP_BG = 0x330A10;

    // Domain accents
    const CYAN = 0x00E5FF;         // Real hardware power meter & cycling primary
    const MINT = 0x5FD6A4;         // Speed & climb ascent
    const SKY = 0x7CB6FF;          // Elevation terrain & flat virtual estimate
    const GOLD = 0xFFC46B;         // Active ride timer & climb avg
    const AMBER = 0xFF9422;        // Drift / heat warning
    const CORAL = 0xFF5252;        // Redline / ceiling lock

    // Low-power AOD dimmed palette (~60% luminance, zero filled cards)
    const AOD_INK = 0xB0BCCB;
    const AOD_GREEN = 0x00A856;
    const AOD_AMBER = 0xB88200;
    const AOD_CYAN = 0x0099AD;
    const AOD_RED = 0xB82E3D;

    // Personal 5-Zone HR palette (high outdoor contrast on AMOLED black)
    const Z0 = 0x8A94A6;   // Below Zone 1
    const Z1 = 0xA6B4CC;   // Zone 1: Warm Up
    const Z2 = 0x2D96FF;   // Zone 2: Endurance
    const Z3 = 0x19E68C;   // Zone 3: Tempo / Aerobic
    const Z4 = 0xFF9422;   // Zone 4: Threshold
    const Z5 = 0xFF384C;   // Zone 5: Maximum

    function zoneColor(zone as Number) as Number {
        if (zone <= 0) { return Z0; }
        if (zone == 1) { return Z1; }
        if (zone == 2) { return Z2; }
        if (zone == 3) { return Z3; }
        if (zone == 4) { return Z4; }
        return Z5;
    }

    function lerp(c1 as Number, c2 as Number, f as Float) as Number {
        var r1 = (c1 >> 16) & 0xFF;
        var g1 = (c1 >> 8) & 0xFF;
        var b1 = c1 & 0xFF;
        var r = (r1 + (((c2 >> 16) & 0xFF) - r1) * f + 0.5f).toNumber();
        var g = (g1 + (((c2 >> 8) & 0xFF) - g1) * f + 0.5f).toNumber();
        var b = (b1 + ((c2 & 0xFF) - b1) * f + 0.5f).toNumber();
        return (r << 16) | (g << 8) | b;
    }
}

module Fmt {
    function round(x as Numeric) as Number {
        var f = x.toFloat();
        return (f < 0.0f) ? (f - 0.5f).toNumber() : (f + 0.5f).toNumber();
    }

    // Signed 32-bit wraparound-safe elapsed milliseconds between two System.getTimer() ticks.
    // Returns -1 when startMs is null (callers always check `startMs != null` before comparing).
    function elapsedMs(nowMs as Number, startMs as Number?) as Number {
        if (startMs == null) {
            return -1;
        }
        var diff32 = (nowMs.toLong() - (startMs as Number).toLong()) & 0xFFFFFFFFL;
        if (diff32 >= 0x80000000L) {
            return 0;
        }
        return diff32.toNumber();
    }

    function monotonicDeltaMs(nowMs as Number, prevMs as Number) as Number {
        return elapsedMs(nowMs, prevMs);
    }

    function pulseSecondOn(nowMs as Number) as Boolean {
        return (((nowMs.toLong() & 0xFFFFFFFFL) / 1000L) % 2L) == 0L;
    }

    // 12450 -> "12,450"
    function thousands(n as Number) as String {
        var neg = n < 0;
        var chars = (neg ? -n : n).format("%d").toCharArray();
        var len = chars.size();
        var out = "";
        for (var i = 0; i < len; i++) {
            if (i > 0 && (len - i) % 3 == 0) {
                out += ",";
            }
            out += chars[i];
        }
        return neg ? "-" + out : out;
    }

    // Elapsed timer in ms -> "42:18" (< 1h) or "1:14:09" (>= 1h).
    function timerHMS(ms as Number?) as String {
        if (ms == null || ms < 0) {
            return "0:00";
        }
        var totalSec = (ms / 1000).toNumber();
        var h = (totalSec / 3600).toNumber();
        var m = ((totalSec % 3600) / 60).toNumber();
        var s = totalSec % 60;
        if (h > 0) {
            return h.format("%d") + ":" + m.format("%02d") + ":" + s.format("%02d");
        }
        return m.format("%d") + ":" + s.format("%02d");
    }

    // Speed in m/s -> "18.6" (MPH or KPH). Clamps stationary GPS jitter (< 0.25 m/s) to "0.0".
    function speedValue(speedMps as Float?, isMetric as Boolean) as String {
        if (speedMps == null) {
            return "--";
        }
        var v = speedMps as Float;
        if (v < 0.25f) {
            return "0.0";
        }
        var u = isMetric ? (v * 3.6f) : (v * 2.2369363f);
        if (u >= 100.0f) {
            return round(u).format("%d");
        }
        return u.format("%.1f");
    }

    // Distance in meters -> "14.25" (< 100) or "102.4" (>= 100).
    function distance(meters as Float?, isMetric as Boolean) as String {
        if (meters == null || meters < 0.0f) {
            return "0.00";
        }
        var units = meters / (isMetric ? 1000.0f : 1609.344f);
        if (units >= 100.0f) {
            return units.format("%.1f");
        }
        return units.format("%.2f");
    }

    // Compact cumulative zone time -> "0:00", "18:20", "1h04m"
    function zoneTimeCompact(sec as Number) as String {
        if (sec <= 0) {
            return "0:00";
        }
        if (sec >= 3600) {
            var h = (sec / 3600).toNumber();
            var m = ((sec % 3600) / 60).toNumber();
            return h.format("%d") + "h" + m.format("%02d") + "m";
        }
        var mm = (sec / 60).toNumber();
        var ss = sec % 60;
        return mm.format("%d") + ":" + ss.format("%02d");
    }

    // Elevation in meters -> formatted whole feet or meters ("1,842" or "--").
    function elevation(meters as Float?, isMetricElev as Boolean) as String {
        if (meters == null) {
            return "--";
        }
        var val = isMetricElev ? round(meters) : round(meters * 3.28084f);
        return thousands(val);
    }

    // Total ascent/descent in meters -> whole feet or meters ("940" or "--").
    function ascentValue(meters as Number?, isMetricElev as Boolean) as String {
        if (meters == null || meters < 0) {
            return "--";
        }
        var val = isMetricElev ? meters : round(meters.toFloat() * 3.28084f);
        return thousands(val);
    }

    // Power watts formatter -> "-- W", "0 W", "245 W" (real meter), or "~215 W" (virtual physics)
    function wattsDisplay(watts as Number?, isEstimate as Boolean) as String {
        if (watts == null) {
            return "-- W";
        }
        var w = watts as Number;
        if (w <= 0) {
            return "0 W";
        }
        return (isEstimate ? "~" : "") + w.format("%d") + " W";
    }

    function wattsShort(watts as Number?, isEstimate as Boolean) as String {
        if (watts == null) {
            return "--";
        }
        var w = watts as Number;
        if (w <= 0) {
            return "0";
        }
        return (isEstimate ? "~" : "") + w.format("%d");
    }

    function weightCompact(kg as Number, isMetric as Boolean) as String {
        if (isMetric) {
            return kg.format("%d") + " KG";
        }
        return round(kg.toFloat() * 2.20462f).format("%d") + " LB";
    }
}
