import Toybox.Lang;
import Toybox.Test;

(:test)
function textbookRmssdRejectsSpikesPreservesHighVagalSwingsAndExpiresCleanly(logger as Test.Logger) as Boolean {
    var ce = new DfaStaminaEngine();

    // 1. Wrist optical intervals MUST be strictly quarantined when strapConnected == false
    ce.onSystemRrIntervals([800, 820, 790, 810, 800, 785], false, 1000);
    Test.assertEqual(ce.cleanBeatCount(), 0);
    Test.assert(ce.hrvRmssd() == null);

    // 2. Feed 6 clean beats alternating by +/- 180 ms around 1000 ms (910, 1090, ...):
    //    - Within 24% of 1000 ms median, consecutive delta = 180 ms.
    //    - Exact textbook sqrt(mean(d^2)) == 180 ms with zero IIR lag fudge!
    var tMs = 2000;
    for (var i = 0; i < 6; i++) {
        var rr = (i % 2 == 0) ? 910 : 1090;
        tMs += rr;
        ce.ingestRawRr(rr, tMs);
    }
    ce.onSecondTick(tMs, true, true, 60, 14);
    Test.assertEqual(ce.cleanBeatCount(), 6);
    Test.assertEqual(ce.hrvRmssd(), 180);

    // 3. Single ectopic / dry-pad spike (1650 ms vs ~1000 ms median, > 24%) MUST be rejected
    //    and MUST break consecutive-pair adjacency so non-adjacent beats are not differenced!
    ce.ingestRawRr(1650, tMs + 1650);
    Test.assertEqual(ce.cleanBeatCount(), 6);

    // 4. Cross-packet split beat [500] + [500] (~1000 ms cardiac cycle double-triggered by T-wave)
    //    MUST recombine cleanly into 1000 ms!
    ce.ingestRawRr(500, tMs + 2150);
    Test.assertEqual(ce.cleanBeatCount(), 6);
    ce.ingestRawRr(500, tMs + 2650);
    Test.assertEqual(ce.cleanBeatCount(), 7);

    // 5. Stale R-R stream (> 10,000 ms without new beats) MUST expire to null ("--")
    ce.onSecondTick(tMs + 14000, true, true, 62, 14);
    Test.assert(ce.hrvRmssd() == null);

    return true;
}

(:test)
function respirationUsesPureNativeFirstbeatWithoutSyntheticRsaFallback(logger as Test.Logger) as Boolean {
    var ce = new DfaStaminaEngine();

    // Feed rhythmic R-R beats with sysRespBrpm = null:
    // MUST return null ("--"), NEVER a synthetic home-rolled RSA zero-crossing guess!
    var tMs = 5000;
    for (var i = 0; i < 20; i++) {
        var rr = (i % 4 < 2) ? 730 : 770;
        tMs += rr;
        ce.ingestRawRr(rr, tMs);
    }
    ce.onSecondTick(tMs, true, true, 80, null);
    Test.assert(ce.breathingRateBrpm() == null);

    // When Garmin's native Firstbeat chest-strap respirationRate provides 24 br/min:
    // MUST pass through exact 24 br/min unmodified!
    ce.onSecondTick(tMs + 1000, true, true, 80, 24);
    Test.assertEqual(ce.breathingRateBrpm(), 24);

    // When strap disconnects, both breathingRateBrpm and hrvRmssd MUST return null ("--")
    ce.onSecondTick(tMs + 3000, true, false, 82, 24);
    Test.assert(ce.breathingRateBrpm() == null);
    Test.assert(ce.hrvRmssd() == null);

    return true;
}

