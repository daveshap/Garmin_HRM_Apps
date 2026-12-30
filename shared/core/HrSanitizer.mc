import Toybox.Lang;

// Canonical v2 Symmetric BLE 0x2A37 System Heart-Rate Spike & Dropout Sanitizer (ENG-008).
// Shared across all 5 HRM apps so isolated 1-2s static spikes (e.g., 77 -> 136 BPM) and sudden
// electrode-lift dropouts never pollute live display, HR zones, max HR, or FIT curves:
//  - 700 ms deduplication prevents 2-Hz dual callbacks (`onSensorEvent` + `onSecondTimer`)
//    from double-counting rejection ticks.
//  - Symmetric upward (4 consistent ticks within <= 14 BPM) and downward (2 consistent ticks
//    within <= 12 BPM) step-change validation rejects erratic multi-tick static bursts too.
//  - Explicit 5-second grace window on startup, resume, and HRM reconnect so genuine HR jumps
//    latch immediately without lag.
class HrSanitizer {
    public static const HR_MIN_BPM = 28;
    public static const HR_MAX_BPM = 230;
    public static const DEDUPE_MS = 700;
    public static const PREV_FRESH_MS = 6000;
    public static const DEFAULT_GRACE_MS = 5000;

    private var mSystemHr as Number? = null;
    private var mLastAcceptedMs as Number? = null;
    private var mLastAttemptMs as Number? = null;
    private var mGraceUntilMs as Number? = null;

    private var mUpRejectCount as Number = 0;
    private var mPendingUpHr as Number? = null;
    private var mDownRejectCount as Number = 0;
    private var mPendingDownHr as Number? = null;

    public function initialize() {
        reset();
    }

    public function reset() as Void {
        mSystemHr = null;
        mLastAcceptedMs = null;
        mLastAttemptMs = null;
        mGraceUntilMs = null;
        mUpRejectCount = 0;
        mPendingUpHr = null;
        mDownRejectCount = 0;
        mPendingDownHr = null;
    }

    // Arm a grace window (default 5000 ms) on app start, workout resume, or HRM reconnect.
    public function armGrace(nowMs as Number, durationMs as Number) as Void {
        mGraceUntilMs = nowMs + durationMs;
        mUpRejectCount = 0;
        mPendingUpHr = null;
        mDownRejectCount = 0;
        mPendingDownHr = null;
    }

    // Direct seed helper for deterministic unit tests.
    public function seedForTest(hr as Number?, sampleAtMs as Number?) as Void {
        mSystemHr = hr;
        mLastAcceptedMs = sampleAtMs;
        mLastAttemptMs = sampleAtMs;
        mGraceUntilMs = null;
        mUpRejectCount = 0;
        mPendingUpHr = null;
        mDownRejectCount = 0;
        mPendingDownHr = null;
    }

    // Sanitize one raw system HR observation (from `Activity.Info.currentHeartRate` or `Sensor.Info.heartRate`).
    // Returns true if accepted as the live sanitized HR, false if rejected as a spike/dropout glitch.
    public function accept(rawHr as Number, nowMs as Number) as Boolean {
        if (rawHr < HR_MIN_BPM || rawHr > HR_MAX_BPM) {
            return false;
        }
        var inGrace = (mGraceUntilMs != null)
            && (CoreFmt.elapsedMs(mGraceUntilMs as Number, nowMs) > 0)
            && (CoreFmt.elapsedMs(mGraceUntilMs as Number, nowMs) <= 6000);
        var freshPrev = (mSystemHr != null && mLastAcceptedMs != null
            && CoreFmt.elapsedMs(nowMs, mLastAcceptedMs) <= PREV_FRESH_MS);
        var isNewTick = (mLastAttemptMs == null || CoreFmt.elapsedMs(nowMs, mLastAttemptMs) >= DEDUPE_MS);

        if (!inGrace && freshPrev) {
            var prev = mSystemHr as Number;
            // Upward static glitch: > +22 BPM AND > 1.32x previous (require 4 mutually consistent ticks)
            if (rawHr > prev + 22 && (rawHr.toFloat() > prev.toFloat() * 1.32f)) {
                if (isNewTick) {
                    if (mPendingUpHr != null && (rawHr - (mPendingUpHr as Number)).abs() <= 14) {
                        mUpRejectCount += 1;
                    } else {
                        mUpRejectCount = 1;
                    }
                    mPendingUpHr = rawHr;
                    mLastAttemptMs = nowMs;
                }
                if (mUpRejectCount < 4) {
                    return false;
                }
            // Downward electrode-lift dropout: < -25 BPM AND < 0.72x previous (require 2 mutually consistent ticks)
            } else if (rawHr < prev - 25 && (rawHr.toFloat() < prev.toFloat() * 0.72f)) {
                if (isNewTick) {
                    if (mPendingDownHr != null && (rawHr - (mPendingDownHr as Number)).abs() <= 12) {
                        mDownRejectCount += 1;
                    } else {
                        mDownRejectCount = 1;
                    }
                    mPendingDownHr = rawHr;
                    mLastAttemptMs = nowMs;
                }
                if (mDownRejectCount < 2) {
                    return false;
                }
            }
        }

        mUpRejectCount = 0;
        mPendingUpHr = null;
        mDownRejectCount = 0;
        mPendingDownHr = null;
        mLastAttemptMs = nowMs;
        mSystemHr = rawHr;
        mLastAcceptedMs = nowMs;
        return true;
    }

    // Returns sanitized HR if updated within `maxAgeMs` (e.g. 1800ms for HrmManager fresh-stream feed,
    // or 6000ms for UI/effectiveHeartRate display), otherwise null (prevents stale timestamp laundering!).
    public function freshHr(nowMs as Number, maxAgeMs as Number) as Number? {
        if (mSystemHr != null && mLastAcceptedMs != null
            && CoreFmt.elapsedMs(nowMs, mLastAcceptedMs) <= maxAgeMs) {
            return mSystemHr;
        }
        return null;
    }

    public function lastAcceptedMs() as Number? {
        return mLastAcceptedMs;
    }

    // Expire stored HR cleanly if older than `maxAgeMs`.
    public function expireIfStale(nowMs as Number, maxAgeMs as Number) as Void {
        if (mLastAcceptedMs == null || CoreFmt.elapsedMs(nowMs, mLastAcceptedMs) > maxAgeMs) {
            mSystemHr = null;
        }
    }
}
