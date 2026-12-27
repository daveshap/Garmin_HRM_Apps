import Toybox.Lang;
import Toybox.Math;

// Millisecond-exact breathing pacer & protocol engine across all 5 clinical protocols:
//   0. PROTO_RESONANCE:  Continuous baroreflex coherence (45% Inhale / 55% Exhale, 4.5..6.5 br/min)
//   1. PROTO_BOX:        Tactical square breathing (Inhale - Hold - Exhale - Hold, 3s..6s sides)
//   2. PROTO_DOWNSHIFT:  Vagal parasympathetic brake (4-0-8, 4-7-8, or 4-0-6)
//   3. PROTO_RES_FINDER: Guided 10:00 5-stage personal resonance sweep (6.5 -> 6.0 -> 5.5 -> 5.0 -> 4.5 br/min, 2:00/stage)
//   4. PROTO_IMST:       High-Resistance Inspiratory Muscle Strength Training (5x6 CU 30, 3x10, or 1x30)
class BreathProtocol {
    public static const PROTO_RESONANCE = 0;
    public static const PROTO_BOX = 1;
    public static const PROTO_DOWNSHIFT = 2;
    public static const PROTO_RES_FINDER = 3;
    public static const PROTO_IMST = 4;
    public static const PROTO_COUNT = 5;

    public static const PHASE_INHALE = 0;
    public static const PHASE_HOLD_FULL = 1;
    public static const PHASE_EXHALE = 2;
    public static const PHASE_HOLD_EMPTY = 3;
    public static const PHASE_IMST_REST = 4;

    // Resonance Finder 5-stage clinical Lehrer & Vaschillo constants (120s per stage = 600s total; first 20s washout)
    public static const FINDER_STAGE_COUNT = 5;
    public static const FINDER_STAGE_MS = 120000;
    public static const FINDER_WASHOUT_MS = 20000;
    public static const FINDER_TOTAL_SEC = 600;

    // Downshift variants
    public static const DOWN_4_0_8 = 0;
    public static const DOWN_4_7_8 = 1;
    public static const DOWN_4_0_6 = 2;

    // IMST variants (all total 30 high-resistance inspiratory breaths: 2.0s Power In + 2.5s Release = 4.5s/rep)
    public static const IMST_CU_5X6 = 0;   // 5 sets x 6 breaths (27s work) + 4 x 60s Rest = 375s (6:15)
    public static const IMST_3X10 = 1;     // 3 sets x 10 breaths (45s work) + 2 x 45s Rest = 225s (3:45)
    public static const IMST_CONT_30 = 2;  // 1 set  x 30 breaths continuous = 135s (2:15)

    private static const PI_F = 3.14159265f;
    private static const TWO_PI_F = 6.28318530f;

    public static function finderRateX10ForStage(stageIdx as Number) as Number {
        if (stageIdx <= 0) { return 65; }
        if (stageIdx == 1) { return 60; }
        if (stageIdx == 2) { return 55; }
        if (stageIdx == 3) { return 50; }
        return 45;
    }

    public static function protocolTitle(proto as Number) as String {
        if (proto == PROTO_RESONANCE) { return "RESONANCE"; }
        if (proto == PROTO_BOX) { return "BOX BREATH"; }
        if (proto == PROTO_DOWNSHIFT) { return "DOWNSHIFT"; }
        if (proto == PROTO_RES_FINDER) { return "RES FINDER"; }
        return "IMST 30";
    }

    public static function protocolFitName(proto as Number) as String {
        if (proto == PROTO_RESONANCE) { return "Resonance HRV"; }
        if (proto == PROTO_BOX) { return "Box Breath"; }
        if (proto == PROTO_DOWNSHIFT) { return "Vagal Breath"; }
        if (proto == PROTO_RES_FINDER) { return "Resonance Test"; }
        return "IMST Breath";
    }

