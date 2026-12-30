import Toybox.Lang;

// Canonical 3-Layer Anti-Harmonic Chest-Strap R-R Artifact Filter (shared across all 5 HRM apps).
// Fixes:
//  1. Permanent 1/2x Sub-Harmonic HR Lock: `mConsecutiveRecombines` resets ONLY on genuinely
//     normal-length beats (`!isShort`), NEVER when hitting `MAX_CONSEC_RECOMBINES` (`< 2`).
//  2. Strict `< 2` Consecutive Recombine Cap (`ENG-009`) with sub-minimum (<260 ms) EMG exemption
//     and 3-way `mPendingShortAtMs` timestamp refresh.
//  3. Explicit Adjacency Tracking (`lastBeatWasAdjacent()`) so downstream rMSSD engines NEVER
//     difference Beat[k+1] - Beat[k-1] across rejected/dropped gaps.
//  4. Optional Interpolated Beat Support (`lastInterpolatedRr()`) for Rogers/Gronwald DFA α1
//     reliability (linearly replacing isolated rejected artifacts instead of deleting them).
//  5. Time-Normalized `dt / (dt + tau)` Smoothed Beat BPM + 80-Beat Attempt Quality Ring.
class RrArtifactFilter {
    public static const RR_MIN_MS = 260;          // 230 BPM ceiling
    public static const RR_MAX_MS = 2200;         // 27 BPM floor
    public static const MAX_CONSEC_RECOMBINES = 2;
    public static const QUALITY_RING_CAP = 80;

    public static const RESULT_ACCEPTED = 0;      // Clean physiological beat (possibly recombined)
    public static const RESULT_BUFFERED = 1;      // Short split fragment buffered awaiting pair
    public static const RESULT_REJECTED = 2;      // Out-of-bounds or ectopic/motion artifact

    private var mMedianTolFrac as Float = 0.24f;
    private var mExerciseTolFrac as Float = 0.24f; // Tighter tol above 130 BPM when enabled (DFA)
    private var mReanchorNeed as Number = 4;
    private var mTauMs as Float = 1400.0f;

    // Layer 1: Cross-packet split-beat recombiner
    private var mPendingShortRr as Number? = null;
    private var mPendingShortAtMs as Number? = null;
    private var mConsecutiveRecombines as Number = 0;
    private var mLastAnyRrAtMs as Number? = null;

    // Layer 2: 5-beat in-place median anchor + mutually consistent step-change re-anchor
    private var mRecent5 as Array<Number>;
    private var mSort5 as Array<Number>;
    private var mRecent5Head as Number = 0;
    private var mRecent5Count as Number = 0;
    private var mConsecRejected as Number = 0;
    private var mPendingReanchor as Array<Number>;

    // Layer 3: Time-normalized beat BPM & adjacency/interpolation outputs
    private var mSmoothedBpm as Float? = null;
    private var mPrevAcceptedRr as Number? = null;
    private var mLastAcceptedAtMs as Number? = null;
    private var mAdjacencyBroken as Boolean = true;
    private var mLastOutcome as Number = RESULT_BUFFERED;
    private var mLastAcceptedRr as Number? = null;
    private var mLastWasAdjacent as Boolean = false;
    private var mLastInterpRr as Number? = null;

    // Strap cross-check escape (optional, e.g., 4x4 IntervalEngine 3s >25% divergence guard)
    private var mDivergeStartMs as Number? = null;

    // 80-beat attempt quality ring (1 = accepted, 0 = rejected/discarded)
    private var mQualRing as Array<Number>;
    private var mQualHead as Number = 0;
    private var mQualCount as Number = 0;
    private var mQualBad as Number = 0;

    public function initialize(medianTolFrac as Float, exerciseTolFrac as Float, tauMs as Float) {
        mMedianTolFrac = medianTolFrac;
        mExerciseTolFrac = exerciseTolFrac;
        mTauMs = tauMs;
        mRecent5 = new Array<Number>[5];
        mSort5 = new Array<Number>[5];
        mPendingReanchor = new Array<Number>[4];
        mQualRing = new Array<Number>[QUALITY_RING_CAP];
        reset();
    }

