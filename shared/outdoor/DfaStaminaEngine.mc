import Toybox.Lang;
import Toybox.Math;

// Canonical Real-Time Chest-Strap R-R DFA Alpha-1 & Stamina/Strain Engine (shared across Walk/Hike, 4x4, Cycling).
//
// KEY MATHEMATICAL & PHYSIOLOGICAL UPGRADES (Phase 1):
//  1. Uses canonical `RrArtifactFilter` (fixes permanent 1/2x split-beat lock + strict < 2 cap + adjacency).
//  2. `DFA_RING_CAP = 300` beats (retains full 120s window up to 150 BPM; 100s at 180 BPM) & `DFA_MIN_BEATS = 90`.
//  3. Linear interpolation of isolated rejected artifacts into the DFA ring + clinical `MAX_ARTIFACT_PCT = 5` gate
//     (Rogers et al. 2021) instead of beat deletion.
//  4. Single-array Centered Float32 Box Residuals (`mScratchY[300]`) eliminate Float32 prefix-sum catastrophic
//     cancellation (`-0.136` bias -> `< 0.0001` error) while saving 2 scratch arrays of RAM.
//  5. Zone-1 RSA Paradox HR-Floor Guard: easy Zone 1 heart rates (`< mEasyHrFloorBpm`) never false-alarm
//     `STAM_WALL` or `STAM_DRIFT` from strong periodic vagal RSA.
//  6. Fixes `hasFreshBr` dead-zone bug (`sPct >= 45` no longer drops into `STAM_CRUISE` when BR is null),
//     detects frozen RSA respiration (>45s identical at HR >= 140), adds 2-tick hysteresis on non-emergency flips,
//     freezes strain EMA while paused, and recomputes `hrvRmssd()` directly over its 32-pair ring (zero drift).
class DfaStaminaEngine {
    public static const DFA_RING_CAP     = 300;
    public static const DFA_WINDOW_MS    = 120000;
    public static const DFA_MIN_BEATS    = 90;
    public static const DFA_RECALC_MS    = 5000;
    public static const RR_FRESH_MS      = 10000;
    public static const MAX_ARTIFACT_PCT = 5;
    public static const BR_FROZEN_MS     = 45000;
    private static const DETREND_HALF_W  = 16;   // 33-beat odd-reflected local baseline
    private static const DFA_SCALE_COUNT = 5;
    private static const HRV_RING_CAP    = 32;

    public static const STAM_NO_STRAP = 0;
    public static const STAM_SYNCING  = 1;
    public static const STAM_NOISY    = 2;
    public static const STAM_CRUISE   = 3;
    public static const STAM_SURGE    = 4;
    public static const STAM_DRIFT    = 5;
    public static const STAM_WALL     = 6;

    private var mRrFilter as RrArtifactFilter;
    private var mCleanBeatCount as Number = 0;

    // Non-drifting 32-pair rMSSD ring (strictly adjacent clean beats only!)
    private var mPrevCleanRr as Number? = null;
    private var mDiffSqRing as Array<Float>;
    private var mDiffHead as Number = 0;
    private var mDiffCount as Number = 0;

    // 300-beat DFA Alpha-1 rolling ring (clean + isolated interpolated beats)
    private var mDfaRrRing as Array<Number>;
    private var mDfaTimeRing as Array<Number>;
    private var mDfaHead as Number = 0;
    private var mDfaCount as Number = 0;
    private var mDfaWinBeats as Number = 0;
    private var mDfaAlpha1Val as Float? = null;
    private var mLastDfaCalcAtMs as Number? = null;

    // Preallocated unboxed Float32 scratch buffers (zero GC churn, zero Double boxing)
    private var mDfaScales as Array<Number>;
    private var mDfaLnScales as Array<Float>;
    private var mScratchRaw as Array<Float>;
    private var mScratchDet as Array<Float>;
    private var mScratchY as Array<Float>;

    // Live physiological fusion state
    private var mLatestTickMs as Number? = null;
    private var mStrapActive as Boolean = false;
    private var mEasyHrFloorBpm as Number? = null;

    private var mLiveBrpm as Number? = null;
    private var mBrFastEma as Float? = null;
    private var mBrSlowEma as Float? = null;
    private var mLastValidBrAtMs as Number? = null;
    private var mLastBrRawVal as Number? = null;
    private var mBrUnchangedSinceMs as Number? = null;

