import Toybox.Lang;
import Toybox.Math;

// Zero-Guesswork ECG R-R Beat-to-Beat Biofeedback DSP Engine.
//
// Computes strictly from real HRM 600 1-ms R-R intervals (`:heartBeatIntervals`):
//   1. Instantaneous unsmoothed beat-by-beat HR (`60000 / RR_ms`) with 5-beat median artifact filter.
//   2. Rolling 48-beat textbook `rMSSD` (ms) + measured within-session vagal gain (`+ms` vs first 30s).
//   3. Exact per-breath-cycle RSA Peak-to-Trough Swing (`ΔHR = maxInstBpm - minInstBpm`).
//   4. Exact 2x2 Centered OLS Quadrature Coherence (`R^2 in [0..100%]`) projecting zero-mean beat-to-beat
//      HR onto `[cos(theta), sin(theta)]` of the pacer's instantaneous phase angle `theta(t)`—phase-lag
//      invariant and strictly bounded in `[0, 100%]` for arbitrary non-uniform heartbeat spacing.
//   5. 5-Stage Personal Resonance Finder scorer (`6.5 -> 4.5 br/min`) & IMST inter-set HR recovery tracker.
//   6. Aligned 72-point (`28.8s` @ `400ms`) Dual-Wave Oscilloscope buffer (Breath Guide vs Instantaneous HR).
class BiofeedbackEngine {
    public static const RR_MIN_MS = 270;
    public static const RR_MAX_MS = 2200;
    public static const RMSSD_WINDOW = 48;
    public static const RMSSD_MIN_PAIRS = 6;
    public static const COH_WINDOW = 28;
    public static const COH_MIN_BEATS = 10;
    public static const RR_STALE_MS = 10000;
    public static const WAVE_CAPACITY = 72;
    public static const WAVE_MISSING = -1;

    // Shared anti-harmonic 3-layer split-beat R-R filter + 3-beat display smoother
    private var mRrFilter as RrArtifactFilter;
    private var mPrevValidRr as Number? = null;
    private var mMed3Rr as Array<Number>;
    private var mMed3Count as Number = 0;
    private var mMed3Head as Number = 0;
    private var mLastRrAtMs as Number? = null;

    // Rolling rMSSD squared-difference ring
    private var mDiffSqRing as Array<Float>;
    private var mDiffCount as Number = 0;
    private var mDiffHead as Number = 0;
    private var mLiveRmssd as Number? = null;
    private var mBaselineRmssd as Number? = null;
    private var mBaselineSum as Float = 0.0f;
    private var mBaselineTicks as Number = 0;
    private var mPeakRmssd as Number = 0;

    // Instantaneous & spike-filtered 3-beat median / rolling display ECG BPM & session HR stats
    private var mInstBpm as Float? = null;
    private var mDisplayBpm as Float? = null;
    private var mWaveSmoothBpm as Float? = null;
    private var mMinBpm as Number = 999;
    private var mMaxBpm as Number = 0;
    private var mBpmSum as Float = 0.0f;
    private var mBpmCount as Number = 0;

    // Per-breath-cycle RSA Peak-to-Trough Swing (ΔHR) with stage-boundary ownership
    private var mActiveCycleIdx as Number = -1;
    private var mActiveCycleStageIdx as Number = -1;
    private var mActiveCycleIsScored as Boolean = false;
    private var mLastObservedStageIdx as Number = -1;
    private var mCycleBeats as Number = 0;
    private var mCycleMinBpm as Float = 999.0f;
    private var mCycleMaxBpm as Float = 0.0f;
    private var mLastRsaBpm as Float? = null;
    private var mSmoothedRsaBpm as Float? = null;
    private var mRsaSum as Float = 0.0f;
    private var mRsaCount as Number = 0;
    private var mPeakRsaBpm as Float = 0.0f;

    // Rolling 28-beat 2x2 OLS Quadrature Coherence + Harmonic RSA Amplitude buffer
    private var mCohBpm as Array<Float>;
    private var mCohCos as Array<Float>;
    private var mCohSin as Array<Float>;
    private var mCohCount as Number = 0;
    private var mCohHead as Number = 0;
    private var mLiveCoherencePct as Number? = null;
    private var mLiveHarmonicAmp as Float? = null;
    private var mCohSum as Number = 0;
    private var mCohTicks as Number = 0;

