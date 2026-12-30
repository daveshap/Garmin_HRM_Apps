import Toybox.Lang;
import Toybox.Math;
import Toybox.Test;

// Unit tests for Martin (1998) Virtual Power, Wind Projection, Air Density, Gravity-Fraction
// Climb Gate, Real Power Meter Priority, Zero-Cadence Coast Clamp, DEM Guard, and Durability Ceiling.

(:test)
function testMartinFlatCalmHeadwindTailwind(logger as Test.Logger) as Boolean {
    // 88 kg total (79 kg rider + 9 kg road bike), 20 mph = 8.9408 m/s, sea-level 20C rho = 1.204
    var calm = CyclingPowerEngine.computeMartinPower(8.9408f, 0.0f, 88.0f, 0.0045f, 0.34f, 1.204f, 0.0f, 0.0f);
    var head = CyclingPowerEngine.computeMartinPower(8.9408f, 0.0f, 88.0f, 0.0045f, 0.34f, 1.204f, 4.4704f, 0.0f);
    var tail = CyclingPowerEngine.computeMartinPower(8.9408f, 0.0f, 88.0f, 0.0045f, 0.34f, 1.204f, -4.4704f, 0.0f);

    logger.debug("Calm=" + calm[0].format("%.1f") + "W Head=" + head[0].format("%.1f") + "W Tail=" + tail[0].format("%.1f") + "W");
    Test.assert(calm[0] >= 175.0f && calm[0] <= 200.0f);
    Test.assert(head[0] >= 355.0f && head[0] <= 395.0f);
    Test.assert(tail[0] >= 65.0f && tail[0] <= 95.0f);
    Test.assert(calm[1] == 0.0f); // Flat road gravity fraction must be 0.0

    // Road < Gravel < MTB rolling + aero resistance at identical 15 mph (6.7056 m/s)
    var pRoad = CyclingPowerEngine.computeMartinPower(6.7056f, 0.0f, 88.0f, CyclingPowerEngine.crrForMode(0), CyclingPowerEngine.cdaForMode(0), 1.204f, 0.0f, 0.0f)[0];
    var pGrav = CyclingPowerEngine.computeMartinPower(6.7056f, 0.0f, 90.0f, CyclingPowerEngine.crrForMode(1), CyclingPowerEngine.cdaForMode(1), 1.204f, 0.0f, 0.0f)[0];
    var pMtb  = CyclingPowerEngine.computeMartinPower(6.7056f, 0.0f, 93.0f, CyclingPowerEngine.crrForMode(2), CyclingPowerEngine.cdaForMode(2), 1.204f, 0.0f, 0.0f)[0];
    Test.assert(pRoad < pGrav && pGrav < pMtb);
    return true;
}

(:test)
function testMartinSteepClimbGravityFractionAndDescent(logger as Test.Logger) as Boolean {
    // 8 mph (3.576 m/s) up 6.0% grade, 88 kg road
    var climb = CyclingPowerEngine.computeMartinPower(3.576f, 6.0f, 88.0f, 0.0045f, 0.34f, 1.204f, 0.0f, 0.0f);
    logger.debug("6% Climb=" + climb[0].format("%.1f") + "W gravFrac=" + climb[1].format("%.3f"));
    Test.assert(climb[0] >= 200.0f && climb[0] <= 230.0f);
    Test.assert(climb[1] >= 0.84f); // Gravity accounts for > 84% on a 6% climb!

    // Steep -6% descent at 10 m/s -> net force negative -> clamped cleanly to 0 W
    var desc = CyclingPowerEngine.computeMartinPower(10.0f, -6.0f, 88.0f, 0.0045f, 0.34f, 1.204f, 0.0f, 0.0f);
    Test.assert(desc[0] == 0.0f && desc[1] == 0.0f);

    // MTB off-road Crr updated to realistic 0.0200 (not tarmac-like 0.0110)
    Test.assert((CyclingPowerEngine.crrForMode(CyclingPowerEngine.MODE_MTB) - 0.0200f).abs() < 0.0002f);

    // Strong tailwind (-8 m/s) or heavy deceleration (-0.25 m/s^2) on mild 3% grade MUST NOT spoof gravFrac >= 0.65!
    var tailSpoof = CyclingPowerEngine.computeMartinPower(6.0f, 3.0f, 88.0f, 0.0045f, 0.34f, 1.204f, -8.0f, -0.20f);
    Test.assert(tailSpoof[1] < 0.65f);
    return true;
}

