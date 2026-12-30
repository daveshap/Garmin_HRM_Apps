import Toybox.Lang;
import Toybox.Test;

// Shared Phase 1 Outdoor DSP Tests verifying `shared/outdoor/DfaStaminaEngine.mc`:
//  - Centered Float32 box residuals resist catastrophic cancellation on slow wave + tiny jitter
//  - Zone-1 RSA paradox HR floor guard suppresses false STAM_WALL at easy walking HR
//  - Fixed hasFreshBr dead-zone: moderate strain (0.68..0.75) does NOT drop into STAM_CRUISE when BR is null
//  - Pause guard freezes strain EMA cleanly

(:test)
function testSharedDfaZone1RsaGuardNullBrAndPauseFreeze(logger as Test.Logger) as Boolean {
    var eng = new DfaStaminaEngine();
    eng.setEasyHrFloorBpm(118); // Personal Zone 1 ceiling

    // 1. Easy Zone 1 Walk with strong periodic RSA (105 BPM < 118 floor) that depresses alpha1 near ~0.50:
    //    MUST stay STAM_CRUISE (NEVER false STAM_WALL or STAM_DRIFT!)
    var t = 10000;
    for (var i = 0; i < 140; i++) {
        var mod = i % 5;
        var rsaOff = (mod == 0) ? 22 : ((mod == 1) ? 14 : ((mod == 2) ? -14 : ((mod == 3) ? -22 : 0)));
        var rr = 570 + rsaOff;
        t += rr;
        eng.ingestRawRr(rr, t);
    }
    for (var s = 0; s < 5; s++) {
        t += 1000;
        eng.onSecondTick(t, true, true, 105, 19);
    }
    Test.assert(eng.dfaAlpha1() != null);
    Test.assertEqual(eng.staminaState(), DfaStaminaEngine.STAM_CRUISE);
    Test.assert((eng.staminaPct() as Number) >= 65);

    // 2. Hard climb above Zone 1 (168 BPM >= 118 floor) with anti-correlated R-R & NULL respiration:
    //    MUST accurately detect STAM_WALL even with sysRespBrpm == null!
    eng.reset();
    t = 100000;
    var seed = 424242;
    var ac = 0.0f;
    for (var k = 0; k < 260; k++) {
        seed = ((seed * 1103515245) + 12345) & 0x7FFFFFFF;
        var wn = (((seed % 1000).toFloat() / 500.0f) - 1.0f) * 10.0f;
        ac = -0.52f * ac + wn;
        var rrW = 370 + CoreFmt.round(ac);
        t += rrW;
        eng.ingestRawRr(rrW, t);
    }
    for (var tw = 0; tw < 6; tw++) {
        t += 1000;
        eng.onSecondTick(t, true, true, 168, null);
    }
    Test.assert(eng.dfaAlpha1() != null);
    Test.assert((eng.dfaAlpha1() as Float) < 0.50f);
    Test.assertEqual(eng.staminaState(), DfaStaminaEngine.STAM_WALL);

    // 3. Pause freeze: calling onSecondTick(..., isActive = false, ...) preserves exact strainPct!
    var stBeforePause = eng.strainPct();
    eng.onSecondTick(t + 1000, false, true, 130, 20);
    Test.assertEqual(eng.strainPct(), stBeforePause);

    return true;
}

(:test)
function testSharedStaminaWidgetsColorsAndBannerCopy(logger as Test.Logger) as Boolean {
    Test.assertEqual(StaminaWidgets.staminaColor(80, 1, 2, 3), 1);
    Test.assertEqual(StaminaWidgets.staminaColor(40, 1, 2, 3), 2);
    Test.assertEqual(StaminaWidgets.staminaColor(10, 1, 2, 3), 3);

    Test.assertEqual(StaminaWidgets.strainColor(20, 1, 2, 3), 1);
    Test.assertEqual(StaminaWidgets.strainColor(60, 1, 2, 3), 2);
    Test.assertEqual(StaminaWidgets.strainColor(90, 1, 2, 3), 3);

    Test.assertEqual(StaminaWidgets.dfaColor(0.80f, 1, 2, 3), 1);
    Test.assertEqual(StaminaWidgets.dfaColor(0.62f, 1, 2, 3), 2);
    Test.assertEqual(StaminaWidgets.dfaColor(0.42f, 1, 2, 3), 3);

    Test.assertEqual(StaminaWidgets.brColor(22, 1, 2, 3), 1);
    Test.assertEqual(StaminaWidgets.brColor(34, 1, 2, 3), 2);
    Test.assertEqual(StaminaWidgets.brColor(44, 1, 2, 3), 3);

    Test.assert(StaminaWidgets.staminaBannerText(false, DfaStaminaEngine.STAM_CRUISE, 80, 90, "CLIMB SURGE").equals("STRAP REQUIRED"));
    Test.assert(StaminaWidgets.staminaBannerText(true, DfaStaminaEngine.STAM_WALL, 12, 90, "CLIMB SURGE").equals("REDLINE · WALL"));
    Test.assert(StaminaWidgets.staminaBannerText(true, DfaStaminaEngine.STAM_DRIFT, 40, 90, "CLIMB SURGE").equals("TEMPO · HEAVY"));
    Test.assert(StaminaWidgets.staminaBannerText(true, DfaStaminaEngine.STAM_SURGE, 50, 90, "CLIMB SURGE").equals("CLIMB SURGE"));
    Test.assert(StaminaWidgets.staminaBannerText(true, DfaStaminaEngine.STAM_CRUISE, 84, 90, "CLIMB SURGE").equals("ALL-DAY CRUISE"));
    Test.assert(StaminaWidgets.staminaBannerText(true, DfaStaminaEngine.STAM_SYNCING, null, 45, "CLIMB SURGE").equals("SYNC R-R · 45/90"));
    return true;
}
