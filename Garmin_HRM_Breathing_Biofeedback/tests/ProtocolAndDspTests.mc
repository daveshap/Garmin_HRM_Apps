import Toybox.Lang;
import Toybox.Math;
import Toybox.Test;

(:test)
function resonanceAndBoxProtocolsGenerateSmoothContinuousAndSquarePhases(logger as Test.Logger) as Boolean {
    // 1. Resonance at 6.0 br/min (60 -> 10,000ms cycle: 4500ms Inhale, 5500ms Exhale, 0 holds)
    var r0 = BreathProtocol.evaluate(BreathProtocol.PROTO_RESONANCE, 0, 60, 4, 0, 0, 300);
    Test.assertEqual(r0[:phase] as Number, BreathProtocol.PHASE_INHALE);
    Test.assertEqual((r0[:phaseLabel] as String).equals("INHALE"), true);
    Test.assert((r0[:lungLevel] as Float) < 0.01f);

    var rPeak = BreathProtocol.evaluate(BreathProtocol.PROTO_RESONANCE, 4500, 60, 4, 0, 0, 300);
    Test.assertEqual(rPeak[:phase] as Number, BreathProtocol.PHASE_EXHALE);
    Test.assertEqual((rPeak[:phaseLabel] as String).equals("EXHALE"), true);
    Test.assert((rPeak[:lungLevel] as Float) > 0.99f);

    // 2. Box 4-4-4-4 (16,000ms cycle: 0..4s Inhale, 4..8s Hold Full, 8..12s Exhale, 12..16s Hold Empty)
    var bHold1 = BreathProtocol.evaluate(BreathProtocol.PROTO_BOX, 5500, 55, 4, 0, 0, 300);
    Test.assertEqual(bHold1[:phase] as Number, BreathProtocol.PHASE_HOLD_FULL);
    Test.assertEqual((bHold1[:phaseLabel] as String).equals("HOLD"), true);
    Test.assert((bHold1[:lungLevel] as Float) > 0.99f);

    var bHold2 = BreathProtocol.evaluate(BreathProtocol.PROTO_BOX, 14000, 55, 4, 0, 0, 300);
    Test.assertEqual(bHold2[:phase] as Number, BreathProtocol.PHASE_HOLD_EMPTY);
    Test.assert((bHold2[:lungLevel] as Float) < 0.01f);

    // Target completion at 300,000ms
    var bDone = BreathProtocol.evaluate(BreathProtocol.PROTO_BOX, 300000, 55, 4, 0, 0, 300);
    Test.assertEqual(bDone[:isComplete] as Boolean, true);
    return true;
}

(:test)
function resonanceFinderSweepsFiveStagesWithTwentySecondWashout(logger as Test.Logger) as Boolean {
    // Stage 0 (0..120s): 6.5 br/min; washout < 20s unscored, >= 20s scored (100s clinical steady-state window!)
    var s0Wash = BreathProtocol.evaluate(BreathProtocol.PROTO_RES_FINDER, 10000, 55, 4, 0, 0, 0);
    Test.assertEqual(s0Wash[:stageIndex] as Number, 0);
    Test.assertEqual(s0Wash[:rateX10] as Number, 65);
    Test.assertEqual(s0Wash[:isScored] as Boolean, false);

    var s0Score = BreathProtocol.evaluate(BreathProtocol.PROTO_RES_FINDER, 40000, 55, 4, 0, 0, 0);
    Test.assertEqual(s0Score[:stageIndex] as Number, 0);
    Test.assertEqual(s0Score[:isScored] as Boolean, true);

    // Stage 2 (240..360s): 5.5 br/min
    var s2 = BreathProtocol.evaluate(BreathProtocol.PROTO_RES_FINDER, 275000, 55, 4, 0, 0, 0);
    Test.assertEqual(s2[:stageIndex] as Number, 2);
    Test.assertEqual(s2[:rateX10] as Number, 55);
    Test.assertEqual(s2[:isScored] as Boolean, true);

    // Stage 4 (480..600s): 4.5 br/min, completes at 600,000ms (10:00 clinical Lehrer protocol)
    var s4Done = BreathProtocol.evaluate(BreathProtocol.PROTO_RES_FINDER, 600000, 55, 4, 0, 0, 0);
    Test.assertEqual(s4Done[:isComplete] as Boolean, true);
    return true;
}