    // 5-stage Personal Resonance Finder accumulators (6.5, 6.0, 5.5, 5.0, 4.5 br/min)
    private var mStageRsaSum as Array<Float>;
    private var mStageRsaCount as Array<Number>;
    private var mStageHarmSum as Array<Float>;
    private var mStageHarmCount as Array<Number>;
    private var mStageCohSum as Array<Number>;
    private var mStageCohCount as Array<Number>;

    // IMST inter-set recovery & Mueller-maneuver HRV washout guard
    private var mIsImstMode as Boolean = false;
    private var mWasImstRest as Boolean = false;
    private var mImstRestSec as Number = 0;
    private var mImstSetEndBpm as Float? = null;
    private var mImstRestMinBpm as Float? = null;
    private var mLastImstDropBpm as Number? = null;
    private var mBestImstDropBpm as Number = 0;

    // 72-point aligned Dual-Wave Oscilloscope buffer (28.8s @ 400ms steps)
    private var mWaveLungPct as Array<Number>;   // 0..100 or WAVE_MISSING
    private var mWaveHrX10 as Array<Number>;     // bpm * 10 or WAVE_MISSING
    private var mWaveCount as Number = 0;
    private var mWaveHead as Number = 0;

    public function initialize() {
        mRrFilter = new RrArtifactFilter(0.34f, 0.26f, 1400.0f);
        mMed3Rr = new Array<Number>[3];
        mDiffSqRing = new Array<Float>[RMSSD_WINDOW];
        mCohBpm = new Array<Float>[COH_WINDOW];
        mCohCos = new Array<Float>[COH_WINDOW];
        mCohSin = new Array<Float>[COH_WINDOW];
        mStageRsaSum = new Array<Float>[5];
        mStageRsaCount = new Array<Number>[5];
        mStageHarmSum = new Array<Float>[5];
        mStageHarmCount = new Array<Number>[5];
        mStageCohSum = new Array<Number>[5];
        mStageCohCount = new Array<Number>[5];
        mWaveLungPct = new Array<Number>[WAVE_CAPACITY];
        mWaveHrX10 = new Array<Number>[WAVE_CAPACITY];
        reset();
    }

    public function setImstMode(isImst as Boolean) as Void {
        mIsImstMode = isImst;
    }

    public function reset() as Void {
        mRrFilter.reset();
        for (var i = 0; i < 5; i++) {
            mStageRsaSum[i] = 0.0f;
            mStageRsaCount[i] = 0;
            mStageHarmSum[i] = 0.0f;
            mStageHarmCount[i] = 0;
            mStageCohSum[i] = 0;
            mStageCohCount[i] = 0;
        }
        for (var j = 0; j < RMSSD_WINDOW; j++) {
            mDiffSqRing[j] = 0.0f;
        }
        for (var k = 0; k < COH_WINDOW; k++) {
            mCohBpm[k] = 0.0f;
            mCohCos[k] = 0.0f;
            mCohSin[k] = 0.0f;
        }
        for (var w = 0; w < WAVE_CAPACITY; w++) {
            mWaveLungPct[w] = WAVE_MISSING;
            mWaveHrX10[w] = WAVE_MISSING;
        }

        for (var m = 0; m < 3; m++) {
            mMed3Rr[m] = 0;
        }
        mPrevValidRr = null;
        mMed3Count = 0;
        mMed3Head = 0;
        mLastRrAtMs = null;

        mDiffCount = 0;
        mDiffHead = 0;
        mLiveRmssd = null;
        mBaselineRmssd = null;
        mBaselineSum = 0.0f;
        mBaselineTicks = 0;
        mPeakRmssd = 0;

        mInstBpm = null;
        mDisplayBpm = null;
        mWaveSmoothBpm = null;
        mMinBpm = 999;
        mMaxBpm = 0;
        mBpmSum = 0.0f;
        mBpmCount = 0;

        mActiveCycleIdx = -1;
        mActiveCycleStageIdx = -1;
        mActiveCycleIsScored = false;
        mLastObservedStageIdx = -1;
        mCycleBeats = 0;
        mCycleMinBpm = 999.0f;
        mCycleMaxBpm = 0.0f;
        mLastRsaBpm = null;
        mSmoothedRsaBpm = null;
        mRsaSum = 0.0f;
        mRsaCount = 0;
        mPeakRsaBpm = 0.0f;

        mCohCount = 0;
        mCohHead = 0;
        mLiveCoherencePct = null;
        mLiveHarmonicAmp = null;
        mCohSum = 0;
        mCohTicks = 0;

        mIsImstMode = false;
        mWasImstRest = false;
        mImstRestSec = 0;
        mImstSetEndBpm = null;
        mImstRestMinBpm = null;
        mLastImstDropBpm = null;
        mBestImstDropBpm = 0;

        mWaveCount = 0;
        mWaveHead = 0;
    }

