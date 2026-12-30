import Toybox.Lang;
import Toybox.Math;

// Martin et al. (1998) Virtual Power, 15-Second Barometric Grade Window, Sheltered Wind Projection,
// Gravity-Fraction (>= 65%) Climb Lock, Real Hardware Power Meter Auto-Upgrade, Zero-Cadence
// Coast Clamp, and Layer-2 Ride Durability (Max Stamina Tank Ceiling) Engine.
//
// ZERO-GUESSWORK INTEGRITY INVARIANTS:
//   1. Hardware bike power (`Activity.Info.currentPower`) ALWAYS takes priority over virtual power
//      and enables full-ride durability tracking on both flats and climbs.
//   2. Without a power meter, flat/rolling virtual power (`Gravity Fraction < 65%`) is explicitly
//      marked `POWER_SRC_FLAT_VP` (`EST ~W`) and is STRICTLY BLOCKED from updating the Durability
//      Ceiling so unseen headwinds, tailwinds, and drafting can NEVER poison fatigue/stamina math.
//   3. Only sustained climbs (`gravFrac >= 0.65`, `grade >= 4.0%`, `speed >= 1.5 m/s`, `>= 5s`)
//      unlock `POWER_SRC_CLIMB_VP` and feed `W/BPM` + `W/BR` climb-efficiency checkpoints.
//   4. On rides with zero qualifying climbs and no power meter, `durabilityCeilingPct()` stays
//      strictly 100% (`hasDurabilityBaseline() == false`)—never fabricating a drift penalty.
class CyclingPowerEngine {
    public static const MODE_ROAD   = 0;
    public static const MODE_GRAVEL = 1;
    public static const MODE_MTB    = 2;

    public static const POWER_SRC_NONE     = 0; // No speed or meter yet ("-- W")
    public static const POWER_SRC_COAST    = 1; // Stopped, descending, or cadence == 0 ("0 W")
    public static const POWER_SRC_FLAT_VP  = 2; // Flat/rolling virtual estimate ("EST ~W", excluded from durability)
    public static const POWER_SRC_CLIMB_VP = 3; // Gravity-locked climb virtual power ("CLIMB ~W", gravFrac >= 65%)
    public static const POWER_SRC_METER    = 4; // Real ANT+/BLE hardware power meter ("PWR W")

    public static const GRAV_LOCK_MIN_FRAC     = 0.65f;
    public static const GRAV_LOCK_MIN_GRADE    = 4.0f;
    public static const GRAV_LOCK_MIN_SPEED    = 1.5f;
    public static const GRAV_LOCK_SUSTAIN_S    = 5;
    public static const CLIMB_ONSET_SKIP_SEC   = 25;   // Skip first 25s cardiac/VO2 on-kinetics per climb
    public static const DURABILITY_WARMUP_SEC  = 600;  // 10 min ride warmup before locking opening baseline
    public static const DURABILITY_MIN_SEP_SEC = 1200; // 20 min separation before penalizing durability ceiling
    public static const POWER_BAND_TOLERANCE   = 0.20f;// +/-20% wattage match vs opening baseline climb
    public static const CHECKPOINT_MIN_SEC     = 30;
    public static const CHECKPOINT_STEP_SEC    = 60;
    public static const CHECKPOINT_MIN_WATTS   = 80;
    public static const CHECKPOINT_MIN_HR      = 90;

    private static const GRAVITY_G       = 9.80665f;
    private static const DRIVETRAIN_EFF  = 0.97f;
    private static const R_DRY_AIR       = 287.058f;
    private static const GRADE_RING_CAP  = 16;   // 15-second barometric grade lookback
    private static const DEM_JUMP_MAX_M  = 6.0f; // Single-second DEM auto-cal jump guard
    private static const PWR_SMOOTH_CAP  = 3;

    // Rider & bike mass + mode physics parameters + HR-reserve resting anchor
    private var mMode as Number = MODE_ROAD;
    private var mRiderKg as Float = 78.0f;
    private var mBikeKg as Float = 9.0f;
    private var mRestingHr as Float = 55.0f;