(:test)
function imstCuBoulderProtocolRunsFiveSetsOfSixBreathsWithSixtySecondRests(logger as Test.Logger) as Boolean {
    // Set 1, Breath 1 Power Inhale at t = 500ms (6 breaths left including current inhale)
    var pIn = BreathProtocol.evaluate(BreathProtocol.PROTO_IMST, 500, 55, 4, 0, BreathProtocol.IMST_CU_5X6, 0);
    Test.assertEqual(pIn[:stageIndex] as Number, 0);
    Test.assertEqual(pIn[:repInSet] as Number, 1);
    Test.assertEqual(pIn[:breathsLeft] as Number, 6);
    Test.assertEqual(pIn[:isFinalExhale] as Boolean, false);
    Test.assertEqual((pIn[:phaseLabel] as String).equals("POWER IN"), true);
    Test.assertEqual(pIn[:isImstRest] as Boolean, false);

    // Set 1, Breath 1 Release (2.5s exhale at t = 2500ms -> 5 breaths left)
    var pRel1 = BreathProtocol.evaluate(BreathProtocol.PROTO_IMST, 2500, 55, 4, 0, BreathProtocol.IMST_CU_5X6, 0);
    Test.assertEqual(pRel1[:phase] as Number, BreathProtocol.PHASE_EXHALE);
    Test.assertEqual(pRel1[:breathsLeft] as Number, 5);
    Test.assertEqual((pRel1[:phaseLabel] as String).equals("RELEASE"), true);

    // Set 1, Breath 6 (final breath of Set 1):
    //   Power Inhale at t = 22,800ms (5 * 4.5s + 0.3s) -> breathsLeft == 1
    var pLastIn = BreathProtocol.evaluate(BreathProtocol.PROTO_IMST, 22800, 55, 4, 0, BreathProtocol.IMST_CU_5X6, 0);
    Test.assertEqual(pLastIn[:repInSet] as Number, 6);
    Test.assertEqual(pLastIn[:breathsLeft] as Number, 1);
    Test.assertEqual((pLastIn[:phaseLabel] as String).equals("POWER IN"), true);

    //   Final 2.5s Exhale at t = 25,000ms -> breathsLeft == 0, isFinalExhale == true, phaseLabel == "SET DONE"
    var pSetDone = BreathProtocol.evaluate(BreathProtocol.PROTO_IMST, 25000, 55, 4, 0, BreathProtocol.IMST_CU_5X6, 0);
    Test.assertEqual(pSetDone[:breathsLeft] as Number, 0);
    Test.assertEqual(pSetDone[:isFinalExhale] as Boolean, true);
    Test.assertEqual((pSetDone[:phaseLabel] as String).equals("SET DONE"), true);

    // Set 1 ends at 6 * 4.5s = 27,000ms -> enters 60s REST (27,000..87,000ms)
    var pRest = BreathProtocol.evaluate(BreathProtocol.PROTO_IMST, 45000, 55, 4, 0, BreathProtocol.IMST_CU_5X6, 0);
    Test.assertEqual(pRest[:phase] as Number, BreathProtocol.PHASE_IMST_REST);
    Test.assertEqual(pRest[:isImstRest] as Boolean, true);
    Test.assertEqual((pRest[:phaseLabel] as String).equals("REST"), true);

    // Last 2s of Set 1 rest (85,500ms) -> "GET READY"
    var pReady = BreathProtocol.evaluate(BreathProtocol.PROTO_IMST, 85500, 55, 4, 0, BreathProtocol.IMST_CU_5X6, 0);
    Test.assertEqual((pReady[:phaseLabel] as String).equals("GET READY"), true);

    // Set 2 starts at 87,000ms
    var pSet2 = BreathProtocol.evaluate(BreathProtocol.PROTO_IMST, 87500, 55, 4, 0, BreathProtocol.IMST_CU_5X6, 0);
    Test.assertEqual(pSet2[:stageIndex] as Number, 1);
    Test.assertEqual(pSet2[:repInSet] as Number, 1);
    Test.assertEqual(pSet2[:breathsLeft] as Number, 6);

    // Set 5 final exhale (373,500ms) -> "ALL DONE", completes at 375,000ms (5 * 27s + 4 * 60s)
    var pAllDone = BreathProtocol.evaluate(BreathProtocol.PROTO_IMST, 373500, 55, 4, 0, BreathProtocol.IMST_CU_5X6, 0);
    Test.assertEqual((pAllDone[:phaseLabel] as String).equals("ALL DONE"), true);
    Test.assertEqual(BreathProtocol.fixedProtocolDurationSec(BreathProtocol.PROTO_IMST, BreathProtocol.IMST_CU_5X6), 375);

    var pEnd = BreathProtocol.evaluate(BreathProtocol.PROTO_IMST, 375000, 55, 4, 0, BreathProtocol.IMST_CU_5X6, 0);
    Test.assertEqual(pEnd[:isComplete] as Boolean, true);
    return true;
}

