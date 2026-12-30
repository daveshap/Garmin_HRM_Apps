import Toybox.Lang;
import Toybox.Test;
import Toybox.WatchUi;

// Shared Phase 1 Regression Suite verifying `shared/core/` modules on FR965 VM:
//  - CoreFmt zero-alloc 32-bit signed wraparound & unified null contract
//  - FullSeriesBuffer committed-bucket min/max recomputation on fold
//  - RrArtifactFilter anti-1/2x permanent sub-harmonic lock fix + adjacency + interpolation
//  - HrSanitizer 700ms 2-Hz dedupe + erratic spike burst rejection + 5s grace
//  - HrmManager paused BLE candidate cadence + mExternalProofAlive + full stopListening reset
//  - TouchSwipeRouter SWIPE_RIGHT isolation from physical BACK + time-bounded drag suppression

(:test)
function testSharedCoreFmtAndFullSeriesBuffer(logger as Test.Logger) as Boolean {
    Test.assertEqual(CoreFmt.elapsedMs(-2147483640, 2147483640), 16);
    Test.assertEqual(CoreFmt.elapsedMs(-2147482796, 2147483000), 1500);
    Test.assertEqual(CoreFmt.elapsedMs(-799998500, -800000000), 1500);
    Test.assertEqual(CoreFmt.elapsedMs(1000, 1500), 0);
    Test.assertEqual(CoreFmt.elapsedMs(5000, null), CoreFmt.ELAPSED_UNSET);
    Test.assertEqual(CoreFmt.pulseSecondOn(0), true);
    Test.assertEqual(CoreFmt.pulseSecondOn(1000), false);
    Test.assert(CoreFmt.pulseSecondOn(-800000000) != CoreFmt.pulseSecondOn(-799999000));

    var buf = new FullSeriesBuffer();
    Test.assertEqual(buf.hasValidData(), false);
    Test.assert(buf.minValue() == null);
    // Push 180 points: slot 0 has a 1-second spike (200), slot 1 is 100, rest are 100
    buf.pushSecond(200);
    for (var i = 1; i < 180; i++) {
        buf.pushSecond(100);
    }
    Test.assertEqual(buf.maxValue(), 200);
    // Pushing 181st second folds pairs -> [150, 100, ..., 100]: maxValue MUST recompute to 150 (not stay stale 200!)
    buf.pushSecond(100);
    Test.assertEqual(buf.stepSeconds(), 2);
    Test.assertEqual(buf.maxValue(), 150);
    Test.assertEqual(buf.minValue(), 100);
    return true;
}

(:test)
function testSharedRrArtifactFilterPreventsPermanentHalfSpeedLock(logger as Test.Logger) as Boolean {
    var f = new RrArtifactFilter(0.24f, 0.14f, 1400.0f);
    var t = 10000;

    // 1. Seed 5-beat anchor at 1000 ms (60 BPM)
    for (var i = 0; i < 5; i++) {
        t += 1000;
        var out = f.ingest(1000, t);
        Test.assertEqual(out, 1000);
    }

    // 2. Single ectopic spike (1650 ms) is rejected, breaks adjacency, AND provides interpolated median (1000)
    t += 1650;
    Test.assert(f.ingest(1650, t) == null);
    Test.assertEqual(f.lastOutcome(), RrArtifactFilter.RESULT_REJECTED);
    Test.assertEqual(f.lastInterpolatedRr(), 1000);

    // Next normal beat MUST have lastBeatWasAdjacent() == false so rMSSD skips the missing beat!
    t += 1000;
    Test.assertEqual(f.ingest(1000, t), 1000);
    Test.assertEqual(f.lastBeatWasAdjacent(), false);
    t += 1000;
    Test.assertEqual(f.ingest(1000, t), 1000);
    Test.assertEqual(f.lastBeatWasAdjacent(), true);

    // 3. CRITICAL REGRESSION: True HR doubling (60 -> 120 BPM = 500 ms beats) MUST break out of
    //    split-beat recombination after 2 pairs and re-anchor cleanly at 500 ms (NEVER lock at 1/2x!)
    var reanchoredTo500 = false;
    for (var k = 0; k < 10; k++) {
        t += 500;
        var r = f.ingest(500, t);
        if (r != null && (r as Number) == 500) {
            reanchoredTo500 = true;
            break;
        }
    }
    Test.assert(reanchoredTo500);
    return true;
}

