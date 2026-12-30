import Toybox.Lang;
import Toybox.Math;
import Toybox.Test;

(:test)
function equalAreaSphereGridBlocksBallisticFlailingAndRewardsControlled3dRomAndEntropy(logger as Test.Logger) as Boolean {
    var eng = new MobilityEngine();
    Test.assertEqual(eng.unlockedTiles(), 0);
    Test.assertEqual(eng.romSpherePct(), 0);
    Test.assert(eng.spatialEntropyPct() == null);

    // 1. Verify distinct equal-area tile mapping across opposite poles and cardinal axes
    var tUp = MobilityEngine.sphereTileForVector(0.0f, 0.0f, 1.0f);     // band 0 (face up)
    var tDown = MobilityEngine.sphereTileForVector(0.0f, 0.0f, -1.0f);  // band 5 (face inverted)
    var tPosX = MobilityEngine.sphereTileForVector(1.0f, 0.0f, 0.0f);   // equator sector 0
    var tPosY = MobilityEngine.sphereTileForVector(0.0f, 1.0f, 0.0f);   // equator sector 3
    var tNegX = MobilityEngine.sphereTileForVector(-1.0f, 0.0f, 0.0f);  // equator sector 6
    Test.assert(tUp < 12);
    Test.assert(tDown >= 60 && tDown < 72);
    Test.assert(tPosX != tPosY && tPosY != tNegX && tUp != tDown);

    // 2. Anti-flail gate: fast ballistic arm swinging (220 deg/s > 95 deg/s) MUST unlock 0 mobility zones!
    var axFlail = new Array<Number>[25];
    var ayFlail = new Array<Number>[25];
    var azFlail = new Array<Number>[25];
    var gxFlail = new Array<Float>[25];
    var gyFlail = new Array<Float>[25];
    var gzFlail = new Array<Float>[25];
    for (var i = 0; i < 25; i++) {
        axFlail[i] = 0;
        ayFlail[i] = 0;
        azFlail[i] = 1000;
        gxFlail[i] = 140.0f;
        gyFlail[i] = 140.0f;
        gzFlail[i] = 120.0f;
    }
    eng.onImuBatch(axFlail, ayFlail, azFlail, gxFlail, gyFlail, gzFlail, MobilityMode.CUE_30_60);
    eng.onImuBatch(axFlail, ayFlail, azFlail, gxFlail, gyFlail, gzFlail, MobilityMode.CUE_30_60);
    Test.assertEqual(eng.unlockedTiles(), 0);
    Test.assertEqual(eng.transitionTotalSeconds(), 2);

    // 3. Controlled 1s dwell across 8 distinct 3D orientations unlocks all 8 zones and yields meaningful entropy
    var dirX = [0, 0, 1000, -1000, 0, 0, 707, -707] as Array<Number>;
    var dirY = [0, 0, 0, 0, 1000, -1000, 707, 0] as Array<Number>;
    var dirZ = [1000, -1000, 0, 0, 0, 0, 0, 707] as Array<Number>;

    var zeroG = new Array<Float>[25];
    for (var z = 0; z < 25; z++) { zeroG[z] = 0.0f; }

    eng.reset();
    for (var k = 0; k < dirX.size(); k++) {
        var ax = new Array<Number>[25];
        var ay = new Array<Number>[25];
        var az = new Array<Number>[25];
        for (var s = 0; s < 25; s++) {
            ax[s] = dirX[k];
            ay[s] = dirY[k];
            az[s] = dirZ[k];
        }
        // Reset internal gravity filter immediately to target orientation via brief high-trust static settle
        for (var rep = 0; rep < 3; rep++) {
            eng.onImuBatch(ax, ay, az, zeroG, zeroG, zeroG, MobilityMode.CUE_30_60);
        }
    }
    eng.onActiveSecondTick(20000);
    Test.assert(eng.unlockedTiles() >= 8);
    Test.assert(eng.romSpherePct() >= 11);
    var ent = eng.spatialEntropyPct();
    Test.assert(ent != null && (ent as Number) >= 45);
    return true;
}

