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

    public static const DISPLAY_HIGH_POWER = DisplayPowerGuard.DISPLAY_HIGH_POWER;
    public static const DISPLAY_LOW_POWER = DisplayPowerGuard.DISPLAY_LOW_POWER;
    public static const DISPLAY_OFF = DisplayPowerGuard.DISPLAY_OFF;

    public static const FAST_UI_PERIOD_MS = 66;     // ~15 Hz silky animation while DISPLAY_HIGH_POWER & ACTIVE
    public static const SLOW_LOOP_PERIOD_MS = 1000; // 1 Hz in Lobby, Paused, Dimmed AOD, or Display Off
    public static const WAVE_SAMPLE_PERIOD_MS = 400;

    public static const ONBOARD_SUPPRESS_WATCHDOG_MS = SensorPowerController.ONBOARD_SUPPRESS_WATCHDOG_MS;
    public static const ONBOARD_SUPPRESS_PROVE_WINDOW_MS = SensorPowerController.ONBOARD_SUPPRESS_PROVE_WINDOW_MS;

    // Burn-in-safe maximum screen-awake window (< Garmin's 60s BacklightOnTooLongException ceiling)
    public static const KEEP_AWAKE_MAX_WINDOW_MS = DisplayPowerGuard.KEEP_AWAKE_MAX_WINDOW_MS;
    public static const KEEP_AWAKE_PULSE_INTERVAL_MS = DisplayPowerGuard.KEEP_AWAKE_PULSE_INTERVAL_MS;
    public static const KEEP_AWAKE_REST_RESET_MS = DisplayPowerGuard.KEEP_AWAKE_REST_RESET_MS;
    public static const LOBBY_IDLE_SLEEP_MS = DisplayPowerGuard.LOBBY_IDLE_SLEEP_MS;
    public static const LOBBY_IDLE_AWAKE_SLEEP_MS = DisplayPowerGuard.LOBBY_IDLE_AWAKE_SLEEP_MS;
    public static const MAX_HANDSFREE_AWAKE_MS = DisplayPowerGuard.MAX_HANDSFREE_AWAKE_MS;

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

    private var mPowerGuard as DisplayPowerGuard;
    private var mSensorCtrl as SensorPowerController;

    private var mLoopTimer as Timer.Timer;
    private var mServicesRunning as Boolean = false;
    private var mTimerRunning as Boolean = false;
    private var mTimerPeriodMs as Number = SLOW_LOOP_PERIOD_MS;
    private var mBeatListenerActive as Boolean = false;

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

    private var mDisplayTickCount as Number = 0;
    private var mLastHrmState as Number = HrmManager.STATE_SEARCHING;
    private var mAppActive as Boolean = true;

    // Native Sensor & FIT recording state
    private var mHrSanitizer as HrSanitizer;
    private var mNativeRespirationBrpm as Number? = null;

    private var mFitSession as ActivityRecording.Session? = null;
    private var mFitHrvField as FitContributor.Field? = null;
    private var mFitRsaField as FitContributor.Field? = null;
    private var mFitCohField as FitContributor.Field? = null;
    private var mFitPeakRsaField as FitContributor.Field? = null;
    private var mFitAvgCohField as FitContributor.Field? = null;
    private var mFitEndHrvField as FitContributor.Field? = null;
    private var mLastFitHrv as Number = -1;
    private var mLastFitRsa as Float? = null;
    private var mLastFitCoh as Number = -1;

    // Post-session saved summary snapshot
    private var mSavedSummary as Dictionary = {};

    public function initialize() {
        hrm = new HrmManager();
        engine = new BiofeedbackEngine();
        hrSeries = new FullSeriesBuffer();
        hrvSeries = new FullSeriesBuffer();
        mHrSanitizer = new HrSanitizer();
        mPowerGuard = new DisplayPowerGuard(true);
        mSensorCtrl = new SensorPowerController();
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
        return DisplayPowerGuard.currentSystemDisplayMode();
    }

    public function displayMode() as Number {
        return DisplayPowerGuard.currentSystemDisplayMode();
    }

    public static function desiredTimerPeriodMs(phase as Number, displayMode as Number) as Number {
        if (phase == PHASE_ACTIVE && displayMode == DISPLAY_HIGH_POWER) {
            return FAST_UI_PERIOD_MS;
        }
        return SLOW_LOOP_PERIOD_MS;
    }

    public static function shouldRequestDisplayUpdate(
        displayMode as Number,
        tickCounter as Number,
        prevDisplayMode as Number,
        hrmStateChanged as Boolean
    ) as Boolean {
        return DisplayPowerGuard.shouldRequestDisplayUpdate(displayMode, tickCounter, prevDisplayMode, hrmStateChanged);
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
        mPowerGuard.noteRealUserInteraction(nowMs, false);
        if (mPhase == PHASE_LOBBY) {
            mPowerGuard.setLobbySleeping(false);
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

    public function onDisplayModeChanged() as Void {
        var nowMs = System.getTimer();
        var wokeLobby = mPowerGuard.onDisplayModeChanged(nowMs, mPhase == PHASE_LOBBY);
        if (wokeLobby && mAppActive && !mServicesRunning) {
            startAppServices();
        }
        if (mServicesRunning) {
            syncTimerCadence();
        }
        if (mAppActive) {
            WatchUi.requestUpdate();
        }
    }

    public function isLobbySleeping() as Boolean {
        return mPowerGuard.isLobbySleeping();
    }

    public function checkLobbyIdleSleep(nowMs as Number, dispMode as Number) as Boolean {
        if (mPhase != PHASE_LOBBY || !mServicesRunning) {
            return false;
        }
        if (mPowerGuard.checkLobbyIdleSleep(nowMs, dispMode, mServicesRunning)) {
            shutdownRuntimeHardware();
            WatchUi.requestUpdate();
            return true;
        }
        return false;
    }

    public function startAppServices() as Void {
        if (!mAppActive || mPhase == PHASE_SAVED) {
            return;
        }
        mPowerGuard.setLobbySleeping(false);
        mServicesRunning = true;
        mSensorCtrl.enable([Sensor.SENSOR_HEARTRATE] as Array<Sensor.SensorType>, method(:onSensorEvent));
        hrm.setSessionPaused(mPhase == PHASE_PAUSED);
        hrm.startListening();
        var nowMs = System.getTimer();
        mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
        mPowerGuard.noteRealUserInteraction(nowMs, false);
        syncOnboardOpticalHrState(nowMs);
        syncBeatIntervalListener();
        syncTimerCadence();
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
        mSensorCtrl.disable();
        mHrSanitizer.reset();
        hrm.stopListening();
        mServicesRunning = false;
    }

    public function stopAppServices() as Void {
        mPowerGuard.cancelSavedAutoExit();
        mPowerGuard.onLeavePaused();
        if (mFitSession != null) {
            try {
                if (mActiveSeconds >= 10) {
                    writeSessionFitSummaries();
                    if (mFitSession.isRecording()) {
                        mFitSession.stop();
                    }
                    FitFieldWriter.safeSaveOrDiscard(mFitSession);
                } else {
                    FitFieldWriter.safeDiscard(mFitSession);
                }
            } catch (e) {
                FitFieldWriter.safeDiscard(mFitSession);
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
        var dispMode = DisplayPowerGuard.currentSystemDisplayMode();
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

    public function onSensorEvent(info as Sensor.Info) as Void {
        if (info.heartRate != null && (info.heartRate as Number) > 0) {
            acceptSanitizedSystemHr(info.heartRate as Number, System.getTimer());
        }
    }

    // Rejects isolated 1-2s BLE 0x2A37 Heart Rate Value spikes (shared HrSanitizer, ENG-008).
    public function acceptSanitizedSystemHr(rawHr as Number, nowMs as Number) as Void {
        mHrSanitizer.accept(rawHr, nowMs);
    }

    // Holds the FR965 AMOLED screen awake in 48s windows with strict 15-min hands-free cap
    // (fixed via DisplayPowerGuard so AOD auto-rewakes NEVER reset genuine user interaction!).
    public function notifyUserInteraction(nowMs as Number) as Boolean {
        var wokeLobby = mPowerGuard.noteRealUserInteraction(nowMs, mPhase == PHASE_LOBBY);
        if (wokeLobby) {
            if (mAppActive && !mServicesRunning) {
                startAppServices();
            }
            WatchUi.requestUpdate();
            return true;
        }
        if (mPhase == PHASE_SAVED) {
            mPowerGuard.bumpSavedAutoExit(method(:onSavedAutoExit));
            return false;
        }
        mPowerGuard.pulseOnUserInteraction(nowMs, mAppActive, mKeepAwakeEnabled, mPhase == PHASE_ACTIVE);
        return false;
    }

    public function manageScreenKeepAwake(nowMs as Number, dispMode as Number, prevDispMode as Number) as Void {
        mPowerGuard.manageKeepAwake(nowMs, dispMode, prevDispMode, mAppActive, mKeepAwakeEnabled, mPhase == PHASE_ACTIVE);
    }

    private function onPausedInactivityTimeout() as Void {
        hrm.suspendPassiveRadios();
        DisplayPowerGuard.fireStillExercisingAlert();
        WatchUi.requestUpdate();
    }

    public function isPausePromptPending() as Boolean {
        return mPowerGuard.isPausePromptPending();
    }

    public function acknowledgeStillExercising() as Void {
        var nowMs = System.getTimer();
        mPowerGuard.acknowledgeStillExercising(nowMs);
        if (mAppActive && mServicesRunning && mPhase == PHASE_PAUSED && !hrm.isRadioActive()) {
            hrm.setSessionPaused(true);
            hrm.startListening();
        }
        WatchUi.requestUpdate();
    }

    public function onSavedAutoExit() as Void {
        if (mPhase == PHASE_SAVED) {
            stopAppServices();
            System.exit();
        }
    }

    public function exitSavedApp() as Void {
        stopAppServices();
        System.exit();
    }

    public function isSavedAutoExitArmed() as Boolean {
        return mPowerGuard.isSavedAutoExitArmed();
    }

    public function checkPausedInactivityForTest(nowMs as Number) as Boolean {
        if (mPhase != PHASE_PAUSED) {
            return false;
        }
        if (mPowerGuard.checkPausedTimeout(nowMs)) {
            onPausedInactivityTimeout();
            return true;
        }
        return false;
    }

    public function syncOnboardOpticalHrState(nowMs as Number) as Void {
        if (!mAppActive) {
            return;
        }
        mSensorCtrl.syncOnboardOpticalHr(
            nowMs,
            mServicesRunning,
            hrm.isConnected(),
            hrm.state() == HrmManager.STATE_RECONNECTING,
            false,
            mHrSanitizer.lastAcceptedMs()
        );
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

    // Returns the cached pacer snapshot evaluated by onLoopTimer() so 15 Hz onUpdate() avoids redundant
    // Dictionary allocations (eliminating 30 Hz heap churn!).
    public function currentPacerSnap(nowMs as Number) as Dictionary {
        if (mLastPacerSnap != null) {
            return mLastPacerSnap as Dictionary;
        }
        return evaluateCurrentPacer(nowMs);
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
        var dispMode = DisplayPowerGuard.currentSystemDisplayMode();
        var prevDispMode = mPowerGuard.lastDisplayMode();
        if (mPhase == PHASE_LOBBY) {
            if (prevDispMode != DISPLAY_HIGH_POWER && dispMode == DISPLAY_HIGH_POWER) {
                mPowerGuard.noteRealUserInteraction(nowMs, false);
            }
            if (checkLobbyIdleSleep(nowMs, dispMode)) {
                mPowerGuard.setLastDisplayMode(dispMode);
                return;
            }
        }
        manageScreenKeepAwake(nowMs, dispMode, prevDispMode);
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

        var ranHousekeeping = false;
        if (mLastHousekeepingMs == null || Fmt.elapsedMs(nowMs, mLastHousekeepingMs) >= 980) {
            mLastHousekeepingMs = nowMs;
            mDisplayTickCount += 1;
            ranHousekeeping = true;
            onOneSecondHousekeeping(nowMs);
        }

        var curHrmState = hrm.state();
        var hrmChanged = (curHrmState != mLastHrmState);
        var shouldDraw = mAppActive && (
            (dispMode == DISPLAY_HIGH_POWER)
            || (ranHousekeeping && shouldRequestDisplayUpdate(dispMode, mDisplayTickCount, prevDispMode, hrmChanged))
        );
        mPowerGuard.setLastDisplayMode(dispMode);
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
        if (!gotFreshHr && mHrSanitizer.freshHr(nowMs, 1500) == null) {
            try {
                var si = Sensor.getInfo();
                if (si != null && si.heartRate != null && (si.heartRate as Number) > 0) {
                    acceptSanitizedSystemHr(si.heartRate as Number, nowMs);
                }
            } catch (e) {
            }
        }
        mHrSanitizer.expireIfStale(nowMs, 6000);

        var isSessionRunning = (mPhase == PHASE_ACTIVE || mPhase == PHASE_PAUSED);
        hrm.setSessionPaused(mPhase == PHASE_PAUSED);
        hrm.setExternalProofAlive(mSensorCtrl.isOnboardHrSuppressed() || (mBeatListenerActive && engine.hasFreshRrStream(nowMs)));
        if (mAppActive) {
            hrm.onSecondTickWithHr(nowMs, isSessionRunning, mHrSanitizer.freshHr(nowMs, 2200));
            if (hrm.consumeBeatListenerRefreshNeeded()) {
                mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
                mSensorCtrl.onReconnectRefresh(method(:onSensorEvent));
                unregisterBeatIntervalListener();
            }
            syncOnboardOpticalHrState(nowMs);
            syncBeatIntervalListener();
        }

        if (mGateWarnAtMs != null && Fmt.elapsedMs(nowMs, mGateWarnAtMs) > 4500) {
            mGateWarnAtMs = null;
        }

        if (mPhase == PHASE_PAUSED && mPowerGuard.checkPausedTimeout(nowMs)) {
            onPausedInactivityTimeout();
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
        engine.setImstMode(mProtocol == BreathProtocol.PROTO_IMST);
        hrSeries.reset();
        hrvSeries.reset();
        mAccumActiveMs = 0;
        mSegmentStartMs = nowMs;
        mActiveSeconds = 0;
        mLastWaveSampleMs = null;
        mLastPacerSnap = null;
        mLastBreathPhase = -1;
        mLastStageIdx = 0;
        mFiredGetReadyForSet = -1;
        mNativeRespirationBrpm = null;
        mLastFitHrv = -1;
        mLastFitRsa = null;
        mLastFitCoh = -1;
        mPage = PAGE_PACER_RING;
        mPowerGuard.onLeavePaused();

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
        mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
        mPowerGuard.startFreshKeepAwakeWindow(nowMs, mKeepAwakeEnabled);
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
        mLastFitHrv = FitFieldWriter.writeIntIfChanged(mFitHrvField, engine.hrvRmssd(), mLastFitHrv);
        mLastFitRsa = FitFieldWriter.writeFloatIfChanged(mFitRsaField, engine.currentRsaSwingBpm(), mLastFitRsa, 0.2f);
        mLastFitCoh = FitFieldWriter.writeIntIfChanged(mFitCohField, engine.coherencePct(), mLastFitCoh);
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
        mPowerGuard.onEnterPaused(nowMs);
        engine.onStreamGap();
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
        mPowerGuard.onLeavePaused();
        if (mAppActive && mServicesRunning && !hrm.isRadioActive()) {
            hrm.startListening();
        }
        mSegmentStartMs = nowMs;
        if (mFitSession != null && !(mFitSession as ActivityRecording.Session).isRecording()) {
            try {
                (mFitSession as ActivityRecording.Session).start();
            } catch (e) {
            }
        }
        mPhase = PHASE_ACTIVE;
        mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
        mPowerGuard.startFreshKeepAwakeWindow(nowMs, mKeepAwakeEnabled);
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

        FitFieldWriter.safeSaveOrDiscard(mFitSession);
        clearFitHandles();

        mSummaryPage = SUMMARY_HERO;
        mPhase = PHASE_SAVED;
        mPowerGuard.onLeavePaused();
        shutdownRuntimeHardware();
        mPowerGuard.armSavedAutoExit(method(:onSavedAutoExit));
        WatchUi.requestUpdate();
    }

    public function discardSession() as Void {
        FitFieldWriter.safeDiscard(mFitSession);
        clearFitHandles();
        returnToLobby();
    }

    public function returnToLobby() as Void {
        mPowerGuard.cancelSavedAutoExit();
        mPowerGuard.onLeavePaused();
        mPowerGuard.resetKeepAwake();
        var wasShutdown = !mServicesRunning;
        engine.reset();
        hrSeries.reset();
        hrvSeries.reset();
        mHrSanitizer.reset();
        mAccumActiveMs = 0;
        mSegmentStartMs = null;
        mActiveSeconds = 0;
        mLastPacerSnap = null;
        mGateWarnAtMs = null;
        mSensorCtrl.resetSuppressionBlock();
        mPhase = PHASE_LOBBY;
        mPage = PAGE_PACER_RING;
        hrm.resetForLobby();
        if (wasShutdown) {
            startAppServices();
        } else {
            if (mAppActive && !hrm.isRadioActive()) {
                hrm.startListening();
            }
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
    public function isKeepAwakeCoolingDown() as Boolean { return mPowerGuard.isCoolingDown(); }
    public function backlightPulseCountForTest() as Number { return mPowerGuard.backlightPulseCount(); }
    public function phase() as Number { return mPhase; }
    public function page() as Number { return mPage; }
    public function summaryPage() as Number { return mSummaryPage; }
    public function activeSeconds() as Number { return mActiveSeconds; }
    public function savedSummary() as Dictionary { return mSavedSummary; }
    public function areRuntimeServicesActive() as Boolean { return mServicesRunning; }
    public function isBeatIntervalListenerActive() as Boolean { return mBeatListenerActive; }
    public function isOnboardOpticalHrSuppressed() as Boolean { return mSensorCtrl.isOnboardHrSuppressed(); }
    public function currentTimerPeriodMs() as Number { return mTimerPeriodMs; }
    public function nativeRespirationBrpm() as Number? { return mNativeRespirationBrpm; }

    public function setSystemHrSampleForTest(hr as Number?, sampleAtMs as Number?) as Void {
        mHrSanitizer.seedForTest(hr, sampleAtMs);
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
        var fixedSec = BreathProtocol.fixedProtocolDurationSec(mProtocol, mImstVariant);
        if (mProtocol == BreathProtocol.PROTO_RES_FINDER && fixedSec != null) {
            return Fmt.timerMS(fixedSec as Number) + " · 5 STG";
        }
        if (mProtocol == BreathProtocol.PROTO_IMST && fixedSec != null) {
            var durStr = Fmt.timerMS(fixedSec as Number);
            if (mImstVariant == BreathProtocol.IMST_CONT_30) { return "1x30 · " + durStr; }
            if (mImstVariant == BreathProtocol.IMST_3X10) { return "3x10 · " + durStr; }
            return "5x6 · " + durStr;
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
            mPowerGuard.startFreshKeepAwakeWindow(System.getTimer(), mPhase == PHASE_ACTIVE);
            hrm.feedbackTick();
        } else {
            mPowerGuard.resetKeepAwake();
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
        mPowerGuard.bumpSavedAutoExit(method(:onSavedAutoExit));
        WatchUi.requestUpdate();
    }

    public function prevSummaryPage() as Void {
        mSummaryPage = (mSummaryPage + SUMMARY_PAGE_COUNT - 1) % SUMMARY_PAGE_COUNT;
        mPowerGuard.bumpSavedAutoExit(method(:onSavedAutoExit));
        WatchUi.requestUpdate();
    }

    public function setSummaryPage(p as Number) as Void {
        if (p >= 0 && p < SUMMARY_PAGE_COUNT) {
            mSummaryPage = p;
            WatchUi.requestUpdate();
        }
    }

    // Prioritizes instantaneous R-R ECG heart rate during biofeedback, falling back to sanitized strap/system HR.
    public function effectiveHeartRate() as Number? {
        var inst = engine.instantaneousBpm();
        if (inst != null && (inst as Number) > 0) {
            return inst;
        }
        var strap = hrm.strapBpm();
        if (strap != null && (strap as Number) > 0) {
            return strap;
        }
        return mHrSanitizer.freshHr(System.getTimer(), 6000);
    }
}