    // Pre-allocated 16-slot circular ring for 15-second barometric grade & 3-second accel (zero heap alloc)
    private var mAltRing as Array<Float>;
    private var mDistRing as Array<Float>;
    private var mSpdRing as Array<Float>;
    private var mRingHead as Number = 0;
    private var mRingCount as Number = 0;
    private var mPrevAltM as Float? = null;
    private var mPrevDistM as Float? = null;

    // Pre-allocated 3-second rolling power display average
    private var mPwrRing as Array<Float>;
    private var mPwrHead as Number = 0;
    private var mPwrCount as Number = 0;

    // Cached environmental inputs (refreshed periodically by session)
    private var mAirDensity as Float = 1.204f;
    private var mHeadwindMps as Float = 0.0f;

    // Live kinematics & power outputs
    private var mGradePct as Float? = null;
    private var mGravFrac as Float = 0.0f;
    private var mClimbSustainSec as Number = 0;
    private var mPowerSource as Number = POWER_SRC_NONE;
    private var mDisplayWatts as Number? = null;
    private var mLastMeterAtMs as Number? = null;
    private var mHasSeenHardwareCadence as Boolean = false;

    // Ride-wide high-confidence climb/meter power accumulation
    private var mClimbWattSum as Float = 0.0f;
    private var mClimbSec as Number = 0;

    // Layer-2 Ride Durability / Max-Tank Ceiling state (100% -> 40% ceiling, HR-Reserve matched)
    private var mSegOnsetSec as Number = 0;
    private var mSegSec as Number = 0;
    private var mSegWattSum as Float = 0.0f;
    private var mSegHrSum as Float = 0.0f;
    private var mSegGapSec as Number = 0;

    private var mHasDurabilityBase as Boolean = false;
    private var mBaseEffHr as Float = 0.0f;
    private var mBaseMeanW as Float = 0.0f;
    private var mBaseSetAtActiveSec as Number = 0;
    private var mCheckpointCount as Number = 0;
    private var mDurabilityCapF as Float = 100.0f;
    private var mDurabilityCeilingPct as Number = 100;
    private var mLastEffDeltaPct as Number? = null;

    public function initialize() {
        mAltRing = new Array<Float>[GRADE_RING_CAP];
        mDistRing = new Array<Float>[GRADE_RING_CAP];
        mSpdRing = new Array<Float>[GRADE_RING_CAP];
        mPwrRing = new Array<Float>[PWR_SMOOTH_CAP];
        reset();
    }

    public function configure(mode as Number, riderKg as Float, bikeKg as Float) as Void {
        mMode = (mode >= MODE_ROAD && mode <= MODE_MTB) ? mode : MODE_ROAD;
        mRiderKg = (riderKg >= 35.0f && riderKg <= 180.0f) ? riderKg : 78.0f;
        mBikeKg = (bikeKg >= 5.0f && bikeKg <= 30.0f) ? bikeKg : defaultBikeKgForMode(mMode).toFloat();
    }

    public function setRestingHr(bpm as Number?) as Void {
        if (bpm != null && (bpm as Number) >= 38 && (bpm as Number) <= 90) {
            mRestingHr = (bpm as Number).toFloat();
        } else {
            mRestingHr = 55.0f;
        }
    }

    public static function defaultBikeKgForMode(mode as Number) as Number {
        if (mode == MODE_GRAVEL) { return 11; }
        if (mode == MODE_MTB) { return 14; }
        return 9;
    }

    public static function crrForMode(mode as Number) as Float {
        if (mode == MODE_GRAVEL) { return 0.0068f; }
        if (mode == MODE_MTB) { return 0.0200f; }
        return 0.0045f;
    }

    public static function cdaForMode(mode as Number) as Float {
        if (mode == MODE_GRAVEL) { return 0.38f; }
        if (mode == MODE_MTB) { return 0.44f; }
        return 0.34f;
    }

    public static function windShelterForMode(mode as Number) as Float {
        if (mode == MODE_GRAVEL) { return 0.45f; }
        if (mode == MODE_MTB) { return 0.35f; }
        return 0.55f;
    }