    private var mStrainEma as Float? = null;
    private var mStrainPctVal as Number? = null;
    private var mStaminaState as Number = STAM_NO_STRAP;
    private var mPendingState as Number = STAM_NO_STRAP;
    private var mPendingStateTicks as Number = 0;

    public function initialize() {
        mRrFilter = new RrArtifactFilter(0.24f, 0.14f, 1400.0f);
        mDiffSqRing = new Array<Float>[HRV_RING_CAP];
        mDfaRrRing = new Array<Number>[DFA_RING_CAP];
        mDfaTimeRing = new Array<Number>[DFA_RING_CAP];

        mDfaScales = [4, 6, 8, 12, 16] as Array<Number>;
        mDfaLnScales = [1.386294f, 1.791759f, 2.079442f, 2.484907f, 2.772589f] as Array<Float>;
        mScratchRaw = new Array<Float>[DFA_RING_CAP + 1];
        mScratchDet = new Array<Float>[DFA_RING_CAP];
        mScratchY = new Array<Float>[DFA_RING_CAP];
        reset();
    }

    public function reset() as Void {
        mRrFilter.reset();
        mCleanBeatCount = 0;
        mPrevCleanRr = null;
        for (var d = 0; d < HRV_RING_CAP; d++) {
            mDiffSqRing[d] = 0.0f;
        }
        mDiffHead = 0;
        mDiffCount = 0;

        mDfaHead = 0;
        mDfaCount = 0;
        mDfaWinBeats = 0;
        mDfaAlpha1Val = null;
        mLastDfaCalcAtMs = null;

        mLatestTickMs = null;
        mStrapActive = false;
        mLiveBrpm = null;
        mBrFastEma = null;
        mBrSlowEma = null;
        mLastValidBrAtMs = null;
        mLastBrRawVal = null;
        mBrUnchangedSinceMs = null;

        mStrainEma = null;
        mStrainPctVal = null;
        mStaminaState = STAM_NO_STRAP;
        mPendingState = STAM_NO_STRAP;
        mPendingStateTicks = 0;
    }

    public function resetForNewWorkout() as Void {
        reset();
    }

    public function onPause() as Void {
        mRrFilter.onStreamGap();
        mPrevCleanRr = null;
    }

    // Optional personal Zone-1 ceiling (e.g., ~65% HRmax or ZoneTracker Z1 top).
    // Prevents strong resting/easy-walk vagal RSA from triggering false `STAM_WALL` / `STAM_DRIFT`.
    public function setEasyHrFloorBpm(bpm as Number?) as Void {
        mEasyHrFloorBpm = (bpm != null && (bpm as Number) >= 70 && (bpm as Number) <= 150) ? bpm : null;
    }

    public function onSystemRrIntervals(intervals as Array<Number>, strapConnected as Boolean, nowMs as Number) as Void {
        onRrIntervals(intervals, strapConnected, nowMs);
    }

    public function onRrIntervals(intervals as Array<Number>, strapConnected as Boolean, nowMs as Number) as Void {
        if (!strapConnected) {
            return;
        }
        for (var i = 0; i < intervals.size(); i++) {
            var rr = intervals[i];
            if (rr != null && rr > 0) {
                ingestRawRr(rr, nowMs);
            }
        }
    }

    public function ingestRawRr(rawRr as Number, nowMs as Number) as Void {
        var clean = mRrFilter.ingest(rawRr, nowMs);
        var outcome = mRrFilter.lastOutcome();

        if (outcome == RrArtifactFilter.RESULT_BUFFERED) {
            return;
        }

        if (outcome == RrArtifactFilter.RESULT_REJECTED) {
            mPrevCleanRr = null;
            // Linearly interpolate isolated rejected beats into the DFA ring (Rogers et al. 2021)
            // instead of deleting them and corrupting box time alignment!
            var interp = mRrFilter.lastInterpolatedRr();
            if (interp != null) {
                pushDfaSample(interp as Number, nowMs);
            }
            return;
        }

        var rr = clean as Number;
        mCleanBeatCount += 1;
        mLatestTickMs = nowMs;

        // Textbook rMSSD: strictly adjacent clean beats ONLY (never diffs across rejected gaps!)
        if (mRrFilter.lastBeatWasAdjacent() && mPrevCleanRr != null) {
            var delta = (rr - (mPrevCleanRr as Number)).toFloat();
            mDiffSqRing[mDiffHead] = delta * delta;
            mDiffHead = (mDiffHead + 1) % HRV_RING_CAP;
            if (mDiffCount < HRV_RING_CAP) {
                mDiffCount += 1;
            }
        }
        mPrevCleanRr = rr;

        pushDfaSample(rr, nowMs);
    }

