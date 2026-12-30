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
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;
import Toybox.Weather;

// Coordinates Walk vs. Hike ActivityRecording sessions, 1-Hz sampling, zero-hijack HRM status,
// personal UserProfile HR zones, full-activity HR & elevation time series, activity steps,
// kinematic grade/vertical-speed, native Firstbeat respiration/TE/recovery/calories,
// GPS lock, solar/sunset telemetry, and non-redundant FitContributor developer fields.
//
// STRICT ZERO-GUESSWORK POLICY:
//   Every displayed and saved metric comes strictly from a real hardware sensor stream or
//   Garmin's native Toybox / .FIT engine. Whenever a sensor or Garmin field is unavailable
//   (`null`), it remains `null` / `-1` and renders `--`—never a placeholder or imputed guess.
class WorkoutSession {
    public static const MODE_WALK = 0;
    public static const MODE_HIKE = 1;

    public static const PHASE_LOBBY = 0;
    public static const PHASE_ACTIVE = 1;
    public static const PHASE_PAUSED = 2;
    public static const PHASE_SAVED = 3;

    public static const PAGE_HR_TREND = 0;       // Page 1: Giant HR/Zone + Avg HR + Full HR Trend
    public static const PAGE_PROGRESS = 1;       // Page 2: Giant Distance + Timer & Steps
    public static const PAGE_ZONES = 2;          // Page 3: Cumulative Zone Minutes (Z5..Z1)
    public static const PAGE_STAMINA = 3;        // Page 4: Video-Game Stamina / RPM Gauge (DFA a1 + BR/min)
    public static const PAGE_CLIMB_STRAIN = 4;   // Page 5 (Hike core): Shaded Elevation + Rising Strain Curve + Ascent/Descent
    public static const PAGE_VECTOR = 5;         // Extra Nav Page: Avionics Compass Tape/Heading + Giant Pace
    public static const PAGE_CLOCK_SUNSET = 6;   // Extra Utility Page: Giant Clock + Day/Date + Sunset Countdown
    public static const WALK_CORE_PAGES = 4;
    public static const HIKE_CORE_PAGES = 5;
    public static const PAGE_COUNT = 7;

    public static const SUMMARY_TOTALS = 0;      // AAR Page 1/3: Native Distance, Timer, Avg Pace & Steps
    public static const SUMMARY_EFFORT = 1;      // AAR Page 2/3: Native Firstbeat Training Effect + Recovery Time & Calories
    public static const SUMMARY_CARDIO_ELEV = 2; // AAR Page 3/3: Recorded HR Curve + Native Avg/Max HR, Ascent & Descent
    public static const SUMMARY_PAGE_COUNT = 3;

    // AMOLED display power states (mirrors Toybox.System.DISPLAY_MODE_* values 0, 1, 2)
    public static const DISPLAY_HIGH_POWER = 0;
    public static const DISPLAY_LOW_POWER = 1;
    public static const DISPLAY_OFF = 2;
    public static const LOW_POWER_REDRAW_PERIOD_SEC = 5;

    // Onboard wrist OHR suppression watchdog timings while external HRM strap is connected
    public static const ONBOARD_SUPPRESS_WATCHDOG_MS = 3500;
    public static const ONBOARD_SUPPRESS_PROVE_WINDOW_MS = 10000;
    public static const POST_SAVE_SETTLE_DELAY_MS = 2500;

    private const FIT_FIELD_STEPS_ID = 0;
    private const FIT_FIELD_HRV_ID = 2;

    public var hrm as HrmManager;
    public var zones as ZoneTracker;
    public var hrSeries as FullSeriesBuffer;
    public var elevSeries as FullSeriesBuffer;
    public var strainSeries as FullSeriesBuffer;
    public var stepTracker as StepSegmentTracker;
    public var cardio as DfaStaminaEngine;

    private var mUiTimer as Timer.Timer;
    private var mPostSaveTimer as Timer.Timer;
    private var mPower as DisplayPowerGuard;
    private var mSensors as SensorPowerController;
    private var mGps as SatIqGpsAdapter;
    private var mServicesRunning as Boolean = false;
    private var mUiTimerRunning as Boolean = false;
    private var mPostSaveTimerRunning as Boolean = false;
    private var mMode as Number = MODE_WALK;
    private var mExtraPagesEnabled as Boolean = false;
    private var mPhase as Number = PHASE_LOBBY;
    private var mPage as Number = PAGE_HR_TREND;
    private var mSummaryPage as Number = SUMMARY_TOTALS;
    private var mDisplayTickCount as Number = 0;
    private var mLastHrmState as Number = HrmManager.STATE_SEARCHING;
    private var mAppActive as Boolean = true;

    public static const LOBBY_IDLE_SLEEP_MS = DisplayPowerGuard.LOBBY_IDLE_SLEEP_MS;
    public static const LOBBY_IDLE_AWAKE_SLEEP_MS = DisplayPowerGuard.LOBBY_IDLE_AWAKE_SLEEP_MS;
    public static const PAUSED_PROMPT_MS = DisplayPowerGuard.PAUSED_PROMPT_MS;
    public static const SAVED_AUTO_EXIT_MS = DisplayPowerGuard.SAVED_AUTO_EXIT_MS;

    // Pre-start missing-strap warning gate: first press warns, second press confirms wrist HR.
    // Stored as nullable start timestamp (NEVER -1, because System.getTimer() is negative after 24.85d uptime!).
    private var mArmWristStartAtMs as Number? = null;

    private var mSession as ActivityRecording.Session? = null;
    private var mFitStepsField as FitContributor.Field? = null;
    private var mFitHrvField as FitContributor.Field? = null;
    private var mLastFitSteps as Number = -1;
    private var mLastFitHrv as Number = -1;
    private var mHighRateListenerActive as Boolean = false;

    // Live Location state (GPS accuracy managed by mGps SatIqGpsAdapter)
    private var mLatDeg as Float? = null;
    private var mLonDeg as Float? = null;