    public function reset() as Void {
        for (var i = 0; i < GRADE_RING_CAP; i++) {
            mAltRing[i] = 0.0f;
            mDistRing[i] = 0.0f;
            mSpdRing[i] = 0.0f;
        }
        for (var p = 0; p < PWR_SMOOTH_CAP; p++) {
            mPwrRing[p] = 0.0f;
        }
        mRingHead = 0;
        mRingCount = 0;
        mPrevAltM = null;
        mPrevDistM = null;
        mPwrHead = 0;
        mPwrCount = 0;
        mAirDensity = 1.204f;
        mHeadwindMps = 0.0f;
        mGradePct = null;
        mGravFrac = 0.0f;
        mClimbSustainSec = 0;
        mPowerSource = POWER_SRC_NONE;
        mDisplayWatts = null;
        mLastMeterAtMs = null;
        mHasSeenHardwareCadence = false;
        mClimbWattSum = 0.0f;
        mClimbSec = 0;
        clearSegmentAccum();
        mHasDurabilityBase = false;
        mBaseEffHr = 0.0f;
        mBaseMeanW = 0.0f;
        mBaseSetAtActiveSec = 0;
        mCheckpointCount = 0;
        mDurabilityCapF = 100.0f;
        mDurabilityCeilingPct = 100;
        mLastEffDeltaPct = null;
    }

    private function resetPowerSmooth() as Void {
        mPwrHead = 0;
        mPwrCount = 0;
    }

    public function onPause() as Void {
        // Flush any completed climb segment before pausing and reset short smoothing buffers
        resetPowerSmooth();
        mClimbSustainSec = 0;
        mRingCount = 0;
        mRingHead = 0;
        mPrevAltM = null;
        mPrevDistM = null;
        clearSegmentAccum();
    }

    private function clearSegmentAccum() as Void {
        mSegOnsetSec = 0;
        mSegSec = 0;
        mSegWattSum = 0.0f;
        mSegHrSum = 0.0f;
        mSegGapSec = 0;
    }

    // Ideal-gas local air density rho (kg/m^3) from watch barometer, weather pressure, or ISA altitude.
    public static function computeAirDensity(
        ambientPressurePa as Float?,
        weatherPressurePa as Float?,
        weatherTempC as Float?,
        altitudeM as Float?
    ) as Float {
        var pressPa = 101325.0f;
        if (ambientPressurePa != null && (ambientPressurePa as Float) >= 50000.0f && (ambientPressurePa as Float) <= 110000.0f) {
            pressPa = ambientPressurePa as Float;
        } else if (weatherPressurePa != null && (weatherPressurePa as Float) >= 50000.0f && (weatherPressurePa as Float) <= 110000.0f) {
            pressPa = weatherPressurePa as Float;
        } else if (altitudeM != null) {
            var h = altitudeM as Float;
            if (h < -500.0f) { h = -500.0f; }
            if (h > 6000.0f) { h = 6000.0f; }
            var base = 1.0f - 0.0000225577f * h;
            pressPa = 101325.0f * Math.pow(base, 5.25588f).toFloat();
        }

        var tempK = 293.15f; // 20 C fallback
        if (weatherTempC != null && (weatherTempC as Float) >= -30.0f && (weatherTempC as Float) <= 55.0f) {
            tempK = (weatherTempC as Float) + 273.15f;
        }

        var rho = pressPa / (R_DRY_AIR * tempK);
        if (rho < 0.80f) { rho = 0.80f; }
        if (rho > 1.45f) { rho = 1.45f; }
        return rho;
    }

    // Projects meteorological wind-FROM vector (0=N, 90=E, 180=S, 270=W) onto GPS travel heading (radians).
    // Positive = headwind (adds to airspeed); negative = tailwind (subtracts from airspeed).
    public static function computeHeadwindMps(
        trackRad as Float?,
        windSpeedMps as Float?,
        windBearingDeg as Number?,
        shelterK as Float
    ) as Float {
        if (trackRad == null || windSpeedMps == null || windBearingDeg == null) {
            return 0.0f;
        }
        var ws = windSpeedMps as Float;
        if (ws <= 0.0f || ws > 30.0f) {
            return 0.0f;
        }
        var windRad = (windBearingDeg as Number).toFloat() * 0.0174532925f;
        var diff = (trackRad as Float) - windRad;
        return shelterK * ws * Math.cos(diff).toFloat();
    }

