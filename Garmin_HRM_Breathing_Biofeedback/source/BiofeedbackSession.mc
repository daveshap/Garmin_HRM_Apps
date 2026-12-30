import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.ActivityRecording;
import Toybox.Application;
import Toybox.Attention;
import Toybox.FitContributor;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Coordinates strict HRM 600 lock gating, 5 clinical breathing/IMST protocols, pause-exact
// millisecond pacer clock, 15 Hz high-power <-> 1 Hz low-power/off <-> 0 Hz saved AMOLED timer
// discipline, eyes-closed distinct phase haptics, 1-Hz R-R beat-to-beat biofeedback DSP,
// onboard wrist optical HR suppression, and native Breathwork (`SUB_SPORT_BREATHING`) .FIT recording.
class BiofeedbackSession {
    public static const PHASE_LOBBY = 0;
    public static const PHASE_ACTIVE = 1;
    public static const PHASE_PAUSED = 2;
    public static const PHASE_SAVED = 3;

    public static const PAGE_PACER_RING = 0;   // Page 1: 15 Hz Concentric Pacer Ring + HR / ΔHR / rMSSD
    public static const PAGE_DUAL_WAVE = 1;    // Page 2: Live 29s Breath Guide vs Instantaneous ECG HR Wave
    public static const PAGE_TREND_STAGES = 2; // Page 3: Full-Session rMSSD Curve or 5-Stage Resonance Bars
    public static const PAGE_COUNT = 3;

    public static const SUMMARY_HERO = 0;      // Saved Page 1/3: Resonance Result or Final rMSSD + Coherence
    public static const SUMMARY_CURVE = 1;     // Saved Page 2/3: Recorded rMSSD/HR Curve + Min/Avg HR & RSA
    public static const SUMMARY_DONE = 2;      // Saved Page 3/3: FIT Log Recap + [ NEW SESSION ] action
    public static const SUMMARY_PAGE_COUNT = 3;

    public static const DISPLAY_HIGH_POWER = 0;
    public static const DISPLAY_LOW_POWER = 1;
    public static const DISPLAY_OFF = 2;

    public static const FAST_UI_PERIOD_MS = 66;     // ~15 Hz silky animation while DISPLAY_HIGH_POWER & ACTIVE
    public static const SLOW_LOOP_PERIOD_MS = 1000; // 1 Hz in Lobby, Paused, Dimmed AOD, or Display Off
    public static const WAVE_SAMPLE_PERIOD_MS = 400;

    public static const ONBOARD_SUPPRESS_WATCHDOG_MS = 3500;
    public static const ONBOARD_SUPPRESS_PROVE_WINDOW_MS = 10000;

    // Burn-in-safe maximum screen-awake window (< Garmin's 60s BacklightOnTooLongException ceiling)
    public static const KEEP_AWAKE_MAX_WINDOW_MS = 48000;
    public static const KEEP_AWAKE_PULSE_INTERVAL_MS = 3000;
    public static const KEEP_AWAKE_REST_RESET_MS = 5000;

    // FitContributor developer field IDs
    private const FIT_HRV_RECORD_ID = 0;
    private const FIT_RSA_RECORD_ID = 1;
    private const FIT_COH_RECORD_ID = 2;
    private const FIT_PEAK_RSA_SESSION_ID = 3;
    private const FIT_AVG_COH_SESSION_ID = 4;
    private const FIT_END_HRV_SESSION_ID = 5;

    public var hrm as HrmManager;
    public var engine as BiofeedbackEngine;
    public var hrSeries as FullSeriesBuffer;
    public var hrvSeries as FullSeriesBuffer;

    private var mLoopTimer as Timer.Timer;
    private var mServicesRunning as Boolean = false;
    private var mTimerRunning as Boolean = false;
    private var mTimerPeriodMs as Number = SLOW_LOOP_PERIOD_MS;
    private var mHrSensorEnabled as Boolean = false;
    private var mBeatListenerActive as Boolean = false;
    private var mOnboardHrSuppressed as Boolean = false;
    private var mOnboardSuppressedAtMs as Number? = null;
    private var mOnboardSuppressionBlocked as Boolean = false;

    // Protocol & user-tunable parameters
    private var mProtocol as Number = BreathProtocol.PROTO_RESONANCE;
    private var mResRateX10 as Number = 55;          // 5.5 br/min default until calibrated
    private var mPersonalResX10 as Number? = null;   // Populated by Resonance Finder
    private var mBoxSec as Number = 4;               // 4-4-4-4 default
    private var mDownVariant as Number = BreathProtocol.DOWN_4_0_8;
    private var mImstVariant as Number = BreathProtocol.IMST_CU_5X6;
    private var mDurationIdx as Number = 1;          // 0=3m, 1=5m, 2=10m, 3=15m, 4=Open
    private var mHapticsEnabled as Boolean = true;
    private var mKeepAwakeEnabled as Boolean = true;

    private var mPhase as Number = PHASE_LOBBY;
    private var mPage as Number = PAGE_PACER_RING;
    private var mSummaryPage as Number = SUMMARY_HERO;

    // Strict HRM 600 gate refusal banner timestamp (nullable, wraparound-safe)
    private var mGateWarnAtMs as Number? = null;

    // Pause-exact millisecond pacer clock
    private var mAccumActiveMs as Number = 0;
    private var mSegmentStartMs as Number? = null;
    private var mActiveSeconds as Number = 0;
    private var mLastHousekeepingMs as Number? = null;
    private var mLastWaveSampleMs as Number? = null;
    private var mLastPacerSnap as Dictionary? = null;
    private var mLastBreathPhase as Number = -1;
    private var mLastStageIdx as Number = -1;
    private var mFiredGetReadyForSet as Number = -1;

    private var mLastDisplayMode as Number = DISPLAY_HIGH_POWER;
    private var mLastHrmState as Number = HrmManager.STATE_SEARCHING;
    private var mAppActive as Boolean = true;
    private var mLobbySleeping as Boolean = false;
    private var mLastUserInteractAtMs as Number? = null;

    public static const LOBBY_IDLE_SLEEP_MS = 180000;
    public static const LOBBY_IDLE_AWAKE_SLEEP_MS = 300000;
    public static const MAX_HANDSFREE_AWAKE_MS = 900000;

    // Managed burn-in-safe AMOLED screen hold state (nullable 32-bit wraparound-safe timestamps)
    private var mKeepAwakeWindowStartMs as Number? = null;
    private var mLastBacklightPulseMs as Number? = null;
    private var mKeepAwakeRestStartMs as Number? = null;
    private var mKeepAwakeCoolingDown as Boolean = false;
    private var mBacklightPulseCount as Number = 0;

    // Native Sensor & FIT recording state
    private var mSystemHr as Number? = null;
    private var mLastSystemHrMs as Number? = null;
    private var mSysHrRejectCount as Number = 0;
    private var mNativeRespirationBrpm as Number? = null;

