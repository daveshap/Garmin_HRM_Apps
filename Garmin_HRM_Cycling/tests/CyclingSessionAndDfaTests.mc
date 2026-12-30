import Toybox.Activity;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Test;

// Unit tests for CyclingSession, 2-Layer Stamina Cap, DFA Alpha-1 Float32 Engine,
// HR Sanitizer, Mode Carousel, Display Power Scaling, and Wrap-Safe Timers.

(:test)
function testThreeModesFitNamesAndSubSports(logger as Test.Logger) as Boolean {
    var s = new CyclingSession();
    s.setMode(CyclingSession.MODE_ROAD);
    Test.assert(s.modeName().equals("ROAD"));
    Test.assert(s.fitSessionName().equals("Road Cycling"));
    Test.assert(s.fitSessionName().length() <= 15);
    Test.assertEqual(s.fitSubSport(), Activity.SUB_SPORT_ROAD);
    Test.assertEqual(s.phase(), CyclingSession.PHASE_LOBBY);

    s.stepMode(1);
    Test.assert(s.modeName().equals("GRAVEL"));
    Test.assert(s.fitSessionName().equals("Gravel Ride"));
    Test.assert(s.fitSessionName().length() <= 15);
    Test.assertEqual(s.fitSubSport(), Activity.SUB_SPORT_GRAVEL_CYCLING);
    Test.assertEqual(s.phase(), CyclingSession.PHASE_LOBBY);

    s.stepMode(1);
    Test.assert(s.modeName().equals("MTB"));
    Test.assert(s.fitSessionName().equals("Mountain Bike"));
    Test.assert(s.fitSessionName().length() <= 15);
    Test.assertEqual(s.fitSubSport(), Activity.SUB_SPORT_MOUNTAIN);

    s.stepMode(1);
    Test.assertEqual(s.mode(), CyclingSession.MODE_ROAD); // Wraps cleanly
    return true;
}

(:test)
function testDfaAlpha1AndTwoLayerStaminaCap(logger as Test.Logger) as Boolean {
    var s = new CyclingSession();
    var ce = s.cardio;

    // Feed 110 clean correlated respiratory-modulated R-R beats (fresh aerobic state -> a1 > 0.78)
    var tMs = 10000;
    for (var i = 0; i < 110; i++) {
        var ph = (i.toFloat() / 11.0f) * 6.283185f;
        var rr = 760 + Fmt.round(34.0f * Math.sin(ph).toFloat());
        tMs += rr;
        ce.onSystemRrIntervals([rr] as Array<Number>, true, tMs);
    }
    ce.onSecondTick(tMs, true, true, 125, 15);
    var a1 = ce.dfaAlpha1();
    var rawStam = ce.staminaPct();
    Test.assert(a1 != null && (a1 as Float) > 0.75f);
    Test.assert(rawStam != null && (rawStam as Number) >= 85);

    // Simulate climb durability drop capping Max Tank below rawStam (10m warmup + 25s onset + 20m separation)
    s.power.configure(CyclingPowerEngine.MODE_ROAD, 79.0f, 9.0f);
    s.power.setRestingHr(55);
    var dist = 4000.0f;
    var alt = 100.0f;
    for (var c1 = 601; c1 <= 705; c1++) {
        dist += 3.8f;
        alt += 3.8f * 0.065f;
        s.power.onSecondTick(c1 * 1000, c1, true, 3.8f, dist, alt, 0.0f, 101000.0f, null, 20.0f, 0.0f, null, null, null, true, 145, 25);
    }
    for (var c2 = 1980; c2 <= 2085; c2++) {
        dist += 3.8f;
        alt += 3.8f * 0.065f;
        s.power.onSecondTick(c2 * 1000, c2, true, 3.8f, dist, alt, 0.0f, 101000.0f, null, 28.0f, 0.0f, null, null, null, true, 178, 38);
    }
    s.power.flushSegmentOnSave(2085);

    var cap = s.power.durabilityCeilingPct();
    var effStam = s.effectiveStaminaPct();
    logger.debug("rawStam=" + rawStam + " cap=" + cap + " effStam=" + effStam);
    Test.assert(cap < (rawStam as Number));
    Test.assertEqual(effStam, cap); // Layer-2 ceiling caps effective stamina cleanly!
    return true;
}

(:test)
function testHrSanitizerAndPauseMenuVisibility(logger as Test.Logger) as Boolean {
    var s = new CyclingSession();
    s.setSystemHrSampleForTest(78, 10000);
    // Isolated 1-second 78 -> 142 BPM static spike must be rejected
    Test.assert(!s.acceptSanitizedSystemHr(142, 11000));
    Test.assert(!s.acceptSanitizedSystemHr(142, 11500)); // 2-Hz duplicate within 700ms does not advance reject counter
    // Normal 82 BPM accepted cleanly
    Test.assert(s.acceptSanitizedSystemHr(82, 12000));

    // Pause menu hides Reconnect HRM when strap is connected (ENG-023 / Bible §6)
    Test.assert(!CyclingDelegate.shouldShowPauseReconnect(true));
    Test.assert(CyclingDelegate.shouldShowPauseReconnect(false));
    return true;
}