    // Pure Martin et al. (1998) cycling power equation returning [watts, gravityFraction].
    public static function computeMartinPower(
        speedMps as Float,
        gradePct as Float,
        totalMassKg as Float,
        crr as Float,
        cda as Float,
        rho as Float,
        headwindMps as Float,
        accelMps2 as Float
    ) as Array<Float> {
        if (speedMps < 0.5f || totalMassKg < 30.0f) {
            return [0.0f, 0.0f] as Array<Float>;
        }
        var g = gradePct / 100.0f;
        var invHyp = 1.0f / Math.sqrt(1.0f + g * g).toFloat();
        var sinT = g * invHyp;
        var cosT = invHyp;

        var fGrav = totalMassKg * GRAVITY_G * sinT;
        var fRoll = totalMassKg * GRAVITY_G * crr * cosT;
        var vAir = speedMps + headwindMps;
        var fAero = 0.5f * rho * cda * vAir * vAir.abs();
        var aClamped = accelMps2;
        if (aClamped < -1.5f) { aClamped = -1.5f; }
        if (aClamped > 1.5f) { aClamped = 1.5f; }
        var fAccel = totalMassKg * aClamped;

        var fNet = fGrav + fRoll + fAero + fAccel;
        if (fNet <= 0.0f) {
            return [0.0f, 0.0f] as Array<Float>;
        }

        var watts = (speedMps * fNet) / DRIVETRAIN_EFF;
        if (watts < 0.0f) { watts = 0.0f; }
        if (watts > 1200.0f) { watts = 1200.0f; }

        var gravFrac = 0.0f;
        var fDenom = fGrav + fRoll + fAero.abs() + fAccel.abs();
        if (fGrav > 0.0f && fDenom > 0.1f) {
            gravFrac = fGrav / fDenom;
            if (gravFrac < 0.0f) { gravFrac = 0.0f; }
            if (gravFrac > 1.0f) { gravFrac = 1.0f; }
        }
        return [watts, gravFrac] as Array<Float>;
    }

    private function pushSmoothedWatts(rawW as Float) as Number {
        mPwrRing[mPwrHead] = rawW;
        mPwrHead = (mPwrHead + 1) % PWR_SMOOTH_CAP;
        if (mPwrCount < PWR_SMOOTH_CAP) {
            mPwrCount += 1;
        }
        var sum = 0.0f;
        for (var i = 0; i < mPwrCount; i++) {
            sum += mPwrRing[i];
        }
        return Fmt.round(sum / mPwrCount.toFloat());
    }

    private function updateBarometricGradeAndAccel(
        altM as Float?,
        distM as Float?,
        speedMps as Float?
    ) as Float {
        if (altM == null || distM == null) {
            return 0.0f;
        }
        var a = altM as Float;
        var d = distM as Float;
        var v = (speedMps != null && (speedMps as Float) >= 0.0f) ? (speedMps as Float) : 0.0f;

        // Guard against sudden FR965 DEM calibration altitude jumps (ENG-013)
        if (mPrevAltM != null) {
            var stepAlt = a - (mPrevAltM as Float);
            if (stepAlt.abs() > DEM_JUMP_MAX_M) {
                for (var k = 0; k < mRingCount; k++) {
                    var idx = (mRingHead - 1 - k + GRADE_RING_CAP) % GRADE_RING_CAP;
                    mAltRing[idx] += stepAlt;
                }
            }
        }
        mPrevAltM = a;

        // Ignore negative distance resets
        if (mPrevDistM != null && d < (mPrevDistM as Float) - 5.0f) {
            mRingCount = 0;
            mRingHead = 0;
        }
        mPrevDistM = d;

        mAltRing[mRingHead] = a;
        mDistRing[mRingHead] = d;
        mSpdRing[mRingHead] = v;
        mRingHead = (mRingHead + 1) % GRADE_RING_CAP;
        if (mRingCount < GRADE_RING_CAP) {
            mRingCount += 1;
        }

        var latestIdx = (mRingHead - 1 + GRADE_RING_CAP) % GRADE_RING_CAP;
        var oldestIdx = (mRingHead - mRingCount + GRADE_RING_CAP) % GRADE_RING_CAP;
        var dDist = mDistRing[latestIdx] - mDistRing[oldestIdx];
        var dAlt = mAltRing[latestIdx] - mAltRing[oldestIdx];

        // Require meaningful horizontal travel (>= 30m normal, >= 20m slow steep climb)
        var minDist = (v < 2.8f) ? 20.0f : 30.0f;
        if (v < 0.8f && dDist < 3.0f) {
            mGradePct = 0.0f;
        } else if (mRingCount >= 6 && dDist >= minDist) {
            var g = (dAlt / dDist) * 100.0f;
            if (g < -25.0f) { g = -25.0f; }
            if (g > 25.0f) { g = 25.0f; }
            mGradePct = g;
        }

        // 3-second smoothed horizontal acceleration
        if (mRingCount >= 4) {
            var prev3Idx = (mRingHead - 4 + GRADE_RING_CAP) % GRADE_RING_CAP;
            var acc = (mSpdRing[latestIdx] - mSpdRing[prev3Idx]) / 3.0f;
            if (acc < -1.5f) { acc = -1.5f; }
            if (acc > 1.5f) { acc = 1.5f; }
            return acc;
        }
        return 0.0f;
    }