    private var mFitSession as ActivityRecording.Session? = null;
    private var mFitHrvField as FitContributor.Field? = null;
    private var mFitRsaField as FitContributor.Field? = null;
    private var mFitCohField as FitContributor.Field? = null;
    private var mFitPeakRsaField as FitContributor.Field? = null;
    private var mFitAvgCohField as FitContributor.Field? = null;
    private var mFitEndHrvField as FitContributor.Field? = null;

    // Post-session saved summary snapshot
    private var mSavedSummary as Dictionary = {};

    public function initialize() {
        hrm = new HrmManager();
        engine = new BiofeedbackEngine();
        hrSeries = new FullSeriesBuffer();
        hrvSeries = new FullSeriesBuffer();
        mLoopTimer = new Timer.Timer();
        loadPreferences();
    }

    private function loadPreferences() as Void {
        try {
            var p = Application.Storage.getValue("bioProto");
            if (p instanceof Number && p >= 0 && p < BreathProtocol.PROTO_COUNT) {
                mProtocol = p;
            }
            var cal = Application.Storage.getValue("personalResX10");
            if (cal instanceof Number && cal >= 45 && cal <= 65) {
                mPersonalResX10 = cal;
                mResRateX10 = cal;
            }
            var r = Application.Storage.getValue("resRateX10");
            if (r instanceof Number && r >= 45 && r <= 65) {
                mResRateX10 = r;
            }
            var bx = Application.Storage.getValue("boxSec");
            if (bx instanceof Number && bx >= 3 && bx <= 6) {
                mBoxSec = bx;
            }
            var dv = Application.Storage.getValue("downVar");
            if (dv instanceof Number && dv >= 0 && dv <= 2) {
                mDownVariant = dv;
            }
            var iv = Application.Storage.getValue("imstVar");
            if (iv instanceof Number && iv >= 0 && iv <= 2) {
                mImstVariant = iv;
            }
            var di = Application.Storage.getValue("durIdx");
            if (di instanceof Number && di >= 0 && di <= 4) {
                mDurationIdx = di;
            }
            var hp = Application.Storage.getValue("hapticsOn");
            if (hp instanceof Boolean) {
                mHapticsEnabled = hp;
            }
            var ka = Application.Storage.getValue("keepAwakeOn");
            if (ka instanceof Boolean) {
                mKeepAwakeEnabled = ka;
            }
        } catch (e) {
        }
    }

    public static function durationSecondsForIndex(idx as Number) as Number {
        if (idx == 0) { return 180; }
        if (idx == 1) { return 300; }
        if (idx == 2) { return 600; }
        if (idx == 3) { return 900; }
        return 0; // OPEN
    }

    public static function durationLabelForIndex(idx as Number) as String {
        if (idx == 0) { return "3 MIN"; }
        if (idx == 1) { return "5 MIN"; }
        if (idx == 2) { return "10 MIN"; }
        if (idx == 3) { return "15 MIN"; }
        return "OPEN";
    }

    public static function currentSystemDisplayMode() as Number {
        if (System has :getDisplayMode) {
            var mode = System.getDisplayMode();
            if (mode == System.DISPLAY_MODE_OFF) {
                return DISPLAY_OFF;
            }
            if (mode == System.DISPLAY_MODE_LOW_POWER) {
                return DISPLAY_LOW_POWER;
            }
        }
        return DISPLAY_HIGH_POWER;
    }

    public function displayMode() as Number {
        return currentSystemDisplayMode();
    }

    public static function desiredTimerPeriodMs(phase as Number, displayMode as Number) as Number {
        if (phase == PHASE_ACTIVE && displayMode == DISPLAY_HIGH_POWER) {
            return FAST_UI_PERIOD_MS;
        }
        return SLOW_LOOP_PERIOD_MS;
    }

    public static function shouldRequestDisplayUpdate(
        displayMode as Number,
        prevDisplayMode as Number,
        hrmStateChanged as Boolean
    ) as Boolean {
        if (displayMode == DISPLAY_OFF) {
            return false;
        }
        if (displayMode == DISPLAY_LOW_POWER) {
            // In low-power AOD, 1 Hz loop ticks once per second to keep countdown live at minimal pixel lit %
            return true;
        }
        return true;
    }

    public function setAppActive(active as Boolean) as Void {
        mAppActive = active;
        if (!active) {
            if (mPhase == PHASE_LOBBY || mPhase == PHASE_SAVED) {
                shutdownRuntimeHardware();
            } else {
                unregisterBeatIntervalListener();
                hrm.suspendPassiveRadios();
            }
            return;
        }
        var nowMs = System.getTimer();
        mLastUserInteractAtMs = nowMs;
        if (mPhase == PHASE_LOBBY) {
            mLobbySleeping = false;
            if (!mServicesRunning) {
                startAppServices();
            }
        } else if (mServicesRunning) {
            syncOnboardOpticalHrState(nowMs);
            syncBeatIntervalListener();
            syncTimerCadence();
        }
        WatchUi.requestUpdate();
    }

    public function isLobbySleeping() as Boolean {
        return mLobbySleeping;
    }

    public function checkLobbyIdleSleep(nowMs as Number, dispMode as Number) as Boolean {
        if (mPhase != PHASE_LOBBY || !mServicesRunning) {
            return false;
        }
        if (mLastUserInteractAtMs == null) {
            mLastUserInteractAtMs = nowMs;
            return false;
        }
        var idleMs = Fmt.elapsedMs(nowMs, mLastUserInteractAtMs as Number);
        var limitMs = (dispMode == DISPLAY_HIGH_POWER) ? LOBBY_IDLE_AWAKE_SLEEP_MS : LOBBY_IDLE_SLEEP_MS;
        if (idleMs >= limitMs) {
            mLobbySleeping = true;
            shutdownRuntimeHardware();
            WatchUi.requestUpdate();
            return true;
        }
        return false;
    }

    public function startAppServices() as Void {
        if (mPhase == PHASE_SAVED) {
            return;
        }
        mLobbySleeping = false;
        mServicesRunning = true;
        enableHeartRateSensor();
        hrm.setSessionPaused(mPhase == PHASE_PAUSED);
        hrm.startListening();
        var nowMs = System.getTimer();
        mLastUserInteractAtMs = nowMs;
        syncOnboardOpticalHrState(nowMs);
        syncBeatIntervalListener();
        syncTimerCadence();
        notifyUserInteraction(nowMs);
    }

    private function shutdownRuntimeHardware() as Void {
        if (mTimerRunning) {
            try {
                mLoopTimer.stop();
            } catch (e) {
            }
            mTimerRunning = false;
        }
        unregisterBeatIntervalListener();
        disableHeartRateSensor();
        hrm.stopListening();
        mServicesRunning = false;
    }

    public function stopAppServices() as Void {
        if (mFitSession != null) {
            try {
                if (mFitSession.isRecording()) {
                    mFitSession.stop();
                }
                if (mActiveSeconds >= 10) {
                    writeSessionFitSummaries();
                    mFitSession.save();
                } else {
                    mFitSession.discard();
                }
            } catch (e) {
            }
            clearFitHandles();
        }
        shutdownRuntimeHardware();
    }