    public static function protocolSubtitle(
        proto as Number,
        resRateX10 as Number,
        isPersonalCal as Boolean,
        boxSec as Number,
        downVariant as Number,
        imstVariant as Number
    ) as String {
        if (proto == PROTO_RESONANCE) {
            var tag = isPersonalCal ? " · PERSONAL" : " · MAX HRV";
            return Fmt.rateX10Str(resRateX10) + " BR/M" + tag;
        }
        if (proto == PROTO_BOX) {
            var s = boxSec.toString();
            return s + "-" + s + "-" + s + "-" + s + " · CO2 FOCUS";
        }
        if (proto == PROTO_DOWNSHIFT) {
            if (downVariant == DOWN_4_7_8) {
                return "4-7-8 · DEEP CALM";
            }
            if (downVariant == DOWN_4_0_6) {
                return "4-6 · VAGAL BRAKE";
            }
            return "4-8 · VAGAL BRAKE";
        }
        if (proto == PROTO_RES_FINDER) {
            return "6.5-4.5 BR/M · 5 STG";
        }
        if (imstVariant == IMST_CONT_30) {
            return "1x30 REPS · POWER IN";
        }
        if (imstVariant == IMST_3X10) {
            return "3x10 REPS · 45S REST";
        }
        return "5x6 REPS · 60S REST";
    }

    public static function fixedProtocolDurationSec(proto as Number, imstVariant as Number) as Number? {
        if (proto == PROTO_RES_FINDER) {
            return FINDER_TOTAL_SEC;
        }
        if (proto == PROTO_IMST) {
            if (imstVariant == IMST_CONT_30) {
                return 135; // 30 * 4.5s
            }
            if (imstVariant == IMST_3X10) {
                return 225; // 3 * 45s + 2 * 45s
            }
            return 375; // 5 * 27s work (135s) + 4 * 60s rest (240s) = 375s (6:15)
        }
        return null;
    }

    // Computes exact instantaneous pacer state at `elapsedMs` from active session start.
    public static function evaluate(
        proto as Number,
        elapsedMs as Number,
        resRateX10 as Number,
        boxSec as Number,
        downVariant as Number,
        imstVariant as Number,
        targetDurationSec as Number
    ) as Dictionary {
        var tMs = (elapsedMs < 0) ? 0 : elapsedMs;

        if (proto == PROTO_RES_FINDER) {
            return evalResonanceFinder(tMs);
        }
        if (proto == PROTO_IMST) {
            return evalImst(tMs, imstVariant);
        }

        var inMs = 4500;
        var holdFullMs = 0;
        var outMs = 5500;
        var holdEmptyMs = 0;

        if (proto == PROTO_RESONANCE) {
            var clampedRate = (resRateX10 < 40) ? 40 : ((resRateX10 > 75) ? 75 : resRateX10);
            var cycleMs = Fmt.round(600000.0f / clampedRate.toFloat());
            // 45% smooth inhale / 55% slightly-extended exhale maximizes vagal acetylcholine gain
            inMs = Fmt.round(cycleMs.toFloat() * 0.45f);
            outMs = cycleMs - inMs;
        } else if (proto == PROTO_BOX) {
            var sideMs = ((boxSec < 3) ? 3 : ((boxSec > 8) ? 8 : boxSec)) * 1000;
            inMs = sideMs;
            holdFullMs = sideMs;
            outMs = sideMs;
            holdEmptyMs = sideMs;
        } else {
            // PROTO_DOWNSHIFT
            inMs = 4000;
            if (downVariant == DOWN_4_7_8) {
                holdFullMs = 7000;
                outMs = 8000;
            } else if (downVariant == DOWN_4_0_6) {
                outMs = 6000;
            } else {
                outMs = 8000;
            }
        }

        var totalCycleMs = inMs + holdFullMs + outMs + holdEmptyMs;
        var cycleIndex = (tMs / totalCycleMs).toNumber();
        var inCycleMs = (tMs % totalCycleMs).toNumber();

        var snap = evalFourPhaseCycle(inCycleMs, inMs, holdFullMs, outMs, holdEmptyMs, false);
        var isComplete = (targetDurationSec > 0) && (tMs >= targetDurationSec * 1000);

        snap[:cycleIndex] = cycleIndex;
        snap[:stageIndex] = 0;
        snap[:repInSet] = cycleIndex + 1;
        snap[:repsPerSet] = 0;
        snap[:breathsLeft] = 0;
        snap[:isFinalExhale] = false;
        snap[:totalSets] = 1;
        snap[:isScored] = true;
        snap[:isImstRest] = false;
        snap[:isComplete] = isComplete;
        snap[:rateX10] = Fmt.round(600000.0f / totalCycleMs.toFloat());
        return snap;
    }