    // 1-Hz active telemetry step.
    public function onSecondTick(
        nowMs as Number,
        activeSeconds as Number,
        isActive as Boolean,
        speedMps as Float?,
        distM as Float?,
        altM as Float?,
        trackRad as Float?,
        ambientPressurePa as Float?,
        weatherPressurePa as Float?,
        weatherTempC as Float?,
        windSpeedMps as Float?,
        windBearingDeg as Number?,
        hardwarePowerW as Number?,
        hardwareCadenceRpm as Number?,
        strapConnected as Boolean,
        hrBpm as Number?,
        brpm as Number?
    ) as Void {
        mAirDensity = computeAirDensity(ambientPressurePa, weatherPressurePa, weatherTempC, altM);
        mHeadwindMps = computeHeadwindMps(
            (speedMps != null && (speedMps as Float) >= 1.5f) ? trackRad : null,
            windSpeedMps,
            windBearingDeg,
            windShelterForMode(mMode)
        );

        var accel = isActive ? updateBarometricGradeAndAccel(altM, distM, speedMps) : 0.0f;

        if (hardwareCadenceRpm != null) {
            mHasSeenHardwareCadence = true;
        }

        // Priority 1: Real hardware ANT+/BLE crank/pedal power meter
        if (hardwarePowerW != null && (hardwarePowerW as Number) >= 0) {
            if (mPowerSource != POWER_SRC_METER) {
                resetPowerSmooth();
            }
            mLastMeterAtMs = nowMs;
            mPowerSource = POWER_SRC_METER;
            mGravFrac = 0.0f;
            var wMeter = pushSmoothedWatts((hardwarePowerW as Number).toFloat());
            mDisplayWatts = wMeter;
            if (isActive && wMeter > 0) {
                mClimbWattSum += wMeter.toFloat();
                mClimbSec += 1;
            }
            if (isActive) {
                stepDurabilityCheckpoint(
                    activeSeconds,
                    strapConnected && hrBpm != null && (hrBpm as Number) >= CHECKPOINT_MIN_HR && wMeter >= CHECKPOINT_MIN_WATTS,
                    wMeter.toFloat(),
                    hrBpm,
                    brpm
                );
            }
            return;
        }

        // Brief 3s hold if power meter skipped one packet
        if (mLastMeterAtMs != null && Fmt.elapsedMs(nowMs, mLastMeterAtMs) <= 3000) {
            return;
        }

        // Priority 2: Hardware cadence == 0 instant coast clamp
        if (mHasSeenHardwareCadence && hardwareCadenceRpm != null && (hardwareCadenceRpm as Number) <= 0) {
            mPowerSource = POWER_SRC_COAST;
            mGravFrac = 0.0f;
            mClimbSustainSec = 0;
            resetPowerSmooth();
            mDisplayWatts = 0;
            if (isActive) {
                stepDurabilityCheckpoint(activeSeconds, false, 0.0f, hrBpm, brpm);
            }
            return;
        }

        // Priority 3: Speed check (no GPS speed -> "-- W"; stopped -> "0 W")
        if (speedMps == null) {
            mPowerSource = POWER_SRC_NONE;
            mGravFrac = 0.0f;
            mClimbSustainSec = 0;
            mDisplayWatts = null;
            return;
        }
        var spd = speedMps as Float;
        if (spd < 1.2f) {
            mPowerSource = POWER_SRC_COAST;
            mGravFrac = 0.0f;
            mClimbSustainSec = 0;
            resetPowerSmooth();
            mDisplayWatts = 0;
            if (isActive) {
                stepDurabilityCheckpoint(activeSeconds, false, 0.0f, hrBpm, brpm);
            }
            return;
        }

        // Priority 4: Martin (1998) Virtual Power
        var gPct = (mGradePct != null) ? (mGradePct as Float) : 0.0f;
        var res = computeMartinPower(
            spd,
            gPct,
            mRiderKg + mBikeKg,
            crrForMode(mMode),
            cdaForMode(mMode),
            mAirDensity,
            mHeadwindMps,
            accel
        );
        var rawW = res[0];
        var gFrac = res[1];
        mGravFrac = gFrac;

        if (rawW <= 1.0f) {
            mPowerSource = POWER_SRC_COAST;
            mClimbSustainSec = 0;
            resetPowerSmooth();
            mDisplayWatts = 0;
            if (isActive) {
                stepDurabilityCheckpoint(activeSeconds, false, 0.0f, hrBpm, brpm);
            }
            return;
        }

        var smoothW = pushSmoothedWatts(rawW);
        mDisplayWatts = smoothW;

        var climbQualifies = (mGradePct != null)
            && (gFrac >= GRAV_LOCK_MIN_FRAC)
            && (gPct >= GRAV_LOCK_MIN_GRADE)
            && (spd >= GRAV_LOCK_MIN_SPEED);

        if (climbQualifies) {
            mClimbSustainSec += 1;
        } else {
            mClimbSustainSec = 0;
        }

        if (mClimbSustainSec >= GRAV_LOCK_SUSTAIN_S) {
            mPowerSource = POWER_SRC_CLIMB_VP;
            if (isActive) {
                mClimbWattSum += smoothW.toFloat();
                mClimbSec += 1;
                stepDurabilityCheckpoint(
                    activeSeconds,
                    strapConnected && hrBpm != null && (hrBpm as Number) >= CHECKPOINT_MIN_HR && smoothW >= CHECKPOINT_MIN_WATTS,
                    smoothW.toFloat(),
                    hrBpm,
                    brpm
                );
            }
        } else {
            mPowerSource = POWER_SRC_FLAT_VP;
            if (isActive) {
                // Strictly excluded from Durability Ceiling!
                stepDurabilityCheckpoint(activeSeconds, false, 0.0f, hrBpm, brpm);
            }
        }
    }

