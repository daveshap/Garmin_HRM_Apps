import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.ActivityRecording;
import Toybox.Application;
import Toybox.Attention;
import Toybox.FitContributor;
import Toybox.Lang;
import Toybox.Position;
import Toybox.Sensor;
import Toybox.System;
import Toybox.Timer;
import Toybox.UserProfile;
import Toybox.WatchUi;

// Coordinates dual HRM 600 + SatIQ GPS pre-start gate, native SPORT_RUNNING .FIT recording + lap markers,
// continuous MESG_TYPE_SESSION + Smart-Recording-friendly FitContributor fields, 1-ms R-R beat-to-beat
// filtering, Norwegian 4x4 HR-gated state machine, Auto-Hill Max HR calibration, onboard wrist OHR
// suppression, burn-in-safe 48s Max-Awake AMOLED screen hold, and 0-Hz post-save radio/GPS shutdown.
class FourByFourSession {
    public static const PHASE_LOBBY  = 0;
    public static const PHASE_ACTIVE = 1;
    public static const PHASE_PAUSED = 2;
    public static const PHASE_SAVED  = 3;

    public static const PAGE_COCKPIT  = 0; // Page 1/4: Giant 4x4 Timer / Hill Cal Live HR + Gauge + 2-Column Split
    public static const PAGE_HR_TREND = 1; // Page 2/4: Full-Session HR Trend over Shaded Target Band
    public static const PAGE_STAMINA  = 2; // Page 3/4: Video-Game Stamina / RPM Gauge (DFA A1 + BR / MIN)
    public static const PAGE_RUN_ELEV = 3; // Page 4/4: Shaded Elevation Profile + Overlaid Strain Curve
    public static const PAGE_COUNT    = 4;

    public static const SUMMARY_HERO  = 0; // Saved Page 1/3: 4x4 Effective Work / Calibrated Max HR + Zones
    public static const SUMMARY_CHART = 1; // Saved Page 2/3: Full HR Band Curve + Time / Pace / Kcal / Recovery
    public static const SUMMARY_DONE  = 2; // Saved Page 3/3: Saved Plaque + Optional Max HR Apply + New Run
    public static const SUMMARY_PAGE_COUNT = 3;

    public static const DISPLAY_HIGH_POWER = DisplayPowerGuard.DISPLAY_HIGH_POWER;
    public static const DISPLAY_LOW_POWER  = DisplayPowerGuard.DISPLAY_LOW_POWER;
    public static const DISPLAY_OFF        = DisplayPowerGuard.DISPLAY_OFF;
    public static const LOW_POWER_REDRAW_PERIOD_SEC = DisplayPowerGuard.LOW_POWER_REDRAW_PERIOD_SEC;

    public static const ONBOARD_SUPPRESS_WATCHDOG_MS     = SensorPowerController.ONBOARD_SUPPRESS_WATCHDOG_MS;
    public static const ONBOARD_SUPPRESS_PROVE_WINDOW_MS = SensorPowerController.ONBOARD_SUPPRESS_PROVE_WINDOW_MS;
    public static const POST_SAVE_SETTLE_DELAY_MS        = 2500;

    // Burn-in-safe maximum screen-awake window (< Garmin's 60s BacklightOnTooLongException limit)
    public static const KEEP_AWAKE_MAX_WINDOW_MS     = DisplayPowerGuard.KEEP_AWAKE_MAX_WINDOW_MS;
    public static const KEEP_AWAKE_PULSE_INTERVAL_MS = DisplayPowerGuard.KEEP_AWAKE_PULSE_INTERVAL_MS;
    public static const LOBBY_IDLE_SLEEP_MS          = DisplayPowerGuard.LOBBY_IDLE_SLEEP_MS;
    public static const LOBBY_IDLE_AWAKE_SLEEP_MS    = DisplayPowerGuard.LOBBY_IDLE_AWAKE_SLEEP_MS;

    private const FIT_PCT_MAX_RECORD_ID = 0;
    private const FIT_GRADE_RECORD_ID   = 1;
    private const FIT_ZONE_SEC_SESS_ID  = 2;
    private const FIT_PEAK_3S_SESS_ID   = 3;

    public var hrm as HrmManager;
    public var engine as IntervalEngine;
    public var stamina as DfaStaminaEngine;
    public var hrSeries as FullSeriesBuffer;
    public var elevSeries as FullSeriesBuffer;
    public var strainSeries as FullSeriesBuffer;

    private var mPowerGuard as DisplayPowerGuard;
    private var mSensorCtrl as SensorPowerController;
    private var mGps as SatIqGpsAdapter;

    private var mUiTimer as Timer.Timer;
    private var mPostSaveTimer as Timer.Timer;
    private var mAppActive as Boolean = true;
    private var mServicesRunning as Boolean = false;
    private var mUiTimerRunning as Boolean = false;
    private var mPostSaveTimerRunning as Boolean = false;
    private var mPostSaveAttempts as Number = 0;
    private var mPreSaveRecHrs as Number = -1;

    private var mBeatListenerActive as Boolean = false;

    // Persisted configuration & calibrated HRmax anchor
    private var mMode as Number = IntervalEngine.MODE_4X4;
    private var mMaxHr as Number = 185;
    private var mIsCalibratedMaxHr as Boolean = false;
    private var mPreRunMaxHr as Number = 185;
    private var mPreRunWasCalibrated as Boolean = false;
    private var mAudioMode as Number = IntervalAudio.AUDIO_PIEZO;
    private var mAutoEndEnabled as Boolean = true;
    // Outdoor running default: Standard wrist-raise wake (toggleable to Max Awake in Tune / Pause menu)
    private var mKeepAwakeEnabled as Boolean = false;

    private var mPhase as Number = PHASE_LOBBY;
    private var mPage as Number = PAGE_COCKPIT;
    private var mSummaryPage as Number = SUMMARY_HERO;

    private var mGateWarnAtMs as Number? = null;
    private var mDisplayTickCount as Number = 0;
    private var mLastHrmState as Number = HrmManager.STATE_SEARCHING;

    // Live telemetry & fresh-only HR sanitizer state
    private var mActiveSeconds as Number = 0;
    private var mHrSanitizer as HrSanitizer;

    private var mLiveSpeedMps as Float? = null;
    private var mAvgSpeedMps as Float? = null;
    private var mLiveDistM as Float = 0.0f;
    private var mLiveAltM as Float? = null;
    private var mLastBaroAltMs as Number? = null;
    private var mLiveCadence as Number? = null;
    private var mLiveCalories as Number? = null;