(:test)
function orthonormal3dPlaneIsotropyDistinguishesLinearNeedleFromBalancedMultiPlanarFlow(logger as Test.Logger) as Boolean {
    // 1. Pure single-plane motion (watch flat gz=+1, rotating purely around Y elevation axis at 30 deg/s)
    //    -> 100% ELEV energy, ~0% TWIST, ~0% TRANS -> 3D Planar Balance Isotropy ~ 0%!
    var engLinear = new MobilityEngine();
    var ax = new Array<Number>[25];
    var ay = new Array<Number>[25];
    var az = new Array<Number>[25];
    var gZero = new Array<Float>[25];
    var g30 = new Array<Float>[25];
    for (var i = 0; i < 25; i++) {
        ax[i] = 0;
        ay[i] = 0;
        az[i] = 1000;
        gZero[i] = 0.0f;
        g30[i] = (i % 2 == 0) ? 30.0f : -30.0f; // oscillating around Y so g_hat stays near +Z
    }
    for (var sec = 0; sec < 4; sec++) {
        engLinear.onImuBatch(ax, ay, az, gZero, g30, gZero, MobilityMode.CUE_OFF);
    }
    var linShares = engLinear.planeSharePcts() as Array<Number>;
    Test.assert(linShares != null);
    Test.assert(linShares[0] >= 95); // ELEV dominates
    Test.assert((engLinear.planarBalancePct() as Number) <= 10);

    // 2. Balanced 3-plane work: 2s Elevation (wy), 2s Forearm Axial Twist (wx), 2s Transverse Yaw (wz around gz=+1)
    var eng3d = new MobilityEngine();
    for (var s1 = 0; s1 < 2; s1++) {
        eng3d.onImuBatch(ax, ay, az, gZero, g30, gZero, MobilityMode.CUE_OFF); // ELEV
        eng3d.onImuBatch(ax, ay, az, g30, gZero, gZero, MobilityMode.CUE_OFF); // TWIST
        eng3d.onImuBatch(ax, ay, az, gZero, gZero, g30, MobilityMode.CUE_OFF); // TRANS
    }
    var balShares = eng3d.planeSharePcts() as Array<Number>;
    Test.assert(balShares != null);
    Test.assertEqual(balShares[0] + balShares[1] + balShares[2], 100);
    Test.assert(balShares[0] >= 28 && balShares[1] >= 28 && balShares[2] >= 28);
    Test.assert((eng3d.planarBalancePct() as Number) >= 95);
    return true;
}

(:test)
function fluidityAndTremorSeparateSmoothControlledControlFromJerkyShaking(logger as Test.Logger) as Boolean {
    // 1. Smooth constant-rate 28 deg/s CAR sweep -> Fluidity >= 90
    var engSmooth = new MobilityEngine();
    var ax = new Array<Number>[25];
    var ay = new Array<Number>[25];
    var az = new Array<Number>[25];
    var gxSmooth = new Array<Float>[25];
    var gyZero = new Array<Float>[25];
    var gxJerky = new Array<Float>[25];
    var azShaky = new Array<Number>[25];

    for (var i = 0; i < 25; i++) {
        ax[i] = 0;
        ay[i] = 0;
        az[i] = 1000;
        gxSmooth[i] = 28.0f;
        gyZero[i] = 0.0f;
        gxJerky[i] = (i % 2 == 0) ? 45.0f : 10.0f; // 12.5 Hz ratcheting cogwheel jerk!
        azShaky[i] = (i % 2 == 0) ? 1045 : 955;     // +-45 mG end-range postural tremor!
    }

    for (var t = 0; t < 4; t++) {
        engSmooth.onImuBatch(ax, ay, az, gxSmooth, gyZero, gyZero, MobilityMode.CUE_OFF);
    }
    var flSmooth = engSmooth.fluidityScore() as Number;
    Test.assert(flSmooth >= 90);

    var engJerky = new MobilityEngine();
    for (var t2 = 0; t2 < 4; t2++) {
        engJerky.onImuBatch(ax, ay, az, gxJerky, gyZero, gyZero, MobilityMode.CUE_OFF);
    }
    var flJerky = engJerky.fluidityScore() as Number;
    Test.assert(flJerky <= 45);

    // 2. Static hold tremor: rock-solid 0 mG vs +-45 mG vertical shaking vs +-45 mG HORIZONTAL shaking (perpendicular to gravity!)
    var axHorizShaky = new Array<Number>[25];
    for (var sh = 0; sh < 25; sh++) {
        axHorizShaky[sh] = (sh % 2 == 0) ? 45 : -45;
    }
    var engCalmHold = new MobilityEngine();
    var engShakyHold = new MobilityEngine();
    var engHorizHold = new MobilityEngine();
    for (var h = 0; h < 4; h++) {
        engCalmHold.onImuBatch(ax, ay, az, gyZero, gyZero, gyZero, MobilityMode.CUE_OFF);
        engShakyHold.onImuBatch(ax, ay, azShaky, gyZero, gyZero, gyZero, MobilityMode.CUE_OFF);
        engHorizHold.onImuBatch(axHorizShaky, ay, az, gyZero, gyZero, gyZero, MobilityMode.CUE_OFF);
    }
    Test.assertEqual(engCalmHold.isHolding(), true);
    Test.assertEqual(engShakyHold.isHolding(), true);
    Test.assertEqual(engHorizHold.isHolding(), true);
    Test.assert((engCalmHold.holdTremorMg() as Number) <= 3);
    Test.assert((engShakyHold.holdTremorMg() as Number) >= 24);
    Test.assert((engHorizHold.holdTremorMg() as Number) >= 24); // 3-axis bilinear HPF catches horizontal shake!
    return true;
}