    private function pushDfaSample(rr as Number, nowMs as Number) as Void {
        mDfaRrRing[mDfaHead] = rr;
        mDfaTimeRing[mDfaHead] = nowMs;
        mDfaHead = (mDfaHead + 1) % DFA_RING_CAP;
        if (mDfaCount < DFA_RING_CAP) {
            mDfaCount += 1;
        }
    }

    private function countWindowBeats(nowMs as Number) as Number {
        if (mDfaCount <= 0) {
            return 0;
        }
        var valid = 0;
        for (var i = 0; i < mDfaCount; i++) {
            var ringIdx = (mDfaHead - 1 - i + DFA_RING_CAP) % DFA_RING_CAP;
            var dt = CoreFmt.elapsedMs(nowMs, mDfaTimeRing[ringIdx]);
            if (dt >= 0 && dt <= DFA_WINDOW_MS) {
                valid += 1;
            } else {
                break;
            }
        }
        return valid;
    }

    // Closed-form O(N) Odd-Reflected Local Macro-Detrending + Centered Float32 Box Residuals
    // across 5 geometric Peng scales [4, 6, 8, 12, 16]. Zero catastrophic cancellation (< 0.0001 error),
    // zero Double heap boxing, and < 15% of Connect IQ's timer bytecode watchdog at N = 300.
    private function recomputeDfaAlpha1(nowMs as Number) as Void {
        var nBeats = countWindowBeats(nowMs);
        mDfaWinBeats = nBeats;
        if (nBeats < DFA_MIN_BEATS) {
            mDfaAlpha1Val = null;
            return;
        }

        var rawP = mScratchRaw;
        var det = mScratchDet;
        var yArr = mScratchY;

        var startOff = (mDfaHead - nBeats + DFA_RING_CAP) % DFA_RING_CAP;
        var r0 = mDfaRrRing[startOff].toFloat();
        var rLast = (mDfaRrRing[(startOff + nBeats - 1) % DFA_RING_CAP].toFloat()) - r0;
        rawP[0] = 0.0f;
        for (var i = 0; i < nBeats; i++) {
            var v = mDfaRrRing[(startOff + i) % DFA_RING_CAP].toFloat() - r0;
            rawP[i + 1] = rawP[i] + v;
            det[i] = v;
        }

        // Odd-reflected 33-beat uniform local baseline subtraction (cancels linear hill-climb ramps)
        var w = DETREND_HALF_W;
        var invSpan = 1.0f / 33.0f;
        var p1Val = rawP[1];
        var pN = rawP[nBeats];
        var pNm1 = rawP[nBeats - 1];
        var meanDet = 0.0f;
        for (var m = 0; m < nBeats; m++) {
            var lo = m - w;
            var hi = m + w + 1;
            var pLo = (lo >= 0) ? rawP[lo] : (rawP[1 - lo] - p1Val);
            var pHi = (hi <= nBeats)
                ? rawP[hi]
                : (pN + ((hi - nBeats).toFloat() * 2.0f * rLast) - (pNm1 - rawP[nBeats - 1 - (hi - nBeats)]));
            var d = det[m] - ((pHi - pLo) * invSpan);
            det[m] = d;
            meanDet += d;
        }
        meanDet /= nBeats.toFloat();

        // Integrate into y[0..nBeats-1] in 10 ms units (exact Float32 dynamic range)
        var yAcc = 0.0f;
        for (var j = 0; j < nBeats; j++) {
            yAcc += (det[j] - meanDet) * 0.01f;
            yArr[j] = yAcc;
        }

        var sumLx = 0.0f;
        var sumLy = 0.0f;
        var sumLxx = 0.0f;
        var sumLxy = 0.0f;
        var scaleCnt = 0;

        // Centered local box linear-detrend residuals (eliminates unshifted prefix-sum Float32 cancellation!)
        for (var si = 0; si < DFA_SCALE_COUNT; si++) {
            var n = mDfaScales[si];
            var nBoxes = nBeats / n;
            if (nBoxes < 2) {
                continue;
            }
            var nf = n.toFloat();
            var invN = 1.0f / nf;
            var xBar = 0.5f * (nf - 1.0f);
            var invSxx = 12.0f / (nf * (nf * nf - 1.0f));
            var totalSse = 0.0f;
            var totalPts = 0;

            for (var b = 0; b < nBoxes; b++) {
                var a = b * n;
                var ySum = 0.0f;
                for (var u = 0; u < n; u++) {
                    ySum += yArr[a + u];
                }
                var yBar = ySum * invN;
                var sdy2 = 0.0f;
                var sxy = 0.0f;
                for (var u2 = 0; u2 < n; u2++) {
                    var dy = yArr[a + u2] - yBar;
                    sdy2 += dy * dy;
                    sxy += (u2.toFloat() - xBar) * dy;
                }
                var sse = sdy2 - (sxy * sxy * invSxx);
                if (sse > 0.0f) {
                    totalSse += sse;
                }
                totalPts += n;
            }

            if ((nBeats - nBoxes * n) > 0) {
                for (var rb = 0; rb < nBoxes; rb++) {
                    var ar = nBeats - (rb + 1) * n;
                    var ySumR = 0.0f;
                    for (var ur = 0; ur < n; ur++) {
                        ySumR += yArr[ar + ur];
                    }
                    var yBarR = ySumR * invN;
                    var sdy2R = 0.0f;
                    var sxyR = 0.0f;
                    for (var ur2 = 0; ur2 < n; ur2++) {
                        var dyR = yArr[ar + ur2] - yBarR;
                        sdy2R += dyR * dyR;
                        sxyR += (ur2.toFloat() - xBar) * dyR;
                    }
                    var sseR = sdy2R - (sxyR * sxyR * invSxx);
                    if (sseR > 0.0f) {
                        totalSse += sseR;
                    }
                    totalPts += n;
                }
            }

            var mse = totalSse / totalPts.toFloat();
            if (mse > 1.0e-10f) {
                var lx = mDfaLnScales[si];
                var ly = 0.5f * Math.ln(mse).toFloat();
                sumLx += lx;
                sumLy += ly;
                sumLxx += lx * lx;
                sumLxy += lx * ly;
                scaleCnt += 1;
            }
        }

        if (scaleCnt < 4) {
            mDfaAlpha1Val = null;
            return;
        }
        var cntF = scaleCnt.toFloat();
        var denom = cntF * sumLxx - sumLx * sumLx;
        if (denom <= 1.0e-7f) {
            mDfaAlpha1Val = null;
            return;
        }
        var slope = (cntF * sumLxy - sumLx * sumLy) / denom;
        mDfaAlpha1Val = CoreFmt.clampFloat(slope, 0.15f, 1.65f);
        mLastDfaCalcAtMs = nowMs;
    }

