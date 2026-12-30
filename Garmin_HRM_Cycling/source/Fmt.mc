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
    const Z0 = StaminaWidgets.Z0;
    const Z1 = StaminaWidgets.Z1;
    const Z2 = StaminaWidgets.Z2;
    const Z3 = StaminaWidgets.Z3;
    const Z4 = StaminaWidgets.Z4;
    const Z5 = StaminaWidgets.Z5;

    function zoneColor(zone as Number) as Number {
        return StaminaWidgets.zoneColor(zone);
    }

    function lerp(c1 as Number, c2 as Number, f as Float) as Number {
        return HudPrimitives.lerpColor(c1, c2, f);
    }
}

module Fmt {
    function round(x as Numeric) as Number { return CoreFmt.round(x); }
    function elapsedMs(nowMs as Number, startMs as Number?) as Number { return CoreFmt.elapsedMs(nowMs, startMs); }
    function monotonicDeltaMs(nowMs as Number, prevMs as Number) as Number { return CoreFmt.elapsedMs(nowMs, prevMs); }
    function pulseSecondOn(nowMs as Number) as Boolean { return CoreFmt.pulseSecondOn(nowMs); }
    function thousands(n as Number) as String { return CoreFmt.thousands(n); }
    function timerHMS(ms as Number?) as String { return CoreFmt.timerHMS(ms); }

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