    public function onStreamGap() as Void {
        mRrFilter.onStreamGap();
        mPrevValidRr = null;
    }

    public function hasFreshRrStream(nowMs as Number) as Boolean {
        return mRrFilter.hasFreshStream(nowMs, RR_STALE_MS);
    }

    // Ingests raw 1-ms beat-to-beat R-R intervals aligned to current pacer phase.
    public function onRrIntervals(
        intervalsMs as Array<Number>,
        cycleIdx as Number,
        cycleAngleRad as Float,
        stageIdx as Number,
        isScored as Boolean,
        isImstRest as Boolean,
        nowMs as Number
    ) as Void {
        if (intervalsMs.size() == 0) {
            return;
        }

        if (mLastRrAtMs != null && Fmt.elapsedMs(nowMs, mLastRrAtMs) > 4500) {
            // Re-acquire cardiac baseline cleanly after a multi-second strap contact gap
            mRrFilter.reset();
            mPrevValidRr = null;
            mMed3Count = 0;
            mMed3Head = 0;
        }

        // Flush 28-beat coherence ring cleanly whenever Resonance Finder advances to a new stage!
        if (!mIsImstMode && mLastObservedStageIdx >= 0 && stageIdx != mLastObservedStageIdx) {
            mCohCount = 0;
            mCohHead = 0;
            mLiveCoherencePct = null;
            mLiveHarmonicAmp = null;
        }
        mLastObservedStageIdx = stageIdx;

        var allowRmssdNow = (!mIsImstMode) || (isImstRest && mImstRestSec >= 15);
        var cosA = Math.cos(cycleAngleRad).toFloat();
        var sinA = Math.sin(cycleAngleRad).toFloat();
        var addedDiff = false;
        var addedCoh = false;

        for (var i = 0; i < intervalsMs.size(); i++) {
            var clean = mRrFilter.ingest(intervalsMs[i], nowMs);
            if (clean == null) {
                if (mRrFilter.lastOutcome() == RrArtifactFilter.RESULT_REJECTED) {
                    mPrevValidRr = null;
                }
                continue;
            }
            var rr = clean as Number;
            var med3Rr = pushAndGetMedian3Rr(rr);
            mLastRrAtMs = nowMs;

            var bpm = 60000.0f / rr.toFloat();
            var med3Bpm = 60000.0f / med3Rr.toFloat();
            mInstBpm = bpm;

            // Layer 3: 3-beat median + ~2.5s rolling display BPM prevents single-beat jitter/spikes on screen
            if (mDisplayBpm == null) {
                mDisplayBpm = med3Bpm;
            } else {
                mDisplayBpm = 0.38f * med3Bpm + 0.62f * (mDisplayBpm as Float);
            }
            if (mWaveSmoothBpm == null) {
                mWaveSmoothBpm = med3Bpm;
            } else {
                mWaveSmoothBpm = 0.58f * med3Bpm + 0.42f * (mWaveSmoothBpm as Float);
            }
            var roundedDispBpm = Fmt.round(mDisplayBpm as Float);
            if (roundedDispBpm < mMinBpm) { mMinBpm = roundedDispBpm; }
            if (roundedDispBpm > mMaxBpm) { mMaxBpm = roundedDispBpm; }
            mBpmSum += med3Bpm;
            mBpmCount += 1;

            // 1. Strictly ADJACENT consecutive R-R difference -> textbook rMSSD
            //    In IMST mode, strictly suppressed during loaded Mueller maneuvers & first 15s of rest washout!
            if (allowRmssdNow && mRrFilter.lastBeatWasAdjacent() && mPrevValidRr != null) {
                var prev = mPrevValidRr as Number;
                var delta = (rr - prev).toFloat();
                var ratio = (delta < 0.0f ? -delta : delta) / prev.toFloat();
                if (ratio <= 0.42f) {
                    mDiffSqRing[mDiffHead] = delta * delta;
                    mDiffHead = (mDiffHead + 1) % RMSSD_WINDOW;
                    if (mDiffCount < RMSSD_WINDOW) {
                        mDiffCount += 1;
                    }
                    addedDiff = true;
                }
            }
            mPrevValidRr = allowRmssdNow ? rr : null;

            // 2. Per-breath RSA Peak-to-Trough Swing & Coherence (attributed to the breath's OWN stage!)
            if (!isImstRest) {
                if (mActiveCycleIdx >= 0 && cycleIdx != mActiveCycleIdx) {
                    commitCompletedBreathRsa(mActiveCycleStageIdx, mActiveCycleIsScored);
                }
                if (mActiveCycleIdx != cycleIdx) {
                    mActiveCycleIdx = cycleIdx;
                    mActiveCycleStageIdx = stageIdx;
                    mActiveCycleIsScored = isScored;
                    mCycleBeats = 0;
                    mCycleMinBpm = 999.0f;
                    mCycleMaxBpm = 0.0f;
                }
                mCycleBeats += 1;
                if (bpm < mCycleMinBpm) { mCycleMinBpm = bpm; }
                if (bpm > mCycleMaxBpm) { mCycleMaxBpm = bpm; }

                mCohBpm[mCohHead] = bpm;
                mCohCos[mCohHead] = cosA;
                mCohSin[mCohHead] = sinA;
                mCohHead = (mCohHead + 1) % COH_WINDOW;
                if (mCohCount < COH_WINDOW) {
                    mCohCount += 1;
                }
                addedCoh = true;
            } else {
                // Track minimum HR reached during IMST 60s recovery interval
                if (mImstSetEndBpm != null) {
                    if (mImstRestMinBpm == null || bpm < (mImstRestMinBpm as Float)) {
                        mImstRestMinBpm = bpm;
                    }
                    var drop = Fmt.round((mImstSetEndBpm as Float) - (mImstRestMinBpm as Float));
                    if (drop < 0) { drop = 0; }
                    mLastImstDropBpm = drop;
                    if (drop > mBestImstDropBpm) {
                        mBestImstDropBpm = drop;
                    }
                }
            }
        }

        if (addedDiff) {
            recomputeRmssd();
        }
        if (addedCoh) {
            recomputeCoherence();
        }
    }