(:test)
function testSharedHrSanitizerRejectsErraticBurstsAndRespectsGrace(logger as Test.Logger) as Boolean {
    var s = new HrSanitizer();
    s.seedForTest(78, 10000);

    // Isolated spike + 2-Hz duplicate within 700ms rejected
    Test.assertEqual(s.accept(142, 11000), false);
    Test.assertEqual(s.accept(142, 11400), false);

    // Erratic wild spikes (140, 210, 135, 225) MUST NOT pass on Tick 4 because they are mutually inconsistent!
    Test.assertEqual(s.accept(140, 12000), false);
    Test.assertEqual(s.accept(210, 13000), false);
    Test.assertEqual(s.accept(135, 14000), false);
    Test.assertEqual(s.accept(225, 15000), false);
    Test.assertEqual(s.freshHr(15000, 6000), 78);

    // 4 mutually consistent elevated ticks (150, 152, 154, 153) DO step-change cleanly
    s.seedForTest(78, 20000);
    Test.assertEqual(s.accept(150, 21000), false);
    Test.assertEqual(s.accept(152, 22000), false);
    Test.assertEqual(s.accept(154, 23000), false);
    Test.assertEqual(s.accept(153, 24000), true);
    Test.assertEqual(s.freshHr(24000, 1800), 153);

    // Grace window allows immediate jump on reconnect/start
    s.seedForTest(78, 30000);
    s.armGrace(30000, 5000);
    Test.assertEqual(s.accept(158, 31000), true);
    return true;
}

(:test)
function testSharedHrmManagerPausedReconnectAndTouchSwipeRouter(logger as Test.Logger) as Boolean {
    // 1. Paused BLE reconnect candidate rest gap (1.5s) is strictly << 22s candidate window (no livelock!)
    var candGap = HrmManager.computeBleScanRestGapMsEx(HrmManager.STATE_DROPPED, true, true);
    Test.assertEqual(candGap, HrmManager.PASSIVE_SCAN_REST_CANDIDATE_MS);
    Test.assert(candGap < HrmManager.CANDIDATE_MAX_SPAN_MS);

    // 2. External proof keepalive prevents false 30s drop on quiet/Secure BLE
    var hrm = new HrmManager();
    hrm.setEmitOwnAlerts(false);
    hrm.onSecondTickWithHr(1000, true, 120);
    hrm.onExternalHrPacket(120, "BLE", 0, 1000);
    Test.assert(hrm.isConnected());
    hrm.setExternalProofAlive(true);
    hrm.onSecondTickWithHr(40000, true, 125); // 39s since last BLE advert, still alive!
    Test.assert(hrm.isConnected());

    // stopListening() resets protocol and state cleanly
    hrm.stopListening();
    Test.assertEqual(hrm.state(), HrmManager.STATE_SEARCHING);
    Test.assert(hrm.protocol().equals(""));

    // 3. TouchSwipeRouter isolates FR965 SWIPE_RIGHT from physical BACK
    var router = new TouchSwipeRouter();
    // Without prior KEY_ESC press, consumePhysicalBack() returns false (SWIPE_RIGHT!)
    Test.assertEqual(router.consumePhysicalBack(5000), false);
    // Genuine physical KEY_ESC returns true
    router.noteKeyPressed(WatchUi.KEY_ESC, 6000);
    Test.assertEqual(router.consumePhysicalBack(6050), true);
    // Drag followed by trailing OS swipe fires ONCE and suppresses within 280ms, then expires cleanly
    Test.assertEqual(router.simulateDragThenTrailingSwipeForTest(227, 320, 227, 200, 10000), TouchSwipeRouter.TURN_NEXT);
    Test.assertEqual(router.isDragSuppressActive(10100), true);
    Test.assertEqual(router.isDragSuppressActive(10350), false);
    return true;
}