    public function reset() as Void {
        mPendingShortRr = null;
        mPendingShortAtMs = null;
        mConsecutiveRecombines = 0;
        mLastAnyRrAtMs = null;
        for (var i = 0; i < 5; i++) {
            mRecent5[i] = 0;
            mSort5[i] = 0;
        }
        for (var k = 0; k < 4; k++) {
            mPendingReanchor[k] = 0;
        }
        mRecent5Head = 0;
        mRecent5Count = 0;
        mConsecRejected = 0;
        mSmoothedBpm = null;
        mPrevAcceptedRr = null;
        mLastAcceptedAtMs = null;
        mAdjacencyBroken = true;
        mLastOutcome = RESULT_BUFFERED;
        mLastAcceptedRr = null;
        mLastWasAdjacent = false;
        mLastInterpRr = null;
        mDivergeStartMs = null;
        for (var q = 0; q < QUALITY_RING_CAP; q++) {
            mQualRing[q] = 1;
        }
        mQualHead = 0;
        mQualCount = 0;
        mQualBad = 0;
    }

    // Call on workout pause or strap dropout so post-resume beats never pair across gaps.
    public function onStreamGap() as Void {
        mPendingShortRr = null;
        mPendingShortAtMs = null;
        mConsecutiveRecombines = 0;
        mConsecRejected = 0;
        mAdjacencyBroken = true;
        mDivergeStartMs = null;
    }