    private function syncTimerCadence() as Void {
        if (!mServicesRunning || mPhase == PHASE_SAVED) {
            if (mTimerRunning) {
                try {
                    mLoopTimer.stop();
                } catch (e) {
                }
                mTimerRunning = false;
            }
            return;
        }
        var dispMode = currentSystemDisplayMode();
        var targetMs = desiredTimerPeriodMs(mPhase, dispMode);
        if (!mTimerRunning || mTimerPeriodMs != targetMs) {
            if (mTimerRunning) {
                try {
                    mLoopTimer.stop();
                } catch (eStop) {
                }
            }
            mLoopTimer.start(method(:onLoopTimer), targetMs, true);
            mTimerPeriodMs = targetMs;
            mTimerRunning = true;
        }
    }

    private function enableHeartRateSensor() as Void {
        if (mHrSensorEnabled) {
            return;
        }
        try {
            Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE] as Array<Sensor.SensorType>);
            Sensor.enableSensorEvents(method(:onSensorEvent));
            mHrSensorEnabled = true;
        } catch (e) {
            mHrSensorEnabled = false;
        }
    }

    public function onSensorEvent(info as Sensor.Info) as Void {
        if (info.heartRate != null && (info.heartRate as Number) > 0) {
            acceptSanitizedSystemHr(info.heartRate as Number, System.getTimer());
        }
    }

    // Rejects isolated 1-2s BLE 0x2A37 Heart Rate Value spikes (e.g. 77 -> 136 BPM) in Lobby / fallback HR.
    public function acceptSanitizedSystemHr(rawHr as Number, nowMs as Number) as Void {
        if (rawHr < 28 || rawHr > 225) {
            return;
        }
        if (mSystemHr != null && mLastSystemHrMs != null && Fmt.elapsedMs(nowMs, mLastSystemHrMs) <= 4000) {
            var prev = mSystemHr as Number;
            if (rawHr > prev + 22 && (rawHr.toFloat() > prev.toFloat() * 1.32f)) {
                mSysHrRejectCount += 1;
                if (mSysHrRejectCount < 4) {
                    return;
                }
            }
        }
        mSysHrRejectCount = 0;
        mSystemHr = rawHr;
        mLastSystemHrMs = nowMs;
    }

    // Holds the FR965 AMOLED screen awake in 48s windows (safely below Garmin's 60s BacklightOnTooLongException
    // ceiling), briefly resting 5s in live 1 Hz AOD to reset hardware burn-in protection, and latching a full
    // 48s bright window whenever the user wakes the display via wrist tilt, tap, swipe, or button press.
    public function notifyUserInteraction(nowMs as Number) as Void {
        mLastUserInteractAtMs = nowMs;
        if (mPhase == PHASE_LOBBY && mLobbySleeping) {
            mLobbySleeping = false;
            if (mAppActive && !mServicesRunning) {
                startAppServices();
            }
            WatchUi.requestUpdate();
        }
        if (!mAppActive || !mKeepAwakeEnabled || mPhase != PHASE_ACTIVE) {
            return;
        }
        if (mKeepAwakeCoolingDown) {
            if (mKeepAwakeRestStartMs != null && Fmt.elapsedMs(nowMs, mKeepAwakeRestStartMs) >= 1500) {
                mKeepAwakeCoolingDown = false;
                mKeepAwakeRestStartMs = null;
                mKeepAwakeWindowStartMs = nowMs;
                pulseBacklightSafe(nowMs);
            }
            return;
        }
        if (mKeepAwakeWindowStartMs == null) {
            mKeepAwakeWindowStartMs = nowMs;
        }
        if (Fmt.elapsedMs(nowMs, mKeepAwakeWindowStartMs) < KEEP_AWAKE_MAX_WINDOW_MS) {
            if (mLastBacklightPulseMs == null || Fmt.elapsedMs(nowMs, mLastBacklightPulseMs) >= 1000) {
                pulseBacklightSafe(nowMs);
            }
        }
    }

    public function manageScreenKeepAwake(nowMs as Number, dispMode as Number, prevDispMode as Number) as Void {
        if (!mAppActive || !mKeepAwakeEnabled || mPhase != PHASE_ACTIVE) {
            return;
        }

        // Latch a fresh 48s bright monitoring window when a wrist gesture wakes the watch from low-power/off
        if (prevDispMode != DISPLAY_HIGH_POWER && dispMode == DISPLAY_HIGH_POWER) {
            mLastUserInteractAtMs = nowMs;
            if (!mKeepAwakeCoolingDown || (mKeepAwakeRestStartMs != null && Fmt.elapsedMs(nowMs, mKeepAwakeRestStartMs) >= 2000)) {
                mKeepAwakeCoolingDown = false;
                mKeepAwakeRestStartMs = null;
                mKeepAwakeWindowStartMs = nowMs;
                pulseBacklightSafe(nowMs);
                return;
            }
        }

        // ENG-022 / ENG-031: NEVER auto-wake an arm-down / Sleep-Mode DISPLAY_OFF watch!
        if (dispMode == DISPLAY_OFF) {
            if (mKeepAwakeCoolingDown && mKeepAwakeRestStartMs == null) {
                mKeepAwakeRestStartMs = nowMs;
            }
            mKeepAwakeWindowStartMs = null;
            return;
        }

        if (mKeepAwakeCoolingDown) {
            if (dispMode != DISPLAY_HIGH_POWER) {
                if (mKeepAwakeRestStartMs == null) {
                    mKeepAwakeRestStartMs = nowMs;
                } else if (Fmt.elapsedMs(nowMs, mKeepAwakeRestStartMs) >= KEEP_AWAKE_REST_RESET_MS) {
                    // Bound unprompted AOD auto-rewakes to 15 min from last user interaction so an open-ended
                    // session left unattended can NEVER loop Attention.backlight(true) overnight!
                    var withinHandsfreeCap = (mLastUserInteractAtMs == null)
                        || (Fmt.elapsedMs(nowMs, mLastUserInteractAtMs as Number) <= MAX_HANDSFREE_AWAKE_MS);
                    if (withinHandsfreeCap) {
                        mKeepAwakeCoolingDown = false;
                        mKeepAwakeRestStartMs = null;
                        mKeepAwakeWindowStartMs = nowMs;
                        pulseBacklightSafe(nowMs);
                    }
                }
            }
            return;
        }

        if (mKeepAwakeWindowStartMs == null) {
            mKeepAwakeWindowStartMs = nowMs;
        }
        var windowElapsed = Fmt.elapsedMs(nowMs, mKeepAwakeWindowStartMs);
        if (windowElapsed >= KEEP_AWAKE_MAX_WINDOW_MS) {
            mKeepAwakeCoolingDown = true;
            mKeepAwakeRestStartMs = (dispMode != DISPLAY_HIGH_POWER) ? nowMs : null;
            return;
        }

        if (mLastBacklightPulseMs == null || Fmt.elapsedMs(nowMs, mLastBacklightPulseMs) >= KEEP_AWAKE_PULSE_INTERVAL_MS) {
            pulseBacklightSafe(nowMs);
        }
    }

    private function pulseBacklightSafe(nowMs as Number) as Void {
        mLastBacklightPulseMs = nowMs;
        mBacklightPulseCount += 1;
        try {
            if ((Toybox has :Attention) && (Attention has :backlight)) {
                Attention.backlight(true);
            }
        } catch (e) {
            // Firmware burn-in ceiling reached -> gracefully enter low-power AOD rest window
            mKeepAwakeCoolingDown = true;
            mKeepAwakeRestStartMs = null;
        }
    }

    private function disableHeartRateSensor() as Void {
        try {
            Sensor.enableSensorEvents(null);
        } catch (e) {
        }
        if ((Sensor has :enableSensorType) && (Sensor has :SENSOR_ONBOARD_HEARTRATE)) {
            try {
                Sensor.enableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
            } catch (eOhr) {
            }
        }
        if (Sensor has :disableSensorType) {
            try {
                Sensor.disableSensorType(Sensor.SENSOR_HEARTRATE);
            } catch (eDis) {
            }
        }
        try {
            Sensor.setEnabledSensors([] as Array<Sensor.SensorType>);
        } catch (e2) {
        }
        mHrSensorEnabled = false;
        mOnboardHrSuppressed = false;
        mOnboardSuppressedAtMs = null;
    }

    public function syncOnboardOpticalHrState(nowMs as Number) as Void {
        if (!mServicesRunning || !mHrSensorEnabled) {
            mOnboardHrSuppressed = false;
            mOnboardSuppressedAtMs = null;
            return;
        }
        if (!(Sensor has :disableSensorType) || !(Sensor has :enableSensorType) || !(Sensor has :SENSOR_ONBOARD_HEARTRATE)) {
            return;
        }

        var strapConnected = hrm.isConnected();
        var reconnecting = (hrm.state() == HrmManager.STATE_RECONNECTING);

        if (mOnboardHrSuppressed && strapConnected && mOnboardSuppressedAtMs != null) {
            var sinceSuppressMs = Fmt.elapsedMs(nowMs, mOnboardSuppressedAtMs);
            var hrStale = (mLastSystemHrMs == null)
                || (Fmt.elapsedMs(nowMs, mLastSystemHrMs) >= ONBOARD_SUPPRESS_WATCHDOG_MS);
            if (sinceSuppressMs >= ONBOARD_SUPPRESS_WATCHDOG_MS
                && sinceSuppressMs <= ONBOARD_SUPPRESS_PROVE_WINDOW_MS
                && hrStale) {
                mOnboardSuppressionBlocked = true;
                restoreOnboardOpticalHr();
                return;
            }
        }

        var wantSuppress = !mOnboardSuppressionBlocked && (strapConnected || (mOnboardHrSuppressed && reconnecting));
        if (wantSuppress && !mOnboardHrSuppressed) {
            try {
                Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE);
                Sensor.disableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
                mOnboardHrSuppressed = true;
                mOnboardSuppressedAtMs = nowMs;
            } catch (e) {
                mOnboardHrSuppressed = false;
                mOnboardSuppressedAtMs = null;
            }
        } else if (!wantSuppress && mOnboardHrSuppressed) {
            restoreOnboardOpticalHr();
        }
    }

    private function restoreOnboardOpticalHr() as Void {
        try {
            if ((Sensor has :enableSensorType) && (Sensor has :SENSOR_ONBOARD_HEARTRATE)) {
                Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE);
                Sensor.enableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
            } else {
                Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE] as Array<Sensor.SensorType>);
            }
        } catch (e) {
        }
        mOnboardHrSuppressed = false;
        mOnboardSuppressedAtMs = null;
    }

    private function syncBeatIntervalListener() as Void {
        var shouldListen = mAppActive && mServicesRunning && (mPhase == PHASE_ACTIVE) && hrm.isConnected();
        if (shouldListen) {
            if (!mBeatListenerActive && (Sensor has :registerSensorDataListener)) {
                try {
                    Sensor.registerSensorDataListener(method(:onHighRateSensorData), {
                        :period => 1,
                        :heartBeatIntervals => { :enabled => true }
                    });
                    mBeatListenerActive = true;
                } catch (e) {
                    mBeatListenerActive = false;
                }
            }
        } else {
            unregisterBeatIntervalListener();
        }
    }

    private function unregisterBeatIntervalListener() as Void {
        if (!mBeatListenerActive || !(Sensor has :unregisterSensorDataListener)) {
            return;
        }
        try {
            Sensor.unregisterSensorDataListener();
        } catch (e) {
        }
        mBeatListenerActive = false;
    }

    public function onHighRateSensorData(data as Sensor.SensorData) as Void {
        if (mPhase != PHASE_ACTIVE || !hrm.isConnected()) {
            return;
        }
        if ((data has :heartRateData) && data.heartRateData != null) {
            var hrData = data.heartRateData as Sensor.HeartRateData;
            if ((hrData has :heartBeatIntervals) && hrData.heartBeatIntervals != null) {
                var bbi = hrData.heartBeatIntervals;
                if (bbi.size() > 0) {
                    var nowMs = System.getTimer();
                    var snap = evaluateCurrentPacer(nowMs);
                    engine.onRrIntervals(
                        bbi,
                        snap[:cycleIndex] as Number,
                        snap[:cycleAngleRad] as Float,
                        snap[:stageIndex] as Number,
                        snap[:isScored] as Boolean,
                        snap[:isImstRest] as Boolean,
                        nowMs
                    );
                }
            }
        }
    }

    public function activeElapsedMs(nowMs as Number) as Number {
        if (mPhase == PHASE_ACTIVE && mSegmentStartMs != null) {
            return mAccumActiveMs + Fmt.elapsedMs(nowMs, mSegmentStartMs);
        }
        return mAccumActiveMs;
    }

    public function evaluateCurrentPacer(nowMs as Number) as Dictionary {
        var elMs = activeElapsedMs(nowMs);
        var targetSec = effectiveTargetDurationSec();
        var snap = BreathProtocol.evaluate(
            protocol(),
            elMs,
            mResRateX10,
            mBoxSec,
            mDownVariant,
            mImstVariant,
            targetSec
        );
        mLastPacerSnap = snap;
        return snap;
    }

    public function effectiveTargetDurationSec() as Number {
        var fixed = BreathProtocol.fixedProtocolDurationSec(protocol(), mImstVariant);
        if (fixed != null) {
            return fixed as Number;
        }
        return durationSecondsForIndex(mDurationIdx);
    }

    public function onLoopTimer() as Void {
        if (mPhase == PHASE_SAVED) {
            shutdownRuntimeHardware();
            return;
        }

        var nowMs = System.getTimer();
        var dispMode = currentSystemDisplayMode();
        if (mPhase == PHASE_LOBBY) {
            if (mLastDisplayMode != DISPLAY_HIGH_POWER && dispMode == DISPLAY_HIGH_POWER) {
                mLastUserInteractAtMs = nowMs;
            }
            if (checkLobbyIdleSleep(nowMs, dispMode)) {
                mLastDisplayMode = dispMode;
                return;
            }
        }
        manageScreenKeepAwake(nowMs, dispMode, mLastDisplayMode);
        syncTimerCadence();

        if (mPhase == PHASE_ACTIVE) {
            var snap = evaluateCurrentPacer(nowMs);
            checkAndFirePhaseHaptics(snap);

            if (snap[:isComplete] as Boolean) {
                vibrateSessionComplete();
                saveSession();
                return;
            }

            if (mLastWaveSampleMs == null || Fmt.elapsedMs(nowMs, mLastWaveSampleMs) >= WAVE_SAMPLE_PERIOD_MS) {
                mLastWaveSampleMs = nowMs;
                engine.pushWaveSample(snap[:lungLevel] as Float, effectiveHeartRate(), nowMs);
            }
        }

        if (mLastHousekeepingMs == null || Fmt.elapsedMs(nowMs, mLastHousekeepingMs) >= 980) {
            mLastHousekeepingMs = nowMs;
            onOneSecondHousekeeping(nowMs);
        }

        var curHrmState = hrm.state();
        var hrmChanged = (curHrmState != mLastHrmState);
        var shouldDraw = mAppActive && shouldRequestDisplayUpdate(dispMode, mLastDisplayMode, hrmChanged);
        mLastDisplayMode = dispMode;
        mLastHrmState = curHrmState;

        if (shouldDraw) {
            WatchUi.requestUpdate();
        }
    }

    private function onOneSecondHousekeeping(nowMs as Number) as Void {
        var ai = Activity.getActivityInfo();
        var gotFreshHr = false;
        if (ai != null && ai.currentHeartRate != null && (ai.currentHeartRate as Number) > 0) {
            acceptSanitizedSystemHr(ai.currentHeartRate as Number, nowMs);
            gotFreshHr = true;
        }
        if (!gotFreshHr && (mLastSystemHrMs == null || Fmt.elapsedMs(nowMs, mLastSystemHrMs) > 1500)) {
            try {
                var si = Sensor.getInfo();
                if (si != null && si.heartRate != null && (si.heartRate as Number) > 0) {
                    acceptSanitizedSystemHr(si.heartRate as Number, nowMs);
                }
            } catch (e) {
            }
        }
        if (mLastSystemHrMs == null || Fmt.elapsedMs(nowMs, mLastSystemHrMs) > 6000) {
            mSystemHr = null;
        }

        var isSessionRunning = (mPhase == PHASE_ACTIVE || mPhase == PHASE_PAUSED);
        hrm.setSessionPaused(mPhase == PHASE_PAUSED);
        hrm.onSecondTickWithHr(nowMs, isSessionRunning, mSystemHr);
        if (hrm.consumeBeatListenerRefreshNeeded()) {
            try {
                Sensor.enableSensorEvents(method(:onSensorEvent));
            } catch (eEv) {
            }
            unregisterBeatIntervalListener();
        }
        syncOnboardOpticalHrState(nowMs);
        syncBeatIntervalListener();

        if (mGateWarnAtMs != null && Fmt.elapsedMs(nowMs, mGateWarnAtMs) > 4500) {
            mGateWarnAtMs = null;
        }

        if (mPhase == PHASE_ACTIVE) {
            mActiveSeconds = (activeElapsedMs(nowMs) / 1000).toNumber();
            var snap = (mLastPacerSnap != null) ? (mLastPacerSnap as Dictionary) : evaluateCurrentPacer(nowMs);

            try {
                var ami = ActivityMonitor.getInfo();
                if (ami != null && (ami has :respirationRate) && ami.respirationRate != null) {
                    mNativeRespirationBrpm = ami.respirationRate;
                }
            } catch (eAmi) {
            }

            engine.onActiveSecondTick(
                mActiveSeconds,
                snap[:cycleIndex] as Number,
                snap[:stageIndex] as Number,
                snap[:isScored] as Boolean,
                snap[:isImstRest] as Boolean,
                nowMs
            );

            hrSeries.pushSecond(effectiveHeartRate());
            hrvSeries.pushSecond(engine.hrvRmssd());
            writeLiveFitRecords();
        }
    }

    private function checkAndFirePhaseHaptics(snap as Dictionary) as Void {
        var ph = snap[:phase] as Number;
        var stg = snap[:stageIndex] as Number;
        var remMs = snap[:phaseRemMs] as Number;

        // Stage change cue in Resonance Finder
        if (mProtocol == BreathProtocol.PROTO_RES_FINDER && mLastStageIdx >= 0 && stg != mLastStageIdx) {
            mLastStageIdx = stg;
            mLastBreathPhase = ph;
            vibratePhaseCue(ph, true);
            return;
        }
        mLastStageIdx = stg;

        // 3-second "Get Ready" warning before next IMST set starts
        if (ph == BreathProtocol.PHASE_IMST_REST && remMs <= 3000 && mFiredGetReadyForSet != stg) {
            mFiredGetReadyForSet = stg;
            vibrateImstGetReady();
        }

        if (ph != mLastBreathPhase) {
            mLastBreathPhase = ph;
            vibratePhaseCue(ph, false);
        }
    }

    private function vibratePhaseCue(phase as Number, isNewStage as Boolean) as Void {
        if (!mHapticsEnabled) {
            return;
        }
        try {
            var ds = System.getDeviceSettings();
            if (!ds.vibrateOn || !(Toybox has :Attention) || !(Attention has :vibrate)) {
                return;
            }
            if (isNewStage) {
                Attention.vibrate([
                    new Attention.VibeProfile(45, 50),
                    new Attention.VibeProfile(0, 45),
                    new Attention.VibeProfile(70, 80)
                ]);
                return;
            }
            if (phase == BreathProtocol.PHASE_INHALE) {
                // Crisp rising double-tick -> Inhale / Power In
                var hi = (mProtocol == BreathProtocol.PROTO_IMST) ? 80 : 60;
                Attention.vibrate([
                    new Attention.VibeProfile(38, 38),
                    new Attention.VibeProfile(0, 42),
                    new Attention.VibeProfile(hi, 65)
                ]);
            } else if (phase == BreathProtocol.PHASE_HOLD_FULL || phase == BreathProtocol.PHASE_HOLD_EMPTY) {
                // Subtle single micro-tick -> Hold
                Attention.vibrate([new Attention.VibeProfile(34, 34)]);
            } else if (phase == BreathProtocol.PHASE_EXHALE) {
                // Warm soft single wave -> Exhale / Release
                Attention.vibrate([new Attention.VibeProfile(48, 120)]);
            } else if (phase == BreathProtocol.PHASE_IMST_REST) {
                // Calming double soft wave -> Enter 60s Recovery
                Attention.vibrate([
                    new Attention.VibeProfile(45, 90),
                    new Attention.VibeProfile(0, 70),
                    new Attention.VibeProfile(35, 90)
                ]);
            }
        } catch (e) {
        }
    }

    private function vibrateImstGetReady() as Void {
        if (!mHapticsEnabled) {
            return;
        }
        try {
            var ds = System.getDeviceSettings();
            if (ds.vibrateOn && (Toybox has :Attention) && (Attention has :vibrate)) {
                Attention.vibrate([
                    new Attention.VibeProfile(50, 45),
                    new Attention.VibeProfile(0, 55),
                    new Attention.VibeProfile(50, 45)
                ]);
            }
        } catch (e) {
        }
    }

    private function vibrateSessionComplete() as Void {
        try {
            var ds = System.getDeviceSettings();
            if (ds.vibrateOn && (Toybox has :Attention) && (Attention has :vibrate)) {
                Attention.vibrate([
                    new Attention.VibeProfile(65, 110),
                    new Attention.VibeProfile(0, 70),
                    new Attention.VibeProfile(80, 110),
                    new Attention.VibeProfile(0, 70),
                    new Attention.VibeProfile(100, 180)
                ]);
            }
        } catch (e) {
        }
    }

    // --- Strict HRM 600 Start Gate & Session Lifecycle ---

    public function isStrapGateWarningActive() as Boolean {
        return mGateWarnAtMs != null && Fmt.elapsedMs(System.getTimer(), mGateWarnAtMs) <= 4500;
    }

    public function requestStartFromLobby() as Boolean {
        if (mPhase != PHASE_LOBBY) {
            return false;
        }
        // STRICT HRM 600 REQUIREMENT: Wrist optical PPG cannot measure real beat-by-beat RSA swings.
        if (!hrm.isConnected()) {
            mGateWarnAtMs = System.getTimer();
            if (hrm.state() == HrmManager.STATE_DROPPED) {
                hrm.reconnectNow(false);
            }
            try {
                var ds = System.getDeviceSettings();
                if (ds.vibrateOn && (Toybox has :Attention) && (Attention has :vibrate)) {
                    Attention.vibrate([
                        new Attention.VibeProfile(90, 110),
                        new Attention.VibeProfile(0, 65),
                        new Attention.VibeProfile(90, 110)
                    ]);
                }
            } catch (e) {
            }
            WatchUi.requestUpdate();
            return false;
        }

        mGateWarnAtMs = null;
        beginActiveBiofeedback();
        return true;
    }

    private function beginActiveBiofeedback() as Void {
        var nowMs = System.getTimer();
        engine.reset();
        hrSeries.reset();
        hrvSeries.reset();
        mAccumActiveMs = 0;
        mSegmentStartMs = nowMs;
        mActiveSeconds = 0;
        mLastWaveSampleMs = null;
        mLastBreathPhase = -1;
        mLastStageIdx = 0;
        mFiredGetReadyForSet = -1;
        mNativeRespirationBrpm = null;
        mPage = PAGE_PACER_RING;

        if (Toybox has :ActivityRecording) {
            var subSport = (Activity has :SUB_SPORT_BREATHING)
                ? Activity.SUB_SPORT_BREATHING
                : Activity.SUB_SPORT_GENERIC;
            try {
                mFitSession = ActivityRecording.createSession({
                    :name => BreathProtocol.protocolFitName(mProtocol),
                    :sport => Activity.SPORT_TRAINING,
                    :subSport => subSport
                });
                if (mFitSession != null) {
                    setupFitFields(mFitSession as ActivityRecording.Session);
                    (mFitSession as ActivityRecording.Session).start();
                }
            } catch (e) {
                mFitSession = null;
            }
        }

        mPhase = PHASE_ACTIVE;
        mKeepAwakeCoolingDown = false;
        mKeepAwakeRestStartMs = null;
        mKeepAwakeWindowStartMs = nowMs;
        pulseBacklightSafe(nowMs);
        hrm.setSessionPaused(false);
        syncOnboardOpticalHrState(nowMs);
        syncBeatIntervalListener();
        syncTimerCadence();

        var snap = evaluateCurrentPacer(nowMs);
        mLastBreathPhase = snap[:phase] as Number;
        vibratePhaseCue(mLastBreathPhase, false);
        WatchUi.requestUpdate();
    }

    private function setupFitFields(session as ActivityRecording.Session) as Void {
        clearFitFieldsOnly();
        if (!(Toybox has :FitContributor)) {
            return;
        }
        try {
            mFitHrvField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitHrvLabel) as String,
                FIT_HRV_RECORD_ID,
                FitContributor.DATA_TYPE_UINT16,
                { :mesgType => FitContributor.MESG_TYPE_RECORD, :units => WatchUi.loadResource(Rez.Strings.FitHrvUnits) as String }
            );
        } catch (e1) { mFitHrvField = null; }
        try {
            mFitRsaField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitRsaLabel) as String,
                FIT_RSA_RECORD_ID,
                FitContributor.DATA_TYPE_FLOAT,
                { :mesgType => FitContributor.MESG_TYPE_RECORD, :units => WatchUi.loadResource(Rez.Strings.FitRsaUnits) as String }
            );
        } catch (e2) { mFitRsaField = null; }
        try {
            mFitCohField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitCohLabel) as String,
                FIT_COH_RECORD_ID,
                FitContributor.DATA_TYPE_UINT8,
                { :mesgType => FitContributor.MESG_TYPE_RECORD, :units => WatchUi.loadResource(Rez.Strings.FitCohUnits) as String }
            );
        } catch (e3) { mFitCohField = null; }
        try {
            mFitPeakRsaField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitPeakRsaLabel) as String,
                FIT_PEAK_RSA_SESSION_ID,
                FitContributor.DATA_TYPE_FLOAT,
                { :mesgType => FitContributor.MESG_TYPE_SESSION, :units => WatchUi.loadResource(Rez.Strings.FitRsaUnits) as String }
            );
        } catch (e4) { mFitPeakRsaField = null; }
        try {
            mFitAvgCohField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitAvgCohLabel) as String,
                FIT_AVG_COH_SESSION_ID,
                FitContributor.DATA_TYPE_UINT8,
                { :mesgType => FitContributor.MESG_TYPE_SESSION, :units => WatchUi.loadResource(Rez.Strings.FitCohUnits) as String }
            );
        } catch (e5) { mFitAvgCohField = null; }
        try {
            mFitEndHrvField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitEndHrvLabel) as String,
                FIT_END_HRV_SESSION_ID,
                FitContributor.DATA_TYPE_UINT16,
                { :mesgType => FitContributor.MESG_TYPE_SESSION, :units => WatchUi.loadResource(Rez.Strings.FitHrvUnits) as String }
            );
        } catch (e6) { mFitEndHrvField = null; }
    }

    private function writeLiveFitRecords() as Void {
        var hrv = engine.hrvRmssd();
        if (mFitHrvField != null && hrv != null) {
            try { (mFitHrvField as FitContributor.Field).setData(hrv as Number); } catch (e1) {}
        }
        var rsa = engine.currentRsaSwingBpm();
        if (mFitRsaField != null && rsa != null) {
            try { (mFitRsaField as FitContributor.Field).setData(rsa as Float); } catch (e2) {}
        }
        var coh = engine.coherencePct();
        if (mFitCohField != null && coh != null) {
            try { (mFitCohField as FitContributor.Field).setData(coh as Number); } catch (e3) {}
        }
    }

    private function writeSessionFitSummaries() as Void {
        var pkRsa = engine.peakRsaSwingBpm();
        if (mFitPeakRsaField != null && pkRsa != null) {
            try { (mFitPeakRsaField as FitContributor.Field).setData(pkRsa as Float); } catch (e1) {}
        }
        var avgCoh = engine.averageCoherencePct();
        if (mFitAvgCohField != null && avgCoh != null) {
            try { (mFitAvgCohField as FitContributor.Field).setData(avgCoh as Number); } catch (e2) {}
        }
        var endHrv = engine.hrvRmssd();
        if (mFitEndHrvField != null && endHrv != null) {
            try { (mFitEndHrvField as FitContributor.Field).setData(endHrv as Number); } catch (e3) {}
        }
    }

    private function clearFitFieldsOnly() as Void {
        mFitHrvField = null;
        mFitRsaField = null;
        mFitCohField = null;
        mFitPeakRsaField = null;
        mFitAvgCohField = null;
        mFitEndHrvField = null;
    }

    private function clearFitHandles() as Void {
        mFitSession = null;
        clearFitFieldsOnly();
    }

    public function pauseSession() as Void {
        if (mPhase != PHASE_ACTIVE) {
            return;
        }
        var nowMs = System.getTimer();
        if (mSegmentStartMs != null) {
            mAccumActiveMs += Fmt.elapsedMs(nowMs, mSegmentStartMs);
            mSegmentStartMs = null;
        }
        mActiveSeconds = (mAccumActiveMs / 1000).toNumber();
        if (mFitSession != null && (mFitSession as ActivityRecording.Session).isRecording()) {
            try {
                (mFitSession as ActivityRecording.Session).stop();
            } catch (e) {
            }
        }
        mPhase = PHASE_PAUSED;
        hrm.setSessionPaused(true);
        syncBeatIntervalListener();
        syncTimerCadence();
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function resumeSession() as Void {
        if (mPhase != PHASE_PAUSED) {
            return;
        }
        var nowMs = System.getTimer();
        mSegmentStartMs = nowMs;
        if (mFitSession != null && !(mFitSession as ActivityRecording.Session).isRecording()) {
            try {
                (mFitSession as ActivityRecording.Session).start();
            } catch (e) {
            }
        }
        mPhase = PHASE_ACTIVE;
        mKeepAwakeCoolingDown = false;
        mKeepAwakeRestStartMs = null;
        mKeepAwakeWindowStartMs = nowMs;
        pulseBacklightSafe(nowMs);
        hrm.setSessionPaused(false);
        syncOnboardOpticalHrState(nowMs);
        syncBeatIntervalListener();
        syncTimerCadence();
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function saveSession() as Void {
        var nowMs = System.getTimer();
        if (mPhase == PHASE_ACTIVE && mSegmentStartMs != null) {
            mAccumActiveMs += Fmt.elapsedMs(nowMs, mSegmentStartMs);
            mSegmentStartMs = null;
        }
        mActiveSeconds = (mAccumActiveMs / 1000).toNumber();

        writeSessionFitSummaries();
        if (mFitSession != null) {
            try {
                if ((mFitSession as ActivityRecording.Session).isRecording()) {
                    (mFitSession as ActivityRecording.Session).stop();
                }
            } catch (eStop) {
            }
        }

        var ai = Activity.getActivityInfo();
        var fitAvgHr = (ai != null && ai.averageHeartRate != null && (ai.averageHeartRate as Number) > 0)
            ? (ai.averageHeartRate as Number)
            : engine.avgSessionBpm();

        var winnerStage = (mProtocol == BreathProtocol.PROTO_RES_FINDER) ? engine.bestResonanceStage() : null;
        var winnerRateX10 = (winnerStage != null)
            ? BreathProtocol.finderRateX10ForStage(winnerStage as Number)
            : null;
        if (winnerRateX10 != null) {
            mPersonalResX10 = winnerRateX10;
            mResRateX10 = winnerRateX10 as Number;
            try {
                Application.Storage.setValue("personalResX10", winnerRateX10 as Number);
                Application.Storage.setValue("resRateX10", winnerRateX10 as Number);
            } catch (eSaveCal) {
            }
        }

        var stageRsaArr = new Array<Float?>[5];
        for (var s = 0; s < 5; s++) {
            stageRsaArr[s] = engine.stageMeanRsa(s);
        }

        mSavedSummary = {
            :protocol => mProtocol,
            :durationSec => mActiveSeconds,
            :finalRmssd => engine.hrvRmssd(),
            :peakRmssd => engine.peakRmssd(),
            :rmssdGain => engine.rmssdGainMs(),
            :avgCoherence => engine.averageCoherencePct(),
            :peakRsa => engine.peakRsaSwingBpm(),
            :meanRsa => engine.meanRsaSwingBpm(),
            :breaths => engine.completedBreaths(),
            :avgHr => fitAvgHr,
            :minHr => engine.minSessionBpm(),
            :bestImstDrop => engine.bestImstRecoveryDropBpm(),
            :winnerStage => winnerStage,
            :winnerRateX10 => winnerRateX10,
            :stageRsa => stageRsaArr
        };

        if (mFitSession != null) {
            try {
                (mFitSession as ActivityRecording.Session).save();
            } catch (eSave) {
            }
            clearFitHandles();
        }

        mSummaryPage = SUMMARY_HERO;
        mPhase = PHASE_SAVED;
        shutdownRuntimeHardware();
        WatchUi.requestUpdate();
    }

    public function discardSession() as Void {
        if (mFitSession != null) {
            try {
                if ((mFitSession as ActivityRecording.Session).isRecording()) {
                    (mFitSession as ActivityRecording.Session).stop();
                }
                (mFitSession as ActivityRecording.Session).discard();
            } catch (e) {
            }
            clearFitHandles();
        }
        returnToLobby();
    }

    public function returnToLobby() as Void {
        var wasShutdown = !mServicesRunning;
        engine.reset();
        hrSeries.reset();
        hrvSeries.reset();
        mAccumActiveMs = 0;
        mSegmentStartMs = null;
        mActiveSeconds = 0;
        mGateWarnAtMs = null;
        mOnboardSuppressionBlocked = false;
        mPhase = PHASE_LOBBY;
        mPage = PAGE_PACER_RING;
        hrm.resetForLobby();
        if (wasShutdown) {
            startAppServices();
        } else {
            syncOnboardOpticalHrState(System.getTimer());
            syncBeatIntervalListener();
            syncTimerCadence();
        }
        WatchUi.requestUpdate();
    }

    // --- Protocol, Tuning & Page Navigation ---

    public function protocol() as Number { return mProtocol; }
    public function resRateX10() as Number { return mResRateX10; }
    public function hasPersonalResonance() as Boolean { return mPersonalResX10 != null && mResRateX10 == (mPersonalResX10 as Number); }
    public function boxSeconds() as Number { return mBoxSec; }
    public function downshiftVariant() as Number { return mDownVariant; }
    public function imstVariant() as Number { return mImstVariant; }
    public function durationIndex() as Number { return mDurationIdx; }
    public function hapticsEnabled() as Boolean { return mHapticsEnabled; }
    public function keepAwakeEnabled() as Boolean { return mKeepAwakeEnabled; }
    public function isKeepAwakeCoolingDown() as Boolean { return mKeepAwakeCoolingDown; }
    public function backlightPulseCountForTest() as Number { return mBacklightPulseCount; }
    public function phase() as Number { return mPhase; }
    public function page() as Number { return mPage; }
    public function summaryPage() as Number { return mSummaryPage; }
    public function activeSeconds() as Number { return mActiveSeconds; }
    public function savedSummary() as Dictionary { return mSavedSummary; }
    public function areRuntimeServicesActive() as Boolean { return mServicesRunning; }
    public function isBeatIntervalListenerActive() as Boolean { return mBeatListenerActive; }
    public function isOnboardOpticalHrSuppressed() as Boolean { return mOnboardHrSuppressed; }
    public function currentTimerPeriodMs() as Number { return mTimerPeriodMs; }
    public function nativeRespirationBrpm() as Number? { return mNativeRespirationBrpm; }

    public function setSystemHrSampleForTest(hr as Number?, sampleAtMs as Number?) as Void {
        mSystemHr = hr;
        mLastSystemHrMs = sampleAtMs;
    }

    public function setProtocol(proto as Number) as Void {
        if (mPhase != PHASE_LOBBY) { return; }
        var p = ((proto % BreathProtocol.PROTO_COUNT) + BreathProtocol.PROTO_COUNT) % BreathProtocol.PROTO_COUNT;
        var changed = (p != mProtocol);
        mProtocol = p;
        try { Application.Storage.setValue("bioProto", mProtocol); } catch (e) {}
        if (changed) { hrm.feedbackTick(); }
        WatchUi.requestUpdate();
    }

    public function stepProtocol(delta as Number) as Void {
        setProtocol(mProtocol + delta);
    }

    public function cycleLobbyOptionPill() as Void {
        if (mPhase != PHASE_LOBBY) { return; }
        if (mProtocol == BreathProtocol.PROTO_IMST) {
            setImstVariant((mImstVariant + 1) % 3);
            return;
        }
        if (mProtocol == BreathProtocol.PROTO_RES_FINDER) {
            hrm.feedbackTick();
            return;
        }
        mDurationIdx = (mDurationIdx + 1) % 5;
        try { Application.Storage.setValue("durIdx", mDurationIdx); } catch (e) {}
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function lobbyLeftPillLabel() as String {
        if (mProtocol == BreathProtocol.PROTO_RES_FINDER) {
            return "7:30 · 5 STG";
        }
        if (mProtocol == BreathProtocol.PROTO_IMST) {
            if (mImstVariant == BreathProtocol.IMST_CONT_30) { return "1x30 · 3:00"; }
            if (mImstVariant == BreathProtocol.IMST_3X10) { return "3x10 · 4:30"; }
            return "5x6 · 7:00";
        }
        return durationLabelForIndex(mDurationIdx);
    }

    public function toggleHaptics() as Void {
        mHapticsEnabled = !mHapticsEnabled;
        try { Application.Storage.setValue("hapticsOn", mHapticsEnabled); } catch (e) {}
        if (mHapticsEnabled) { hrm.feedbackTick(); }
        WatchUi.requestUpdate();
    }

    public function toggleKeepAwake() as Void {
        mKeepAwakeEnabled = !mKeepAwakeEnabled;
        try { Application.Storage.setValue("keepAwakeOn", mKeepAwakeEnabled); } catch (e) {}
        if (mKeepAwakeEnabled) {
            var nowMs = System.getTimer();
            mKeepAwakeCoolingDown = false;
            mKeepAwakeRestStartMs = null;
            mKeepAwakeWindowStartMs = nowMs;
            pulseBacklightSafe(nowMs);
            hrm.feedbackTick();
        }
        WatchUi.requestUpdate();
    }

    public function setResonanceRateX10(rateX10 as Number) as Void {
        var clamped = (rateX10 < 45) ? 45 : ((rateX10 > 65) ? 65 : rateX10);
        mResRateX10 = clamped;
        try { Application.Storage.setValue("resRateX10", mResRateX10); } catch (e) {}
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function cycleResonanceRate() as Void {
        // Cycles 4.5 -> 5.0 -> 5.5 -> 6.0 -> 6.5 -> 4.5
        var next = mResRateX10 + 5;
        if (next > 65) { next = 45; }
        setResonanceRateX10(next);
    }

    public function setBoxSeconds(sec as Number) as Void {
        mBoxSec = (sec < 3) ? 3 : ((sec > 6) ? 6 : sec);
        try { Application.Storage.setValue("boxSec", mBoxSec); } catch (e) {}
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function cycleBoxSeconds() as Void {
        var next = mBoxSec + 1;
        if (next > 6) { next = 3; }
        setBoxSeconds(next);
    }

    public function setDownshiftVariant(v as Number) as Void {
        mDownVariant = ((v % 3) + 3) % 3;
        try { Application.Storage.setValue("downVar", mDownVariant); } catch (e) {}
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function setImstVariant(v as Number) as Void {
        mImstVariant = ((v % 3) + 3) % 3;
        try { Application.Storage.setValue("imstVar", mImstVariant); } catch (e) {}
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function nextPage() as Void {
        mPage = (mPage + 1) % PAGE_COUNT;
        WatchUi.requestUpdate();
    }

    public function prevPage() as Void {
        mPage = (mPage + PAGE_COUNT - 1) % PAGE_COUNT;
        WatchUi.requestUpdate();
    }

    public function setPage(p as Number) as Void {
        if (p >= 0 && p < PAGE_COUNT) {
            mPage = p;
            WatchUi.requestUpdate();
        }
    }

    public function nextSummaryPage() as Void {
        mSummaryPage = (mSummaryPage + 1) % SUMMARY_PAGE_COUNT;
        WatchUi.requestUpdate();
    }

    public function prevSummaryPage() as Void {
        mSummaryPage = (mSummaryPage + SUMMARY_PAGE_COUNT - 1) % SUMMARY_PAGE_COUNT;
        WatchUi.requestUpdate();
    }

    public function setSummaryPage(p as Number) as Void {
        if (p >= 0 && p < SUMMARY_PAGE_COUNT) {
            mSummaryPage = p;
            WatchUi.requestUpdate();
        }
    }

    // Prioritizes instantaneous unsmoothed R-R ECG heart rate during biofeedback, falling back to native Sensor HR.
    public function effectiveHeartRate() as Number? {
        var inst = engine.instantaneousBpm();
        if (inst != null && (inst as Number) > 0) {
            return inst;
        }
        var ai = Activity.getActivityInfo();
        if (ai != null && ai.currentHeartRate != null && (ai.currentHeartRate as Number) > 0) {
            return ai.currentHeartRate;
        }
        if (mSystemHr != null && (mSystemHr as Number) > 0) {
            return mSystemHr;
        }
        var strap = hrm.strapBpm();
        if (strap != null && (strap as Number) > 0) {
            return strap;
        }
        return null;
    }
}
