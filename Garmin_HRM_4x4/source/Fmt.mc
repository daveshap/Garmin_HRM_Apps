import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;

// High-contrast AMOLED Interval Cockpit palette for Forerunner 965 (454x454).
module Pal {
    const BG        = 0x000000;
    const CARD      = 0x0C131B;
    const CARD_HI   = 0x152230;
    const HAIRLINE  = 0x2A3B4E;

    const INK       = 0xF1EBDF; // Primary warm white
    const SUB       = 0xE2DDD4; // Secondary bright off-white
    const LABEL     = 0xACA69D; // Field labels (high contrast on AMOLED)
    const MUTED     = 0x707B88; // Subtle dividers / inactive dots

    // Interval & physiological state colors
    const ZONE_OK   = 0x19F08C; // In 85-95% work zone / HRM+GPS locked / Calibrated
    const REST_CYAN = 0x2EC4FF; // Active 3:00 recovery (>= 70%) / Descent / Elevation
    const WARN_AMB  = 0xFFB627; // Ramp-up / Too Low (Push / Jog) / Waiting / Paused
    const HIGH_RED  = 0xFF3B3B; // Too High (> 95% Ease) / Disconnected / Failed
    const HR_CORAL  = 0xFF5468; // Heart rate trace
    const BAND_FILL = 0x103326; // Subtle 85-95% target band shading behind HR chart
    const ELEV_FILL = 0x112B38; // Subtle elevation profile fill

    // Dedicated ~60% luminance stationary Always-On Display (AOD) burn-in-safe palette
    const AOD_INK   = 0x9E9A92;
    const AOD_SUB   = 0x6E7680;
    const AOD_GREEN = 0x149E6B;
    const AOD_CYAN  = 0x1E82AA;
    const AOD_AMBER = 0xB37E1B;
    const AOD_RED   = 0xB53030;
}

module Fmt {
    // Wraparound-safe zero-alloc elapsed milliseconds from `startMs` to `nowMs`.
    function elapsedMs(nowMs as Number, startMs as Number?) as Number {
        return CoreFmt.elapsedMs(nowMs, startMs);
    }

    function round(x as Float or Double) as Number {
        return CoreFmt.round(x);
    }

    function ceilInt(x as Float) as Number {
        return CoreFmt.ceilInt(x);
    }

    function floorInt(x as Float) as Number {
        return CoreFmt.floorInt(x);
    }

    function clampFloat(x as Float, lo as Float, hi as Float) as Float {
        return CoreFmt.clampFloat(x, lo, hi);
    }

    function clampInt(x as Number, lo as Number, hi as Number) as Number {
        return CoreFmt.clampInt(x, lo, hi);
    }

    function timerMS(totalSec as Number) as String {
        return CoreFmt.timerMS(totalSec);
    }

    // Pace in min/mi from meters/sec (`--:--` when stationary, NaN, or GPS teleport spike < 2:00/mi)
    function paceMinPerMile(speedMps as Float?) as String {
        if (speedMps == null) {
            return "--:--";
        }
        var spd = speedMps as Float;
        if (!(spd >= 0.45f) || spd > 13.4f) {
            return "--:--";
        }
        var secPerMi = round(1609.344f / spd);
        if (secPerMi < 120 || secPerMi > 1800) {
            return "--:--";
        }
        var mins = secPerMi / 60;
        var secs = secPerMi % 60;
        return mins.toString() + ":" + secs.format("%02d");
    }

    // Distance in miles from meters (NaN-safe, e.g. "2.14")
    function milesStr(distMeters as Float?) as String {
        if (distMeters == null) {
            return "0.00";
        }
        var dm = distMeters as Float;
        if (!(dm >= 0.0f)) {
            return "0.00";
        }
        var mi = dm / 1609.344f;
        return mi.format("%.2f");
    }

    function signedGradeStr(gradePct as Float?) as String {
        if (gradePct == null) {
            return "--%";
        }
        var g = round(gradePct as Float);
        if (g > 0) {
            return "+" + g.toString() + "%";
        }
        return g.toString() + "%";
    }
}