    private function stepDurabilityCheckpoint(
        activeSeconds as Number,
        qualifies as Boolean,
        watts as Float,
        hrBpm as Number?,
        brpm as Number?
    ) as Void {
        if (qualifies && hrBpm != null && (hrBpm as Number) >= CHECKPOINT_MIN_HR) {
            mSegGapSec = 0;
            // Skip first 25s of climb onset so cardiac/VO2 on-kinetics never skew opening HR-efficiency!
            if (mSegOnsetSec < CLIMB_ONSET_SKIP_SEC) {
                mSegOnsetSec += 1;
                return;
            }
            mSegSec += 1;
            mSegWattSum += watts;
            mSegHrSum += (hrBpm as Number).toFloat();
            if (mSegSec >= CHECKPOINT_STEP_SEC) {
                commitDurabilitySegment(activeSeconds);
                mSegSec = 0;
                mSegWattSum = 0.0f;
                mSegHrSum = 0.0f;
            }
        } else if (mSegSec > 0 || mSegOnsetSec > 0) {
            mSegGapSec += 1;
            // Allow 3s brief switchback/cornering dip without resetting climb segment
            if (mSegGapSec > 3) {
                if (mSegSec >= CHECKPOINT_MIN_SEC) {
                    commitDurabilitySegment(activeSeconds);
                }
                clearSegmentAccum();
            }
        }
    }

