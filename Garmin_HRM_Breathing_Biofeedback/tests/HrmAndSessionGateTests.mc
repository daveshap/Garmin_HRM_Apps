import Toybox.Lang;
import Toybox.System;
import Toybox.Test;

(:test)
function strictHrm600StartGateBlocksUnconnectedStartAndAllowsLockedStart(logger as Test.Logger) as Boolean {
    var sess = new BiofeedbackSession();
    sess.startAppServices();

    // 1. Without HRM 600 locked, requestStartFromLobby() MUST strictly refuse to start (even on repeated presses!)
    Test.assertEqual(sess.hrm.isConnected(), false);
    Test.assertEqual(sess.requestStartFromLobby(), false);
    Test.assertEqual(sess.phase(), BiofeedbackSession.PHASE_LOBBY);
    Test.assertEqual(sess.isStrapGateWarningActive(), true);
    Test.assertEqual(sess.requestStartFromLobby(), false);
    Test.assertEqual(sess.phase(), BiofeedbackSession.PHASE_LOBBY);

    // 2. Native-menu paired HRM regression guard: both ANT+ RunningDynamics & passive BLE scanner activate
    Test.assertEqual(sess.hrm.isRadioActive(), true);
    Test.assertEqual(sess.hrm.isAntSearchActive(), true);
    Test.assertEqual(sess.hrm.shouldRunPassiveBleScanner(), true);

    var t0 = System.getTimer();
    sess.hrm.onSecondTickWithHr(t0 + 2500, false, 68);
    Test.assertEqual(sess.hrm.isBleScanning(), true);

    // 3. Lock HRM 600 over BLE -> ANT+ search turns off, onboard wrist OHR suppresses, and START succeeds!
    sess.setSystemHrSampleForTest(68, t0 + 2600);
    sess.hrm.onExternalHrPacket(68, "BLE", 0, t0 + 2600);
    sess.syncOnboardOpticalHrState(t0 + 2600);
    Test.assertEqual(sess.hrm.isConnected(), true);
    Test.assertEqual(sess.hrm.isAntSearchActive(), false);
    Test.assertEqual(sess.isOnboardOpticalHrSuppressed(), true);

    Test.assertEqual(sess.requestStartFromLobby(), true);
    Test.assertEqual(sess.phase(), BiofeedbackSession.PHASE_ACTIVE);

    // 4. High-power active timer runs at silky 15 Hz (66ms); low-power/paused scales to 1 Hz (1000ms); saved shuts down (0 Hz)
    Test.assertEqual(
        BiofeedbackSession.desiredTimerPeriodMs(BiofeedbackSession.PHASE_ACTIVE, BiofeedbackSession.DISPLAY_HIGH_POWER),
        BiofeedbackSession.FAST_UI_PERIOD_MS
    );
    Test.assertEqual(
        BiofeedbackSession.desiredTimerPeriodMs(BiofeedbackSession.PHASE_ACTIVE, BiofeedbackSession.DISPLAY_LOW_POWER),
        BiofeedbackSession.SLOW_LOOP_PERIOD_MS
    );
    Test.assertEqual(
        BiofeedbackSession.desiredTimerPeriodMs(BiofeedbackSession.PHASE_PAUSED, BiofeedbackSession.DISPLAY_HIGH_POWER),
        BiofeedbackSession.SLOW_LOOP_PERIOD_MS
    );

    sess.saveSession();
    Test.assertEqual(sess.phase(), BiofeedbackSession.PHASE_SAVED);
    Test.assertEqual(sess.isSavedAutoExitArmed(), true);
    Test.assertEqual(sess.areRuntimeServicesActive(), false);
    Test.assertEqual(sess.isBeatIntervalListenerActive(), false);
    Test.assertEqual(sess.hrm.isRadioActive(), false);
    Test.assertEqual(sess.hrm.isBleScanning(), false);
    Test.assertEqual(sess.hrm.isAntSearchActive(), false);

    sess.returnToLobby();
    Test.assertEqual(sess.isSavedAutoExitArmed(), false);
    sess.stopAppServices();
    return true;
}