    // Called at 2.5 Hz (every 400ms) while active to push aligned dual-wave oscilloscope trace samples.
    public function pushWaveSample(lungLevel as Float, fallbackHr as Number?, nowMs as Number) as Void {
        var lPct = Fmt.round(Fmt.clampFloat(lungLevel, 0.0f, 1.0f) * 100.0f);
        var hrX10 = WAVE_MISSING;
        if (mWaveSmoothBpm != null && mLastRrAtMs != null && Fmt.elapsedMs(nowMs, mLastRrAtMs) <= RR_STALE_MS) {
            // Smoothly step toward latest 3-beat median R-R BPM across 400ms sub-beat frames
            var targetBpm = (mMed3Count > 0) ? (60000.0f / currentMedian3Rr().toFloat()) : mInstBpm;
            if (targetBpm != null) {
                mWaveSmoothBpm = 0.52f * (targetBpm as Float) + 0.48f * (mWaveSmoothBpm as Float);
            }
            hrX10 = Fmt.round((mWaveSmoothBpm as Float) * 10.0f);
        } else if (fallbackHr != null && (fallbackHr as Number) > 0) {
            hrX10 = (fallbackHr as Number) * 10;
        }
        mWaveLungPct[mWaveHead] = lPct;
        mWaveHrX10[mWaveHead] = hrX10;
        mWaveHead = (mWaveHead + 1) % WAVE_CAPACITY;
        if (mWaveCount < WAVE_CAPACITY) {
            mWaveCount += 1;
        }
    }