(:test)
function testDisplayModeScalingAndFormatting(logger as Test.Logger) as Boolean {
    // DISPLAY_OFF = 0 Hz, DISPLAY_LOW_POWER = 0.2 Hz (every 5s + immediate transition)
    Test.assert(!CyclingSession.shouldRequestDisplayUpdate(CyclingSession.DISPLAY_OFF, 5, CyclingSession.DISPLAY_OFF, true));
    Test.assert(CyclingSession.shouldRequestDisplayUpdate(CyclingSession.DISPLAY_LOW_POWER, 1, CyclingSession.DISPLAY_HIGH_POWER, false));
    Test.assert(!CyclingSession.shouldRequestDisplayUpdate(CyclingSession.DISPLAY_LOW_POWER, 2, CyclingSession.DISPLAY_LOW_POWER, false));
    Test.assert(CyclingSession.shouldRequestDisplayUpdate(CyclingSession.DISPLAY_LOW_POWER, 5, CyclingSession.DISPLAY_LOW_POWER, false));

    // 32-bit timer rollover across 2,147,483,647 -> -2,147,483,648
    var dtWrap = Fmt.elapsedMs(-2147483640, 2147483640);
    Test.assertEqual(dtWrap, 16);

    // Cycling speed & watts formatting
    Test.assert(Fmt.speedValue(8.9408f, false).equals("20.0"));
    Test.assert(Fmt.speedValue(10.0f, true).equals("36.0"));
    Test.assert(Fmt.speedValue(0.10f, false).equals("0.0"));
    Test.assert(Fmt.wattsDisplay(245, false).equals("245 W"));
    Test.assert(Fmt.wattsDisplay(215, true).equals("~215 W"));
    Test.assert(Fmt.wattsDisplay(0, true).equals("0 W"));
    Test.assert(Fmt.wattsDisplay(null, true).equals("-- W"));

    // Personal biking ZoneTracker verification
    var zt = new ZoneTracker([95, 115, 134, 152, 170, 188] as Array<Number>);
    Test.assertEqual(zt.zoneForBpm(90), 0);
    Test.assertEqual(zt.zoneForBpm(140), 3);
    Test.assertEqual(zt.zoneForBpm(176), 5);
    return true;
}

(:test)
function testLobbyBackgroundSuspendAndIdleAutoSleep(logger as Test.Logger) as Boolean {
    var s = new CyclingSession();
    s.startAppServices();
    var t0 = System.getTimer();
    s.notifyUserInteraction(t0);
    Test.assertEqual(s.areRuntimeServicesActive(), true);
    Test.assertEqual(s.isGpsHardwareEnabled(), true);

    s.setAppActive(false);
    Test.assertEqual(s.areRuntimeServicesActive(), false);
    Test.assertEqual(s.isGpsHardwareEnabled(), false);
    Test.assertEqual(s.hrm.isRadioActive(), false);

    s.setAppActive(true);
    Test.assertEqual(s.areRuntimeServicesActive(), true);

    var t1 = System.getTimer();
    s.notifyUserInteraction(t1);
    Test.assertEqual(s.checkLobbyIdleSleep(t1 + 185000, CyclingSession.DISPLAY_OFF), true);
    Test.assertEqual(s.isLobbySleeping(), true);
    Test.assertEqual(s.areRuntimeServicesActive(), false);
    Test.assertEqual(s.isGpsHardwareEnabled(), false);

    s.notifyUserInteraction(t1 + 190000);
    Test.assertEqual(s.isLobbySleeping(), false);
    Test.assertEqual(s.areRuntimeServicesActive(), true);

    // Verify Bug #12 Fix (Active-Ride 48s Backlight Wrist-Raise Reset) + 15m Paused Prompt + 5m Saved Auto-Exit!
    var origAwake = s.maxAwakeEnabled();
    if (!origAwake) { s.toggleMaxAwake(); }
    s.hrm.onExternalHrPacket(130, "BLE", 0, t1 + 191000);
    s.requestStartFromLobby();
    Test.assertEqual(s.phase(), CyclingSession.PHASE_ACTIVE);
    var tb = System.getTimer() + 5000;
    s.notifyUserInteraction(tb);
    s.manageScreenKeepAwake(tb + 49000, CyclingSession.DISPLAY_HIGH_POWER, CyclingSession.DISPLAY_HIGH_POWER);
    Test.assert(s.isKeepAwakeCoolingDownForTest());
    s.manageScreenKeepAwake(tb + 50000, CyclingSession.DISPLAY_LOW_POWER, CyclingSession.DISPLAY_HIGH_POWER);
    var pBeforeRaise = s.backlightPulseCountForTest();
    s.manageScreenKeepAwake(tb + 55000, CyclingSession.DISPLAY_HIGH_POWER, CyclingSession.DISPLAY_LOW_POWER);
    Test.assert(!s.isKeepAwakeCoolingDownForTest());
    Test.assert(s.backlightPulseCountForTest() > pBeforeRaise);

    s.pauseSession();
    var tp = System.getTimer();
    Test.assertEqual(s.checkPausedInactivityForTest(tp + 901000), true);
    Test.assert(s.isPausePromptPending());
    Test.assert(!s.isGpsHardwareEnabled());
    s.acknowledgeStillExercising();
    Test.assert(!s.isPausePromptPending());
    Test.assert(s.isGpsHardwareEnabled());

    s.saveSession();
    Test.assert(s.isSavedAutoExitArmed());
    s.returnToLobby();
    Test.assert(!s.isSavedAutoExitArmed());

    if (!origAwake) { s.toggleMaxAwake(); }
    s.stopAppServices();
    return true;
}