(:test)
function dfaAlpha1AndStaminaFusionTrackCruiseSurgeRampAndWallAccurately(logger as Test.Logger) as Boolean {
    var ce = new DfaStaminaEngine();
    ce.resetForNewWorkout();

    // 1. Before DFA_MIN_BEATS (90) beats: dfaAlpha1, strainPct, and staminaPct MUST remain strictly null (STAM_SYNCING)
    var nowMs = 5000;
    for (var w = 0; w < 50; w++) {
        nowMs += 750;
        ce.ingestRawRr(750 + ((w % 2 == 0) ? 14 : -14), nowMs);
    }
    ce.onSecondTick(nowMs, true, true, 80, 19);
    Test.assert(ce.dfaAlpha1() == null);
    Test.assert(ce.staminaPct() == null);
    Test.assertEqual(ce.staminaState(), DfaStaminaEngine.STAM_SYNCING);

    // 2. Aerobic Cruise: feed 130 correlated AR(1) beats (alpha1 >= 0.85) + calm 19 br/min breathing
    ce.resetForNewWorkout();
    nowMs = 10000;
    var seed = 13579;
    var arState = 0.0f;
    for (var i = 0; i < 130; i++) {
        seed = ((seed * 1103515245) + 12345) & 0x7FFFFFFF;
        var noise = (((seed % 1000).toFloat() / 500.0f) - 1.0f) * 24.0f;
        arState = 0.68f * arState + noise;
        var rr = 720 + Fmt.round(arState);
        nowMs += rr;
        ce.ingestRawRr(rr, nowMs);
    }
    for (var t = 0; t < 6; t++) {
        nowMs += 1000;
        ce.onSecondTick(nowMs, true, true, 84, 19);
    }
    var a1Cruise = ce.dfaAlpha1();
    Test.assert(a1Cruise != null);
    Test.assertEqual((a1Cruise as Float) >= 0.82f, true);
    var stamCruise = ce.staminaPct();
    Test.assert(stamCruise != null);
    Test.assertEqual((stamCruise as Number) >= 70, true);
    Test.assertEqual(ce.staminaState(), DfaStaminaEngine.STAM_CRUISE);

    // 3. Acute Respiratory Surge on sudden steep pitch (BR jumps to 42 br/min before 2-min alpha1 drops)
    for (var s = 0; s < 15; s++) {
        nowMs += 500;
        seed = ((seed * 1103515245) + 12345) & 0x7FFFFFFF;
        var noise2 = (((seed % 1000).toFloat() / 500.0f) - 1.0f) * 20.0f;
        arState = 0.66f * arState + noise2;
        ce.ingestRawRr(650 + Fmt.round(arState), nowMs);
        nowMs += 500;
        ce.onSecondTick(nowMs, true, true, 128, 42);
    }
    Test.assertEqual(ce.staminaState(), DfaStaminaEngine.STAM_SURGE);
    Test.assertEqual((ce.staminaPct() as Number) < (stamCruise as Number), true);

    // 4. Redline / Hitting the Wall: anti-correlated high-stress beats (alpha1 < 0.50) + 48 br/min
    //    Even superimposed on a steep hill-climb HR ramp (520 -> 360 ms), zero-phase detrending
    //    and centered Float32 box residuals prevent ramp drift from inflating alpha1!
    ce.resetForNewWorkout();
    nowMs = 200000;
    var acState = 0.0f;
    for (var k = 0; k < 360; k++) {
        seed = ((seed * 1103515245) + 12345) & 0x7FFFFFFF;
        var wn = (((seed % 1000).toFloat() / 500.0f) - 1.0f) * 11.0f;
        acState = -0.52f * acState + wn;
        var rampBase = 490 - ((k * 160) / 360);
        var rrWall = rampBase + Fmt.round(acState);
        nowMs += rrWall;
        ce.ingestRawRr(rrWall, nowMs);
    }
    for (var tw = 0; tw < 8; tw++) {
        nowMs += 1000;
        ce.onSecondTick(nowMs, true, true, 168, 48);
    }
    var a1Wall = ce.dfaAlpha1();
    Test.assert(a1Wall != null);
    Test.assertEqual((a1Wall as Float) < 0.50f, true);
    Test.assertEqual(ce.staminaState(), DfaStaminaEngine.STAM_WALL);
    Test.assertEqual((ce.staminaPct() as Number) <= 22, true);

    // 5. Strap dropout immediately blanks dfaAlpha1 and staminaPct (zero wrist OHR fabrication!)
    ce.onSecondTick(nowMs + 1000, true, false, 166, 48);
    Test.assert(ce.dfaAlpha1() == null);
    Test.assert(ce.staminaPct() == null);
    Test.assertEqual(ce.staminaState(), DfaStaminaEngine.STAM_NO_STRAP);

    return true;
}
