import Toybox.Lang;

// Zero-allocation shared formatting & wrap-safe 32-bit timer utilities for all 5 HRM apps.
// `System.getTimer()` returns a signed 32-bit `Number` that wraps negative after 24.85 days of
// watch uptime. Subtracting two 32-bit signed Numbers in Monkey C wraps cleanly in two's complement
// with ZERO 64-bit `Long` heap boxing (ENG-019).
module CoreFmt {
    const ELAPSED_UNSET = 2147483647;

    // Wraparound-safe elapsed milliseconds from `startMs` to `nowMs`.
    // Returns `2147483647` when `startMs == null` so `< TIMEOUT` checks NEVER falsely match unset timers.
    function elapsedMs(nowMs as Number, startMs as Number?) as Number {
        if (startMs == null) {
            return ELAPSED_UNSET;
        }
        var d = nowMs - (startMs as Number);
        return (d < 0) ? 0 : d;
    }

    function monotonicDeltaMs(nowMs as Number, prevMs as Number) as Number {
        return elapsedMs(nowMs, prevMs);
    }

    // Zero-allocation 1-Hz alternating pulse flag safe across negative 32-bit uptime.
    function pulseSecondOn(nowMs as Number) as Boolean {
        return (((nowMs & 0x7FFFFFFF) / 1000) % 2) == 0;
    }

    function round(x as Numeric) as Number {
        var f = x.toFloat();
        return (f < 0.0f) ? (f - 0.5f).toNumber() : (f + 0.5f).toNumber();
    }

    function ceilInt(x as Float) as Number {
        var n = x.toNumber();
        if (x > n.toFloat()) {
            return n + 1;
        }
        return n;
    }

    function floorInt(x as Float) as Number {
        var n = x.toNumber();
        if (x < n.toFloat()) {
            return n - 1;
        }
        return n;
    }

    function clampFloat(x as Float, lo as Float, hi as Float) as Float {
        if (x < lo) { return lo; }
        if (x > hi) { return hi; }
        return x;
    }

    function clampInt(x as Number, lo as Number, hi as Number) as Number {
        if (x < lo) { return lo; }
        if (x > hi) { return hi; }
        return x;
    }

    // Seconds -> "4:00" (< 1h) or "1:04:12" (>= 1h)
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

    // Milliseconds -> "42:18" (< 1h) or "1:14:09" (>= 1h)
    function timerHMS(ms as Number?) as String {
        if (ms == null || (ms as Number) < 0) {
            return "0:00";
        }
        return timerMS(((ms as Number) / 1000).toNumber());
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
        return neg ? ("-" + out) : out;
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