(:test)
function quadratureCoherenceIsPhaseInvariantBoundedAndIdentifiesPeakResonanceStage(logger as Test.Logger) as Boolean {
    var eng = new BiofeedbackEngine();
    Test.assert(eng.hrvRmssd() == null);
    Test.assert(eng.coherencePct() == null);
    Test.assert(eng.bestResonanceStage() == null);

    // Feed 3 breath cycles (30 beats) with a clean 22-BPM peak-to-trough RSA sine wave shifted by 1.9 rad (~109 deg,
    // matching Lehrer et al. 2020 clinical baroreflex phase lead) during Stage 2 (5.5 br/min):
    var phaseShift = 1.90f;
    var twoPi = 6.2831853f;
    var nowMs = 1000;
    for (var c = 0; c < 3; c++) {
        for (var k = 0; k < 10; k++) {
            var angle = twoPi * (k.toFloat() / 10.0f);
            var targetBpm = 68.0f + 11.0f * Math.cos(angle - phaseShift).toFloat(); // 57..79 BPM (22 BPM swing!)
            var rrMs = Fmt.round(60000.0f / targetBpm);
            nowMs += rrMs;
            eng.onRrIntervals([rrMs] as Array<Number>, c, angle, 2, true, false, nowMs);
        }
        eng.onActiveSecondTick(c * 10 + 10, c + 1, 2, true, false, nowMs);
    }

    var coh = eng.coherencePct();
    Test.assert(coh != null);
    Test.assert((coh as Number) >= 92 && (coh as Number) <= 100);

    var rsa = eng.meanRsaSwingBpm();
    Test.assert(rsa != null);
    Test.assert((rsa as Float) >= 19.5f && (rsa as Float) <= 23.0f);

    var rmssd = eng.hrvRmssd();
    Test.assert(rmssd != null && (rmssd as Number) > 25);

    // Feed smaller 6-BPM RSA swing during Stage 0 (6.5 br/min) -> Stage 2 (5.5 br/min) MUST win Resonance Finder!
    for (var c2 = 3; c2 < 6; c2++) {
        for (var m = 0; m < 10; m++) {
            var ang2 = twoPi * (m.toFloat() / 10.0f);
            var bpm2 = 70.0f + 3.0f * Math.cos(ang2).toFloat();
            var rr2 = Fmt.round(60000.0f / bpm2);
            nowMs += rr2;
            eng.onRrIntervals([rr2] as Array<Number>, c2, ang2, 0, true, false, nowMs);
        }
        eng.onActiveSecondTick(60, c2 + 1, 0, true, false, nowMs);
    }

    Test.assertEqual(eng.bestResonanceStage(), 2);
    Test.assertEqual(eng.bestResonanceRateX10(), 55);

    // Phase 2 Guard: 180-deg inverted anti-phase HR (plunging on inhale, peaking on exhale) MUST be rejected as 0% coherence!
    eng.reset();
    var tAnti = 20000;
    for (var ca = 0; ca < 2; ca++) {
        for (var ka = 0; ka < 10; ka++) {
            var angA = twoPi * (ka.toFloat() / 10.0f);
            var bpmA = 68.0f - 11.0f * Math.sin(angA).toFloat();
            var rrA = Fmt.round(60000.0f / bpmA);
            tAnti += rrA;
            eng.onRrIntervals([rrA] as Array<Number>, ca, angA, 1, true, false, tAnti);
        }
    }
    Test.assertEqual(eng.coherencePct(), 0);

    // Stage boundary attribution: last breath of Stage 0 MUST NOT leak into Stage 1 when cycleIdx increments at stage transition!
    eng.reset();
    var tStg = 50000;
    for (var kb = 0; kb < 8; kb++) {
        var angB = twoPi * (kb.toFloat() / 8.0f);
        var bpmB = 68.0f + 9.0f * Math.sin(angB).toFloat();
        var rrB = Fmt.round(60000.0f / bpmB);
        tStg += rrB;
        eng.onRrIntervals([rrB] as Array<Number>, 0, angB, 0, true, false, tStg);
    }
    // Stage transitions 0 -> 1 on new cycleIdx=20 (unscored washout of Stage 1): previous breath belongs to Stage 0!
    eng.onRrIntervals([880] as Array<Number>, 20, 0.1f, 1, false, false, tStg + 900);
    Test.assert(eng.stageMeanRsa(0) != null);
    Test.assert(eng.stageMeanRsa(1) == null);
    return true;
}