    private static function evalResonanceFinder(tMs as Number) as Dictionary {
        var totalMs = FINDER_TOTAL_SEC * 1000;
        var clampedMs = (tMs >= totalMs) ? (totalMs - 1) : tMs;
        var stageIdx = (clampedMs / FINDER_STAGE_MS).toNumber();
        if (stageIdx >= FINDER_STAGE_COUNT) {
            stageIdx = FINDER_STAGE_COUNT - 1;
        }
        var inStageMs = (clampedMs - stageIdx * FINDER_STAGE_MS).toNumber();
        var rateX10 = finderRateX10ForStage(stageIdx);
        var cycleMs = Fmt.round(600000.0f / rateX10.toFloat());
        var inMs = Fmt.round(cycleMs.toFloat() * 0.45f);
        var outMs = cycleMs - inMs;

        // Keep cycleIndex strictly monotonic across stage transitions by offsetting 20 cycles per stage
        var stageCycle = (inStageMs / cycleMs).toNumber();
        var inCycleMs = (inStageMs % cycleMs).toNumber();
        var snap = evalFourPhaseCycle(inCycleMs, inMs, 0, outMs, 0, false);

        snap[:cycleIndex] = stageIdx * 20 + stageCycle;
        snap[:stageIndex] = stageIdx;
        snap[:repInSet] = stageCycle + 1;
        snap[:repsPerSet] = 0;
        snap[:breathsLeft] = 0;
        snap[:isFinalExhale] = false;
        snap[:totalSets] = FINDER_STAGE_COUNT;
        snap[:isScored] = (inStageMs >= FINDER_WASHOUT_MS);
        snap[:isImstRest] = false;
        snap[:isComplete] = (tMs >= totalMs);
        snap[:rateX10] = rateX10;
        return snap;
    }

    private static function evalImst(tMs as Number, imstVariant as Number) as Dictionary {
        var sets = 5;
        var reps = 6;
        var restMs = 60000;
        if (imstVariant == IMST_CONT_30) {
            sets = 1;
            reps = 30;
            restMs = 0;
        } else if (imstVariant == IMST_3X10) {
            sets = 3;
            reps = 10;
            restMs = 45000;
        }

        var inMs = 2000;
        var outMs = 2500;
        var repMs = inMs + outMs; // 4500ms per loaded breath (2.0s Power In + 2.5s Release)
        var workMs = reps * repMs;
        var blockMs = workMs + restMs;
        var totalMs = sets * workMs + (sets - 1) * restMs;

        if (tMs >= totalMs) {
            return {
                :phase => PHASE_EXHALE,
                :phaseLabel => "COMPLETE",
                :phaseRemMs => 0,
                :phaseProgress => 1.0f,
                :lungLevel => 0.0f,
                :cycleAngleRad => TWO_PI_F,
                :cycleIndex => sets * reps,
                :stageIndex => sets - 1,
                :repInSet => reps,
                :repsPerSet => reps,
                :breathsLeft => 0,
                :isFinalExhale => true,
                :totalSets => sets,
                :isScored => false,
                :isImstRest => false,
                :isComplete => true,
                :rateX10 => 133
            };
        }

        var setIdx = (blockMs > 0) ? (tMs / blockMs).toNumber() : 0;
        if (setIdx >= sets) {
            setIdx = sets - 1;
        }
        var inBlockMs = (tMs - setIdx * blockMs).toNumber();

        if (inBlockMs < workMs) {
            var repZero = (inBlockMs / repMs).toNumber();
            var inRepMs = (inBlockMs % repMs).toNumber();
            var snap = evalFourPhaseCycle(inRepMs, inMs, 0, outMs, 0, true);
            var isExhale = ((snap[:phase] as Number) == PHASE_EXHALE);
            var inhalesLeft = reps - repZero - (isExhale ? 1 : 0);
            var finalExhale = isExhale && (repZero == (reps - 1));
            if (finalExhale) {
                snap[:phaseLabel] = (setIdx == (sets - 1)) ? "ALL DONE" : "SET DONE";
            }
            snap[:cycleIndex] = setIdx * reps + repZero;
            snap[:stageIndex] = setIdx;
            snap[:repInSet] = repZero + 1;
            snap[:repsPerSet] = reps;
            snap[:breathsLeft] = inhalesLeft;
            snap[:isFinalExhale] = finalExhale;
            snap[:totalSets] = sets;
            snap[:isScored] = true;
            snap[:isImstRest] = false;
            snap[:isComplete] = false;
            snap[:rateX10] = 133;
            return snap;
        }

        // Inter-set normal-breathing recovery window
        var inRestMs = inBlockMs - workMs;
        var remRestMs = restMs - inRestMs;
        var restProg = (restMs > 0) ? (inRestMs.toFloat() / restMs.toFloat()) : 1.0f;
        return {
            :phase => PHASE_IMST_REST,
            :phaseLabel => (remRestMs <= 3000) ? "GET READY" : "REST",
            :phaseRemMs => remRestMs,
            :phaseProgress => Fmt.clampFloat(restProg, 0.0f, 1.0f),
            :lungLevel => 0.30f,
            :cycleAngleRad => 0.0f,
            :cycleIndex => (setIdx + 1) * reps,
            :stageIndex => setIdx,
            :repInSet => reps,
            :repsPerSet => reps,
            :breathsLeft => 0,
            :isFinalExhale => false,
            :totalSets => sets,
            :isScored => false,
            :isImstRest => true,
            :isComplete => false,
            :rateX10 => 0
        };
    }