    private var mFitSession as ActivityRecording.Session? = null;
    private var mFitPctMaxField as FitContributor.Field? = null;
    private var mFitGradeField as FitContributor.Field? = null;
    private var mFitZoneSecField as FitContributor.Field? = null;
    private var mFitPeak3sField as FitContributor.Field? = null;
    private var mLastFitPctMax as Number = -1;
    private var mLastFitGrade as Number = -999;
    private var mLastFitZoneSec as Number = -1;
    private var mLastFitPeak3s as Number = -1;

    private var mSavedSummary as Dictionary = {};

    public function initialize() {
        hrm = new HrmManager();
        hrm.setEmitOwnAlerts(false);
        hrm.setKeepRunningDynamicsOnBle(false);
        engine = new IntervalEngine();
        stamina = new DfaStaminaEngine();
        hrSeries = new FullSeriesBuffer();
        elevSeries = new FullSeriesBuffer();
        strainSeries = new FullSeriesBuffer();
        mHrSanitizer = new HrSanitizer();
        mPowerGuard = new DisplayPowerGuard(false);
        mSensorCtrl = new SensorPowerController();
        mGps = new SatIqGpsAdapter();
        mUiTimer = new Timer.Timer();
        mPostSaveTimer = new Timer.Timer();
        loadPreferences();
        stamina.setEasyHrFloorBpm(Fmt.floorInt(mMaxHr.toFloat() * 0.65f));
        engine.reset(mMode, mMaxHr);
    }

    private function readStorageSafe(key as String) as Application.PropertyValueType {
        try {
            return Application.Storage.getValue(key);
        } catch (e) {
        }
        return null;
    }

    private function writeStorageSafe(key as String, val as Application.PropertyValueType) as Void {
        try {
            Application.Storage.setValue(key, val);
        } catch (e) {
        }
    }

    private function deleteStorageSafe(key as String) as Void {
        try {
            Application.Storage.deleteValue(key);
        } catch (e) {
        }
    }

    private function loadPreferences() as Void {
        mMaxHr = readWatchProfileMaxHr();
        mIsCalibratedMaxHr = false;

        var calHr = readStorageSafe("calibratedMaxHr");
        if (calHr instanceof Number && (calHr as Number) >= 120 && (calHr as Number) <= 230) {
            mMaxHr = calHr as Number;
            mIsCalibratedMaxHr = true;
        }
        var md = readStorageSafe("f4x4Mode");
        if (md instanceof Number && (md as Number) >= 0 && (md as Number) < IntervalEngine.MODE_COUNT) {
            mMode = md as Number;
        }
        var am = readStorageSafe("f4x4AudioMode");
        if (am instanceof Number && (am as Number) >= 0 && (am as Number) < IntervalAudio.AUDIO_MODE_COUNT) {
            mAudioMode = am as Number;
        } else {
            var legacyTones = readStorageSafe("f4x4Tones");
            if (legacyTones instanceof Boolean) {
                mAudioMode = (legacyTones as Boolean) ? IntervalAudio.AUDIO_PIEZO : IntervalAudio.AUDIO_VIBE_ONLY;
            }
        }
        var ae = readStorageSafe("f4x4AutoEnd");
        if (ae instanceof Boolean) {
            mAutoEndEnabled = ae as Boolean;
        }
        var ka = readStorageSafe("f4x4KeepAwake");
        if (ka instanceof Boolean) {
            mKeepAwakeEnabled = ka as Boolean;
        }
    }

