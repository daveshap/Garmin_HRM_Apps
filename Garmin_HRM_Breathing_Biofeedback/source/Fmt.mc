import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;

// High-contrast AMOLED Biofeedback palette for Forerunner 965 (454x454).
// Pure-black background with bright off-white labels and vivid physiological phase colors.
module Pal {
    const BG       = 0x000000;
    const CARD     = 0x0C131B;
    const CARD_HI  = 0x13202E;
    const HAIRLINE = 0x28384A;

    const INK      = 0xF1EBDF; // Primary warm white
    const SUB      = 0xE2DDD4; // Secondary bright off-white
    const LABEL    = 0xABA59C; // Field titles (high contrast on AMOLED)
    const MUTED    = 0x707A86; // Inactive ticks / subtle dividers

    // Breathing phase & physiological biofeedback accents
    const INHALE   = 0x2EC4FF; // Electric cyan — lung expansion / sympathetic lift
    const HOLD     = 0xFFB627; // Warm amber gold — breath retention / CO2 tolerance
    const EXHALE   = 0x1EE39A; // Vagal emerald-teal — parasympathetic braking
    const POWER_IN = 0x4CE0FF; // High-intensity resistive IMST inhale
    const REST     = 0x7CA5C8; // Calm slate-blue IMST recovery interval

    // HRM 600 & Cardiorespiratory waveforms
    const HRM_OK   = 0x19F08C; // Verified external HRM 600 lock
    const HRM_WARN = 0xFFB627; // Searching / Reconnecting
    const HRM_DROP = 0xFF3B3B; // Disconnected / Gate locked
    const HR_WAVE  = 0xFF5468; // Coral-crimson instantaneous ECG trace
    const COH_HI   = 0x3BE8B0; // High resonance coherence (>= 70%)
    const COH_MID  = 0x2EC4FF; // Moderate coherence (40..69%)
    const COH_LOW  = 0xFFB627; // Building coherence (< 40%)
}

module Fmt {
    // Wraparound-safe elapsed milliseconds from `startMs` to `nowMs`.
    // `System.getTimer()` is a signed 32-bit integer that wraps negative after 24.85 days of watch uptime!
    // Never compare timestamps with `< 0` or `-1`; store `Number? = null` and use `elapsedMs`.
    function elapsedMs(nowMs as Number, startMs as Number?) as Number {
        if (startMs == null) {
            return 2147483647;
        }
        var diff64 = (nowMs.toLong() - (startMs as Number).toLong()) & 0xFFFFFFFFL;
        if (diff64 >= 0x80000000L) {
            return 0;
        }
        return diff64.toNumber();
    }

    function pulseSecondOn(nowMs as Number) as Boolean {
        var posMs = nowMs & 0x7FFFFFFF;
        return ((posMs / 1000) % 2) == 0;
    }

    function round(x as Float or Double) as Number {
        return (x >= 0.0) ? (x + 0.5).toNumber() : (x - 0.5).toNumber();
    }

    function clampFloat(x as Float, lo as Float, hi as Float) as Float {
        if (x < lo) { return lo; }
        if (x > hi) { return hi; }
        return x;
    }

    function timerMS(totalSec as Number) as String {
        var s = (totalSec < 0) ? 0 : totalSec;
        var hrs = s / 3600;
        var mins = (s % 3600) / 60;
        var secs = s % 60;
        if (hrs > 0) {
            return hrs.toString() + ":" + mins.format("%02d") + ":" + secs.format("%02d");
        }
        return mins.toString() + ":" + secs.format("%02d");
    }

    // Smooth 1-decimal phase countdown ("3.8") for 15 Hz high-power view, or integer ("4") when >= 10s
    function phaseCountdown(remMs as Number, showTenths as Boolean) as String {
        var clamped = (remMs < 0) ? 0 : remMs;
        if (!showTenths || clamped >= 10000) {
            var wholeSec = ((clamped + 999) / 1000).toNumber();
            if (wholeSec <= 0) { wholeSec = 1; }
            return wholeSec.toString();
        }
        var tenths = ((clamped + 50) / 100).toNumber();
        var s = tenths / 10;
        var t = tenths % 10;
        return s.toString() + "." + t.toString();
    }

    // Formats rateX10 (e.g., 55 -> "5.5", 60 -> "6.0")
    function rateX10Str(rateX10 as Number) as String {
        var whole = rateX10 / 10;
        var frac = (rateX10 < 0 ? -rateX10 : rateX10) % 10;
        return whole.toString() + "." + frac.toString();
    }

    function signedIntStr(val as Number?) as String {
        if (val == null) {
            return "--";
        }
        var v = val as Number;
        if (v > 0) {
            return "+" + v.toString();
        }
        return v.toString();
    }
}