(:test)
function timerWraparoundAndTouchNavigationAcrossAllProtocolsAndPages(logger as Test.Logger) as Boolean {
    // 1. 32-bit signed System.getTimer() wraparound across 2^31-1 -> -2^31 boundary
    Test.assertEqual(Fmt.elapsedMs(-2147482648, 2147482648), 2000);

    var sess = new BiofeedbackSession();
    var del = new BiofeedbackDelegate(sess);

    // 2. Lobby swipe cycles all 5 protocols cleanly
    sess.setProtocol(BreathProtocol.PROTO_RESONANCE);
    del.stepByDirection(1);
    Test.assertEqual(sess.protocol(), BreathProtocol.PROTO_BOX);
    del.stepByDirection(1);
    Test.assertEqual(sess.protocol(), BreathProtocol.PROTO_DOWNSHIFT);
    del.stepByDirection(1);
    Test.assertEqual(sess.protocol(), BreathProtocol.PROTO_RES_FINDER);
    del.stepByDirection(1);
    Test.assertEqual(sess.protocol(), BreathProtocol.PROTO_IMST);
    del.stepByDirection(1);
    Test.assertEqual(sess.protocol(), BreathProtocol.PROTO_RESONANCE);

    // 3. Active & Saved page steppers wrap cleanly
    sess.setPage(BiofeedbackSession.PAGE_TREND_STAGES);
    sess.nextPage();
    Test.assertEqual(sess.page(), BiofeedbackSession.PAGE_PACER_RING);
    sess.prevPage();
    Test.assertEqual(sess.page(), BiofeedbackSession.PAGE_TREND_STAGES);

    sess.setSummaryPage(BiofeedbackSession.SUMMARY_DONE);
    sess.nextSummaryPage();
    Test.assertEqual(sess.summaryPage(), BiofeedbackSession.SUMMARY_HERO);
    return true;
}

(:test)
function singleSwipeNeverSkipsMiddlePageAndRespectsTouchDetentCooldown(logger as Test.Logger) as Boolean {
    var sess = new BiofeedbackSession();
    var del = new BiofeedbackDelegate(sess);
    sess.setProtocol(BreathProtocol.PROTO_IMST);
    sess.startAppServices();
    sess.setSystemHrSampleForTest(74, 1000);
    sess.hrm.onExternalHrPacket(74, "BLE", 0, 1000);
    Test.assertEqual(sess.requestStartFromLobby(), true);
    Test.assertEqual(sess.page(), BiofeedbackSession.PAGE_PACER_RING);

    // 1. Single upward swipe (DRAG_START -> DRAG_CONTINUE 110px -> DRAG_STOP -> trailing OS SWIPE_UP 40ms later)
    // MUST land strictly on middle Page 2 (PAGE_DUAL_WAVE) and NEVER double-step to Page 3!
    del.simulateDragThenTrailingSwipeForTest(227, 320, 227, 210, 10000);
    Test.assertEqual(sess.page(), BiofeedbackSession.PAGE_DUAL_WAVE);

    // 2. Accidental bounce/jitter within <450ms cooldown stays sticky on middle Page 2
    del.handleTouchTurn(1, 10220);
    Test.assertEqual(sess.page(), BiofeedbackSession.PAGE_DUAL_WAVE);

    // 3. Second deliberate swipe after >=450ms advances cleanly to Page 3 (PAGE_TREND_STAGES)
    del.simulateDragThenTrailingSwipeForTest(227, 320, 227, 210, 10600);
    Test.assertEqual(sess.page(), BiofeedbackSession.PAGE_TREND_STAGES);

    // 4. Reverse single swipe steps back strictly 1 page onto middle Page 2
    del.simulateDragThenTrailingSwipeForTest(227, 180, 227, 295, 11200);
    Test.assertEqual(sess.page(), BiofeedbackSession.PAGE_DUAL_WAVE);

    sess.stopAppServices();
    return true;
}