    // Process one raw chest-strap R-R interval (ms) at wrap-safe `nowMs`.
    // Returns accepted RR (Number) or null if buffered/rejected.
    // Query `lastOutcome()`, `lastBeatWasAdjacent()`, `lastInterpolatedRr()`, and `artifactPct()`.
    public function ingest(rawRr as Number, nowMs as Number) as Number? {
        mLastAcceptedRr = null;
        mLastWasAdjacent = false;
        mLastInterpRr = null;

        if (rawRr < 140 || rawRr > 3500) {
            mAdjacencyBroken = true;
            mLastOutcome = RESULT_REJECTED;
            recordQuality(false);
            return null;
        }

        // Layer 1: Anti-Harmonic Cross-Packet Split-Beat Recombiner
        var rr = rawRr;
        var anchor = (mRecent5Count >= 3) ? medianRecentInPlace() : 0;
        var hasAnchor = (anchor > 0);
        var streamLive = (mLastAnyRrAtMs != null && CoreFmt.elapsedMs(nowMs, mLastAnyRrAtMs) <= 3500);
        var isShort = hasAnchor && (rr.toFloat() < anchor.toFloat() * 0.74f);

        if (mPendingShortRr != null) {
            if (!hasAnchor || mPendingShortAtMs == null || CoreFmt.elapsedMs(nowMs, mPendingShortAtMs) > 1600) {
                mPendingShortRr = null;
                mPendingShortAtMs = null;
                mAdjacencyBroken = true;
                recordQuality(false);
            } else {
                var sumRr = (mPendingShortRr as Number) + rr;
                var ancF = anchor.toFloat();
                if (sumRr.toFloat() < ancF * 0.74f) {
                    mPendingShortRr = sumRr;
                    mPendingShortAtMs = nowMs;
                    mLastAnyRrAtMs = nowMs;
                    mLastOutcome = RESULT_BUFFERED;
                    return null;
                }
                var wasSubMin = ((mPendingShortRr as Number) < RR_MIN_MS) || (rr < RR_MIN_MS);
                mPendingShortRr = null;
                mPendingShortAtMs = null;
                if (sumRr.toFloat() >= ancF * 0.74f && sumRr.toFloat() <= ancF * 1.34f
                    && (mConsecutiveRecombines < MAX_CONSEC_RECOMBINES || wasSubMin)) {
                    rr = sumRr;
                    if (!wasSubMin) {
                        mConsecutiveRecombines += 1;
                    }
                } else if (rr < RR_MIN_MS) {
                    mLastAnyRrAtMs = nowMs;
                    mAdjacencyBroken = true;
                    mLastOutcome = RESULT_REJECTED;
                    recordQuality(false);
                    return null;
                } else {
                    // Pending short fragment discarded (sum > 1.34x anchor); keep current beat
                    mAdjacencyBroken = true;
                    recordQuality(false);
                }
            }
        } else if (streamLive && isShort && (mConsecutiveRecombines < MAX_CONSEC_RECOMBINES || rr < RR_MIN_MS)) {
            mPendingShortRr = rr;
            mPendingShortAtMs = nowMs;
            mLastAnyRrAtMs = nowMs;
            mLastOutcome = RESULT_BUFFERED;
            return null;
        } else if (!isShort) {
            // Reset recombine cap ONLY on a genuinely normal-length beat (fixes permanent 1/2x HR lock!)
            mConsecutiveRecombines = 0;
        }

        mLastAnyRrAtMs = nowMs;

        if (rr < RR_MIN_MS || rr > RR_MAX_MS) {
            mAdjacencyBroken = true;
            mLastOutcome = RESULT_REJECTED;
            recordQuality(false);
            return null;
        }

        // Layer 2: 5-Beat Median Artifact Gate with 4-Beat Mutually Consistent Re-Anchor
        var reanchored = false;
        if (mRecent5Count >= 3) {
            var med = medianRecentInPlace();
            // Tighten tolerance during sustained exercise (>= 130 BPM, RR <= 462 ms) when configured
            var tol = (med <= 462) ? mExerciseTolFrac : mMedianTolFrac;
            var limit = (med.toFloat() * tol).toNumber();
            if (limit < 30) { limit = 30; }
            if ((rr - med).abs() > limit) {
                var consistent = true;
                if (mConsecRejected > 0) {
                    var refIdx = (mConsecRejected <= 4) ? (mConsecRejected - 1) : 3;
                    var prevPend = mPendingReanchor[refIdx];
                    var cTol = (prevPend.toFloat() * 0.16f).toNumber();
                    if (cTol < 30) { cTol = 30; }
                    consistent = ((rr - prevPend).abs() <= cTol);
                }
                if (consistent) {
                    if (mConsecRejected < 4) {
                        mPendingReanchor[mConsecRejected] = rr;
                    }
                    mConsecRejected += 1;
                } else {
                    mPendingReanchor[0] = rr;
                    mConsecRejected = 1;
                }

                if (mConsecRejected >= mReanchorNeed) {
                    // Genuine rapid step-change confirmed (4 mutually consistent beats) -> re-anchor cleanly
                    mRecent5Count = 0;
                    mRecent5Head = 0;
                    for (var r = 0; r < mReanchorNeed; r++) {
                        pushRecent(mPendingReanchor[r]);
                    }
                    mConsecRejected = 0;
                    mConsecutiveRecombines = 0;
                    mAdjacencyBroken = true;
                    reanchored = true;
                } else {
                    // Isolated artifact rejected -> expose median-based interpolated RR for DFA continuity
                    mAdjacencyBroken = true;
                    mLastOutcome = RESULT_REJECTED;
                    mLastInterpRr = med;
                    recordQuality(false);
                    return null;
                }
            } else {
                mConsecRejected = 0;
            }
        }

        if (!reanchored) {
            pushRecent(rr);
        }

        // Layer 3: Time-Normalized Instantaneous BPM IIR (dt / (dt + tau))
        var instBpm = 60000.0f / rr.toFloat();
        if (mSmoothedBpm == null || reanchored) {
            mSmoothedBpm = instBpm;
        } else {
            var dt = rr.toFloat();
            var alpha = dt / (dt + mTauMs);
            if (alpha > 0.65f) { alpha = 0.65f; }
            mSmoothedBpm = ((mSmoothedBpm as Float) * (1.0f - alpha)) + (instBpm * alpha);
        }

        var wasAdjacent = (!mAdjacencyBroken && !reanchored && mPrevAcceptedRr != null);
        mPrevAcceptedRr = rr;
        mLastAcceptedAtMs = nowMs;
        mAdjacencyBroken = false;
        mLastOutcome = RESULT_ACCEPTED;
        mLastAcceptedRr = rr;
        mLastWasAdjacent = wasAdjacent;
        recordQuality(true);
        return rr;
    }