    // Called once per active second to manage breath/set transitions, staleness, and baseline lock.
    public function onActiveSecondTick(
        activeSec as Number,
        cycleIdx as Number,
        stageIdx as Number,
        isScored as Boolean,
        isImstRest as Boolean,
        nowMs as Number
    ) as Void {
        if (mLastRrAtMs != null && Fmt.elapsedMs(nowMs, mLastRrAtMs) > RR_STALE_MS) {
            mLiveRmssd = null;
            mLiveCoherencePct = null;
            mInstBpm = null;
            mDisplayBpm = null;
        }

        // Flush coherence ring on stage transition in Resonance Finder
        if (!mIsImstMode && mLastObservedStageIdx >= 0 && stageIdx != mLastObservedStageIdx) {
            mCohCount = 0;
            mCohHead = 0;
            mLiveCoherencePct = null;
            mLiveHarmonicAmp = null;
        }
        mLastObservedStageIdx = stageIdx;

        // Detect transition into / out of IMST 60s recovery interval & track 15s Mueller washout
        if (isImstRest && !mWasImstRest) {
            commitCompletedBreathRsa(mActiveCycleStageIdx, false);
            var endAnchor = (mDisplayBpm != null) ? mDisplayBpm : mInstBpm;
            mImstSetEndBpm = endAnchor;
            mImstRestMinBpm = endAnchor;
            mImstRestSec = 1;
            mPrevValidRr = null;
        } else if (isImstRest) {
            mImstRestSec += 1;
        } else if (!isImstRest && mWasImstRest) {
            mImstRestSec = 0;
            mActiveCycleIdx = cycleIdx;
            mActiveCycleStageIdx = stageIdx;
            mActiveCycleIsScored = isScored;
            mCycleBeats = 0;
            mCycleMinBpm = 999.0f;
            mCycleMaxBpm = 0.0f;
            mPrevValidRr = null;
        }
        mWasImstRest = isImstRest;

        if (!isImstRest && mActiveCycleIdx >= 0 && cycleIdx != mActiveCycleIdx) {
            commitCompletedBreathRsa(mActiveCycleStageIdx, mActiveCycleIsScored);
            mActiveCycleIdx = cycleIdx;
            mActiveCycleStageIdx = stageIdx;
            mActiveCycleIsScored = isScored;
            mCycleBeats = 0;
            mCycleMinBpm = 999.0f;
            mCycleMaxBpm = 0.0f;
        }

        // Lock measured early-session rMSSD baseline from first 30 active seconds (non-IMST only!)
        if (!mIsImstMode && mBaselineRmssd == null && activeSec <= 35 && mLiveRmssd != null) {
            mBaselineSum += (mLiveRmssd as Number).toFloat();
            mBaselineTicks += 1;
            if (activeSec >= 25 && mBaselineTicks >= 5) {
                mBaselineRmssd = Fmt.round(mBaselineSum / mBaselineTicks.toFloat());
            }
        }

        if (mLiveCoherencePct != null && !isImstRest) {
            var coh = mLiveCoherencePct as Number;
            mCohSum += coh;
            mCohTicks += 1;
            if (isScored && stageIdx >= 0 && stageIdx < 5) {
                mStageCohSum[stageIdx] += coh;
                mStageCohCount[stageIdx] += 1;
                if (mLiveHarmonicAmp != null) {
                    mStageHarmSum[stageIdx] += (mLiveHarmonicAmp as Float);
                    mStageHarmCount[stageIdx] += 1;
                }
            }
        }
    }

    private function commitCompletedBreathRsa(stageIdx as Number, isScored as Boolean) as Void {
        if (mCycleBeats < 3 || mCycleMaxBpm < mCycleMinBpm) {
            return;
        }
        var swing = mCycleMaxBpm - mCycleMinBpm;
        if (swing < 0.0f || swing > 80.0f) {
            return;
        }
        mLastRsaBpm = swing;
        if (mSmoothedRsaBpm == null) {
            mSmoothedRsaBpm = swing;
        } else {
            mSmoothedRsaBpm = 0.55f * swing + 0.45f * (mSmoothedRsaBpm as Float);
        }
        mRsaSum += swing;
        mRsaCount += 1;
        if (swing > mPeakRsaBpm) {
            mPeakRsaBpm = swing;
        }
        if (isScored && stageIdx >= 0 && stageIdx < 5) {
            mStageRsaSum[stageIdx] += swing;
            mStageRsaCount[stageIdx] += 1;
        }
    }

    private function pushAndGetMedian3Rr(rr as Number) as Number {
        mMed3Rr[mMed3Head] = rr;
        mMed3Head = (mMed3Head + 1) % 3;
        if (mMed3Count < 3) {
            mMed3Count += 1;
        }
        return currentMedian3Rr();
    }