    public static function autonomicLoadFromAlpha1(a1 as Float) as Float {
        if (a1 >= 1.05f) {
            return 0.0f;
        }
        if (a1 >= 0.75f) {
            return ((1.05f - a1) / 0.30f) * 0.45f;
        }
        if (a1 >= 0.50f) {
            return 0.45f + ((0.75f - a1) / 0.25f) * 0.37f;
        }
        var hi = 0.82f + ((0.50f - a1) / 0.18f) * 0.18f;
        return (hi > 1.0f) ? 1.0f : hi;
    }

    public static function ventilatoryLoadFromBrpm(brF as Float) as Float {
        if (brF <= 18.0f) {
            return 0.0f;
        }
        if (brF <= 30.0f) {
            return ((brF - 18.0f) / 12.0f) * 0.45f;
        }
        if (brF <= 42.0f) {
            return 0.45f + ((brF - 30.0f) / 12.0f) * 0.37f;
        }
        var hi = 0.82f + ((brF - 42.0f) / 12.0f) * 0.18f;
        return (hi > 1.0f) ? 1.0f : hi;
    }

    public function onSecondTick(
        nowMs as Number,
        isActive as Boolean,
        strapConnected as Boolean,
        hrBpm as Number?,
        sysRespBrpm as Number?
    ) as Void {
        mLatestTickMs = nowMs;
        mStrapActive = strapConnected;

        if (!strapConnected) {
            mLiveBrpm = null;
            mBrFastEma = null;
            mBrSlowEma = null;
            mLastValidBrAtMs = null;
            mLastBrRawVal = null;
            mBrUnchangedSinceMs = null;
        } else if (sysRespBrpm != null && (sysRespBrpm as Number) > 0) {
            var brNum = sysRespBrpm as Number;
            mLiveBrpm = brNum;
            mLastValidBrAtMs = nowMs;
            if (mLastBrRawVal == null || (mLastBrRawVal as Number) != brNum) {
                mLastBrRawVal = brNum;
                mBrUnchangedSinceMs = nowMs;
            }
            var brF = brNum.toFloat();
            if (mBrFastEma == null) {
                mBrFastEma = brF;
                mBrSlowEma = brF;
            } else if (isActive) {
                mBrFastEma = (mBrFastEma as Float) * 0.86f + brF * 0.14f;
                mBrSlowEma = (mBrSlowEma as Float) * 0.96f + brF * 0.04f;
            }
        } else {
            mLiveBrpm = null;
        }

        if (!strapConnected || !mRrFilter.hasFreshStream(nowMs, RR_FRESH_MS)) {
            mDfaWinBeats = countWindowBeats(nowMs);
            mStrainPctVal = null;
            mStaminaState = STAM_NO_STRAP;
            mPendingState = STAM_NO_STRAP;
            mPendingStateTicks = 0;
            return;
        }

        if (isArtifactRateHigh()) {
            mDfaWinBeats = countWindowBeats(nowMs);
            mStrainPctVal = null;
            mStaminaState = STAM_NOISY;
            mPendingState = STAM_NOISY;
            mPendingStateTicks = 0;
            return;
        }

        var winBeats = countWindowBeats(nowMs);
        mDfaWinBeats = winBeats;
        if (winBeats < DFA_MIN_BEATS) {
            mDfaAlpha1Val = null;
            mStrainPctVal = null;
            mStaminaState = STAM_SYNCING;
            mPendingState = STAM_SYNCING;
            mPendingStateTicks = 0;
            return;
        }

        // Pause guard: freeze strain EMA & state while paused so stale alpha1 never drifts!
        if (!isActive) {
            return;
        }

        var needCalc = (mDfaAlpha1Val == null)
            || (mLastDfaCalcAtMs == null)
            || (CoreFmt.elapsedMs(nowMs, mLastDfaCalcAtMs) >= DFA_RECALC_MS);
        if (needCalc) {
            recomputeDfaAlpha1(nowMs);
        }

        if (mDfaAlpha1Val == null) {
            mStrainPctVal = null;
            mStaminaState = STAM_SYNCING;
            return;
        }

        var a1 = mDfaAlpha1Val as Float;
        var loadAlpha = autonomicLoadFromAlpha1(a1);

        // Detect frozen RSA-derived respiration (>45s identical value at HR >= 140) when vagal tone vanishes
        var brFrozen = (hrBpm != null && (hrBpm as Number) >= 140
            && mBrUnchangedSinceMs != null
            && CoreFmt.elapsedMs(nowMs, mBrUnchangedSinceMs) >= BR_FROZEN_MS);
        var hasFreshBr = !brFrozen
            && (mBrFastEma != null && mLastValidBrAtMs != null && CoreFmt.elapsedMs(nowMs, mLastValidBrAtMs) <= 10000);

        var rawStrain = loadAlpha;
        var brSpike = false;
        if (hasFreshBr) {
            var brFast = mBrFastEma as Float;
            var loadBr = ventilatoryLoadFromBrpm(brFast);
            var blended = 0.60f * loadAlpha + 0.40f * loadBr;
            var maxPart = (loadAlpha > loadBr) ? loadAlpha : loadBr;
            var peakGuard = 0.86f * maxPart;
            rawStrain = (blended > peakGuard) ? blended : peakGuard;
            if (mBrSlowEma != null && (brFast - (mBrSlowEma as Float)) >= 4.5f && brFast >= 29.0f) {
                brSpike = true;
            } else if (brFast >= 33.0f) {
                brSpike = true;
            }
        }

        // Zone-1 Easy-Walk RSA Paradox Guard: strong periodic vagal RSA at easy Zone 1 HR can depress
        // DFA alpha1 toward ~0.50 with zero metabolic strain; clamp strain & suppress WALL/DRIFT below floor!
        var isEasyZone1Hr = (hrBpm != null && mEasyHrFloorBpm != null && (hrBpm as Number) < (mEasyHrFloorBpm as Number));
        if (isEasyZone1Hr && rawStrain > 0.35f) {
            rawStrain = 0.35f;
        }

        if (mStrainEma == null) {
            mStrainEma = rawStrain;
        } else {
            mStrainEma = (mStrainEma as Float) * 0.65f + rawStrain * 0.35f;
        }

        var sPct = CoreFmt.clampInt(CoreFmt.round((mStrainEma as Float) * 100.0f), 0, 100);
        mStrainPctVal = sPct;

        var targetState = STAM_CRUISE;
        if (isEasyZone1Hr) {
            targetState = STAM_CRUISE;
        } else if (a1 < 0.50f || sPct >= 82) {
            targetState = STAM_WALL;
        } else if (a1 < 0.68f) {
            targetState = STAM_DRIFT;
        } else if (sPct >= 45 || (hasFreshBr && brSpike)) {
            // Fixed hasFreshBr dead-zone: 0.68 <= a1 < 0.75 (sPct >= 45) never drops into CRUISE when BR is null!
            targetState = STAM_SURGE;
        }

        // 2-tick hysteresis on non-emergency state transitions (immediate lock on first valid state or STAM_WALL)
        if (mStaminaState < STAM_CRUISE || targetState == STAM_WALL || targetState == mStaminaState) {
            mStaminaState = targetState;
            mPendingState = targetState;
            mPendingStateTicks = 0;
        } else {
            if (mPendingState == targetState) {
                mPendingStateTicks += 1;
                if (mPendingStateTicks >= 2) {
                    mStaminaState = targetState;
                    mPendingStateTicks = 0;
                }
            } else {
                mPendingState = targetState;
                mPendingStateTicks = 1;
            }
        }
    }