    public static function readWatchProfileMaxHr() as Number {
        if (UserProfile has :getHeartRateZones) {
            try {
                var zones = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_RUNNING);
                if (zones != null && zones.size() >= 6 && (zones[5] instanceof Number)) {
                    var z5 = zones[5] as Number;
                    if (z5 >= 120 && z5 <= 230) {
                        return z5;
                    }
                }
            } catch (eRun) {
            }
            try {
                var genZones = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_GENERIC);
                if (genZones != null && genZones.size() >= 6 && (genZones[5] instanceof Number)) {
                    var g5 = genZones[5] as Number;
                    if (g5 >= 120 && g5 <= 230) {
                        return g5;
                    }
                }
            } catch (eGen) {
            }
        }
        return 185;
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
        }
        WatchUi.requestUpdate();
    }

    public function onDisplayModeChanged() as Void {
        var nowMs = System.getTimer();
        var wokeLobby = mPowerGuard.onDisplayModeChanged(nowMs, mPhase == PHASE_LOBBY);
        if (wokeLobby && mAppActive && !mServicesRunning) {
            startAppServices();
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

    public static function currentSystemDisplayMode() as Number {
        return DisplayPowerGuard.currentSystemDisplayMode();
    }

    public function displayMode() as Number {
        return DisplayPowerGuard.currentSystemDisplayMode();
    }

    public static function shouldRequestDisplayUpdate(
        displayMode as Number,
        tickCounter as Number,
        prevDisplayMode as Number,
        hrmStateChanged as Boolean
    ) as Boolean {
        return DisplayPowerGuard.shouldRequestDisplayUpdate(displayMode, tickCounter, prevDisplayMode, hrmStateChanged);
    }

    public function startAppServices() as Void {
        if (!mAppActive || mPhase == PHASE_SAVED) {
            return;
        }
        mPowerGuard.setLobbySleeping(false);
        mServicesRunning = true;
        mSensorCtrl.enable([Sensor.SENSOR_HEARTRATE] as Array<Sensor.SensorType>, method(:onSensorEvent));
        mGps.enable(method(:onPositionEvent));
        hrm.setSessionPaused(mPhase == PHASE_PAUSED);
        hrm.setKeepRunningDynamicsOnBle(mPhase == PHASE_ACTIVE && mMode == IntervalEngine.MODE_4X4);
        hrm.startListening();
        var nowMs = System.getTimer();
        mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
        mPowerGuard.noteRealUserInteraction(nowMs, false);
        syncOnboardOpticalHrState(nowMs);
        syncBeatIntervalListener();
        if (!mUiTimerRunning) {
            mUiTimer.start(method(:onSecondTimer), 1000, true);
            mUiTimerRunning = true;
        }
    }

    private function shutdownRuntimeHardware() as Void {
        if (mUiTimerRunning) {
            try {
                mUiTimer.stop();
            } catch (e) {
            }
            mUiTimerRunning = false;
        }
        stopPostSaveTimer();
        unregisterBeatIntervalListener();
        mSensorCtrl.disable();
        mHrSanitizer.reset();
        mGps.disable();
        hrm.stopListening();
        mServicesRunning = false;
    }

    private function stopPostSaveTimer() as Void {
        if (mPostSaveTimerRunning) {
            try {
                mPostSaveTimer.stop();
            } catch (e) {
            }
            mPostSaveTimerRunning = false;
        }
    }

    public function stopAppServices() as Void {
        mPowerGuard.cancelSavedAutoExit();
        mPowerGuard.onLeavePaused();
        if (mFitSession != null) {
            try {
                var sess = mFitSession as ActivityRecording.Session;
                if (mActiveSeconds >= 10) {
                    engine.flushActiveClimbOnSave();
                    writeSessionFitSummaries();
                    if (sess.isRecording()) {
                        sess.stop();
                    }
                    FitFieldWriter.safeSaveOrDiscard(sess);
                } else {
                    FitFieldWriter.safeDiscard(sess);
                }
            } catch (e) {
                FitFieldWriter.safeDiscard(mFitSession);
            }
            clearFitHandles();
        }
        shutdownRuntimeHardware();
    }

    // --- Hardware Sensor & SatIQ GPS Management (Shared SensorPowerController + SatIqGpsAdapter) ---

    public function onSensorEvent(info as Sensor.Info) as Void {
        if (info.heartRate != null && (info.heartRate as Number) > 0) {
            acceptSanitizedSystemHr(info.heartRate as Number, System.getTimer());
        }
    }

    // Symmetric spike/dropout sanitizer (shared HrSanitizer, ENG-008)
    public function acceptSanitizedSystemHr(rawHr as Number, nowMs as Number) as Boolean {
        return mHrSanitizer.accept(rawHr, nowMs);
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

    public function onPositionEvent(info as Position.Info) as Void {
        mGps.onPositionEvent(info);
        // NEVER overwrite fresh FR965 barometric altitude with noisy GPS altitude!
        var nowMs = System.getTimer();
        var baroFresh = (mLastBaroAltMs != null && Fmt.elapsedMs(nowMs, mLastBaroAltMs) <= 5000);
        if (!baroFresh && info.altitude != null) {
            mLiveAltM = (info.altitude as Numeric).toFloat();
        }
        if (mLiveSpeedMps == null && info.speed != null) {
            mLiveSpeedMps = (info.speed as Numeric).toFloat();
        }
    }

    private function syncBeatIntervalListener() as Void {
        var wantListen = mAppActive && mServicesRunning && (mPhase == PHASE_ACTIVE) && hrm.isConnected();
        if (!wantListen) {
            unregisterBeatIntervalListener();
            return;
        }
        if (mBeatListenerActive || !(Sensor has :registerSensorDataListener)) {
            return;
        }
        try {
            var hbiOpts = { :enabled => true } as Dictionary;
            var opts = { :period => 1, :heartBeatIntervals => hbiOpts } as Dictionary;
            Sensor.registerSensorDataListener(method(:onHighRateSensorData), opts);
            mBeatListenerActive = true;
        } catch (e) {
            mBeatListenerActive = false;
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
                    var tRr = System.getTimer();
                    engine.onRrIntervals(bbi, tRr);
                    stamina.onRrIntervals(bbi, true, tRr);
                }
            }
        }
    }

    // --- Burn-In-Safe Maximum Screen-Awake Hold, First-Tap Wake, Paused Prompt & Saved Auto-Exit ---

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
        mGps.disable();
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
        if (mAppActive && mServicesRunning && mPhase == PHASE_PAUSED) {
            if (!mGps.isEnabled()) {
                mGps.enable(method(:onPositionEvent));
            }
            if (!hrm.isRadioActive()) {
                hrm.setSessionPaused(true);
                hrm.startListening();
            }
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

    // --- Main 1-Hz Telemetry & State Machine Tick ---

    public function onSecondTimer() as Void {
        var nowMs = System.getTimer();
        var actInfo = Activity.getActivityInfo();

        // Sample ONLY genuinely fresh native HR (no 6s+8s timestamp laundering!)
        var freshSysHr = sampleFreshSystemHeartRate(actInfo, nowMs);

        // Inform HrmManager if external proof is actively alive (OHR suppressed OR fresh R-R stream)
        hrm.setKeepRunningDynamicsOnBle(mPhase == PHASE_ACTIVE && mMode == IntervalEngine.MODE_4X4);
        hrm.setExternalProofAlive(mSensorCtrl.isOnboardHrSuppressed() || engine.hasFreshRrStream(nowMs));
        if (mAppActive) {
            hrm.onSecondTickWithHr(nowMs, mPhase == PHASE_ACTIVE, freshSysHr);
            if (hrm.consumeBeatListenerRefreshNeeded()) {
                mSensorCtrl.onReconnectRefresh(method(:onSensorEvent));
                mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
                unregisterBeatIntervalListener();
            }
            syncOnboardOpticalHrState(nowMs);
            syncBeatIntervalListener();
        }

        // Unconditionally poll SatIQ GPS at 1 Hz while enabled so tunnel/canopy drops degrade mGps quality!
        mGps.pollInfo();

        // Barometer-first altitude per tick (Activity.Info -> Sensor.Info -> GPS only if baro stale > 5s)
        var gotBaroAlt = false;
        if (actInfo != null) {
            if (actInfo.altitude != null) {
                mLiveAltM = (actInfo.altitude as Numeric).toFloat();
                mLastBaroAltMs = nowMs;
                gotBaroAlt = true;
            }
            if (actInfo.elapsedDistance != null) {
                mLiveDistM = (actInfo.elapsedDistance as Numeric).toFloat();
            }
            if (actInfo.currentSpeed != null) {
                mLiveSpeedMps = (actInfo.currentSpeed as Numeric).toFloat();
            } else {
                mLiveSpeedMps = null;
            }
            if (actInfo.averageSpeed != null) {
                mAvgSpeedMps = (actInfo.averageSpeed as Numeric).toFloat();
            }
            if (actInfo.currentCadence != null) {
                mLiveCadence = actInfo.currentCadence as Number;
            } else {
                mLiveCadence = null;
            }
            if (actInfo.calories != null) {
                mLiveCalories = actInfo.calories as Number;
            }
        }
        if (!gotBaroAlt) {
            try {
                var sAlt = Sensor.getInfo();
                if (sAlt != null && sAlt.altitude != null) {
                    mLiveAltM = (sAlt.altitude as Numeric).toFloat();
                    mLastBaroAltMs = nowMs;
                }
            } catch (eBaro) {
            }
        }

        if (mPhase == PHASE_ACTIVE) {
            mActiveSeconds += 1;
            var hrTrusted = hrm.isConnected();
            var liveHr = effectiveHeartRateAt(nowMs);
            var strapRef = hrTrusted ? hrm.strapBpm() : null;

            engine.setGaitTelemetry(hrm.strapWalkingFlag(nowMs), mLiveCadence);
            var engCue = engine.onActiveSecondTick(
                liveHr,
                strapRef,
                hrTrusted,
                mLiveAltM,
                mLiveDistM,
                mLiveSpeedMps,
                mActiveSeconds,
                nowMs
            );

            var autoSavingNow = (mMode == IntervalEngine.MODE_4X4 && mAutoEndEnabled && engine.state() == IntervalEngine.ST_COMPLETE);
            // Drain internal transition flag WITHOUT calling mFitSession.addLap() so Garmin Connect Mobile
            // on the phone NEVER speaks "Lap 1" / "Lap 2" voice prompts over the phone speaker!
            engine.consumeFitLapNeeded();

            // Single per-tick alert priority arbiter (prevents HrmManager drop vibe from being clobbered!)
            var hrmEvt = hrm.consumeHrmEvent();
            var finalCue = resolveTickCue(engCue, hrmEvt);
            if (finalCue != IntervalAudio.CUE_NONE) {
                IntervalAudio.playCue(finalCue, mAudioMode);
                hrm.suppressHapticsUntil(nowMs + 1200);
            }

            var sysResp = null as Number?;
            try {
                var ami = ActivityMonitor.getInfo();
                if (ami != null && (ami has :respirationRate) && ami.respirationRate != null) {
                    sysResp = ami.respirationRate as Number;
                }
            } catch (eResp) {
            }
            stamina.onSecondTick(nowMs, true, hrTrusted, liveHr, sysResp);

            hrSeries.pushSecond(liveHr);
            var elevFt = (mLiveAltM != null) ? Fmt.round((mLiveAltM as Float) * 3.28084f) : null;
            elevSeries.pushSecond(elevFt);
            strainSeries.pushSecond(stamina.strainPct());
            writeRecordAndSessionFitFields(liveHr);

            if (autoSavingNow) {
                saveSessionInternal(false);
                return;
            }
        } else {
            if (mPhase == PHASE_PAUSED && mPowerGuard.checkPausedTimeout(nowMs)) {
                onPausedInactivityTimeout();
            }
            stamina.onSecondTick(nowMs, false, hrm.isConnected(), effectiveHeartRateAt(nowMs), null);
        }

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
        mPowerGuard.setLastDisplayMode(dispMode);

        var hrmState = hrm.state();
        var hrmStateChanged = (hrmState != mLastHrmState);
        mLastHrmState = hrmState;
        mDisplayTickCount += 1;

        if (mAppActive && shouldRequestDisplayUpdate(dispMode, mDisplayTickCount, prevDispMode, hrmStateChanged)) {
            WatchUi.requestUpdate();
        }
    }

    private function resolveTickCue(engCue as Number, hrmEvt as Number) as Number {
        if (engCue == IntervalAudio.CUE_WORKOUT_COMPLETE
            || engCue == IntervalAudio.CUE_REST_START
            || engCue == IntervalAudio.CUE_NEXT_REP_GO) {
            return engCue;
        }
        if (hrmEvt == HrmManager.EVT_DROPPED) {
            return IntervalAudio.CUE_HRM_DROPPED;
        }
        if (engCue != IntervalAudio.CUE_NONE) {
            return engCue;
        }
        if (hrmEvt == HrmManager.EVT_RECONNECTED) {
            return IntervalAudio.CUE_HRM_RECONNECTED;
        }
        return IntervalAudio.CUE_NONE;
    }

    // Returns ONLY a freshly accepted live HR sample on this tick (or null). NEVER launders cached HR!
    private function sampleFreshSystemHeartRate(actInfo as Activity.Info?, nowMs as Number) as Number? {
        if (actInfo != null && actInfo.currentHeartRate != null && (actInfo.currentHeartRate as Number) > 0) {
            mHrSanitizer.accept(actInfo.currentHeartRate as Number, nowMs);
        } else {
            try {
                var sInfo = Sensor.getInfo();
                if (sInfo != null && sInfo.heartRate != null && (sInfo.heartRate as Number) > 0) {
                    mHrSanitizer.accept(sInfo.heartRate as Number, nowMs);
                }
            } catch (e) {
            }
        }
        mHrSanitizer.expireIfStale(nowMs, 6000);
        return mHrSanitizer.freshHr(nowMs, 1800);
    }

    // --- Strict Dual Pre-Start Gate (Requires BOTH HRM 600 Lock AND Usable GPS Lock) ---

    public function isGpsLocked() as Boolean {
        return mGps.isLocked();
    }

    public function canStartFromLobby() as Boolean {
        return hrm.isConnected() && isGpsLocked();
    }

    public function requestStartFromLobby() as Boolean {
        if (mPhase != PHASE_LOBBY) {
            return false;
        }
        var nowMs = System.getTimer();
        if (!canStartFromLobby()) {
            mGateWarnAtMs = nowMs;
            IntervalAudio.playCue(IntervalAudio.CUE_GATE_BLOCKED, mAudioMode);
            if (!hrm.isConnected() && hrm.state() != HrmManager.STATE_RECONNECTING) {
                forceReconnectHrm(false);
            }
            WatchUi.requestUpdate();
            return false;
        }
        mGateWarnAtMs = null;
        startSessionNow();
        return true;
    }

    public function forceReconnectHrm(withHaptic as Boolean) as Void {
        mHrSanitizer.reset();
        mSensorCtrl.resetSuppressionBlock();
        mHrSanitizer.armGrace(System.getTimer(), 6000);
        engine.clearRrState();
        stamina.onPause();
        hrm.reconnectNow(withHaptic);
    }

    private function startSessionNow() as Void {
        mActiveSeconds = 0;
        mLiveDistM = 0.0f;
        mLiveSpeedMps = null;
        mAvgSpeedMps = null;
        mLiveAltM = null;
        mLastBaroAltMs = null;
        mLiveCadence = null;
        mLiveCalories = null;
        mPreRunMaxHr = mMaxHr;
        mPreRunWasCalibrated = mIsCalibratedMaxHr;
        mLastFitPctMax = -1;
        mLastFitGrade = -999;
        mLastFitZoneSec = -1;
        mLastFitPeak3s = -1;
        var nowMs = System.getTimer();
        mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
        mPowerGuard.onLeavePaused();
        mPowerGuard.resetKeepAwake();

        hrSeries.reset();
        elevSeries.reset();
        strainSeries.reset();
        stamina.reset();
        stamina.setEasyHrFloorBpm(Fmt.floorInt(mMaxHr.toFloat() * 0.65f));
        engine.reset(mMode, mMaxHr);

        createFitSession();
        if (mFitSession != null) {
            try {
                (mFitSession as ActivityRecording.Session).start();
            } catch (e) {
            }
        }

        mPhase = PHASE_ACTIVE;
        mPage = PAGE_COCKPIT;
        hrm.setSessionPaused(false);
        hrm.setKeepRunningDynamicsOnBle(mMode == IntervalEngine.MODE_4X4);
        syncBeatIntervalListener();
        IntervalAudio.playCue(IntervalAudio.CUE_SESSION_START, mAudioMode);
        hrm.suppressHapticsUntil(System.getTimer() + 600);
        WatchUi.requestUpdate();
    }

    private function createFitSession() as Void {
        clearFitHandles();
        try {
            // Keep session :name <= 15 chars per Connect IQ ActivityRecording SDK guideline
            var sessName = "Norwegian 4x4";
            if (mMode == IntervalEngine.MODE_HILL_CAL) {
                sessName = "Max HR Hill Cal";
            } else if (mMode == IntervalEngine.MODE_HILL_INTERVALS) {
                sessName = "Hill Intervals";
            }
            var fitOpts = {
                :name => sessName,
                :sport => Activity.SPORT_RUNNING,
                :subSport => Activity.SUB_SPORT_GENERIC
            } as Dictionary;
            var sess = ActivityRecording.createSession(fitOpts);
            mFitSession = sess;

            try {
                var pctOpts = {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => WatchUi.loadResource(Rez.Strings.FitPctUnits) as String
                } as Dictionary;
                mFitPctMaxField = sess.createField(
                    WatchUi.loadResource(Rez.Strings.FitPctMaxLabel) as String,
                    FIT_PCT_MAX_RECORD_ID,
                    FitContributor.DATA_TYPE_UINT8,
                    pctOpts
                );
            } catch (e1) {}

            try {
                var gradeOpts = {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => WatchUi.loadResource(Rez.Strings.FitPctUnits) as String
                } as Dictionary;
                mFitGradeField = sess.createField(
                    WatchUi.loadResource(Rez.Strings.FitGradeLabel) as String,
                    FIT_GRADE_RECORD_ID,
                    FitContributor.DATA_TYPE_SINT8,
                    gradeOpts
                );
            } catch (e2) {}

            try {
                var zoneOpts = {
                    :mesgType => FitContributor.MESG_TYPE_SESSION,
                    :units => WatchUi.loadResource(Rez.Strings.FitSecUnits) as String
                } as Dictionary;
                mFitZoneSecField = sess.createField(
                    WatchUi.loadResource(Rez.Strings.FitZoneSecLabel) as String,
                    FIT_ZONE_SEC_SESS_ID,
                    FitContributor.DATA_TYPE_UINT16,
                    zoneOpts
                );
                if (mFitZoneSecField != null) {
                    (mFitZoneSecField as FitContributor.Field).setData(0);
                    mLastFitZoneSec = 0;
                }
            } catch (e3) {}

            try {
                var pkOpts = {
                    :mesgType => FitContributor.MESG_TYPE_SESSION,
                    :units => WatchUi.loadResource(Rez.Strings.FitBpmUnits) as String
                } as Dictionary;
                mFitPeak3sField = sess.createField(
                    WatchUi.loadResource(Rez.Strings.FitPeak3sLabel) as String,
                    FIT_PEAK_3S_SESS_ID,
                    FitContributor.DATA_TYPE_UINT8,
                    pkOpts
                );
            } catch (e4) {}
        } catch (e) {
            mFitSession = null;
        }
    }

    // Smart-Recording compliant: only calls setData() when integer value changes; writes 0 on HRM dropout
    // so charts don't flatline, and continuously updates MESG_TYPE_SESSION fields while recording!
    private function writeRecordAndSessionFitFields(liveHr as Number?) as Void {
        var pct = engine.pctOfMax(liveHr);
        var pctVal = (pct != null) ? Fmt.clampInt(pct as Number, 0, 200) : 0;
        if (pct != null || mLastFitPctMax > 0) {
            mLastFitPctMax = FitFieldWriter.writeIntIfChanged(mFitPctMaxField, pctVal, mLastFitPctMax);
        }
        var gr = engine.liveGradePct();
        if (gr != null) {
            mLastFitGrade = FitFieldWriter.writeIntIfChanged(
                mFitGradeField,
                Fmt.clampInt(Fmt.round(gr as Float), -50, 50),
                mLastFitGrade
            );
        }
        writeSessionFitSummaries();
    }

    private function writeSessionFitSummaries() as Void {
        mLastFitZoneSec = FitFieldWriter.writeIntIfChanged(
            mFitZoneSecField,
            Fmt.clampInt(engine.totalZoneWorkSec(), 0, 65000),
            mLastFitZoneSec
        );
        var pk5 = engine.sustainedPeakHr();
        if (pk5 != null) {
            mLastFitPeak3s = FitFieldWriter.writeIntIfChanged(
                mFitPeak3sField,
                Fmt.clampInt(pk5 as Number, 0, 250),
                mLastFitPeak3s
            );
        }
    }

    private function clearFitHandles() as Void {
        mFitSession = null;
        mFitPctMaxField = null;
        mFitGradeField = null;
        mFitZoneSecField = null;
        mFitPeak3sField = null;
    }

    public function pauseSession() as Void {
        if (mPhase != PHASE_ACTIVE) {
            return;
        }
        writeSessionFitSummaries();
        if (mFitSession != null) {
            try {
                if ((mFitSession as ActivityRecording.Session).isRecording()) {
                    (mFitSession as ActivityRecording.Session).stop();
                }
            } catch (e) {
            }
        }
        mPhase = PHASE_PAUSED;
        mPowerGuard.onEnterPaused(System.getTimer());
        engine.onSessionPause();
        stamina.onPause();
        hrm.setSessionPaused(true);
        hrm.setKeepRunningDynamicsOnBle(false);
        unregisterBeatIntervalListener();
        IntervalAudio.playCue(IntervalAudio.CUE_PAUSE, mAudioMode);
        WatchUi.requestUpdate();
    }

    public function resumeSession() as Void {
        if (mPhase != PHASE_PAUSED) {
            return;
        }
        if (mFitSession != null) {
            try {
                if (!(mFitSession as ActivityRecording.Session).isRecording()) {
                    (mFitSession as ActivityRecording.Session).start();
                }
            } catch (e) {
            }
        }
        var nowMs = System.getTimer();
        mPowerGuard.onLeavePaused();
        if (mAppActive && mServicesRunning) {
            if (!mGps.isEnabled()) {
                mGps.enable(method(:onPositionEvent));
            }
            if (!hrm.isRadioActive()) {
                hrm.startListening();
            }
        }
        mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
        mPowerGuard.resetKeepAwake();
        engine.onSessionResume(effectiveHeartRateAt(nowMs), mLiveAltM);
        mPhase = PHASE_ACTIVE;
        hrm.setSessionPaused(false);
        hrm.setKeepRunningDynamicsOnBle(mMode == IntervalEngine.MODE_4X4);
        syncBeatIntervalListener();
        notifyUserInteraction(nowMs);
        IntervalAudio.playCue(IntervalAudio.CUE_RESUME, mAudioMode);
        WatchUi.requestUpdate();
    }

    public function saveSession() as Void {
        saveSessionInternal(true);
    }

    private function saveSessionInternal(playConfirmCue as Boolean) as Void {
        if (mPhase != PHASE_ACTIVE && mPhase != PHASE_PAUSED) {
            return;
        }
        engine.flushActiveClimbOnSave();
        writeSessionFitSummaries();

        // MUST stop() BEFORE snapshotting Activity.Info so Garmin finalizes averageSpeed, calories & avgHR!
        if (mFitSession != null) {
            try {
                if ((mFitSession as ActivityRecording.Session).isRecording()) {
                    (mFitSession as ActivityRecording.Session).stop();
                }
            } catch (eStop) {
            }
        }

        mPreSaveRecHrs = readNativeRecoveryHours();
        // Never silently overwrite mMaxHr on save — present explicit SET MAX Y vs KEEP X choice on After-Action!
        captureSavedSummary(false);

        var fitSavedOk = FitFieldWriter.safeSaveOrDiscard(mFitSession);
        clearFitHandles();
        mSavedSummary[:fitSaved] = fitSavedOk;

        mPhase = PHASE_SAVED;
        mSummaryPage = SUMMARY_HERO;
        mPowerGuard.onLeavePaused();
        shutdownRuntimeHardware();
        schedulePostSaveRecoveryRefresh();
        mPowerGuard.armSavedAutoExit(method(:onSavedAutoExit));
        if (playConfirmCue) {
            IntervalAudio.playCue(IntervalAudio.CUE_SAVE_DONE, mAudioMode);
        }
        WatchUi.requestUpdate();
    }

    private function schedulePostSaveRecoveryRefresh() as Void {
        stopPostSaveTimer();
        mPostSaveAttempts = 0;
        try {
            mPostSaveTimer.start(method(:onPostSaveRecoveryRefresh), POST_SAVE_SETTLE_DELAY_MS, false);
            mPostSaveTimerRunning = true;
        } catch (e) {
            mPostSaveTimerRunning = false;
        }
    }

    // Multi-step post-save settle check (2.5s / 5.0s / 8.0s) while keeping GPS/BLE/ANT+ 100% OFF
    public function onPostSaveRecoveryRefresh() as Void {
        mPostSaveTimerRunning = false;
        if (mPhase != PHASE_SAVED) {
            return;
        }
        mPostSaveAttempts += 1;
        var recHrs = readNativeRecoveryHours();
        if (recHrs >= 0 && (recHrs != mPreSaveRecHrs || mPostSaveAttempts >= 3)) {
            mSavedSummary[:recHrs] = recHrs;
            WatchUi.requestUpdate();
            return;
        }
        if (mPostSaveAttempts < 3) {
            try {
                mPostSaveTimer.start(method(:onPostSaveRecoveryRefresh), (mPostSaveAttempts == 1) ? 2500 : 3000, false);
                mPostSaveTimerRunning = true;
            } catch (e) {
            }
        }
    }

    private function readNativeRecoveryHours() as Number {
        try {
            var mon = ActivityMonitor.getInfo();
            if (mon != null && (mon has :timeToRecovery) && (mon.timeToRecovery instanceof Number)) {
                return mon.timeToRecovery as Number;
            }
        } catch (e) {
        }
        return -1;
    }

    private function captureSavedSummary(hillAutoApplied as Boolean) as Void {
        var actInfo = Activity.getActivityInfo();
        var durSec = mActiveSeconds;
        var distM = mLiveDistM;
        var avgSpd = (mAvgSpeedMps != null) ? (mAvgSpeedMps as Float) : 0.0f;
        var kcal = (mLiveCalories != null) ? (mLiveCalories as Number) : -1;
        var avgHr = (engine.avgSessionBpm() != null) ? (engine.avgSessionBpm() as Number) : 0;

        if (actInfo != null) {
            if (actInfo.timerTime != null && (actInfo.timerTime as Number) >= 1000) {
                var nativeSec = (actInfo.timerTime as Number) / 1000;
                if (nativeSec > durSec) { durSec = nativeSec; }
            }
            if (actInfo.elapsedDistance != null && (actInfo.elapsedDistance as Numeric).toFloat() > distM) {
                distM = (actInfo.elapsedDistance as Numeric).toFloat();
            }
            if (actInfo.averageSpeed != null && (actInfo.averageSpeed as Numeric).toFloat() > 0.0f) {
                avgSpd = (actInfo.averageSpeed as Numeric).toFloat();
            }
            if (actInfo.calories != null && (actInfo.calories as Number) > 0) {
                kcal = actInfo.calories as Number;
            }
            if (actInfo.averageHeartRate != null && (actInfo.averageHeartRate as Number) > 0) {
                avgHr = actInfo.averageHeartRate as Number;
            }
        }
        if (avgSpd <= 0.0f && durSec > 0 && distM > 5.0f) {
            avgSpd = distM / durSec.toFloat();
        }

        var pk5 = (engine.sustainedPeakHr() != null) ? (engine.sustainedPeakHr() as Number) : 0;
        var newMax = (engine.newMaxHrObserved() != null) ? (engine.newMaxHrObserved() as Number) : 0;

        // Explicit After-Action Binary Choice ("SET MAX Y" vs "KEEP X"):
        //   - Upward recalibration (pk5 > prior Max HR): offered in any mode whenever pk5 >= 120.
        //   - Downward recalibration in HILL MAX HR mode (pk5 < prior Max HR): guarded against easy
        //     warm-up jogs by requiring >= 1 valid climb, pk5 >= 145 BPM, and pk5 >= 85% of prior Max HR!
        var offerMax = 0;
        if (mMode == IntervalEngine.MODE_HILL_CAL && pk5 >= 120) {
            if (pk5 > mPreRunMaxHr || !mPreRunWasCalibrated) {
                offerMax = pk5;
            } else if (pk5 < mPreRunMaxHr
                && engine.validClimbs() >= 1
                && pk5 >= 145
                && pk5 >= ((mPreRunMaxHr * 85) / 100)) {
                offerMax = pk5;
            }
        } else if (newMax > mPreRunMaxHr) {
            offerMax = newMax;
        }

        mSavedSummary = {
            :mode => mMode,
            :durationSec => durSec,
            :zoneWorkSec => engine.totalZoneWorkSec(),
            :above60Sec => engine.totalAbove60Sec(),
            :above70Sec => engine.totalAbove60Sec(),
            :hillGoalDone => engine.isHillGoalReached(),
            :completedReps => engine.completedReps(),
            :distM => distM,
            :avgSpeedMps => avgSpd,
            :avgHr => avgHr,
            :peak3sHr => pk5,
            :bestHrr60 => (engine.bestHrr60Bpm() != null) ? (engine.bestHrr60Bpm() as Number) : -1,
            :ascentFt => engine.totalAscentFeet(),
            :kcal => kcal,
            :recHrs => -1,
            :maxHrUsed => mPreRunMaxHr,
            :prevMaxHr => mPreRunMaxHr,
            :calAutoApplied => hillAutoApplied,
            :calMaxHr => pk5,
            :validClimbs => engine.validClimbs(),
            :offerMaxHr => offerMax,
            :choicePending => (offerMax > 0),
            :choiceMade => 0,
            :ratchetApplied => false,
            :fitSaved => true
        } as Dictionary;
    }

    public function discardSession() as Void {
        FitFieldWriter.safeDiscard(mFitSession);
        clearFitHandles();
        // Restore pre-run Max HR cleanly (discarding a bad Hill Cal never leaves stale calibration!)
        mMaxHr = mPreRunMaxHr;
        mIsCalibratedMaxHr = mPreRunWasCalibrated;
        mPhase = PHASE_LOBBY;
        mPage = PAGE_COCKPIT;
        mActiveSeconds = 0;
        mLiveDistM = 0.0f;
        mLiveSpeedMps = null;
        mAvgSpeedMps = null;
        mLiveAltM = null;
        mLastBaroAltMs = null;
        mLiveCadence = null;
        mLiveCalories = null;
        mPowerGuard.onLeavePaused();
        mPowerGuard.resetKeepAwake();
        mSensorCtrl.resetSuppressionBlock();
        hrSeries.reset();
        elevSeries.reset();
        strainSeries.reset();
        stamina.reset();
        engine.reset(mMode, mMaxHr);
        hrm.resetForLobby();
        unregisterBeatIntervalListener();
        if (mAppActive && mServicesRunning) {
            if (!mGps.isEnabled()) {
                mGps.enable(method(:onPositionEvent));
            }
            if (!hrm.isRadioActive()) {
                hrm.startListening();
            }
        }
        WatchUi.requestUpdate();
    }

    public function returnToLobby() as Void {
        mPowerGuard.cancelSavedAutoExit();
        mPowerGuard.onLeavePaused();
        stopPostSaveTimer();
        mPhase = PHASE_LOBBY;
        mPage = PAGE_COCKPIT;
        mSummaryPage = SUMMARY_HERO;
        mActiveSeconds = 0;
        mGateWarnAtMs = null;
        mLiveDistM = 0.0f;
        mLiveSpeedMps = null;
        mAvgSpeedMps = null;
        mLiveAltM = null;
        mLastBaroAltMs = null;
        mLiveCadence = null;
        mLiveCalories = null;
        mSensorCtrl.resetSuppressionBlock();
        mPowerGuard.resetKeepAwake();
        hrSeries.reset();
        elevSeries.reset();
        strainSeries.reset();
        stamina.reset();
        engine.reset(mMode, mMaxHr);
        hrm.resetForLobby();
        startAppServices();
        WatchUi.requestUpdate();
    }

    // --- Shared Single Source of Truth for Saved Page 3/3 Max HR Action ---

    public function pendingSummaryMaxHr() as Number {
        if (mPhase != PHASE_SAVED) {
            return 0;
        }
        if (mSavedSummary.hasKey(:ratchetApplied) && (mSavedSummary[:ratchetApplied] instanceof Boolean)
            && (mSavedSummary[:ratchetApplied] as Boolean)) {
            return 0;
        }
        if (mSavedSummary.hasKey(:offerMaxHr) && (mSavedSummary[:offerMaxHr] instanceof Number)) {
            var offer = mSavedSummary[:offerMaxHr] as Number;
            if (offer >= 120 && offer <= 230 && offer != mMaxHr) {
                return offer;
            }
        }
        return 0;
    }

    public function isSummaryMaxChoicePending() as Boolean {
        if (mPhase != PHASE_SAVED) {
            return false;
        }
        return mSavedSummary.hasKey(:choicePending)
            && (mSavedSummary[:choicePending] instanceof Boolean)
            && (mSavedSummary[:choicePending] as Boolean)
            && (pendingSummaryMaxHr() > 0);
    }

    public function resolveSummaryMaxHrChoice(acceptNew as Boolean) as Boolean {
        if (!isSummaryMaxChoicePending()) {
            return false;
        }
        var offer = pendingSummaryMaxHr();
        mSavedSummary[:choicePending] = false;
        if (acceptNew && offer >= 120) {
            saveCalibratedMaxHr(offer);
            mSavedSummary[:ratchetApplied] = true;
            mSavedSummary[:calAutoApplied] = true;
            mSavedSummary[:choiceMade] = 1;
            IntervalAudio.playCue(IntervalAudio.CUE_R2D2_LOCK_IN, mAudioMode);
        } else {
            mSavedSummary[:choiceMade] = -1;
            hrm.feedbackTick();
        }
        WatchUi.requestUpdate();
        return true;
    }

    public function applyObservedNewMaxHrFromSummary() as Boolean {
        return resolveSummaryMaxHrChoice(true);
    }

    public function jumpToSummaryDonePage() as Void {
        mSummaryPage = SUMMARY_DONE;
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    // --- Configuration & Calibration Setters ---

    public function stepMode(dir as Number) as Void {
        if (mPhase != PHASE_LOBBY) {
            return;
        }
        mMode = (mMode + ((dir >= 0) ? 1 : (IntervalEngine.MODE_COUNT - 1))) % IntervalEngine.MODE_COUNT;
        engine.reset(mMode, mMaxHr);
        writeStorageSafe("f4x4Mode", mMode);
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function adjustMaxHr(delta as Number) as Void {
        saveCalibratedMaxHr(Fmt.clampInt(mMaxHr + delta, 120, 230));
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function saveCalibratedMaxHr(bpm as Number) as Void {
        mMaxHr = Fmt.clampInt(bpm, 120, 230);
        mIsCalibratedMaxHr = true;
        stamina.setEasyHrFloorBpm(Fmt.floorInt(mMaxHr.toFloat() * 0.65f));
        engine.configureMaxHr(mMaxHr);
        writeStorageSafe("calibratedMaxHr", mMaxHr);
    }

    public function resetMaxHrToWatch() as Void {
        mMaxHr = readWatchProfileMaxHr();
        mIsCalibratedMaxHr = false;
        stamina.setEasyHrFloorBpm(Fmt.floorInt(mMaxHr.toFloat() * 0.65f));
        engine.configureMaxHr(mMaxHr);
        deleteStorageSafe("calibratedMaxHr");
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function cycleAudioMode() as Void {
        mAudioMode = (mAudioMode + 1) % IntervalAudio.AUDIO_MODE_COUNT;
        writeStorageSafe("f4x4AudioMode", mAudioMode);
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function toggleAutoEnd() as Void {
        mAutoEndEnabled = !mAutoEndEnabled;
        writeStorageSafe("f4x4AutoEnd", mAutoEndEnabled);
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function toggleKeepAwake() as Void {
        mKeepAwakeEnabled = !mKeepAwakeEnabled;
        mPowerGuard.resetKeepAwake();
        writeStorageSafe("f4x4KeepAwake", mKeepAwakeEnabled);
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

    public function jumpToCockpitPage() as Void {
        if (mPage != PAGE_COCKPIT) {
            mPage = PAGE_COCKPIT;
            hrm.feedbackTick();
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

    // --- Public Telemetry & State Accessors ---

    public function effectiveHeartRate() as Number? {
        return effectiveHeartRateAt(System.getTimer());
    }

    public function effectiveHeartRateAt(nowMs as Number) as Number? {
        var sysFresh = mHrSanitizer.freshHr(nowMs, 6000);
        if (hrm.isConnected()) {
            var rrBpm = engine.instantaneousBpm(nowMs);
            if (rrBpm != null && (rrBpm as Number) > 0) {
                return rrBpm;
            }
            if (sysFresh != null) {
                return sysFresh;
            }
            var sb = hrm.strapBpm();
            if (sb != null && (sb as Number) > 0) {
                return sb;
            }
        }
        return sysFresh;
    }

    public function isGateWarningActive() as Boolean {
        return mGateWarnAtMs != null && Fmt.elapsedMs(System.getTimer(), mGateWarnAtMs) <= 4500;
    }

    public function phase() as Number { return mPhase; }
    public function mode() as Number { return mMode; }
    public function page() as Number { return mPage; }
    public function summaryPage() as Number { return mSummaryPage; }
    public function maxHr() as Number { return mMaxHr; }
    public function isCalibratedMaxHr() as Boolean { return mIsCalibratedMaxHr; }
    public function audioMode() as Number { return mAudioMode; }
    public function autoEndEnabled() as Boolean { return mAutoEndEnabled; }
    public function keepAwakeEnabled() as Boolean { return mKeepAwakeEnabled; }
    public function activeSeconds() as Number { return mActiveSeconds; }
    public function gpsQuality() as Position.Quality { return mGps.quality(); }
    public function liveSpeedMps() as Float? { return mLiveSpeedMps; }
    public function avgSpeedMps() as Float? { return mAvgSpeedMps; }
    public function liveDistM() as Float { return mLiveDistM; }
    public function liveAltM() as Float? { return mLiveAltM; }
    public function liveCadence() as Number? { return mLiveCadence; }
    public function liveCalories() as Number? { return mLiveCalories; }
    public function savedSummary() as Dictionary { return mSavedSummary; }

    public function areRuntimeServicesActive() as Boolean { return mServicesRunning; }
    public function isGpsHardwareEnabled() as Boolean { return mGps.isEnabled(); }
    public function isBeatIntervalListenerActive() as Boolean { return mBeatListenerActive; }
    public function isOnboardOpticalHrSuppressed() as Boolean { return mSensorCtrl.isOnboardHrSuppressed(); }
    public function isPostSaveSettlePending() as Boolean { return mPostSaveTimerRunning; }
    public function backlightPulseCountForTest() as Number { return mPowerGuard.backlightPulseCount(); }
    public function isKeepAwakeCoolingDownForTest() as Boolean { return mPowerGuard.isCoolingDown(); }

    // Deterministic test/preview seams
    public function setGpsQualityForTest(q as Position.Quality) as Void {
        mGps.setQualityForTest(q);
    }

    public function setSystemHrSampleForTest(hr as Number?, atMs as Number?) as Void {
        mHrSanitizer.seedForTest(hr, atMs);
    }

    public function setPreviewStateForTest(
        phase as Number,
        mode as Number,
        page as Number,
        summaryPage as Number,
        activeSec as Number,
        distM as Float,
        speedMps as Float?,
        avgSpd as Float?,
        cadence as Number?,
        kcal as Number?,
        savedSummary as Dictionary?
    ) as Void {
        mPhase = phase;
        mMode = mode;
        mPage = page;
        mSummaryPage = summaryPage;
        mActiveSeconds = activeSec;
        mLiveDistM = distM;
        mLiveSpeedMps = speedMps;
        mAvgSpeedMps = avgSpd;
        mLiveCadence = cadence;
        mLiveCalories = kcal;
        if (savedSummary != null) {
            mSavedSummary = savedSummary as Dictionary;
        }
    }
}