(:test)
function testAirDensityAndWindProjection(logger as Test.Logger) as Boolean {
    // Cool sea level vs hot summer air density
    var rhoCool = CyclingPowerEngine.computeAirDensity(101325.0f, null, 10.0f, 0.0f);
    var rhoHot  = CyclingPowerEngine.computeAirDensity(100200.0f, null, 34.0f, 150.0f);
    Test.assert(rhoCool > 1.22f && rhoCool < 1.27f);
    Test.assert(rhoHot > 1.11f && rhoHot < 1.16f);

    // Meteorological windBearing = 0 (North wind blowing FROM North)
    // Riding North (track = 0 rad) -> positive headwind
    var hwNorth = CyclingPowerEngine.computeHeadwindMps(0.0f, 10.0f, 0, 0.55f);
    // Riding South (track = PI rad) -> negative tailwind
    var hwSouth = CyclingPowerEngine.computeHeadwindMps(Math.PI.toFloat(), 10.0f, 0, 0.55f);
    // Riding East (track = PI/2 rad) -> ~0 crosswind
    var hwEast  = CyclingPowerEngine.computeHeadwindMps((Math.PI / 2.0).toFloat(), 10.0f, 0, 0.55f);

    Test.assert(hwNorth > 5.4f && hwNorth < 5.6f);
    Test.assert(hwSouth < -5.4f && hwSouth > -5.6f);
    Test.assert(hwEast.abs() < 0.05f);
    return true;
}

(:test)
function testGravityGateExcludesFlatWindFromDurability(logger as Test.Logger) as Boolean {
    var eng = new CyclingPowerEngine();
    eng.configure(CyclingPowerEngine.MODE_ROAD, 79.0f, 9.0f);

    // 120s flat road ride at 8.0 m/s with HR spiking to 175 BPM -> MUST stay POWER_SRC_FLAT_VP & 100% durability
    var dist = 0.0f;
    for (var t = 1; t <= 120; t++) {
        dist += 8.0f;
        var hr = (t < 60) ? 135 : 175;
        eng.onSecondTick(
            t * 1000, t, true,
            8.0f, dist, 100.0f, 0.0f,
            101325.0f, null, 20.0f, 5.0f, 0,
            null, null, true, hr, 26
        );
    }

    Test.assertEqual(eng.powerSource(), CyclingPowerEngine.POWER_SRC_FLAT_VP);
    Test.assert(eng.isPowerEstimate());
    Test.assert(!eng.isHighConfidencePower());
    Test.assert(eng.displayWatts() != null && (eng.displayWatts() as Number) > 100);
    Test.assert(eng.climbLockedWatts() == null);
    Test.assert(!eng.hasDurabilityBaseline());
    Test.assertEqual(eng.durabilityCeilingPct(), 100);
    return true;
}