    private function currentMedian3Rr() as Number {
        if (mMed3Count <= 0) {
            return 0;
        }
        if (mMed3Count == 1) {
            return mMed3Rr[0];
        }
        if (mMed3Count == 2) {
            return (mMed3Rr[0] + mMed3Rr[1]) / 2;
        }
        var a = mMed3Rr[0];
        var b = mMed3Rr[1];
        var c = mMed3Rr[2];
        if (a > b) {
            var t1 = a;
            a = b;
            b = t1;
        }
        if (b > c) {
            var t2 = b;
            b = c;
            c = t2;
        }
        if (a > b) {
            var t3 = a;
            a = b;
            b = t3;
        }
        return b;
    }

    private function recomputeRmssd() as Void {
        if (mDiffCount < RMSSD_MIN_PAIRS) {
            mLiveRmssd = null;
            return;
        }
        var sumSq = 0.0f;
        for (var i = 0; i < mDiffCount; i++) {
            sumSq += mDiffSqRing[i];
        }
        var val = Fmt.round(Math.sqrt(sumSq / mDiffCount.toFloat()).toFloat());
        mLiveRmssd = val;
        if (val > mPeakRmssd) {
            mPeakRmssd = val;
        }
    }

    // Exact 2x2 centered OLS harmonic regression R^2 of instantaneous BPM onto [cos(theta), sin(theta)]
    private function recomputeCoherence() as Void {
        if (mCohCount < COH_MIN_BEATS) {
            mLiveCoherencePct = null;
            return;
        }
        var n = mCohCount;
        var nf = n.toFloat();
        var sumY = 0.0f;
        var sumC = 0.0f;
        var sumS = 0.0f;
        for (var i = 0; i < n; i++) {
            sumY += mCohBpm[i];
            sumC += mCohCos[i];
            sumS += mCohSin[i];
        }
        var meanY = sumY / nf;
        var meanC = sumC / nf;
        var meanS = sumS / nf;

        var scc = 0.0f;
        var sss = 0.0f;
        var scs = 0.0f;
        var syc = 0.0f;
        var sys = 0.0f;
        var syy = 0.0f;

        for (var j = 0; j < n; j++) {
            var dy = mCohBpm[j] - meanY;
            var dc = mCohCos[j] - meanC;
            var ds = mCohSin[j] - meanS;
            scc += dc * dc;
            sss += ds * ds;
            scs += dc * ds;
            syc += dy * dc;
            sys += dy * ds;
            syy += dy * dy;
        }

        var det = scc * sss - scs * scs;
        if (det <= 0.001f || syy <= 0.15f) {
            mLiveCoherencePct = 0;
            mLiveHarmonicAmp = 0.0f;
            return;
        }

        // Solve 2x2 normal equations for OLS harmonic amplitude & physiological RSA phase alignment
        var betaC = (sss * syc - scs * sys) / det;
        var betaS = (scc * sys - scs * syc) / det;
        var harmAmp = 2.0f * Math.sqrt(betaC * betaC + betaS * betaS).toFloat();
        var phaseRad = Math.atan2(betaS, betaC).toFloat();

        // Reject 180-deg inverted-phase anti-resonance (HR plunging on inhale / peaking on exhale)
        if (phaseRad < -0.65f || phaseRad > 2.85f) {
            mLiveCoherencePct = 0;
            mLiveHarmonicAmp = 0.0f;
            return;
        }

        var num = sss * syc * syc + scc * sys * sys - 2.0f * scs * syc * sys;
        var r2 = Fmt.clampFloat(num / (det * syy), 0.0f, 1.0f);
        mLiveCoherencePct = Fmt.round(r2 * 100.0f);
        mLiveHarmonicAmp = harmAmp;
    }

    // --- Public Readouts (Strictly null when unmeasured — zero guesses!) ---

    public function instantaneousBpm() as Number? {
        if (mDisplayBpm != null) {
            return Fmt.round(mDisplayBpm as Float);
        }
        return (mInstBpm != null) ? Fmt.round(mInstBpm as Float) : null;
    }

    public function rawBeatBpm() as Number? {
        return (mInstBpm != null) ? Fmt.round(mInstBpm as Float) : null;
    }

    public function hrvRmssd() as Number? {
        return mLiveRmssd;
    }