    // Cached solar readout (recomputed once per minute)
    private var mSolarCache as Dictionary? = null;
    private var mSolarMinuteKey as Number = -1;
    private var mLastWxCheckSec as Number = -1;

    // Live workout counters & summary snapshot (strictly nullable / -1 when unavailable, NEVER fake 0!)
    private var mActiveSeconds as Number = 0;
    private var mHrSanitizer as HrSanitizer;
    private var mAvgHrSum as Number = 0;
    private var mAvgHrCount as Number = 0;
    private var mMaxHr as Number = 0;
    private var mLapCount as Number = 0;
    private var mLapBannerAtMs as Number? = null;

    private var mSavedSummaryDistM as Float? = null;
    private var mSavedSummaryTimerMs as Number = 0;
    private var mSavedSummaryAvgSpd as Float = 0.0f;
    private var mSavedSummarySteps as Number? = null;
    private var mSavedSummaryCalories as Number = -1;
    private var mSavedSummaryAvgHr as Number = 0;
    private var mSavedSummaryMaxHr as Number = 0;
    private var mSavedSummaryAscentM as Number = -1;
    private var mSavedSummaryDescentM as Number = -1;
    private var mSavedSummaryTe as Float = -1.0f;
    private var mSavedSummaryRecHrs as Number = -1;

    public function initialize() {
        hrm = new HrmManager();
        zones = new ZoneTracker(null);
        hrSeries = new FullSeriesBuffer();
        elevSeries = new FullSeriesBuffer();
        strainSeries = new FullSeriesBuffer();
        stepTracker = new StepSegmentTracker();
        cardio = new DfaStaminaEngine();
        cardio.setEasyHrFloorBpm(zones.zone1CeilingBpm());
        mHrSanitizer = new HrSanitizer();
        mPower = new DisplayPowerGuard(false);
        mSensors = new SensorPowerController();
        mGps = new SatIqGpsAdapter();
        mUiTimer = new Timer.Timer();
        mPostSaveTimer = new Timer.Timer();

        loadPreferences();
    }

    private function loadPreferences() as Void {
        // Purge legacy estimated load-history tables from device storage permanently.
        try {
            Application.Storage.deleteValue("loadHistV1");
            Application.Storage.deleteValue("loadHistV2");
        } catch (ePurge) {
        }
        try {
            var savedMode = Application.Storage.getValue("sportMode");
            if (savedMode instanceof Number && (savedMode == MODE_WALK || savedMode == MODE_HIKE)) {
                mMode = savedMode;
            }
            var savedExtra = Application.Storage.getValue("extraPages");
            if (savedExtra instanceof Boolean) {
                mExtraPagesEnabled = savedExtra as Boolean;
            }
            var savedLoc = Application.Storage.getValue("lastLoc");
            if (savedLoc instanceof Array && savedLoc.size() >= 2) {
                if (SolarHelper.validDeg(savedLoc[0], savedLoc[1])) {
                    mLatDeg = (savedLoc[0] as Numeric).toFloat();
                    mLonDeg = (savedLoc[1] as Numeric).toFloat();
                }
            }
        } catch (e) {
        }
    }

    // Standard Garmin Firstbeat Aerobic Training Effect (0.0 .. 5.0) band labels.
    public static function teBenefitLabel(teVal as Float) as String {
        if (teVal < 0.0f) { return "UNAVAILABLE"; }
        if (teVal < 1.0f) { return "NO BENEFIT"; }
        if (teVal < 2.0f) { return "MINOR"; }
        if (teVal < 3.0f) { return "MAINTAINING"; }
        if (teVal < 4.0f) { return "IMPROVING"; }
        if (teVal < 4.95f) { return "HIGH IMPACT"; }
        return "OVERREACH";
    }

    public static function shouldRequestDisplayUpdate(
        displayMode as Number,
        tickCounter as Number,
        prevDisplayMode as Number,
        hrmStateChanged as Boolean
    ) as Boolean {
        return DisplayPowerGuard.shouldRequestDisplayUpdate(displayMode, tickCounter, prevDisplayMode, hrmStateChanged);
    }

    public static function currentSystemDisplayMode() as Number {
        return DisplayPowerGuard.currentSystemDisplayMode();
    }

    public function displayMode() as Number {
        return DisplayPowerGuard.currentSystemDisplayMode();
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
        mPower.noteRealUserInteraction(nowMs, mPhase == PHASE_LOBBY);
        if (mPhase == PHASE_LOBBY) {
            if (!mServicesRunning) {
                startAppServices();
            }
        } else if (mPhase == PHASE_ACTIVE || mPhase == PHASE_PAUSED) {
            syncOnboardOpticalHrState(nowMs);
            syncBeatIntervalListener();
        }
        WatchUi.requestUpdate();
    }

    // Native FR965 AppBase.onDisplayModeChanged() hook (CIQ 5.0+): wakes sleeping Lobby on wrist raise!
    public function onDisplayModeChanged() as Void {
        var nowMs = System.getTimer();
        var wokeLobby = mPower.onDisplayModeChanged(nowMs, mPhase == PHASE_LOBBY);
        if (wokeLobby && mAppActive && !mServicesRunning) {
            startAppServices();
        }
        if (mAppActive && DisplayPowerGuard.currentSystemDisplayMode() != DISPLAY_OFF) {
            WatchUi.requestUpdate();
        }
    }

    // Returns true if this interaction JUST woke a sleeping Lobby (caller MUST consume the event!).
    public function notifyUserInteraction(nowMs as Number) as Boolean {
        var wokeLobby = mPower.noteRealUserInteraction(nowMs, mPhase == PHASE_LOBBY);
        if (wokeLobby) {
            if (mAppActive && !mServicesRunning) {
                startAppServices();
            }
            WatchUi.requestUpdate();
            return true;
        }
        if (mPhase == PHASE_SAVED) {
            mPower.bumpSavedAutoExit(method(:onSavedAutoExit));
        }
        return false;
    }