(:test)
function testClimbLockedDurabilityDetectsLateFade(logger as Test.Logger) as Boolean {
    var eng = new CyclingPowerEngine();
    eng.configure(CyclingPowerEngine.MODE_ROAD, 79.0f, 9.0f);
    eng.setRestingHr(55);

    // Climb #1 after 10m warmup (t = 601..705s: 10s grade lock + 25s onset skip + 70s steady 6.5% climb @ 3.8 m/s ~250 W)
    var dist = 4000.0f;
    var alt = 100.0f;
    for (var t = 601; t <= 705; t++) {
        dist += 3.8f;
        alt += 3.8f * 0.065f;
        eng.onSecondTick(
            t * 1000, t, true,
            3.8f, dist, alt, 0.0f,
            101000.0f, null, 22.0f, 0.0f, null,
            null, null, true, 148, 26
        );
    }
    Test.assertEqual(eng.powerSource(), CyclingPowerEngine.POWER_SRC_CLIMB_VP);
    Test.assert(eng.hasDurabilityBaseline());
    Test.assertEqual(eng.durabilityCeilingPct(), 100);
    Test.assert(eng.climbAvgWatts() != null && (eng.climbAvgWatts() as Number) >= 210);

    // Flat cruise gap (> 20 min separation: t = 706..1960s)
    for (var t2 = 706; t2 <= 1960; t2++) {
        dist += 7.5f;
        eng.onSecondTick(
            t2 * 1000, t2, true,
            7.5f, dist, alt, 0.0f,
            101000.0f, null, 22.0f, 0.0f, null,
            null, null, true, 132, 22
        );
    }

    // Power-Band Guard (+/-20%): riding a much easier 150 W climb (2.4 m/s up 6.5%) MUST NOT penalize durability!
    for (var te = 1961; te <= 2055; te++) {
        dist += 2.4f;
        alt += 2.4f * 0.065f;
        eng.onSecondTick(
            te * 1000, te, true,
            2.4f, dist, alt, 0.0f,
            101000.0f, null, 25.0f, 0.0f, null,
            null, null, true, 138, 24
        );
    }
    eng.flushSegmentOnSave(2055);
    Test.assertEqual(eng.durabilityCeilingPct(), 100);
    Test.assertEqual(eng.checkpointCount(), 1);

    // Climb #3 (t = 2070..2175s): matched power band (~250 W @ 3.8 m/s), but fatigued HR = 176 (+30% HRR cost)!
    for (var t3 = 2070; t3 <= 2175; t3++) {
        dist += 3.8f;
        alt += 3.8f * 0.065f;
        eng.onSecondTick(
            t3 * 1000, t3, true,
            3.8f, dist, alt, 0.0f,
            101000.0f, null, 28.0f, 0.0f, null,
            null, null, true, 176, 36
        );
    }
    eng.flushSegmentOnSave(2175);
    logger.debug("Post-fade durabilityCeilingPct=" + eng.durabilityCeilingPct().format("%d") + " delta=" + eng.durabilityDeltaPct());
    Test.assert(eng.durabilityCeilingPct() < 92);
    Test.assert(eng.durabilityCeilingPct() >= 40);
    Test.assert(eng.durabilityDeltaPct() != null && (eng.durabilityDeltaPct() as Number) <= -15);
    return true;
}

(:test)
function testHardwarePowerMeterAndZeroCadenceCoastClamp(logger as Test.Logger) as Boolean {
    var eng = new CyclingPowerEngine();
    eng.configure(CyclingPowerEngine.MODE_ROAD, 79.0f, 9.0f);

    // 1. Hardware cadence == 0 clamps virtual power cleanly to 0 W even while rolling at 8 m/s
    eng.onSecondTick(1000, 1, true, 8.0f, 8.0f, 100.0f, 0.0f, 101325.0f, null, 20.0f, 0.0f, null, null, 85, true, 130, 22);
    eng.onSecondTick(2000, 2, true, 8.0f, 16.0f, 100.0f, 0.0f, 101325.0f, null, 20.0f, 0.0f, null, null, 0, true, 128, 22);
    Test.assertEqual(eng.powerSource(), CyclingPowerEngine.POWER_SRC_COAST);
    Test.assertEqual(eng.displayWatts(), 0);

    // 2. Real hardware power meter overrides virtual power on flat road immediately
    eng.onSecondTick(3000, 3, true, 8.0f, 24.0f, 100.0f, 0.0f, 101325.0f, null, 20.0f, 0.0f, null, 245, 88, true, 145, 24);
    Test.assertEqual(eng.powerSource(), CyclingPowerEngine.POWER_SRC_METER);
    Test.assert(!eng.isPowerEstimate());
    Test.assert(eng.isHighConfidencePower());
    Test.assertEqual(eng.displayWatts(), 245);
    return true;
}

(:test)
function testDemAltitudeJumpGuard(logger as Test.Logger) as Boolean {
    var eng = new CyclingPowerEngine();
    eng.configure(CyclingPowerEngine.MODE_ROAD, 79.0f, 9.0f);

    // 20s flat road ride with a sudden +40m FR965 DEM calibration jump at t=12s
    var dist = 0.0f;
    for (var t = 1; t <= 20; t++) {
        dist += 7.0f;
        var alt = (t < 12) ? 100.0f : 140.0f;
        eng.onSecondTick(
            t * 1000, t, true,
            7.0f, dist, alt, 0.0f,
            101325.0f, null, 20.0f, 0.0f, null,
            null, null, true, 135, 22
        );
    }

    // Grade must stay ~0% (NOT +38%!), and power must stay flat cruise (~120 W, NOT 900 W!)
    Test.assert(eng.gradePct() != null && (eng.gradePct() as Float).abs() < 1.0f);
    Test.assertEqual(eng.powerSource(), CyclingPowerEngine.POWER_SRC_FLAT_VP);
    Test.assert(eng.displayWatts() != null && (eng.displayWatts() as Number) < 200);
    return true;
}