    private static function evalFourPhaseCycle(
        inCycleMs as Number,
        inMs as Number,
        holdFullMs as Number,
        outMs as Number,
        holdEmptyMs as Number,
        isImstPower as Boolean
    ) as Dictionary {
        var totalMs = inMs + holdFullMs + outMs + holdEmptyMs;
        var angleRad = TWO_PI_F * (inCycleMs.toFloat() / totalMs.toFloat());

        if (inCycleMs < inMs) {
            var u = inCycleMs.toFloat() / inMs.toFloat();
            var lung = 0.5f * (1.0f - Math.cos(PI_F * u).toFloat());
            return {
                :phase => PHASE_INHALE,
                :phaseLabel => isImstPower ? "POWER IN" : "INHALE",
                :phaseRemMs => inMs - inCycleMs,
                :phaseProgress => u,
                :lungLevel => Fmt.clampFloat(lung, 0.0f, 1.0f),
                :cycleAngleRad => angleRad
            };
        }

        var tAfterIn = inCycleMs - inMs;
        if (holdFullMs > 0 && tAfterIn < holdFullMs) {
            var uH1 = tAfterIn.toFloat() / holdFullMs.toFloat();
            return {
                :phase => PHASE_HOLD_FULL,
                :phaseLabel => "HOLD",
                :phaseRemMs => holdFullMs - tAfterIn,
                :phaseProgress => uH1,
                :lungLevel => 1.0f,
                :cycleAngleRad => angleRad
            };
        }

        var tAfterH1 = tAfterIn - holdFullMs;
        if (tAfterH1 < outMs) {
            var uOut = tAfterH1.toFloat() / outMs.toFloat();
            var lungOut = 0.5f * (1.0f + Math.cos(PI_F * uOut).toFloat());
            return {
                :phase => PHASE_EXHALE,
                :phaseLabel => isImstPower ? "RELEASE" : "EXHALE",
                :phaseRemMs => outMs - tAfterH1,
                :phaseProgress => uOut,
                :lungLevel => Fmt.clampFloat(lungOut, 0.0f, 1.0f),
                :cycleAngleRad => angleRad
            };
        }

        var tAfterOut = tAfterH1 - outMs;
        var remEmpty = (holdEmptyMs > tAfterOut) ? (holdEmptyMs - tAfterOut) : 0;
        var uH2 = (holdEmptyMs > 0) ? (tAfterOut.toFloat() / holdEmptyMs.toFloat()) : 1.0f;
        return {
            :phase => PHASE_HOLD_EMPTY,
            :phaseLabel => "HOLD",
            :phaseRemMs => remEmpty,
            :phaseProgress => Fmt.clampFloat(uH2, 0.0f, 1.0f),
            :lungLevel => 0.0f,
            :cycleAngleRad => angleRad
        };
    }
}