    public function isLobbySleeping() as Boolean {
        return mPower.isLobbySleeping();
    }

    public function isPausePromptPending() as Boolean {
        return mPower.isPausePromptPending();
    }

    public function acknowledgeStillExercising() as Void {
        var nowMs = System.getTimer();
        mPower.acknowledgeStillExercising(nowMs);
        if (mPhase == PHASE_PAUSED && !mGps.isEnabled()) {
            mGps.enable(method(:onPositionEvent));
            hrm.startListening();
        }
        WatchUi.requestUpdate();
    }

    public function checkLobbyIdleSleep(nowMs as Number, dispMode as Number) as Boolean {
        if (mPhase != PHASE_LOBBY) {
            return false;
        }
        if (mPower.checkLobbyIdleSleep(nowMs, dispMode, mServicesRunning)) {
            shutdownRuntimeHardware();
            WatchUi.requestUpdate();
            return true;
        }
        return false;
    }

    public function checkPausedInactivityTimeout(nowMs as Number) as Boolean {
        if (mPhase != PHASE_PAUSED) {
            return false;
        }
        if (mPower.checkPausedTimeout(nowMs)) {
            // Conserve indoor GPS & passive radio burn while keeping .FIT session safely open!
            mGps.disable();
            hrm.suspendPassiveRadios();
            DisplayPowerGuard.fireStillExercisingAlert();
            WatchUi.requestUpdate();
            return true;
        }
        return false;
    }

    public function startAppServices() as Void {
        if (mPhase == PHASE_SAVED) {
            return;
        }
        mPower.setLobbySleeping(false);
        mSensors.enable([Sensor.SENSOR_HEARTRATE] as Array<Sensor.SensorType>, method(:onSensorEvent));
        mGps.enable(method(:onPositionEvent));
        hrm.setWorkoutPaused(mPhase == PHASE_PAUSED);
        hrm.startListening();
        var nowMs = System.getTimer();
        mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
        mPower.noteRealUserInteraction(nowMs, false);
        syncBeatIntervalListener();
        if (!mUiTimerRunning) {
            mUiTimer.start(method(:onSecondTimer), 1000, true);
            mUiTimerRunning = true;
        }
        mServicesRunning = true;
    }