(:test)
function testSharedDisplayPowerGuardBacklightCapLobbyWakePausedAndSavedTimers(logger as Test.Logger) as Boolean {
    // 1. Biofeedback/Mobility mode (allowAodAutoRewake = true):
    //    AOD auto-rewake MUST NOT refresh mLastRealUserInteractMs (fixes infinite overnight backlight loop!)
    var gBio = new DisplayPowerGuard(true);
    gBio.startFreshKeepAwakeWindow(10000, true);
    Test.assertEqual(gBio.lastRealUserInteractMs(), 10000);
    // Hit 48s cap -> cooldown -> 5s AOD rest -> auto-rewake at t=64000
    gBio.manageKeepAwake(58500, DisplayPowerGuard.DISPLAY_HIGH_POWER, DisplayPowerGuard.DISPLAY_HIGH_POWER, true, true, true);
    Test.assertEqual(gBio.isCoolingDown(), true);
    gBio.manageKeepAwake(59000, DisplayPowerGuard.DISPLAY_LOW_POWER, DisplayPowerGuard.DISPLAY_HIGH_POWER, true, true, true);
    gBio.manageKeepAwake(64500, DisplayPowerGuard.DISPLAY_LOW_POWER, DisplayPowerGuard.DISPLAY_LOW_POWER, true, true, true);
    Test.assertEqual(gBio.isCoolingDown(), false);
    // Next tick transitions LOW_POWER -> HIGH_POWER right after our own auto-rewake: MUST keep mLastRealUserInteractMs == 10000!
    gBio.manageKeepAwake(65000, DisplayPowerGuard.DISPLAY_HIGH_POWER, DisplayPowerGuard.DISPLAY_LOW_POWER, true, true, true);
    Test.assertEqual(gBio.lastRealUserInteractMs(), 10000);

    // Past 15 min (900,000ms) since genuine user interaction at t=10000 -> AOD rest MUST NOT auto-rewake!
    gBio.manageKeepAwake(920000, DisplayPowerGuard.DISPLAY_HIGH_POWER, DisplayPowerGuard.DISPLAY_HIGH_POWER, true, true, true);
    Test.assertEqual(gBio.isCoolingDown(), true);
    var pAtCap = gBio.backlightPulseCount();
    gBio.manageKeepAwake(921000, DisplayPowerGuard.DISPLAY_LOW_POWER, DisplayPowerGuard.DISPLAY_HIGH_POWER, true, true, true);
    gBio.manageKeepAwake(930000, DisplayPowerGuard.DISPLAY_LOW_POWER, DisplayPowerGuard.DISPLAY_LOW_POWER, true, true, true);
    Test.assertEqual(gBio.isCoolingDown(), true);
    Test.assertEqual(gBio.backlightPulseCount(), pAtCap);

    // 2. Outdoor mode (allowAodAutoRewake = false): genuine wrist raise during PHASE_ACTIVE resets 48s cooldown!
    var gOut = new DisplayPowerGuard(false);
    gOut.startFreshKeepAwakeWindow(10000, true);
    gOut.manageKeepAwake(58500, DisplayPowerGuard.DISPLAY_HIGH_POWER, DisplayPowerGuard.DISPLAY_HIGH_POWER, true, true, true);
    Test.assertEqual(gOut.isCoolingDown(), true);
    gOut.manageKeepAwake(59000, DisplayPowerGuard.DISPLAY_LOW_POWER, DisplayPowerGuard.DISPLAY_HIGH_POWER, true, true, true);
    var pBeforeRaise = gOut.backlightPulseCount();
    gOut.manageKeepAwake(66000, DisplayPowerGuard.DISPLAY_LOW_POWER, DisplayPowerGuard.DISPLAY_LOW_POWER, true, true, true);
    Test.assertEqual(gOut.backlightPulseCount(), pBeforeRaise); // Never auto-wakes outdoor watch!
    gOut.manageKeepAwake(67000, DisplayPowerGuard.DISPLAY_HIGH_POWER, DisplayPowerGuard.DISPLAY_LOW_POWER, true, true, true);
    Test.assertEqual(gOut.isCoolingDown(), false);
    Test.assert(gOut.backlightPulseCount() > pBeforeRaise);

    // 3. First-tap Lobby wake consumes event (`true`), second tap passes through (`false`)
    gOut.setLobbySleeping(true);
    Test.assertEqual(gOut.noteRealUserInteraction(70000, true), true);
    Test.assertEqual(gOut.isLobbySleeping(), false);
    Test.assertEqual(gOut.noteRealUserInteraction(71000, true), false);

    // 4. 15-minute Paused inactivity prompt fires once at 900,000 ms and resets cleanly on acknowledge
    gOut.onEnterPaused(100000);
    Test.assertEqual(gOut.checkPausedTimeout(999999), false);
    Test.assertEqual(gOut.checkPausedTimeout(1000000), true);
    Test.assertEqual(gOut.isPausePromptPending(), true);
    Test.assertEqual(gOut.arePauseRadiosConserved(), true);
    Test.assertEqual(gOut.checkPausedTimeout(1005000), false); // Fires once!
    gOut.acknowledgeStillExercising(1010000);
    Test.assertEqual(gOut.isPausePromptPending(), false);
    Test.assertEqual(gOut.checkPausedTimeout(1909999), false);
    Test.assertEqual(gOut.checkPausedTimeout(1910000), true);
    gOut.onLeavePaused();
    Test.assertEqual(gOut.isPausePromptPending(), false);

    return true;
}