(:test)
function keepAwakeScreenHoldCapsUnder48sEntersRestAndResetsCleanly(logger as Test.Logger) as Boolean {
    var sess = new BiofeedbackSession();
    sess.startAppServices();

    // 1. Lobby fallback HR sanitizer blocks 1-2s BLE 0x2A37 spikes (77 -> 136 -> 78)
    var tHr = System.getTimer();
    sess.setSystemHrSampleForTest(77, tHr);
    Test.assertEqual(sess.effectiveHeartRate(), 77);
    sess.acceptSanitizedSystemHr(136, tHr + 1000);
    Test.assertEqual(sess.effectiveHeartRate(), 77);
    sess.acceptSanitizedSystemHr(134, tHr + 2000);
    Test.assertEqual(sess.effectiveHeartRate(), 77);
    sess.acceptSanitizedSystemHr(78, tHr + 3000);
    Test.assertEqual(sess.effectiveHeartRate(), 78);

    // 1b. Verify fixed protocol duration pill labels match BreathProtocol exactly (no stale 7:30 / 7:00 strings!)
    sess.setProtocol(BreathProtocol.PROTO_RES_FINDER);
    Test.assertEqual(sess.lobbyLeftPillLabel().equals("10:00 · 5 STG"), true);
    sess.setProtocol(BreathProtocol.PROTO_IMST);
    sess.setImstVariant(BreathProtocol.IMST_CU_5X6);
    Test.assertEqual(sess.lobbyLeftPillLabel().equals("5x6 · 6:15"), true);
    sess.setImstVariant(BreathProtocol.IMST_3X10);
    Test.assertEqual(sess.lobbyLeftPillLabel().equals("3x10 · 3:45"), true);
    sess.setImstVariant(BreathProtocol.IMST_CONT_30);
    Test.assertEqual(sess.lobbyLeftPillLabel().equals("1x30 · 2:15"), true);
    sess.setImstVariant(BreathProtocol.IMST_CU_5X6);
    sess.setProtocol(BreathProtocol.PROTO_RESONANCE);

    // 2. Start active session -> keep-awake window starts
    sess.hrm.onExternalHrPacket(78, "BLE", 0, tHr + 3000);
    Test.assertEqual(sess.requestStartFromLobby(), true);
    Test.assertEqual(sess.keepAwakeEnabled(), true);
    Test.assertEqual(sess.isKeepAwakeCoolingDown(), false);

    var basePulses = sess.backlightPulseCountForTest();
    var tStart = System.getTimer();

    // Pulses every 3s while < 48,000 ms continuous hold
    sess.manageScreenKeepAwake(tStart + 4000, BiofeedbackSession.DISPLAY_HIGH_POWER, BiofeedbackSession.DISPLAY_HIGH_POWER);
    var midPulses = sess.backlightPulseCountForTest();
    Test.assert(midPulses > basePulses);
    Test.assertEqual(sess.isKeepAwakeCoolingDown(), false);

    // At 48,500 ms (< Garmin's 60,000 ms BacklightOnTooLongException ceiling), enters burn-in rest without pulsing
    sess.manageScreenKeepAwake(tStart + 48500, BiofeedbackSession.DISPLAY_HIGH_POWER, BiofeedbackSession.DISPLAY_HIGH_POWER);
    Test.assertEqual(sess.isKeepAwakeCoolingDown(), true);
    var coolPulses = sess.backlightPulseCountForTest();
    sess.manageScreenKeepAwake(tStart + 51000, BiofeedbackSession.DISPLAY_HIGH_POWER, BiofeedbackSession.DISPLAY_HIGH_POWER);
    Test.assertEqual(sess.backlightPulseCountForTest(), coolPulses);

    // 5 seconds in Low-Power AOD resets burn-in protection and automatically wakes display for next 48s cycle
    sess.manageScreenKeepAwake(tStart + 52000, BiofeedbackSession.DISPLAY_LOW_POWER, BiofeedbackSession.DISPLAY_HIGH_POWER);
    Test.assertEqual(sess.isKeepAwakeCoolingDown(), true);
    sess.manageScreenKeepAwake(tStart + 57500, BiofeedbackSession.DISPLAY_LOW_POWER, BiofeedbackSession.DISPLAY_LOW_POWER);
    Test.assertEqual(sess.isKeepAwakeCoolingDown(), false);
    Test.assert(sess.backlightPulseCountForTest() > coolPulses);

    // Arm-down / Sleep-Mode DISPLAY_OFF MUST NEVER auto-wake via Attention.backlight(true)!
    sess.manageScreenKeepAwake(tStart + 110000, BiofeedbackSession.DISPLAY_HIGH_POWER, BiofeedbackSession.DISPLAY_HIGH_POWER);
    var offBase = sess.backlightPulseCountForTest();
    sess.manageScreenKeepAwake(tStart + 112000, BiofeedbackSession.DISPLAY_OFF, BiofeedbackSession.DISPLAY_HIGH_POWER);
    sess.manageScreenKeepAwake(tStart + 120000, BiofeedbackSession.DISPLAY_OFF, BiofeedbackSession.DISPLAY_OFF);
    Test.assertEqual(sess.backlightPulseCountForTest(), offBase);

    // Bug #6 Regression Guard: Past 15 min (900,000 ms) from genuine user start, AOD rest MUST NOT auto-rewake!
    sess.manageScreenKeepAwake(tStart + 920000, BiofeedbackSession.DISPLAY_HIGH_POWER, BiofeedbackSession.DISPLAY_HIGH_POWER);
    Test.assertEqual(sess.isKeepAwakeCoolingDown(), true);
    var capPulses = sess.backlightPulseCountForTest();
    sess.manageScreenKeepAwake(tStart + 921000, BiofeedbackSession.DISPLAY_LOW_POWER, BiofeedbackSession.DISPLAY_HIGH_POWER);
    sess.manageScreenKeepAwake(tStart + 930000, BiofeedbackSession.DISPLAY_LOW_POWER, BiofeedbackSession.DISPLAY_LOW_POWER);
    Test.assertEqual(sess.isKeepAwakeCoolingDown(), true);
    Test.assertEqual(sess.backlightPulseCountForTest(), capPulses);

    // 15-minute Paused inactivity prompt conserves passive radios & resets cleanly on acknowledge
    sess.pauseSession();
    var tp = System.getTimer();
    Test.assertEqual(sess.checkPausedInactivityForTest(tp + 901000), true);
    Test.assertEqual(sess.isPausePromptPending(), true);
    sess.acknowledgeStillExercising();
    Test.assertEqual(sess.isPausePromptPending(), false);

    sess.stopAppServices();

    // Lobby backgrounding + 3-minute Idle Lobby Auto-Sleep + zero Lobby backlight pulses
    var lobbySess = new BiofeedbackSession();
    lobbySess.startAppServices();
    var tl = System.getTimer();
    var lp0 = lobbySess.backlightPulseCountForTest();
    lobbySess.manageScreenKeepAwake(tl + 4000, BiofeedbackSession.DISPLAY_HIGH_POWER, BiofeedbackSession.DISPLAY_HIGH_POWER);
    Test.assertEqual(lobbySess.backlightPulseCountForTest(), lp0);

    lobbySess.setAppActive(false);
    Test.assertEqual(lobbySess.areRuntimeServicesActive(), false);
    Test.assertEqual(lobbySess.hrm.isRadioActive(), false);

    lobbySess.setAppActive(true);
    var tl2 = System.getTimer();
    lobbySess.notifyUserInteraction(tl2);
    Test.assertEqual(lobbySess.checkLobbyIdleSleep(tl2 + 185000, BiofeedbackSession.DISPLAY_OFF), true);
    Test.assertEqual(lobbySess.isLobbySleeping(), true);
    Test.assertEqual(lobbySess.areRuntimeServicesActive(), false);

    lobbySess.stopAppServices();
    return true;
}