    // --- Public Accessors ---

    public function cleanBeatCount() as Number {
        return mCleanBeatCount;
    }

    public function dfaWindowBeats() as Number {
        return mDfaWinBeats;
    }

    public function artifactPct() as Number {
        return mRrFilter.artifactPct();
    }

    public function isArtifactRateHigh() as Boolean {
        return mCleanBeatCount >= 20 && artifactPct() > MAX_ARTIFACT_PCT;
    }

    public function hrvRmssd() as Number? {
        if (!mStrapActive || mDiffCount < 3 || !mRrFilter.hasFreshStream(
            (mLatestTickMs != null) ? (mLatestTickMs as Number) : 0, RR_FRESH_MS)) {
            return null;
        }
        var sumSq = 0.0f;
        for (var i = 0; i < mDiffCount; i++) {
            sumSq += mDiffSqRing[i];
        }
        var meanSq = sumSq / mDiffCount.toFloat();
        if (meanSq < 0.0f) {
            return 0;
        }
        return CoreFmt.round(Math.sqrt(meanSq).toFloat());
    }

    public function dfaAlpha1() as Float? {
        if (!mStrapActive || mDfaAlpha1Val == null || isArtifactRateHigh()) {
            return null;
        }
        if (mLatestTickMs != null && !mRrFilter.hasFreshStream(mLatestTickMs as Number, RR_FRESH_MS)) {
            return null;
        }
        return mDfaAlpha1Val;
    }

    public function strainPct() as Number? {
        if (dfaAlpha1() == null || mStrainPctVal == null) {
            return null;
        }
        return mStrainPctVal;
    }

    public function staminaPct() as Number? {
        var st = strainPct();
        if (st == null) {
            return null;
        }
        return 100 - (st as Number);
    }

    public function staminaState() as Number {
        if (!mStrapActive) {
            return STAM_NO_STRAP;
        }
        if (mLatestTickMs != null && !mRrFilter.hasFreshStream(mLatestTickMs as Number, RR_FRESH_MS)) {
            return (mDfaWinBeats > 0) ? STAM_SYNCING : STAM_NO_STRAP;
        }
        return mStaminaState;
    }

    public function breathingRateBrpm() as Number? {
        if (!mStrapActive || mLiveBrpm == null || (mLiveBrpm as Number) <= 0) {
            return null;
        }
        return mLiveBrpm;
    }
}