(:test)
function testSharedHudPrimitivesColorOrbitAndSmoothers(logger as Test.Logger) as Boolean {
    // 1. RGB lerp endpoints & midpoint + clamping
    Test.assertEqual(HudPrimitives.lerpColor(0x000000, 0xFF8040, 0.0f), 0x000000);
    Test.assertEqual(HudPrimitives.lerpColor(0x000000, 0xFF8040, 1.0f), 0xFF8040);
    Test.assertEqual(HudPrimitives.lerpColor(0x000000, 0xFF8040, -0.5f), 0x000000);
    Test.assertEqual(HudPrimitives.lerpColor(0x000000, 0xFF8040, 1.5f), 0xFF8040);
    Test.assertEqual(HudPrimitives.lerpColor(0x000000, 0x646464, 0.5f), 0x323232);

    // 2. Zero-alloc 4-point burn-in orbit visits all 4 quadrants cleanly (including negative wrapped timer)
    Test.assertEqual(HudPrimitives.aodOrbitX(0), -3);
    Test.assertEqual(HudPrimitives.aodOrbitY(0), -3);
    Test.assertEqual(HudPrimitives.aodOrbitX(15000), 3);
    Test.assertEqual(HudPrimitives.aodOrbitY(15000), -3);
    Test.assertEqual(HudPrimitives.aodOrbitX(30000), 3);
    Test.assertEqual(HudPrimitives.aodOrbitY(30000), 3);
    Test.assertEqual(HudPrimitives.aodOrbitX(45000), -3);
    Test.assertEqual(HudPrimitives.aodOrbitY(45000), 3);

    // 3. Gap-aware 3-point & 5-point binomial smoothers preserve endpoints & skip MISSING
    var vals = [100, 110, 140, FullSeriesBuffer.MISSING, 120] as Array<Number>;
    Test.assert((HudPrimitives.smoothedSample3(vals, 5, 1) - 115.0f).abs() < 0.01f);
    // idx=2 has left=110, center=140, right=MISSING -> (110 + 280)/3 = 130.0
    Test.assert((HudPrimitives.smoothedSample3(vals, 5, 2) - 130.0f).abs() < 0.01f);
    // 5-point endpoints remain exact
    Test.assert((HudPrimitives.smoothedSample5(vals, 5, 0) - 100.0f).abs() < 0.01f);
    Test.assert((HudPrimitives.smoothedSample5(vals, 5, 4) - 120.0f).abs() < 0.01f);
    // idx=2: center=140*6, left1=110*4, left2=100*1, right1=MISSING, right2=120*1 => (840+440+100+120)/12 = 125.0
    Test.assert((HudPrimitives.smoothedSample5(vals, 5, 2) - 125.0f).abs() < 0.01f);

    return true;
}