(:test)
function imstInterSetHeartRateRecoveryDropMeasuresPeakToRestDeceleration(logger as Test.Logger) as Boolean {
    var eng = new BiofeedbackEngine();
    // End of loaded IMST set at 96 BPM (RR = 625ms)
    eng.onRrIntervals([650, 640, 630, 625] as Array<Number>, 5, 1.5f, 0, true, false, 35000);
    // Transition into 60s IMST rest
    eng.onActiveSecondTick(36, 6, 0, false, true, 36000);
    // Vagal recovery during rest drops HR down to 72 BPM (RR = 833ms) in smooth physiological steps
    eng.onRrIntervals([660, 700, 745, 790, 833] as Array<Number>, 6, 0.0f, 0, false, true, 55000);

    var drop = eng.lastImstRecoveryDropBpm();
    Test.assert(drop != null);
    Test.assert((drop as Number) >= 22 && (drop as Number) <= 25);
    Test.assertEqual(eng.bestImstRecoveryDropBpm(), drop);

    // Phase 2 IMST Mueller-Maneuver Confound Guard:
    // In IMST mode, loaded inspiratory work & first 14s of rest MUST suppress rMSSD; >=15s rest cleanly computes vagal rMSSD!
    eng.reset();
    eng.setImstMode(true);
    var ti = 10000;
    for (var w = 0; w < 10; w++) {
        var rrW = (w % 2 == 0) ? 620 : 740;
        ti += rrW;
        eng.onRrIntervals([rrW] as Array<Number>, 1, 1.0f, 0, true, false, ti);
    }
    Test.assert(eng.hrvRmssd() == null); // Suppressed during loaded Mueller work!
    for (var rSec = 1; rSec <= 14; rSec++) {
        ti += 1000;
        eng.onActiveSecondTick(30 + rSec, 6, 0, false, true, ti);
        eng.onRrIntervals([750, 820] as Array<Number>, 6, 0.0f, 0, false, true, ti);
    }
    Test.assert(eng.hrvRmssd() == null); // Suppressed during 15s post-set baroreceptor washout!
    for (var rSec2 = 15; rSec2 <= 22; rSec2++) {
        ti += 1000;
        eng.onActiveSecondTick(30 + rSec2, 6, 0, false, true, ti);
        eng.onRrIntervals([800, 855] as Array<Number>, 6, 0.0f, 0, false, true, ti);
    }
    Test.assert(eng.hrvRmssd() != null && (eng.hrvRmssd() as Number) > 20);
    return true;
}