    // Complete hardware power-down used both on app exit (`onStop`) and immediately upon saving
    // an activity (`PHASE_SAVED` After-Action Report runs at 0 Hz with GPS, BLE, ANT+ & Sensors OFF).
    private function shutdownRuntimeHardware() as Void {
        if (mUiTimerRunning) {
            mUiTimer.stop();
            mUiTimerRunning = false;
        }
        stopPostSaveTimer();
        unregisterBeatIntervalListener();
        mSensors.disable();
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

    public function onSavedAutoExit() as Void {
        if (mPhase == PHASE_SAVED) {
            exitSavedApp();
        }
    }

    public function stopAppServices() as Void {
        mPower.cancelSavedAutoExit();
        // Guarantee any active or paused recording is cleanly closed and persisted (>= 10s) or discarded
        // even if the user exits directly to the watch face via a system hotkey without opening Pause -> Save.
        if (mSession != null) {
            try {
                if (mActiveSeconds >= 10) {
                    if (mFitStepsField != null && stepTracker.hasSteps()) {
                        mLastFitSteps = FitFieldWriter.writeIntIfChanged(mFitStepsField, stepTracker.totalSteps(), mLastFitSteps);
                    }
                    if (mSession.isRecording()) {
                        mSession.stop();
                    }
                    FitFieldWriter.safeSaveOrDiscard(mSession);
                } else {
                    FitFieldWriter.safeDiscard(mSession);
                }
            } catch (e) {
                FitFieldWriter.safeDiscard(mSession);
            }
            mSession = null;
            mFitStepsField = null;
            mFitHrvField = null;
        }
        shutdownRuntimeHardware();
    }

    public function areRuntimeServicesActive() as Boolean {
        return mServicesRunning;
    }

    public function isGpsHardwareEnabled() as Boolean {
        return mGps.isEnabled();
    }

    public function isBeatIntervalListenerActive() as Boolean {
        return mHighRateListenerActive;
    }

    public function isOnboardOpticalHrSuppressed() as Boolean {
        return mSensors.isOnboardHrSuppressed();
    }

    public function isPostSaveSettlePending() as Boolean {
        return mPostSaveTimerRunning;
    }

    public function isSavedAutoExitArmed() as Boolean {
        return mPower.isSavedAutoExitArmed();
    }

    public function setSystemHrSampleForTest(hr as Number?, sampleAtMs as Number?) as Void {
        mHrSanitizer.seedForTest(hr, sampleAtMs);
    }

    // Symmetric spike/dropout sanitizer for BLE 0x2A37 HR (shared HrSanitizer, ENG-008)
    public function acceptSanitizedSystemHr(rawHr as Number, nowMs as Number) as Boolean {
        return mHrSanitizer.accept(rawHr, nowMs);
    }

    public function onSensorEvent(info as Sensor.Info) as Void {
        if (info.heartRate != null && (info.heartRate as Number) > 0) {
            acceptSanitizedSystemHr(info.heartRate as Number, System.getTimer());
        }
    }

    public function syncOnboardOpticalHrState(nowMs as Number) as Void {
        mSensors.syncOnboardOpticalHr(
            nowMs,
            mServicesRunning,
            hrm.isConnected(),
            hrm.state() == HrmManager.STATE_RECONNECTING,
            hrm.isWristOnlyConfirmed(),
            mHrSanitizer.lastAcceptedMs()
        );
    }

    // Strictly gates beat-to-beat R-R listener to active recording with a verified chest strap,
    // and batches samples in 2-second periods (cutting high-rate VM callbacks by 50% while active
    // and by 100% in Lobby, Paused, Saved, and Wrist-only sessions).
    private function syncBeatIntervalListener() as Void {
        var shouldListen = mAppActive && mServicesRunning && (mPhase == PHASE_ACTIVE) && hrm.isConnected();
        if (shouldListen) {
            registerBeatIntervalListener();
        } else {
            unregisterBeatIntervalListener();
        }
    }

    private function registerBeatIntervalListener() as Void {
        if (mHighRateListenerActive || !(Sensor has :registerSensorDataListener)) {
            return;
        }
        try {
            Sensor.registerSensorDataListener(method(:onHighRateSensorData), {
                :period => 2,
                :heartBeatIntervals => { :enabled => true }
            });
            mHighRateListenerActive = true;
        } catch (e) {
            mHighRateListenerActive = false;
        }
    }

    private function unregisterBeatIntervalListener() as Void {
        if (!mHighRateListenerActive || !(Sensor has :unregisterSensorDataListener)) {
            return;
        }
        try {
            Sensor.unregisterSensorDataListener();
        } catch (e) {
        }
        mHighRateListenerActive = false;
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
                    cardio.onSystemRrIntervals(bbi, true, System.getTimer());
                }
            }
        }
    }

    public function onPositionEvent(info as Position.Info) as Void {
        mGps.onPositionEvent(info);
        if (info.position != null) {
            var deg = info.position.toDegrees();
            if (deg.size() >= 2 && SolarHelper.validDeg(deg[0], deg[1])) {
                var la = deg[0].toFloat();
                var lo = deg[1].toFloat();
                var changed = (mLatDeg == null || mLonDeg == null
                    || (la - mLatDeg).abs() > 0.08f
                    || (lo - mLonDeg).abs() > 0.08f);
                mLatDeg = la;
                mLonDeg = lo;
                if (changed) {
                    mSolarMinuteKey = -1;
                    try {
                        Application.Storage.setValue("lastLoc", [la, lo]);
                    } catch (e) {
                    }
                }
            }
        }
    }

    public function onSecondTimer() as Void {
        if (mPhase == PHASE_SAVED) {
            shutdownRuntimeHardware();
            return;
        }

        var nowMs = System.getTimer();
        mGps.pollInfo();

        var ai = Activity.getActivityInfo();
        var gotFreshHrThisTick = false;

        if (ai != null) {
            if (ai.currentHeartRate != null && (ai.currentHeartRate as Number) > 0) {
                acceptSanitizedSystemHr(ai.currentHeartRate as Number, nowMs);
                gotFreshHrThisTick = true;
            }
            if (mLatDeg == null && ai.currentLocation != null) {
                var deg = ai.currentLocation.toDegrees();
                if (deg.size() >= 2 && SolarHelper.validDeg(deg[0], deg[1])) {
                    mLatDeg = deg[0].toFloat();
                    mLonDeg = deg[1].toFloat();
                }
            }
        }

        if (!gotFreshHrThisTick && mHrSanitizer.freshHr(nowMs, 1500) == null) {
            try {
                var si = Sensor.getInfo();
                if (si != null && si.heartRate != null && (si.heartRate as Number) > 0) {
                    acceptSanitizedSystemHr(si.heartRate as Number, nowMs);
                }
            } catch (e) {
            }
        }
        mHrSanitizer.expireIfStale(nowMs, 6000);

        var isWorkoutActive = (mPhase == PHASE_ACTIVE);
        hrm.setWorkoutPaused(mPhase == PHASE_PAUSED);
        hrm.setExternalProofAlive(mSensors.isOnboardHrSuppressed() || (mHighRateListenerActive && cardio.dfaWindowBeats() > 0));
        if (mAppActive && !mPower.arePauseRadiosConserved()) {
            hrm.onSecondTickWithHr(nowMs, isWorkoutActive || mPhase == PHASE_PAUSED, mHrSanitizer.freshHr(nowMs, 2200));
            if (hrm.consumeBeatListenerRefreshNeeded()) {
                mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
                mSensors.onReconnectRefresh(method(:onSensorEvent));
                unregisterBeatIntervalListener();
            }
            syncOnboardOpticalHrState(nowMs);
            syncBeatIntervalListener();
        }

        if (mArmWristStartAtMs != null && Fmt.elapsedMs(nowMs, mArmWristStartAtMs) > 10000) {
            mArmWristStartAtMs = null;
        }

        var effHr = effectiveHeartRate();
        var curDistM = (ai != null) ? ai.elapsedDistance : null;
        var curAltM = (ai != null) ? ai.altitude : null;

        if (mPhase == PHASE_ACTIVE) {
            mActiveSeconds += 1;

            // Single ActivityMonitor.getInfo() read per active tick for both steps and respiration
            var rawSteps = null as Number?;
            var sysResp = null as Number?;
            try {
                var ami = ActivityMonitor.getInfo();
                if (ami != null) {
                    if (ami.steps != null) {
                        rawSteps = ami.steps;
                    }
                    if ((ami has :respirationRate) && ami.respirationRate != null) {
                        sysResp = ami.respirationRate;
                    }
                }
            } catch (eAmi) {
            }

            var deltaDistM = stepTracker.onActiveTick(rawSteps, curDistM, curAltM, mActiveSeconds);

            cardio.onSecondTick(
                nowMs,
                true,
                hrm.isConnected(),
                effHr,
                sysResp
            );

            zones.recordTick(effHr, 1, deltaDistM);
            hrSeries.pushSecond(effHr);
            elevSeries.pushSecond((curAltM != null) ? Fmt.round(curAltM) : null);
            strainSeries.pushSecond(cardio.strainPct());

            if (effHr != null && effHr > 0) {
                mAvgHrSum += effHr;
                mAvgHrCount += 1;
                if (effHr > mMaxHr) {
                    mMaxHr = effHr;
                }
            }

            // Smart-Recording deduplicated FIT developer fields (ENG-018)
            if (stepTracker.hasSteps()) {
                mLastFitSteps = FitFieldWriter.writeIntIfChanged(mFitStepsField, stepTracker.totalSteps(), mLastFitSteps);
            }
            var liveHrv = cardio.hrvRmssd();
            mLastFitHrv = FitFieldWriter.writeIntIfChanged(
                mFitHrvField,
                (liveHrv != null) ? liveHrv : ((mLastFitHrv > 0) ? 0 : null),
                mLastFitHrv
            );
        } else {
            cardio.onSecondTick(
                nowMs,
                false,
                hrm.isConnected(),
                effHr,
                null
            );
            if (mPhase == PHASE_PAUSED) {
                checkPausedInactivityTimeout(nowMs);
            }
        }

        refreshSolarIfNeeded();

        mDisplayTickCount += 1;
        var dispMode = DisplayPowerGuard.currentSystemDisplayMode();
        var prevDispMode = mPower.lastDisplayMode();
        if (mPhase == PHASE_LOBBY) {
            if (prevDispMode != DISPLAY_HIGH_POWER && dispMode == DISPLAY_HIGH_POWER) {
                mPower.noteRealUserInteraction(nowMs, false);
            }
            if (checkLobbyIdleSleep(nowMs, dispMode)) {
                mPower.setLastDisplayMode(dispMode);
                return;
            }
        }
        var curHrmState = hrm.state();
        var hrmChanged = (curHrmState != mLastHrmState);
        var shouldDraw = mAppActive && shouldRequestDisplayUpdate(dispMode, mDisplayTickCount, prevDispMode, hrmChanged);
        mPower.setLastDisplayMode(dispMode);
        mLastHrmState = curHrmState;

        if (shouldDraw) {
            WatchUi.requestUpdate();
        }
    }

    private function readRawDailySteps() as Number? {
        try {
            var ami = ActivityMonitor.getInfo();
            if (ami != null && ami.steps != null) {
                return ami.steps;
            }
        } catch (e) {
        }
        return null;
    }

    private function refreshSolarIfNeeded() as Void {
        var nowSec = Time.now().value();
        var minKey = (nowSec / 60).toNumber();
        if (minKey == mSolarMinuteKey && mSolarCache != null) {
            return;
        }

        if ((mLatDeg == null || mLonDeg == null)
            && (mLastWxCheckSec < 0 || (nowSec - mLastWxCheckSec) >= 60)) {
            mLastWxCheckSec = nowSec;
            try {
                if (Toybox has :Weather) {
                    var wx = Weather.getCurrentConditions();
                    if (wx != null && wx.observationLocationPosition != null) {
                        var wdeg = wx.observationLocationPosition.toDegrees();
                        if (wdeg.size() >= 2 && SolarHelper.validDeg(wdeg[0], wdeg[1])) {
                            mLatDeg = wdeg[0].toFloat();
                            mLonDeg = wdeg[1].toFloat();
                        }
                    }
                }
            } catch (e) {
            }
        }

        if (mLatDeg != null && mLonDeg != null) {
            var tzSec = System.getClockTime().timeZoneOffset;
            mSolarCache = SolarHelper.compute(nowSec, mLatDeg, mLonDeg, tzSec);
            mSolarMinuteKey = minKey;
        }
    }

    // --- Sport Mode & Navigation ---

    public function mode() as Number {
        return mMode;
    }

    public function modeName() as String {
        return (mMode == MODE_HIKE) ? "HIKE" : "WALK";
    }

    public function toggleMode() as Void {
        if (mPhase != PHASE_LOBBY) {
            return;
        }
        setMode((mMode == MODE_WALK) ? MODE_HIKE : MODE_WALK);
    }

    public function setMode(newMode as Number) as Void {
        if (mPhase != PHASE_LOBBY) {
            return;
        }
        var target = (newMode == MODE_HIKE) ? MODE_HIKE : MODE_WALK;
        var changed = (target != mMode);
        mMode = target;
        mArmWristStartAtMs = null;
        try {
            Application.Storage.setValue("sportMode", mMode);
        } catch (e) {
        }
        if (changed) {
            var maxPages = activePageCount();
            if (mPage >= maxPages) {
                mPage = 0;
            }
            hrm.feedbackTick();
        }
        WatchUi.requestUpdate();
    }

    public function extraPagesEnabled() as Boolean {
        return mExtraPagesEnabled;
    }

    public function toggleExtraPages() as Void {
        mExtraPagesEnabled = !mExtraPagesEnabled;
        try {
            Application.Storage.setValue("extraPages", mExtraPagesEnabled);
        } catch (e) {
        }
        var maxPages = activePageCount();
        if (mPage >= maxPages) {
            mPage = maxPages - 1;
        }
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function activePageCount() as Number {
        if (mExtraPagesEnabled) {
            return PAGE_COUNT;
        }
        return (mMode == MODE_HIKE) ? HIKE_CORE_PAGES : WALK_CORE_PAGES;
    }

    public function phase() as Number {
        return mPhase;
    }

    public function page() as Number {
        return mPage;
    }

    public function setPage(p as Number) as Void {
        var count = activePageCount();
        if (p >= 0 && p < count) {
            mPage = p;
            WatchUi.requestUpdate();
        }
    }

    public function nextPage() as Void {
        var count = activePageCount();
        mPage = (mPage + 1) % count;
        WatchUi.requestUpdate();
    }

    public function prevPage() as Void {
        var count = activePageCount();
        mPage = (mPage + count - 1) % count;
        WatchUi.requestUpdate();
    }

    public function summaryPage() as Number {
        return mSummaryPage;
    }

    public function setSummaryPage(p as Number) as Void {
        if (p >= 0 && p < SUMMARY_PAGE_COUNT) {
            mSummaryPage = p;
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

    public function isWristOverrideArmed() as Boolean {
        return mArmWristStartAtMs != null
            && Fmt.elapsedMs(System.getTimer(), mArmWristStartAtMs) <= 10000;
    }

    public function requestStartFromLobby() as Void {
        if (mPhase != PHASE_LOBBY) {
            return;
        }
        if (!hrm.isConnected() && !isWristOverrideArmed()) {
            mArmWristStartAtMs = System.getTimer();
            try {
                var ds = System.getDeviceSettings();
                if (Toybox has :Attention) {
                    if (ds.vibrateOn && (Attention has :vibrate)) {
                        Attention.vibrate([new Attention.VibeProfile(90, 220)]);
                    }
                    if (ds.tonesOn && (Attention has :playTone)) {
                        Attention.playTone(Attention.TONE_LOUD_BEEP);
                    }
                }
            } catch (e) {
            }
            WatchUi.requestUpdate();
            return;
        }

        mArmWristStartAtMs = null;
        beginRecordingSession();
    }

    private function beginRecordingSession() as Void {
        zones.loadFromProfile();
        zones.reset();
        cardio.setEasyHrFloorBpm(zones.zone1CeilingBpm());
        hrSeries.reset();
        elevSeries.reset();
        strainSeries.reset();
        stepTracker.reset();
        cardio.resetForNewWorkout();
        mActiveSeconds = 0;
        mAvgHrSum = 0;
        mAvgHrCount = 0;
        mMaxHr = 0;
        mLapCount = 0;
        mLastFitSteps = -1;
        mLastFitHrv = -1;
        mPage = PAGE_HR_TREND;
        mPower.onLeavePaused();
        mPower.cancelSavedAutoExit();

        if (!hrm.isConnected()) {
            hrm.markStartedWithoutStrap();
        }

        if (Toybox has :ActivityRecording) {
            try {
                var sport = (mMode == MODE_HIKE) ? Activity.SPORT_HIKING : Activity.SPORT_WALKING;
                var label = (mMode == MODE_HIKE) ? "Hike" : "Walk";
                mSession = ActivityRecording.createSession({
                    :name => label,
                    :sport => sport,
                    :subSport => Activity.SUB_SPORT_GENERIC
                });

                if (mSession != null) {
                    setupFitFields(mSession);
                    mSession.start();
                }
            } catch (eRec) {
                mSession = null;
                mFitStepsField = null;
                mFitHrvField = null;
            }
        }

        var ai = Activity.getActivityInfo();
        var initDist = (ai != null) ? ai.elapsedDistance : null;
        stepTracker.onStartOrResume(readRawDailySteps(), initDist);
        mPhase = PHASE_ACTIVE;
        hrm.setWorkoutPaused(false);
        var nowMs = System.getTimer();
        mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
        syncOnboardOpticalHrState(nowMs);
        syncBeatIntervalListener();

        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([new Attention.VibeProfile(85, 160)]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_START);
                }
            }
        } catch (e) {
        }
        WatchUi.requestUpdate();
    }

    private function setupFitFields(session as ActivityRecording.Session) as Void {
        mFitStepsField = null;
        mFitHrvField = null;
        if (!(Toybox has :FitContributor)) {
            return;
        }
        try {
            mFitStepsField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitStepsLabel) as String,
                FIT_FIELD_STEPS_ID,
                FitContributor.DATA_TYPE_UINT32,
                {
                    :mesgType => FitContributor.MESG_TYPE_SESSION,
                    :units => WatchUi.loadResource(Rez.Strings.FitStepsUnits) as String
                }
            );
        } catch (e) {
            mFitStepsField = null;
        }
        try {
            mFitHrvField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitHrvLabel) as String,
                FIT_FIELD_HRV_ID,
                FitContributor.DATA_TYPE_UINT16,
                {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => WatchUi.loadResource(Rez.Strings.FitHrvUnits) as String
                }
            );
        } catch (e) {
            mFitHrvField = null;
        }
    }

    public function pauseSession() as Void {
        if (mPhase != PHASE_ACTIVE) {
            return;
        }
        if (mSession != null && mSession.isRecording()) {
            mSession.stop();
        }
        stepTracker.onPause();
        cardio.onPause();
        mPhase = PHASE_PAUSED;
        mPower.onEnterPaused(System.getTimer());
        hrm.setWorkoutPaused(true);
        syncBeatIntervalListener();
        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([new Attention.VibeProfile(75, 140)]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_STOP);
                }
            }
        } catch (e) {
        }
        WatchUi.requestUpdate();
    }

    public function resumeSession() as Void {
        if (mPhase != PHASE_PAUSED) {
            return;
        }
        var nowMs = System.getTimer();
        var wasConserved = mPower.arePauseRadiosConserved();
        mPower.onLeavePaused();
        if (wasConserved) {
            mGps.enable(method(:onPositionEvent));
            hrm.startListening();
        }
        if (mSession != null && !mSession.isRecording()) {
            mSession.start();
        }
        var ai = Activity.getActivityInfo();
        stepTracker.onStartOrResume(readRawDailySteps(), (ai != null) ? ai.elapsedDistance : null);
        mPhase = PHASE_ACTIVE;
        hrm.setWorkoutPaused(false);
        mHrSanitizer.armGrace(nowMs, HrSanitizer.DEFAULT_GRACE_MS);
        syncOnboardOpticalHrState(nowMs);
        syncBeatIntervalListener();
        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([new Attention.VibeProfile(85, 140)]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_START);
                }
            }
        } catch (e) {
        }
        WatchUi.requestUpdate();
    }

    public function markLap() as Void {
        if (mPhase != PHASE_ACTIVE || mSession == null) {
            return;
        }
        try {
            mSession.addLap();
            mLapCount += 1;
            mLapBannerAtMs = System.getTimer();
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([new Attention.VibeProfile(80, 150)]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_LAP);
                }
            }
        } catch (e) {
        }
        WatchUi.requestUpdate();
    }

    public function saveSession() as Void {
        var preAi = activityInfo();
        mSavedSummarySteps = stepTracker.stepsOrNull();

        if (mFitStepsField != null && mSavedSummarySteps != null) {
            try {
                mFitStepsField.setData(mSavedSummarySteps as Number);
            } catch (e) {
            }
        }

        // Stop recording first so Garmin's native .FIT session finalizes summary statistics
        // (averageHeartRate, maxHeartRate, trainingEffect, calories, ascent/descent) before snapshot.
        if (mSession != null && mSession.isRecording()) {
            try {
                mSession.stop();
            } catch (e) {
            }
        }

        var stopAi = activityInfo();
        var ai = (stopAi != null) ? stopAi : preAi;

        var rawDist = (stopAi != null && stopAi.elapsedDistance != null)
            ? stopAi.elapsedDistance
            : ((preAi != null) ? preAi.elapsedDistance : null);
        mSavedSummaryDistM = (rawDist != null && (rawDist as Float) >= 0.0f) ? (rawDist as Float) : null;

        var rawTimer = (stopAi != null && stopAi.timerTime != null)
            ? stopAi.timerTime
            : ((preAi != null) ? preAi.timerTime : null);
        mSavedSummaryTimerMs = (rawTimer != null) ? (rawTimer as Number) : (mActiveSeconds * 1000);

        var durSec = (mSavedSummaryTimerMs > 0) ? (mSavedSummaryTimerMs / 1000).toNumber() : mActiveSeconds;
        var rawAvgSpd = (stopAi != null && stopAi.averageSpeed != null)
            ? stopAi.averageSpeed
            : ((preAi != null) ? preAi.averageSpeed : null);
        if (rawAvgSpd != null && (rawAvgSpd as Float) > 0.05f) {
            mSavedSummaryAvgSpd = rawAvgSpd as Float;
        } else if (durSec > 0 && mSavedSummaryDistM != null && (mSavedSummaryDistM as Float) > 0.0f) {
            mSavedSummaryAvgSpd = (mSavedSummaryDistM as Float) / durSec.toFloat();
        } else {
            mSavedSummaryAvgSpd = 0.0f;
        }

        var rawCal = (stopAi != null && stopAi.calories != null)
            ? stopAi.calories
            : ((preAi != null) ? preAi.calories : null);
        mSavedSummaryCalories = (rawCal != null && (rawCal as Number) >= 0) ? (rawCal as Number) : -1;

        var fitAvgHr = (stopAi != null && stopAi.averageHeartRate != null && (stopAi.averageHeartRate as Number) > 0)
            ? stopAi.averageHeartRate
            : ((preAi != null) ? preAi.averageHeartRate : null);
        var fitMaxHr = (stopAi != null && stopAi.maxHeartRate != null && (stopAi.maxHeartRate as Number) > 0)
            ? stopAi.maxHeartRate
            : ((preAi != null) ? preAi.maxHeartRate : null);
        var hrStats = resolveSessionHrStats(fitAvgHr, fitMaxHr, mAvgHrSum, mAvgHrCount, mMaxHr);
        mSavedSummaryAvgHr = hrStats[0];
        mSavedSummaryMaxHr = hrStats[1];

        var rawAsc = (stopAi != null && stopAi.totalAscent != null)
            ? stopAi.totalAscent
            : ((preAi != null) ? preAi.totalAscent : null);
        var rawDesc = (stopAi != null && stopAi.totalDescent != null)
            ? stopAi.totalDescent
            : ((preAi != null) ? preAi.totalDescent : null);
        mSavedSummaryAscentM = (rawAsc != null && (rawAsc as Numeric).toFloat() >= 0.0f)
            ? Fmt.round((rawAsc as Numeric).toFloat())
            : -1;
        mSavedSummaryDescentM = (rawDesc != null && (rawDesc as Numeric).toFloat() >= 0.0f)
            ? Fmt.round((rawDesc as Numeric).toFloat())
            : -1;

        var rawTe = (ai != null && ai.trainingEffect != null)
            ? ai.trainingEffect
            : ((preAi != null) ? preAi.trainingEffect : null);
        mSavedSummaryTe = (rawTe != null) ? (rawTe as Float) : -1.0f;

        if (mSession != null) {
            try {
                var ok = mSession.save();
                if (ok == false) {
                    mSession.discard();
                }
            } catch (e) {
                try { mSession.discard(); } catch (e2) {}
            }
            mSession = null;
        }

        // Re-check post-save native Firstbeat Training Effect and Recovery Time hours
        var postAi = Activity.getActivityInfo();
        if (postAi != null && postAi.trainingEffect != null && (postAi.trainingEffect as Float) > mSavedSummaryTe) {
            mSavedSummaryTe = postAi.trainingEffect as Float;
        }
        mSavedSummaryRecHrs = -1;
        try {
            var ami = ActivityMonitor.getInfo();
            if (ami != null && (ami has :timeToRecovery) && ami.timeToRecovery != null) {
                mSavedSummaryRecHrs = ami.timeToRecovery as Number;
            }
        } catch (e) {
        }

        mFitStepsField = null;
        mFitHrvField = null;
        stepTracker.onPause();
        mPower.onLeavePaused();
        mSummaryPage = SUMMARY_TOTALS;
        mPhase = PHASE_SAVED;
        // Shut down GPS, BLE scanning, ANT+, R-R listener, and 1-Hz timer immediately once saved!
        shutdownRuntimeHardware();
        // Arm 5-minute one-shot Saved AAR auto-exit timer (zero 1 Hz timer burn!)
        mPower.armSavedAutoExit(method(:onSavedAutoExit));
        // Schedule one lightweight non-repeating 2.5s check to catch Firstbeat's asynchronous post-save
        // commit to ActivityMonitor.Info.timeToRecovery without keeping any radios or repeating timers on.
        try {
            mPostSaveTimer.start(method(:onPostSaveSettle), POST_SAVE_SETTLE_DELAY_MS, false);
            mPostSaveTimerRunning = true;
        } catch (eTimer) {
            mPostSaveTimerRunning = false;
        }
        WatchUi.requestUpdate();
    }

    public function onPostSaveSettle() as Void {
        mPostSaveTimerRunning = false;
        if (mPhase != PHASE_SAVED) {
            return;
        }
        try {
            var ami = ActivityMonitor.getInfo();
            if (ami != null && (ami has :timeToRecovery) && ami.timeToRecovery != null) {
                var updatedRec = ami.timeToRecovery as Number;
                if (updatedRec != mSavedSummaryRecHrs) {
                    mSavedSummaryRecHrs = updatedRec;
                    WatchUi.requestUpdate();
                }
            }
        } catch (e) {
        }
    }

    public function discardSession() as Void {
        if (mSession != null) {
            try {
                if (mSession.isRecording()) {
                    mSession.stop();
                }
                mSession.discard();
            } catch (e) {
            }
            mSession = null;
        }
        mFitStepsField = null;
        mFitHrvField = null;
        returnToLobby();
    }

    public function exitSavedApp() as Void {
        stopAppServices();
        System.exit();
    }

    public function returnToLobby() as Void {
        var wasSavedShutdown = !mServicesRunning;
        mPower.cancelSavedAutoExit();
        mPower.onLeavePaused();
        zones.reset();
        hrSeries.reset();
        elevSeries.reset();
        strainSeries.reset();
        stepTracker.reset();
        cardio.reset();
        mHrSanitizer.reset();
        mActiveSeconds = 0;
        mAvgHrSum = 0;
        mAvgHrCount = 0;
        mMaxHr = 0;
        mLapCount = 0;
        mLastFitSteps = -1;
        mLastFitHrv = -1;
        mArmWristStartAtMs = null;
        mLapBannerAtMs = null;
        mSensors.resetSuppressionBlock();
        mPhase = PHASE_LOBBY;
        mPage = PAGE_HR_TREND;
        stopPostSaveTimer();
        hrm.resetForLobby();
        if (wasSavedShutdown) {
            startAppServices();
        } else {
            syncOnboardOpticalHrState(System.getTimer());
            syncBeatIntervalListener();
        }
        WatchUi.requestUpdate();
    }

    // --- Telemetry Getters for Rendering ---

    public function activityInfo() as Activity.Info? {
        return Activity.getActivityInfo();
    }

    // Sanitized live BPM (NEVER returns raw unsanitized Activity.Info.currentHeartRate!).
    public function effectiveHeartRate() as Number? {
        var strap = hrm.strapBpm();
        if (strap != null && (strap as Number) > 0) {
            return strap;
        }
        return mHrSanitizer.freshHr(System.getTimer(), 6000);
    }

    public function systemHeartRate() as Number? {
        return mHrSanitizer.freshHr(System.getTimer(), 6000);
    }

    // Resolves [avgHr, maxHr] strictly favoring Garmin's native .FIT session values whenever
    // non-zero so on-watch summary numbers match Garmin Connect 1-to-1.
    public static function resolveSessionHrStats(
        fitAvgHr as Number?,
        fitMaxHr as Number?,
        fallbackAvgSum as Number,
        fallbackAvgCount as Number,
        fallbackMaxHr as Number
    ) as Array<Number> {
        var avg = 0;
        if (fitAvgHr != null && (fitAvgHr as Number) > 0) {
            avg = fitAvgHr as Number;
        } else if (fallbackAvgCount > 0) {
            avg = Fmt.round(fallbackAvgSum.toFloat() / fallbackAvgCount.toFloat());
        }

        var mx = 0;
        if (fitMaxHr != null && (fitMaxHr as Number) > 0) {
            mx = fitMaxHr as Number;
        } else if (fallbackMaxHr > 0) {
            mx = fallbackMaxHr;
        }
        return [avg, mx] as Array<Number>;
    }

    public function averageHeartRateValue() as Number {
        var ai = activityInfo();
        var fitAvg = (ai != null) ? ai.averageHeartRate : null;
        return resolveSessionHrStats(fitAvg, null, mAvgHrSum, mAvgHrCount, mMaxHr)[0];
    }

    public function maxHeartRateValue() as Number {
        var ai = activityInfo();
        var fitMax = (ai != null) ? ai.maxHeartRate : null;
        return resolveSessionHrStats(null, fitMax, mAvgHrSum, mAvgHrCount, mMaxHr)[1];
    }

    // Strictly returns null ("--") whenever Garmin's Activity.Info.elapsedDistance is null (never fake 0!).
    public function liveDistanceMeters() as Float? {
        var ai = activityInfo();
        if (ai != null && ai.elapsedDistance != null && (ai.elapsedDistance as Float) >= 0.0f) {
            return ai.elapsedDistance as Float;
        }
        return null;
    }

    // Strictly returns null ("--") whenever Garmin's Activity.Info.calories is null (never fake 0!).
    public function liveCaloriesValue() as Number? {
        var ai = activityInfo();
        if (ai != null && ai.calories != null && (ai.calories as Number) >= 0) {
            return ai.calories as Number;
        }
        return null;
    }

    public function gpsQuality() as Position.Quality {
        return mGps.quality();
    }

    public function solarInfo() as Dictionary? {
        return mSolarCache;
    }

    public function isLapBannerActive() as Boolean {
        return mLapBannerAtMs != null
            && Fmt.elapsedMs(System.getTimer(), mLapBannerAtMs) <= 3000;
    }

    public function lapCount() as Number {
        return mLapCount;
    }

    public function activeSeconds() as Number {
        return mActiveSeconds;
    }

    public function savedSummary() as Dictionary {
        return {
            :distM => mSavedSummaryDistM,
            :timerMs => mSavedSummaryTimerMs,
            :avgSpd => mSavedSummaryAvgSpd,
            :steps => mSavedSummarySteps,
            :calories => mSavedSummaryCalories,
            :avgHr => mSavedSummaryAvgHr,
            :maxHr => mSavedSummaryMaxHr,
            :ascentM => mSavedSummaryAscentM,
            :descentM => mSavedSummaryDescentM,
            :te => mSavedSummaryTe,
            :recHrs => mSavedSummaryRecHrs
        };
    }
}