    private function commitDurabilitySegment(activeSeconds as Number) as Void {
        if (mSegSec < CHECKPOINT_MIN_SEC || mSegHrSum <= 0.0f) {
            return;
        }
        var meanW = mSegWattSum / mSegSec.toFloat();
        var meanHr = mSegHrSum / mSegSec.toFloat();
        // HR-Reserve efficiency W / (HR - HR_rest): removes the non-linear resting-HR offset!
        var hrReserve = meanHr - mRestingHr;
        if (hrReserve < 20.0f) {
            hrReserve = 20.0f;
        }
        var effHr = meanW / hrReserve;

        if (!mHasDurabilityBase) {
            // Require >= 10 minutes of ride warmup before locking opening aerobic efficiency baseline
            if (activeSeconds < DURABILITY_WARMUP_SEC) {
                return;
            }
            mBaseEffHr = effHr;
            mBaseMeanW = meanW;
            mHasDurabilityBase = true;
            mBaseSetAtActiveSec = activeSeconds;
            mCheckpointCount = 1;
            mDurabilityCapF = 100.0f;
            mDurabilityCeilingPct = 100;
            mLastEffDeltaPct = 0;
            return;
        }

        // Wait at least 20 minutes after opening baseline before counting durability fade
        if ((activeSeconds - mBaseSetAtActiveSec) < DURABILITY_MIN_SEP_SEC) {
            return;
        }

        // +/-20% power-band matching: riding Climb #2 much easier/harder than Climb #1 must NOT corrupt durability!
        if (mBaseMeanW <= 0.0f || (meanW - mBaseMeanW).abs() > (mBaseMeanW * POWER_BAND_TOLERANCE)) {
            return;
        }

        var retention = effHr / mBaseEffHr;
        if (retention < 0.40f) { retention = 0.40f; }
        if (retention > 1.25f) { retention = 1.25f; }

        mLastEffDeltaPct = Fmt.round((retention - 1.0f) * 100.0f);

        // Ignore < 4% normal physiological variability; map > 4% efficiency loss onto Max-Tank cap
        var targetCap = 100.0f;
        if (retention < 0.96f) {
            targetCap = 100.0f - (0.96f - retention) * 200.0f;
            if (targetCap < 40.0f) { targetCap = 40.0f; }
        }
        mDurabilityCapF = mDurabilityCapF * 0.55f + targetCap * 0.45f;
        var capInt = Fmt.round(mDurabilityCapF);
        if (capInt < 40) { capInt = 40; }
        if (capInt > 100) { capInt = 100; }
        mDurabilityCeilingPct = capInt;
        mCheckpointCount += 1;
    }

    public function flushSegmentOnSave(activeSeconds as Number) as Void {
        if (mSegSec >= CHECKPOINT_MIN_SEC) {
            commitDurabilitySegment(activeSeconds);
        }
        clearSegmentAccum();
    }

    // --- Public Getters ---

    public function powerSource() as Number {
        return mPowerSource;
    }

    public function isPowerEstimate() as Boolean {
        return (mPowerSource == POWER_SRC_FLAT_VP || mPowerSource == POWER_SRC_CLIMB_VP);
    }

    public function isHighConfidencePower() as Boolean {
        return (mPowerSource == POWER_SRC_METER || mPowerSource == POWER_SRC_CLIMB_VP);
    }

    public function displayWatts() as Number? {
        return mDisplayWatts;
    }

    public function climbLockedWatts() as Number? {
        if (mPowerSource == POWER_SRC_CLIMB_VP || mPowerSource == POWER_SRC_METER) {
            return mDisplayWatts;
        }
        return null;
    }

    public function climbAvgWatts() as Number? {
        if (mClimbSec < 5) {
            return null;
        }
        return Fmt.round(mClimbWattSum / mClimbSec.toFloat());
    }

    public function gradePct() as Float? {
        return mGradePct;
    }

    public function gradePercentRounded() as Number? {
        if (mGradePct == null) {
            return null;
        }
        return Fmt.round(mGradePct as Float);
    }

    public function gravityFraction() as Float {
        return mGravFrac;
    }

    public function airDensity() as Float {
        return mAirDensity;
    }

    public function headwindMps() as Float {
        return mHeadwindMps;
    }

    public function durabilityCeilingPct() as Number {
        return mDurabilityCeilingPct;
    }

    public function hasDurabilityBaseline() as Boolean {
        return mHasDurabilityBase;
    }

    public function durabilityDeltaPct() as Number? {
        return mLastEffDeltaPct;
    }

    public function checkpointCount() as Number {
        return mCheckpointCount;
    }

    public function totalMassKg() as Float {
        return mRiderKg + mBikeKg;
    }
}