(:test)
function splitBeatDoubleTriggersAndEmgSpikesNeverSpikeHeartRateFrom77To136(logger as Test.Logger) as Boolean {
    var eng = new BiofeedbackEngine();
    var nowMs = 5000;

    // 1. Establish steady 77 BPM baseline (RR = 780 ms)
    for (var i = 0; i < 6; i++) {
        nowMs += 780;
        eng.onRrIntervals([780] as Array<Number>, 0, 0.5f, 0, true, false, nowMs);
    }
    Test.assertEqual(eng.instantaneousBpm(), 77);

    // 2. Same-packet split beat [390, 390] (raw = 154 BPM!) -> recombined to 780 ms (77 BPM)
    nowMs += 780;
    eng.onRrIntervals([390, 390] as Array<Number>, 0, 1.0f, 0, true, false, nowMs);
    var hrAfterSamePkt = eng.instantaneousBpm() as Number;
    Test.assert(hrAfterSamePkt >= 75 && hrAfterSamePkt <= 79);

    // 3. Cross-packet split beat [440] then [440] (exact 77 >> 136 BPM T-wave split!) -> recombined to 880 ms
    nowMs += 440;
    eng.onRrIntervals([440] as Array<Number>, 0, 1.5f, 0, true, false, nowMs);
    Test.assert((eng.instantaneousBpm() as Number) <= 79);
    nowMs += 440;
    eng.onRrIntervals([440] as Array<Number>, 0, 1.8f, 0, true, false, nowMs);
    var hrAfterCrossPkt = eng.instantaneousBpm() as Number;
    Test.assert(hrAfterCrossPkt >= 70 && hrAfterCrossPkt <= 79);

    // 4. Sub-270ms early chest-EMG split [230, 550] & 3-way chatter [200, 210, 370] -> recombined to 780 ms
    nowMs += 780;
    eng.onRrIntervals([230, 550] as Array<Number>, 1, 0.4f, 0, true, false, nowMs);
    Test.assert((eng.instantaneousBpm() as Number) <= 79);

    nowMs += 780;
    eng.onRrIntervals([200, 210, 370] as Array<Number>, 1, 0.9f, 0, true, false, nowMs);
    Test.assert((eng.instantaneousBpm() as Number) <= 79);

    // 5. Orphaned short glitch [410] followed by normal [780, 780] -> 410 dropped, never spikes to 146 BPM
    nowMs += 410;
    eng.onRrIntervals([410] as Array<Number>, 1, 1.4f, 0, true, false, nowMs);
    Test.assert((eng.instantaneousBpm() as Number) <= 79);
    nowMs += 780;
    eng.onRrIntervals([780, 780] as Array<Number>, 1, 2.0f, 0, true, false, nowMs);
    var hrFinal = eng.instantaneousBpm() as Number;
    Test.assert(hrFinal >= 73 && hrFinal <= 79);

    // Commit cycle -> RSA swing must NOT be corrupted by a fake 136 BPM peak!
    eng.onActiveSecondTick(15, 2, 0, true, false, nowMs + 200);
    var rsa = eng.lastRsaSwingBpm();
    if (rsa != null) {
        Test.assert((rsa as Float) <= 12.0f);
    }

    // 6. Anti-harmonic 1/2x lock guard: missed beat 800ms at Beat 0 followed by real 400ms (150 BPM) IMST beats
    //    MUST NOT recombine forever into 75 BPM!
    eng.reset();
    var t2 = 40000;
    eng.onRrIntervals([800, 400, 400, 400] as Array<Number>, 0, 0.5f, 0, true, false, t2);
    for (var s = 0; s < 5; s++) {
        t2 += 1200;
        eng.onRrIntervals([400, 400, 400] as Array<Number>, 1, 1.0f, 0, true, false, t2);
    }
    var hiBpm = eng.instantaneousBpm();
    Test.assert(hiBpm != null && (hiBpm as Number) >= 142 && (hiBpm as Number) <= 156);
    return true;
}