(:test)
function autoHoldMilestonesAndHrm600AutonomicStretchReleaseResistSplitBeatSpikes(logger as Test.Logger) as Boolean {
    var eng = new MobilityEngine();
    var ax = new Array<Number>[25];
    var ay = new Array<Number>[25];
    var az = new Array<Number>[25];
    var gZero = new Array<Float>[25];
    var gMove = new Array<Float>[25];
    for (var i = 0; i < 25; i++) {
        ax[i] = 0;
        ay[i] = 707;
        az[i] = 707;
        gZero[i] = 0.0f;
        gMove[i] = 35.0f;
    }

    // 1. Enter deep stretch at 88 BPM (RR = 682 ms), hold for 24 seconds (5-15s orthostatic settling baseline,
    //    then parasympathetic drop from 88 -> 74 BPM evaluated at >= 20s) with split-beat [390, 390] mid-hold!
    var nowMs = 10000;
    for (var b = 0; b < 6; b++) {
        nowMs += 682;
        eng.onRrIntervals([682] as Array<Number>, nowMs);
    }
    Test.assert((eng.instantaneousBpm() as Number) >= 86 && (eng.instantaneousBpm() as Number) <= 90);

    var hit15sCue = false;
    for (var sec = 1; sec <= 24; sec++) {
        eng.onImuBatch(ax, ay, az, gZero, gZero, gZero, MobilityMode.CUE_15_30_45_60);
        if (eng.consumePendingHoldMilestoneSec() == 15) {
            hit15sCue = true;
        }
        // Baseline steady ~88 BPM (682 ms) through 12s, then vagal release to 74 BPM (810 ms) by 24s
        var targetRr = (sec <= 12) ? 682 : (682 + (sec - 12) * 11);
        nowMs += targetRr;
        if (sec == 10) {
            // Split-beat [390, 390] mid-stretch MUST recombine to 780 ms and NEVER spike to 154 BPM!
            eng.onRrIntervals([390, 390] as Array<Number>, nowMs);
            Test.assert((eng.instantaneousBpm() as Number) <= 88);
        } else {
            eng.onRrIntervals([targetRr] as Array<Number>, nowMs);
        }
        if (sec >= 3 && sec < 19) {
            Test.assertEqual(eng.releaseState(), MobilityEngine.RELEASE_SETTLING);
        }
    }

    Test.assertEqual(hit15sCue, true);
    Test.assertEqual(eng.isHolding(), true);
    Test.assertEqual(eng.releaseState(), MobilityEngine.RELEASE_RELEASING);
    Test.assert((eng.currentHoldHrDeltaBpm() as Number) <= -6);

    // 2. Transition out of stretch -> hold finalizes as a Released Hold!
    eng.onImuBatch(ax, ay, az, gMove, gZero, gZero, MobilityMode.CUE_15_30_45_60);
    Test.assertEqual(eng.isHolding(), false);
    Test.assertEqual(eng.completedHolds(), 1);
    Test.assertEqual(eng.releasedHolds(), 1);
    Test.assertEqual(eng.bestHoldSeconds(), 24);

    // 2b. Mode-Aware Calisthenics Isometric Hold: rising HR during a plank/L-sit MUST classify as RELEASE_ISO_LOAD, NOT SOFTEN!
    var engIso = new MobilityEngine();
    engIso.setMode(MobilityMode.MODE_CALISTHENICS);
    var tIso = 30000;
    for (var pi = 0; pi < 6; pi++) {
        tIso += 750; // 80 BPM
        engIso.onRrIntervals([750] as Array<Number>, tIso);
    }
    for (var sIso = 1; sIso <= 24; sIso++) {
        engIso.onImuBatch(ax, ay, az, gZero, gZero, gZero, MobilityMode.CUE_OFF);
        var rrIso = (sIso <= 12) ? 750 : (750 - (sIso - 12) * 12); // rises 80 -> 99 BPM under isometric load
        tIso += rrIso;
        engIso.onRrIntervals([rrIso] as Array<Number>, tIso);
    }
    Test.assertEqual(engIso.releaseState(), MobilityEngine.RELEASE_ISO_LOAD);

    // 3. Pure cyclic RSA (82 +- 5 BPM normal breathing swing with ZERO downward HR drift)
    //    MUST NOT false-trigger RELEASE_RELEASING on a single exhalation!
    var engRsaOnly = new MobilityEngine();
    var tRsa = 50000;
    var rsaCycle = [732, 690, 715, 760, 780, 750] as Array<Number>; // mean ~738 ms (~81.3 BPM), +-6 BPM swing
    for (var pre = 0; pre < 6; pre++) {
        var r0 = rsaCycle[pre % 6];
        tRsa += r0;
        engRsaOnly.onRrIntervals([r0] as Array<Number>, tRsa);
    }
    for (var hSec = 1; hSec <= 24; hSec++) {
        engRsaOnly.onImuBatch(ax, ay, az, gZero, gZero, gZero, MobilityMode.CUE_OFF);
        var r1 = rsaCycle[hSec % 6];
        tRsa += r1;
        engRsaOnly.onRrIntervals([r1] as Array<Number>, tRsa);
        Test.assert(engRsaOnly.releaseState() != MobilityEngine.RELEASE_RELEASING);
    }
    return true;
}