    // Optional Layer-3 cross-check against verified strap BPM: if smoothed RR BPM diverges > 25%
    // for >= 3.0s, re-seed the 5-beat anchor to the strap BPM to guarantee zero harmonic lock.
    public function crossCheckStrapBpm(strapBpm as Number?, nowMs as Number) as Boolean {
        if (strapBpm == null || (strapBpm as Number) < 35 || mSmoothedBpm == null) {
            mDivergeStartMs = null;
            return false;
        }
        var refF = (strapBpm as Number).toFloat();
        var smF = mSmoothedBpm as Float;
        if ((smF - refF).abs() > refF * 0.25f) {
            if (mDivergeStartMs == null) {
                mDivergeStartMs = nowMs;
            } else if (CoreFmt.elapsedMs(nowMs, mDivergeStartMs) >= 3000) {
                var targetRr = CoreFmt.round(60000.0f / refF);
                mRecent5Count = 0;
                mRecent5Head = 0;
                for (var i = 0; i < 3; i++) {
                    pushRecent(targetRr);
                }
                mPendingShortRr = null;
                mPendingShortAtMs = null;
                mConsecutiveRecombines = 0;
                mConsecRejected = 0;
                mSmoothedBpm = refF;
                mAdjacencyBroken = true;
                mDivergeStartMs = null;
                return true;
            }
        } else {
            mDivergeStartMs = null;
        }
        return false;
    }

    private function pushRecent(rr as Number) as Void {
        mRecent5[mRecent5Head] = rr;
        mRecent5Head = (mRecent5Head + 1) % 5;
        if (mRecent5Count < 5) {
            mRecent5Count += 1;
        }
    }

    private function medianRecentInPlace() as Number {
        var n = mRecent5Count;
        for (var i = 0; i < n; i++) {
            mSort5[i] = mRecent5[i];
        }
        for (var a = 1; a < n; a++) {
            var key = mSort5[a];
            var b = a - 1;
            while (b >= 0 && mSort5[b] > key) {
                mSort5[b + 1] = mSort5[b];
                b -= 1;
            }
            mSort5[b + 1] = key;
        }
        return mSort5[(n / 2).toNumber()];
    }

    private function recordQuality(accepted as Boolean) as Void {
        if (mQualCount == QUALITY_RING_CAP) {
            if (mQualRing[mQualHead] == 0) {
                mQualBad -= 1;
            }
        } else {
            mQualCount += 1;
        }
        var v = accepted ? 1 : 0;
        mQualRing[mQualHead] = v;
        if (v == 0) {
            mQualBad += 1;
        }
        mQualHead = (mQualHead + 1) % QUALITY_RING_CAP;
    }

    // --- Public Accessors ---

    public function lastOutcome() as Number { return mLastOutcome; }
    public function lastAcceptedRr() as Number? { return mLastAcceptedRr; }
    public function lastBeatWasAdjacent() as Boolean { return mLastWasAdjacent; }
    public function lastInterpolatedRr() as Number? { return mLastInterpRr; }
    public function smoothedBpm() as Float? { return mSmoothedBpm; }
    public function lastAcceptedAtMs() as Number? { return mLastAcceptedAtMs; }
    public function prevAcceptedRr() as Number? { return mPrevAcceptedRr; }

    public function artifactPct() as Number {
        if (mQualCount < 10) {
            return 0;
        }
        return CoreFmt.round((mQualBad.toFloat() * 100.0f) / mQualCount.toFloat());
    }

    public function hasFreshStream(nowMs as Number, maxAgeMs as Number) as Boolean {
        return mLastAcceptedAtMs != null && CoreFmt.elapsedMs(nowMs, mLastAcceptedAtMs) <= maxAgeMs;
    }
}