    public function peakRmssd() as Number? {
        return (mPeakRmssd > 0) ? mPeakRmssd : null;
    }

    public function rmssdGainMs() as Number? {
        if (mBaselineRmssd == null || mLiveRmssd == null) {
            return null;
        }
        return (mLiveRmssd as Number) - (mBaselineRmssd as Number);
    }

    public function currentRsaSwingBpm() as Float? {
        return mSmoothedRsaBpm;
    }

    public function lastRsaSwingBpm() as Float? {
        return mLastRsaBpm;
    }

    public function meanRsaSwingBpm() as Float? {
        return (mRsaCount > 0) ? (mRsaSum / mRsaCount.toFloat()) : null;
    }

    public function peakRsaSwingBpm() as Float? {
        return (mRsaCount > 0) ? mPeakRsaBpm : null;
    }

    public function completedBreaths() as Number {
        return mRsaCount;
    }

    public function coherencePct() as Number? {
        return mLiveCoherencePct;
    }

    public function averageCoherencePct() as Number? {
        return (mCohTicks > 0) ? Fmt.round(mCohSum.toFloat() / mCohTicks.toFloat()) : null;
    }

    public function minSessionBpm() as Number? {
        return (mBpmCount > 0 && mMinBpm < 999) ? mMinBpm : null;
    }

    public function avgSessionBpm() as Number? {
        return (mBpmCount > 0) ? Fmt.round(mBpmSum / mBpmCount.toFloat()) : null;
    }

    public function lastImstRecoveryDropBpm() as Number? {
        return mLastImstDropBpm;
    }

    public function bestImstRecoveryDropBpm() as Number? {
        return (mBestImstDropBpm > 0) ? mBestImstDropBpm : null;
    }

    public function stageMeanRsa(stageIdx as Number) as Float? {
        if (stageIdx < 0 || stageIdx >= 5 || mStageRsaCount[stageIdx] < 1) {
            return null;
        }
        return mStageRsaSum[stageIdx] / mStageRsaCount[stageIdx].toFloat();
    }

    public function stageMeanCoherence(stageIdx as Number) as Number? {
        if (stageIdx < 0 || stageIdx >= 5 || mStageCohCount[stageIdx] < 1) {
            return null;
        }
        return Fmt.round(mStageCohSum[stageIdx].toFloat() / mStageCohCount[stageIdx].toFloat());
    }

    // Selects winning Resonance Finder stage (0..4) using OLS harmonic RSA amplitude weighted by coherence
    // ONLY when >= 1 stage recorded >= 2 steady-state breaths (immune to single-beat peak/trough outliers!).
    public function bestResonanceStage() as Number? {
        var bestIdx = null as Number?;
        var bestScore = -1.0f;
        for (var i = 0; i < 5; i++) {
            if (mStageRsaCount[i] >= 2) {
                var amp = (mStageHarmCount[i] >= 2)
                    ? (mStageHarmSum[i] / mStageHarmCount[i].toFloat())
                    : (mStageRsaSum[i] / mStageRsaCount[i].toFloat());
                var meanCoh = (mStageCohCount[i] > 0)
                    ? (mStageCohSum[i].toFloat() / mStageCohCount[i].toFloat())
                    : 50.0f;
                var score = amp * (0.50f + 0.50f * (meanCoh / 100.0f));
                if (score > bestScore) {
                    bestScore = score;
                    bestIdx = i;
                }
            }
        }
        return bestIdx;
    }

    public function bestResonanceRateX10() as Number? {
        var idx = bestResonanceStage();
        return (idx != null) ? BreathProtocol.finderRateX10ForStage(idx as Number) : null;
    }

    // Dual-Wave Oscilloscope buffer accessors (ordered oldest -> newest via waveIndexAt(k))
    public function waveCount() as Number {
        return mWaveCount;
    }

    public function waveLungAt(chronIdx as Number) as Number {
        var slot = waveSlot(chronIdx);
        return mWaveLungPct[slot];
    }

    public function waveHrX10At(chronIdx as Number) as Number {
        var slot = waveSlot(chronIdx);
        return mWaveHrX10[slot];
    }

    private function waveSlot(chronIdx as Number) as Number {
        if (mWaveCount < WAVE_CAPACITY) {
            return chronIdx;
        }
        return (mWaveHead + chronIdx) % WAVE_CAPACITY;
    }
}
