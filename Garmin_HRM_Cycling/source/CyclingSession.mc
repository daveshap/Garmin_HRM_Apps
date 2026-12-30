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
import Toybox.UserProfile;
import Toybox.WatchUi;
import Toybox.Weather;

// Coordinates Road / Gravel / MTB Cycling ActivityRecording sessions, 1-Hz sampling,
// zero-hijack HRM 600 verification, Biking UserProfile HR zones, rolling 120s Float32 DFA a1 +
// Firstbeat Respiration 2-Layer Stamina Tank, Martin (1998) Virtual Power + Gravity-Fraction Climb
// Durability Ceiling, safe 48s Max-Awake screen hold, and 0 Hz post-save hardware shutdown.
class CyclingSession {
    public static const MODE_ROAD   = 0;
    public static const MODE_GRAVEL = 1;
    public static const MODE_MTB    = 2;
    public static const MODE_COUNT  = 3;

    public static const PHASE_LOBBY  = 0;
    public static const PHASE_ACTIVE = 1;
    public static const PHASE_PAUSED = 2;
    public static const PHASE_SAVED  = 3;

    // Streamlined 5-page cycling suite (zero sprawl!)
    public static const PAGE_HR_TREND    = 0; // Page 1: Giant HR/Zone + Avg HR + Full HR Trend
    public static const PAGE_SPEED_POWER = 1; // Page 2: Giant Speed + Current Power (W) + Distance & Time
    public static const PAGE_ZONES       = 2; // Page 3: Cumulative Biking Zone Minutes (Z5..Z1)
    public static const PAGE_STAMINA     = 3; // Page 4: Unified 2-Layer Stamina Bar (DFA a1 + BR + Durability Cap)
    public static const PAGE_CLIMB_POWER = 4; // Page 5: Elevation + Rising Strain Chart + Ascent & Climb Power
    public static const PAGE_COUNT       = 5;

    public static const SUMMARY_TOTALS = 0; // AAR Page 1/3: Ride Distance, Time & Avg Speed
    public static const SUMMARY_EFFORT = 1; // AAR Page 2/3: Native Firstbeat Aerobic TE + Recovery & Calories
    public static const SUMMARY_CARDIO = 2; // AAR Page 3/3: Recorded HR Curve + Avg/Max HR, Ascent & Durability
    public static const SUMMARY_PAGE_COUNT = 3;

    public static const DISPLAY_HIGH_POWER = 0;
    public static const DISPLAY_LOW_POWER  = 1;
    public static const DISPLAY_OFF        = 2;
    public static const LOW_POWER_REDRAW_PERIOD_SEC = 5;

    public static const ONBOARD_SUPPRESS_WATCHDOG_MS     = 3500;
    public static const ONBOARD_SUPPRESS_PROVE_WINDOW_MS = 10000;
    public static const POST_SAVE_SETTLE_DELAY_MS        = 2500;

    // ENG-022 Backlight safety window: strictly < 60s Garmin BacklightOnTooLongException ceiling
    public static const KEEP_AWAKE_MAX_WINDOW_MS = 48000;
    public static const KEEP_AWAKE_PULSE_MS      = 3000;
    public static const WEATHER_REFRESH_SEC      = 60;
    public static const WEATHER_MAX_AGE_SEC      = 7200;

    private const FIT_FIELD_CLIMB_POWER_ID = 0;
    private const FIT_FIELD_STRAIN_ID      = 1;
    private const FIT_FIELD_HRV_ID         = 2;
    private const FIT_FIELD_DURABILITY_ID  = 3;

    public var hrm as HrmManager;
    public var zones as ZoneTracker;
    public var hrSeries as FullSeriesBuffer;
    public var elevSeries as FullSeriesBuffer;
    public var strainSeries as FullSeriesBuffer;
    public var cardio as CardioRespEngine;
    public var power as CyclingPowerEngine;

    private var mUiTimer as Timer.Timer;
    private var mPostSaveTimer as Timer.Timer;
    private var mAppActive as Boolean = true;
    private var mServicesRunning as Boolean = false;
    private var mUiTimerRunning as Boolean = false;
    private var mPostSaveTimerRunning as Boolean = false;
    private var mPostSaveStep as Number = 0;
    private var mGpsEnabled as Boolean = false;
    private var mSensorsEnabled as Boolean = false;
    private var mOnboardHrSuppressed as Boolean = false;
    private var mOnboardSuppressedAtMs as Number? = null;
    private var mOnboardSuppressionBlocked as Boolean = false;
    private var mHighRateListenerActive as Boolean = false;

    private var mMode as Number = MODE_ROAD;
    private var mCustomBikeKg as Number? = null; // null = use mode default (9 / 11 / 14 kg)
    private var mRiderKg as Float = 78.0f;
    private var mMaxAwakeEnabled as Boolean = false;
    private var mPhase as Number = PHASE_LOBBY;
    private var mPage as Number = PAGE_HR_TREND;
    private var mSummaryPage as Number = SUMMARY_TOTALS;

    private var mDisplayTickCount as Number = 0;
    private var mLastDisplayMode as Number = DISPLAY_HIGH_POWER;
    private var mLastHrmState as Number = HrmManager.STATE_SEARCHING;
    private var mLastUserInteractAtMs as Number? = null;
    private var mLastBacklightPulseAtMs as Number? = null;
    private var mBacklightCooldownBlocked as Boolean = false;
    private var mArmWristStartAtMs as Number? = null;

    private var mSession as ActivityRecording.Session? = null;
    private var mFitPowerField as FitContributor.Field? = null;
    private var mFitStrainField as FitContributor.Field? = null;
    private var mFitHrvField as FitContributor.Field? = null;
    private var mFitDurabilityField as FitContributor.Field? = null;

    // Live GPS, barometer & weather caches
    private var mGpsQuality as Position.Quality = Position.QUALITY_NOT_AVAILABLE;
    private var mPosSpeedMps as Float? = null;
    private var mPosHeadingRad as Float? = null;
    private var mPosAltM as Float? = null;
    private var mLastBaroAltAtMs as Number? = null;
    private var mBaroAltM as Float? = null;
    private var mAmbientPressurePa as Float? = null;
    private var mSensorPowerW as Number? = null;
    private var mSensorCadenceRpm as Number? = null;
    private var mLastSensorPwrAtMs as Number? = null;

    private var mLastWeatherCheckSec as Number = -1;
    private var mWxTempC as Float? = null;
    private var mWxPressurePa as Float? = null;
    private var mWxWindSpeedMps as Float? = null;
    private var mWxWindBearingDeg as Number? = null;

    // Live sanitized HR & workout accumulators
    private var mActiveSeconds as Number = 0;
    private var mPrevElapsedDistM as Float = 0.0f;
    private var mSystemHr as Number? = null;
    private var mLastSystemHrMs as Number? = null;
    private var mLastSanitizeAttemptMs as Number? = null;
    private var mHrJumpGraceUntilMs as Number? = null;
    private var mSysHrUpRejectCount as Number = 0;
    private var mSysHrDownRejectCount as Number = 0;
    private var mPendingDownHr as Number? = null;
    private var mAvgHrSum as Number = 0;
    private var mAvgHrCount as Number = 0;
    private var mMaxHr as Number = 0;
    private var mLastDurabilityWritten as Number = -1;

    // Saved After-Action Summary snapshot (strictly real measured / native Garmin fields)
    private var mSavedDistM as Float? = null;
    private var mSavedSummaryTimerMs as Number = 0;
    private var mSavedAvgSpd as Float = 0.0f;
    private var mSavedCalories as Number = -1;
    private var mSavedAvgHr as Number = 0;
    private var mSavedMaxHr as Number = 0;
    private var mSavedAscentM as Number = -1;
    private var mSavedDescentM as Number = -1;
    private var mSavedTe as Float = -1.0f;
    private var mSavedRecHrs as Number = -1;
    private var mSavedClimbAvgW as Number? = null;
    private var mSavedDurabilityPct as Number = 100;
    private var mSavedHasDurability as Boolean = false;

    public function initialize() {
        hrm = new HrmManager();
        zones = new ZoneTracker(null);
        hrSeries = new FullSeriesBuffer();
        elevSeries = new FullSeriesBuffer();
        strainSeries = new FullSeriesBuffer();
        cardio = new CardioRespEngine();
        power = new CyclingPowerEngine();
        mUiTimer = new Timer.Timer();
        mPostSaveTimer = new Timer.Timer();

        loadPreferences();
        loadProfileWeight();
        syncPowerConfig();
    }

    private function loadPreferences() as Void {
        try {
            var savedMode = Application.Storage.getValue("cycMode");
            if (savedMode instanceof Number && savedMode >= MODE_ROAD && savedMode <= MODE_MTB) {
                mMode = savedMode;
            }
            var savedBikeKg = Application.Storage.getValue("cycBikeKg");
            if (savedBikeKg instanceof Number && savedBikeKg >= 5 && savedBikeKg <= 30) {
                mCustomBikeKg = savedBikeKg;
            }
            var savedAwake = Application.Storage.getValue("cycMaxAwake");
            if (savedAwake instanceof Boolean) {
                mMaxAwakeEnabled = savedAwake as Boolean;
            }
        } catch (e) {
        }
    }

    private function loadProfileWeight() as Void {
        try {
            if (Toybox has :UserProfile) {
                var prof = UserProfile.getProfile();
                if (prof != null && prof.weight != null) {
                    var kg = (prof.weight as Number).toFloat() / 1000.0f;
                    if (kg >= 35.0f && kg <= 180.0f) {
                        mRiderKg = kg;
                    }
                }
            }
        } catch (e) {
        }
    }

    private function syncPowerConfig() as Void {
        power.configure(mMode, mRiderKg, effectiveBikeKg().toFloat());
    }

    public static function teBenefitLabel(teVal as Float) as String {
        if (teVal < 0.0f) { return "UNAVAILABLE"; }
        if (teVal < 1.0f) { return "RECOVERY"; }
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
        if (displayMode == DISPLAY_OFF) {
            return false;
        }
        if (displayMode == DISPLAY_LOW_POWER) {
            if (prevDisplayMode != DISPLAY_LOW_POWER || hrmStateChanged) {
                return true;
            }
            return (tickCounter % LOW_POWER_REDRAW_PERIOD_SEC) == 0;
        }
        return true;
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
        mBacklightCooldownBlocked = false;
        if (mPhase == PHASE_LOBBY) {
            mLobbySleeping = false;
            if (!mServicesRunning) {
                startAppServices();
            }
        } else if (mPhase == PHASE_ACTIVE || mPhase == PHASE_PAUSED) {
            syncOnboardOpticalHrState(nowMs);
            syncBeatIntervalListener();
        }
        WatchUi.requestUpdate();
    }

    public function notifyUserInteraction(nowMs as Number) as Void {
        mLastUserInteractAtMs = nowMs;
        mBacklightCooldownBlocked = false;
        if (mPhase == PHASE_LOBBY && mLobbySleeping) {
            mLobbySleeping = false;
            if (mAppActive && !mServicesRunning) {
                startAppServices();
            }
            WatchUi.requestUpdate();
        }
    }

    private var mLobbySleeping as Boolean = false;
    public static const LOBBY_IDLE_SLEEP_MS = 180000;
    public static const LOBBY_IDLE_AWAKE_SLEEP_MS = 300000;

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

    // --- Hardware Lifecycle ---

    public function startAppServices() as Void {
        if (mPhase == PHASE_SAVED) {
            return;
        }
        mLobbySleeping = false;
        enableCyclingSensors();
        enableSatIqGps();
        hrm.setWorkoutPaused(mPhase == PHASE_PAUSED);
        hrm.startListening();
        var nowMs = System.getTimer();
        mHrJumpGraceUntilMs = nowMs + 5000;
        notifyUserInteraction(nowMs);
        refreshWeatherIfNeeded(true);
        syncBeatIntervalListener();
        if (!mUiTimerRunning) {
            mUiTimer.start(method(:onSecondTimer), 1000, true);
            mUiTimerRunning = true;
        }
        mServicesRunning = true;
    }

    private function shutdownRuntimeHardware() as Void {
        if (mUiTimerRunning) {
            mUiTimer.stop();
            mUiTimerRunning = false;
        }
        stopPostSaveTimer();
        unregisterBeatIntervalListener();
        disableCyclingSensors();
        disableGps();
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
        // Hotkey-exit auto-save guard (ENG-018): save >= 10s rides, discard accidental < 10s starts
        if (mSession != null) {
            try {
                if (mActiveSeconds >= 10) {
                    power.flushSegmentOnSave(mActiveSeconds);
                    writeSessionFitSummaries();
                    if (mSession.isRecording()) {
                        mSession.stop();
                    }
                    mSession.save();
                } else {
                    if (mSession.isRecording()) {
                        mSession.stop();
                    }
                    mSession.discard();
                }
            } catch (e) {
                try {
                    if (mSession != null) { mSession.discard(); }
                } catch (e2) {
                }
            }
            mSession = null;
            clearFitFieldHandles();
        }
        shutdownRuntimeHardware();
    }

    private function clearFitFieldHandles() as Void {
        mFitPowerField = null;
        mFitStrainField = null;
        mFitHrvField = null;
        mFitDurabilityField = null;
    }

    private function enableCyclingSensors() as Void {
        if (mSensorsEnabled) {
            return;
        }
        try {
            Sensor.setEnabledSensors([
                Sensor.SENSOR_HEARTRATE,
                Sensor.SENSOR_BIKECADENCE,
                Sensor.SENSOR_BIKEPOWER,
                Sensor.SENSOR_BIKESPEED
            ] as Array<Sensor.SensorType>);
            Sensor.enableSensorEvents(method(:onSensorEvent));
            mSensorsEnabled = true;
        } catch (e) {
            try {
                Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE] as Array<Sensor.SensorType>);
                Sensor.enableSensorEvents(method(:onSensorEvent));
                mSensorsEnabled = true;
            } catch (e2) {
                mSensorsEnabled = false;
            }
        }
    }

    public function onSensorEvent(info as Sensor.Info) as Void {
        var nowMs = System.getTimer();
        if (info.heartRate != null && (info.heartRate as Number) > 0) {
            acceptSanitizedSystemHr(info.heartRate as Number, nowMs);
        }
        if (info.altitude != null) {
            mBaroAltM = (info.altitude as Numeric).toFloat();
            mLastBaroAltAtMs = nowMs;
        }
        if (info.pressure != null) {
            mAmbientPressurePa = (info.pressure as Numeric).toFloat();
        }
        if (info.power != null && (info.power as Number) >= 0) {
            mSensorPowerW = info.power as Number;
            mLastSensorPwrAtMs = nowMs;
        }
        if (info.cadence != null && (info.cadence as Number) >= 0) {
            mSensorCadenceRpm = info.cadence as Number;
        }
    }

    private function disableCyclingSensors() as Void {
        try {
            Sensor.enableSensorEvents(null);
        } catch (eEv) {
        }
        if ((Sensor has :enableSensorType) && (Sensor has :SENSOR_ONBOARD_HEARTRATE)) {
            try {
                Sensor.enableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
            } catch (eOhr) {
            }
        }
        if (Sensor has :disableSensorType) {
            try { Sensor.disableSensorType(Sensor.SENSOR_HEARTRATE); } catch (eD1) {}
            try { Sensor.disableSensorType(Sensor.SENSOR_BIKECADENCE); } catch (eD2) {}
            try { Sensor.disableSensorType(Sensor.SENSOR_BIKEPOWER); } catch (eD3) {}
            try { Sensor.disableSensorType(Sensor.SENSOR_BIKESPEED); } catch (eD4) {}
        }
        try {
            Sensor.setEnabledSensors([] as Array<Sensor.SensorType>);
        } catch (e2) {
        }
        mSensorsEnabled = false;
        mOnboardHrSuppressed = false;
        mOnboardSuppressedAtMs = null;
        mSysHrUpRejectCount = 0;
        mSysHrDownRejectCount = 0;
        mPendingDownHr = null;
    }

    public function syncOnboardOpticalHrState(nowMs as Number) as Void {
        if (!mServicesRunning || !mSensorsEnabled) {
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

        if (strapConnected) {
            if (!mOnboardHrSuppressed && !mOnboardSuppressionBlocked) {
                try {
                    Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE);
                    var disabled = Sensor.disableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
                    if (disabled == true) {
                        mOnboardHrSuppressed = true;
                        mOnboardSuppressedAtMs = nowMs;
                    }
                } catch (e) {
                }
            }
        } else if (!reconnecting && mOnboardHrSuppressed) {
            restoreOnboardOpticalHr();
        }
    }

    private function restoreOnboardOpticalHr() as Void {
        try {
            Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE);
            Sensor.enableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
        } catch (e) {
        }
        mOnboardHrSuppressed = false;
        mOnboardSuppressedAtMs = null;
    }

    private function enableSatIqGps() as Void {
        if (mGpsEnabled) {
            return;
        }
        try {
            if (Position has :CONFIGURATION_SAT_IQ) {
                Position.enableLocationEvents(
                    {
                        :acquisitionType => Position.LOCATION_CONTINUOUS,
                        :configuration => Position.CONFIGURATION_SAT_IQ
                    },
                    method(:onPositionEvent)
                );
            } else {
                Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, method(:onPositionEvent));
            }
            mGpsEnabled = true;
        } catch (e) {
            try {
                Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, method(:onPositionEvent));
                mGpsEnabled = true;
            } catch (e2) {
                mGpsEnabled = false;
            }
        }
    }

    private function disableGps() as Void {
        try {
            Position.enableLocationEvents(Position.LOCATION_DISABLE, null);
        } catch (e) {
        }
        mGpsEnabled = false;
        mGpsQuality = Position.QUALITY_NOT_AVAILABLE;
    }

    public function onPositionEvent(info as Position.Info) as Void {
        mGpsQuality = info.accuracy;
        if (info.speed != null && (info.speed as Float) >= 0.0f) {
            mPosSpeedMps = info.speed as Float;
        }
        if (info.heading != null) {
            mPosHeadingRad = info.heading as Float;
        }
        if (info.altitude != null) {
            mPosAltM = info.altitude as Float;
        }
    }

    private function syncBeatIntervalListener() as Void {
        var shouldRun = mAppActive && mServicesRunning && (mPhase == PHASE_ACTIVE) && hrm.isConnected();
        if (shouldRun && !mHighRateListenerActive) {
            registerBeatIntervalListener();
        } else if (!shouldRun && mHighRateListenerActive) {
            unregisterBeatIntervalListener();
        }
    }

    private function registerBeatIntervalListener() as Void {
        if (mHighRateListenerActive || !(Sensor has :registerSensorDataListener)) {
            return;
        }
        try {
            Sensor.registerSensorDataListener(method(:onSensorData), {
                :period => 1,
                :heartBeatIntervals => {:enabled => true}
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

    public function onSensorData(sensorData as Sensor.SensorData) as Void {
        if (!mAppActive || mPhase != PHASE_ACTIVE || !hrm.isConnected()) {
            return;
        }
        if (sensorData has :heartRateData && sensorData.heartRateData != null) {
            var hrData = sensorData.heartRateData;
            if (hrData has :heartBeatIntervals && hrData.heartBeatIntervals != null) {
                var rr = hrData.heartBeatIntervals as Array<Number>;
                if (rr.size() > 0) {
                    cardio.onSystemRrIntervals(rr, true, System.getTimer());
                }
            }
        }
    }

    // --- HR Sanitizer (ENG-008) ---

    public function setSystemHrSampleForTest(hr as Number?, sampleAtMs as Number?) as Void {
        mSystemHr = hr;
        mLastSystemHrMs = sampleAtMs;
        mLastSanitizeAttemptMs = sampleAtMs;
        mSysHrUpRejectCount = 0;
        mSysHrDownRejectCount = 0;
        mPendingDownHr = null;
    }

    public function acceptSanitizedSystemHr(rawHr as Number, nowMs as Number) as Boolean {
        if (rawHr < 28 || rawHr > 230) {
            return false;
        }
        var inGrace = (mHrJumpGraceUntilMs != null)
            && (Fmt.elapsedMs(mHrJumpGraceUntilMs as Number, nowMs) > 0)
            && (Fmt.elapsedMs(mHrJumpGraceUntilMs as Number, nowMs) <= 6000);
        var freshPrev = (mSystemHr != null && mLastSystemHrMs != null && Fmt.elapsedMs(nowMs, mLastSystemHrMs) <= 4000);
        var isNewTick = (mLastSanitizeAttemptMs == null || Fmt.elapsedMs(nowMs, mLastSanitizeAttemptMs) >= 700);

        if (!inGrace && freshPrev) {
            var prev = mSystemHr as Number;
            if (rawHr > prev + 22 && (rawHr.toFloat() > prev.toFloat() * 1.32f)) {
                if (isNewTick) {
                    mSysHrUpRejectCount += 1;
                    mLastSanitizeAttemptMs = nowMs;
                }
                if (mSysHrUpRejectCount < 4) {
                    return false;
                }
            } else if (rawHr < prev - 25 && (rawHr.toFloat() < prev.toFloat() * 0.72f)) {
                if (isNewTick) {
                    if (mPendingDownHr != null && (rawHr - (mPendingDownHr as Number)).abs() <= 12) {
                        mSysHrDownRejectCount += 1;
                    } else {
                        mSysHrDownRejectCount = 1;
                    }
                    mPendingDownHr = rawHr;
                    mLastSanitizeAttemptMs = nowMs;
                }
                if (mSysHrDownRejectCount < 2) {
                    return false;
                }
            }
        }

        mSysHrUpRejectCount = 0;
        mSysHrDownRejectCount = 0;
        mPendingDownHr = null;
        mLastSanitizeAttemptMs = nowMs;
        mSystemHr = rawHr;
        mLastSystemHrMs = nowMs;
        return true;
    }

    private function sampleFreshSystemHeartRate(nowMs as Number) as Number? {
        var ai = Activity.getActivityInfo();
        if (ai != null && ai.currentHeartRate != null && (ai.currentHeartRate as Number) > 0) {
            acceptSanitizedSystemHr(ai.currentHeartRate as Number, nowMs);
        } else {
            try {
                var si = Sensor.getInfo();
                if (si != null && si.heartRate != null && (si.heartRate as Number) > 0) {
                    acceptSanitizedSystemHr(si.heartRate as Number, nowMs);
                }
            } catch (e) {
            }
        }

        if (mSystemHr != null && mLastSystemHrMs != null && Fmt.elapsedMs(nowMs, mLastSystemHrMs) <= 2200) {
            return mSystemHr;
        }
        return null;
    }

    private function readNativeRespirationBrpm() as Number? {
        try {
            var ami = ActivityMonitor.getInfo();
            if (ami != null && (ami has :respirationRate) && ami.respirationRate != null) {
                var br = ami.respirationRate as Number;
                if (br >= 4 && br <= 80) {
                    return br;
                }
            }
        } catch (e) {
        }
        return null;
    }

    private function refreshWeatherIfNeeded(force as Boolean) as Void {
        var nowSec = Time.now().value();
        if (!force && mLastWeatherCheckSec >= 0 && (nowSec - mLastWeatherCheckSec) < WEATHER_REFRESH_SEC) {
            return;
        }
        mLastWeatherCheckSec = nowSec;
        try {
            if (!(Toybox has :Weather)) {
                return;
            }
            var wx = Weather.getCurrentConditions();
            if (wx == null) {
                return;
            }
            // Reject stale weather caches (> 2 hours old) so old wind vectors never skew physics
            if (wx.observationTime != null) {
                var ageSec = nowSec - (wx.observationTime as Time.Moment).value();
                if (ageSec < -600 || ageSec > WEATHER_MAX_AGE_SEC) {
                    mWxWindSpeedMps = null;
                    mWxWindBearingDeg = null;
                    mWxTempC = null;
                    mWxPressurePa = null;
                    return;
                }
            }
            mWxTempC = (wx.temperature != null) ? (wx.temperature as Numeric).toFloat() : null;
            mWxPressurePa = (wx has :pressure && wx.pressure != null) ? (wx.pressure as Float) : null;
            mWxWindSpeedMps = (wx.windSpeed != null) ? (wx.windSpeed as Float) : null;
            mWxWindBearingDeg = (wx.windBearing != null) ? (wx.windBearing as Number) : null;
        } catch (e) {
        }
    }

    // Safe backlight hold (ENG-022): extends raised-wrist / handlebar viewing up to 48s without
    // EVER triggering BacklightOnTooLongException (>= 60s) or waking an arm-down DISPLAY_OFF watch!
    private function pulseBacklightSafe(nowMs as Number, dispMode as Number) as Void {
        if (!mMaxAwakeEnabled || !mAppActive || mPhase != PHASE_ACTIVE) {
            return;
        }
        if (dispMode != DISPLAY_HIGH_POWER) {
            // Reset cooldown once the display naturally enters LOW_POWER or OFF
            mBacklightCooldownBlocked = false;
            return;
        }
        if (mBacklightCooldownBlocked || mLastUserInteractAtMs == null) {
            return;
        }
        if (Fmt.elapsedMs(nowMs, mLastUserInteractAtMs) >= KEEP_AWAKE_MAX_WINDOW_MS) {
            mBacklightCooldownBlocked = true;
            return;
        }
        if (mLastBacklightPulseAtMs != null && Fmt.elapsedMs(nowMs, mLastBacklightPulseAtMs) < KEEP_AWAKE_PULSE_MS) {
            return;
        }
        try {
            if (Toybox has :Attention && (Attention has :backlight)) {
                Attention.backlight(true);
                mLastBacklightPulseAtMs = nowMs;
            }
        } catch (e) {
            mBacklightCooldownBlocked = true;
        }
    }

    // --- 1-Hz Core Loop ---

    public function onSecondTimer() as Void {
        if (mPhase == PHASE_SAVED) {
            return;
        }
        var nowMs = System.getTimer();

        // Poll fresh GPS accuracy so tunnel/canopy drops appear honestly
        try {
            var pi = Position.getInfo();
            if (pi != null) {
                mGpsQuality = pi.accuracy;
                if (pi.speed != null && (pi.speed as Float) >= 0.0f) {
                    mPosSpeedMps = pi.speed as Float;
                }
                if (pi.heading != null) {
                    mPosHeadingRad = pi.heading as Float;
                }
                if (pi.altitude != null) {
                    mPosAltM = pi.altitude as Float;
                }
            }
        } catch (e) {
        }

        var freshSysHr = sampleFreshSystemHeartRate(nowMs);
        hrm.onSecondTickWithHr(nowMs, mPhase == PHASE_ACTIVE, freshSysHr);
        if (hrm.consumeBeatListenerRefreshNeeded()) {
            mHrJumpGraceUntilMs = nowMs + 5000;
            unregisterBeatIntervalListener();
            mOnboardHrSuppressed = false;
            mOnboardSuppressedAtMs = null;
        }
        syncOnboardOpticalHrState(nowMs);
        syncBeatIntervalListener();
        refreshWeatherIfNeeded(false);

        var ai = Activity.getActivityInfo();
        var effHr = effectiveHeartRate();

        // Barometer altitude primary; GPS altitude ONLY if barometer stale > 5000 ms (ENG-013)
        if (ai != null && ai.altitude != null) {
            mBaroAltM = (ai.altitude as Numeric).toFloat();
            mLastBaroAltAtMs = nowMs;
        }
        if (ai != null && (ai has :ambientPressure) && ai.ambientPressure != null) {
            mAmbientPressurePa = (ai.ambientPressure as Numeric).toFloat();
        }
        var altM = (mBaroAltM != null && mLastBaroAltAtMs != null && Fmt.elapsedMs(nowMs, mLastBaroAltAtMs) <= 5000)
            ? mBaroAltM
            : mPosAltM;

        var curSpdMps = (ai != null && ai.currentSpeed != null && (ai.currentSpeed as Float) >= 0.0f)
            ? (ai.currentSpeed as Float)
            : mPosSpeedMps;
        var curDistM = (ai != null && ai.elapsedDistance != null) ? (ai.elapsedDistance as Float) : null;
        var trackRad = (ai != null && (ai has :track) && ai.track != null)
            ? (ai.track as Float)
            : mPosHeadingRad;

        var hwPowerW = (ai != null && ai.currentPower != null && (ai.currentPower as Number) >= 0)
            ? (ai.currentPower as Number)
            : ((mSensorPowerW != null && mLastSensorPwrAtMs != null && Fmt.elapsedMs(nowMs, mLastSensorPwrAtMs) <= 3000)
                ? mSensorPowerW
                : null);
        var hwCadenceRpm = (ai != null && ai.currentCadence != null && (ai.currentCadence as Number) >= 0)
            ? (ai.currentCadence as Number)
            : mSensorCadenceRpm;

        var strapOk = hrm.isConnected();
        var sysBr = strapOk ? readNativeRespirationBrpm() : null;

        if (mPhase == PHASE_ACTIVE) {
            mActiveSeconds += 1;

            var deltaDistM = 0.0f;
            if (curDistM != null) {
                var cd = curDistM as Float;
                if (cd > mPrevElapsedDistM) {
                    deltaDistM = cd - mPrevElapsedDistM;
                }
                mPrevElapsedDistM = cd;
            }

            zones.recordTick(effHr, 1, deltaDistM);
            hrSeries.pushSecond(effHr);
            elevSeries.pushSecond((altM != null) ? Fmt.round(altM as Float) : null);

            cardio.onSecondTick(
                nowMs,
                true,
                strapOk,
                effHr,
                sysBr,
                hwCadenceRpm,
                power.gradePct(),
                curSpdMps
            );
            var stPct = cardio.strainPct();
            strainSeries.pushSecond(stPct);

            power.onSecondTick(
                nowMs,
                mActiveSeconds,
                true,
                curSpdMps,
                curDistM,
                altM,
                trackRad,
                mAmbientPressurePa,
                mWxPressurePa,
                mWxTempC,
                mWxWindSpeedMps,
                mWxWindBearingDeg,
                hwPowerW,
                hwCadenceRpm,
                strapOk,
                effHr,
                cardio.breathingRateBrpm()
            );

            if (effHr != null && (effHr as Number) > 0) {
                mAvgHrSum += (effHr as Number);
                mAvgHrCount += 1;
                if ((effHr as Number) > mMaxHr) {
                    mMaxHr = effHr as Number;
                }
            }

            writeRecordFitFields(stPct);
        } else {
            cardio.onSecondTick(
                nowMs,
                false,
                strapOk,
                effHr,
                null,
                hwCadenceRpm,
                null,
                curSpdMps
            );
            power.onSecondTick(
                nowMs,
                mActiveSeconds,
                false,
                curSpdMps,
                curDistM,
                altM,
                trackRad,
                mAmbientPressurePa,
                mWxPressurePa,
                mWxTempC,
                mWxWindSpeedMps,
                mWxWindBearingDeg,
                hwPowerW,
                hwCadenceRpm,
                strapOk,
                effHr,
                null
            );
        }

        mDisplayTickCount += 1;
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
        pulseBacklightSafe(nowMs, dispMode);
        var curHrmState = hrm.state();
        var hrmChanged = (curHrmState != mLastHrmState);
        var shouldDraw = mAppActive && shouldRequestDisplayUpdate(dispMode, mDisplayTickCount, mLastDisplayMode, hrmChanged);
        mLastDisplayMode = dispMode;
        mLastHrmState = curHrmState;

        if (shouldDraw) {
            WatchUi.requestUpdate();
        }
    }

    private function writeRecordFitFields(strainPct as Number?) as Void {
        if (mFitPowerField != null) {
            try {
                // Only write authoritative climb-locked or hardware power; 0 otherwise (zero wind noise in .FIT)
                var cw = power.climbLockedWatts();
                mFitPowerField.setData((cw != null && (cw as Number) > 0) ? (cw as Number) : 0);
            } catch (e) {
            }
        }
        if (mFitStrainField != null && strainPct != null) {
            try {
                mFitStrainField.setData(strainPct as Number);
            } catch (e) {
            }
        }
        if (mFitHrvField != null) {
            var liveHrv = cardio.hrvRmssd();
            if (liveHrv != null) {
                try {
                    mFitHrvField.setData(liveHrv as Number);
                } catch (e) {
                }
            }
        }
        var dur = power.durabilityCeilingPct();
        if (mFitDurabilityField != null && dur != mLastDurabilityWritten) {
            try {
                mFitDurabilityField.setData(dur);
                mLastDurabilityWritten = dur;
            } catch (e) {
            }
        }
    }

    private function writeSessionFitSummaries() as Void {
        if (mFitDurabilityField != null) {
            try {
                mFitDurabilityField.setData(power.durabilityCeilingPct());
            } catch (e) {
            }
        }
    }

    // --- Modes, Options & Navigation ---

    public function mode() as Number {
        return mMode;
    }

    public function modeName() as String {
        if (mMode == MODE_GRAVEL) { return "GRAVEL"; }
        if (mMode == MODE_MTB) { return "MTB"; }
        return "ROAD";
    }

    public function fitSessionName() as String {
        // Strictly <= 15 characters (ENG-028)
        if (mMode == MODE_GRAVEL) { return "Gravel Ride"; }
        if (mMode == MODE_MTB) { return "Mountain Bike"; }
        return "Road Cycling";
    }

    public function fitSubSport() as Activity.SubSport {
        if (mMode == MODE_GRAVEL) { return Activity.SUB_SPORT_GRAVEL_CYCLING; }
        if (mMode == MODE_MTB) { return Activity.SUB_SPORT_MOUNTAIN; }
        return Activity.SUB_SPORT_ROAD;
    }

    public function stepMode(delta as Number) as Void {
        if (mPhase != PHASE_LOBBY) {
            return;
        }
        var next = (mMode + delta) % MODE_COUNT;
        if (next < 0) { next += MODE_COUNT; }
        setMode(next);
    }

    public function setMode(newMode as Number) as Void {
        if (mPhase != PHASE_LOBBY) {
            return;
        }
        var clamped = (newMode >= MODE_ROAD && newMode <= MODE_MTB) ? newMode : MODE_ROAD;
        var changed = (clamped != mMode);
        mMode = clamped;
        mArmWristStartAtMs = null;
        syncPowerConfig();
        try {
            Application.Storage.setValue("cycMode", mMode);
        } catch (e) {
        }
        if (changed) {
            hrm.feedbackTick();
        }
        WatchUi.requestUpdate();
    }

    public function effectiveBikeKg() as Number {
        if (mCustomBikeKg != null) {
            return mCustomBikeKg as Number;
        }
        return CyclingPowerEngine.defaultBikeKgForMode(mMode);
    }

    public function adjustBikeKg(delta as Number) as Void {
        var next = effectiveBikeKg() + delta;
        if (next < 6) { next = 6; }
        if (next > 22) { next = 22; }
        mCustomBikeKg = next;
        syncPowerConfig();
        try {
            Application.Storage.setValue("cycBikeKg", next);
        } catch (e) {
        }
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function resetBikeKgToModeDefault() as Void {
        mCustomBikeKg = null;
        syncPowerConfig();
        try {
            Application.Storage.deleteValue("cycBikeKg");
        } catch (e) {
        }
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function maxAwakeEnabled() as Boolean {
        return mMaxAwakeEnabled;
    }

    public function toggleMaxAwake() as Void {
        mMaxAwakeEnabled = !mMaxAwakeEnabled;
        mBacklightCooldownBlocked = false;
        try {
            Application.Storage.setValue("cycMaxAwake", mMaxAwakeEnabled);
        } catch (e) {
        }
        hrm.feedbackTick();
        WatchUi.requestUpdate();
    }

    public function phase() as Number { return mPhase; }
    public function page() as Number { return mPage; }
    public function summaryPage() as Number { return mSummaryPage; }

    public function setPage(p as Number) as Void {
        if (p >= 0 && p < PAGE_COUNT) {
            mPage = p;
            WatchUi.requestUpdate();
        }
    }

    public function nextPage() as Void {
        mPage = (mPage + 1) % PAGE_COUNT;
        WatchUi.requestUpdate();
    }

    public function prevPage() as Void {
        mPage = (mPage + PAGE_COUNT - 1) % PAGE_COUNT;
        WatchUi.requestUpdate();
    }

    public function jumpToHomePage() as Void {
        if (mPage != PAGE_HR_TREND) {
            mPage = PAGE_HR_TREND;
            hrm.feedbackTick();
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

    // --- Start / Pause / Resume / Save / Discard ---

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
        loadProfileWeight();
        syncPowerConfig();
        hrSeries.reset();
        elevSeries.reset();
        strainSeries.reset();
        cardio.resetForNewWorkout();
        power.reset();
        mActiveSeconds = 0;
        mPrevElapsedDistM = 0.0f;
        mAvgHrSum = 0;
        mAvgHrCount = 0;
        mMaxHr = 0;
        mLastDurabilityWritten = -1;
        mPage = PAGE_HR_TREND;

        if (!hrm.isConnected()) {
            hrm.markStartedWithoutStrap();
        }

        if (Toybox has :ActivityRecording) {
            mSession = ActivityRecording.createSession({
                :name => fitSessionName(),
                :sport => Activity.SPORT_CYCLING,
                :subSport => fitSubSport()
            });
            if (mSession != null) {
                setupFitFields(mSession);
                mSession.start();
            }
        }

        mPhase = PHASE_ACTIVE;
        hrm.setWorkoutPaused(false);
        var nowMs = System.getTimer();
        mHrJumpGraceUntilMs = nowMs + 5000;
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
        clearFitFieldHandles();
        if (!(Toybox has :FitContributor)) {
            return;
        }
        try {
            mFitPowerField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitClimbPowerLabel) as String,
                FIT_FIELD_CLIMB_POWER_ID,
                FitContributor.DATA_TYPE_UINT16,
                {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => WatchUi.loadResource(Rez.Strings.FitPowerUnits) as String
                }
            );
        } catch (e) {
            mFitPowerField = null;
        }
        try {
            mFitStrainField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitStrainLabel) as String,
                FIT_FIELD_STRAIN_ID,
                FitContributor.DATA_TYPE_UINT8,
                {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => WatchUi.loadResource(Rez.Strings.FitPctUnits) as String
                }
            );
        } catch (e) {
            mFitStrainField = null;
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
        try {
            mFitDurabilityField = session.createField(
                WatchUi.loadResource(Rez.Strings.FitDurabilityLabel) as String,
                FIT_FIELD_DURABILITY_ID,
                FitContributor.DATA_TYPE_UINT8,
                {
                    :mesgType => FitContributor.MESG_TYPE_SESSION,
                    :units => WatchUi.loadResource(Rez.Strings.FitPctUnits) as String
                }
            );
        } catch (e) {
            mFitDurabilityField = null;
        }
    }

    public function pauseSession() as Void {
        if (mPhase != PHASE_ACTIVE) {
            return;
        }
        if (mSession != null && mSession.isRecording()) {
            mSession.stop();
        }
        cardio.onPause();
        power.onPause();
        mPhase = PHASE_PAUSED;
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
        if (mSession != null && !mSession.isRecording()) {
            mSession.start();
        }
        mPhase = PHASE_ACTIVE;
        hrm.setWorkoutPaused(false);
        var nowMs = System.getTimer();
        mHrJumpGraceUntilMs = nowMs + 5000;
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

    public static function resolveSessionHrStats(
        fitAvgHr as Number?,
        fitMaxHr as Number?,
        accSum as Number,
        accCount as Number,
        accMax as Number
    ) as Array<Number> {
        var outAvg = (fitAvgHr != null && (fitAvgHr as Number) > 0)
            ? (fitAvgHr as Number)
            : ((accCount > 0) ? Fmt.round(accSum.toFloat() / accCount.toFloat()) : 0);
        var outMax = (fitMaxHr != null && (fitMaxHr as Number) > 0)
            ? (fitMaxHr as Number)
            : accMax;
        if (outMax > 0 && outAvg > outMax) {
            outAvg = outMax;
        }
        return [outAvg, outMax] as Array<Number>;
    }

    public function saveSession() as Void {
        var preAi = activityInfo();

        // Mandatory ENG-018 Save Order: flush -> writeSessionFitSummaries -> stop -> snapshot -> save
        power.flushSegmentOnSave(mActiveSeconds);
        writeSessionFitSummaries();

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
        mSavedDistM = (rawDist != null && (rawDist as Float) >= 0.0f) ? (rawDist as Float) : null;

        var rawTimer = (stopAi != null && stopAi.timerTime != null)
            ? stopAi.timerTime
            : ((preAi != null) ? preAi.timerTime : null);
        mSavedSummaryTimerMs = (rawTimer != null) ? (rawTimer as Number) : (mActiveSeconds * 1000);

        var durSec = (mSavedSummaryTimerMs > 0) ? (mSavedSummaryTimerMs / 1000).toNumber() : mActiveSeconds;
        var rawAvgSpd = (stopAi != null && stopAi.averageSpeed != null)
            ? stopAi.averageSpeed
            : ((preAi != null) ? preAi.averageSpeed : null);
        if (rawAvgSpd != null && (rawAvgSpd as Float) > 0.05f) {
            mSavedAvgSpd = rawAvgSpd as Float;
        } else if (durSec > 0 && mSavedDistM != null && (mSavedDistM as Float) > 0.0f) {
            mSavedAvgSpd = (mSavedDistM as Float) / durSec.toFloat();
        } else {
            mSavedAvgSpd = 0.0f;
        }

        var rawCal = (stopAi != null && stopAi.calories != null)
            ? stopAi.calories
            : ((preAi != null) ? preAi.calories : null);
        mSavedCalories = (rawCal != null && (rawCal as Number) >= 0) ? (rawCal as Number) : -1;

        var fitAvgHr = (stopAi != null && stopAi.averageHeartRate != null && (stopAi.averageHeartRate as Number) > 0)
            ? stopAi.averageHeartRate
            : ((preAi != null) ? preAi.averageHeartRate : null);
        var fitMaxHr = (stopAi != null && stopAi.maxHeartRate != null && (stopAi.maxHeartRate as Number) > 0)
            ? stopAi.maxHeartRate
            : ((preAi != null) ? preAi.maxHeartRate : null);
        var hrStats = resolveSessionHrStats(fitAvgHr, fitMaxHr, mAvgHrSum, mAvgHrCount, mMaxHr);
        mSavedAvgHr = hrStats[0];
        mSavedMaxHr = hrStats[1];

        var rawAsc = (stopAi != null && stopAi.totalAscent != null)
            ? stopAi.totalAscent
            : ((preAi != null) ? preAi.totalAscent : null);
        var rawDesc = (stopAi != null && stopAi.totalDescent != null)
            ? stopAi.totalDescent
            : ((preAi != null) ? preAi.totalDescent : null);
        mSavedAscentM = (rawAsc != null && (rawAsc as Numeric).toFloat() >= 0.0f)
            ? Fmt.round((rawAsc as Numeric).toFloat())
            : -1;
        mSavedDescentM = (rawDesc != null && (rawDesc as Numeric).toFloat() >= 0.0f)
            ? Fmt.round((rawDesc as Numeric).toFloat())
            : -1;

        var rawTe = (ai != null && ai.trainingEffect != null)
            ? ai.trainingEffect
            : ((preAi != null) ? preAi.trainingEffect : null);
        mSavedTe = (rawTe != null) ? (rawTe as Float) : -1.0f;

        mSavedClimbAvgW = power.climbAvgWatts();
        mSavedDurabilityPct = power.durabilityCeilingPct();
        mSavedHasDurability = power.hasDurabilityBaseline();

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
        clearFitFieldHandles();

        // Immediate post-save read of Firstbeat Training Effect & Recovery Time
        refreshPostSaveNativeFields();

        mPhase = PHASE_SAVED;
        mSummaryPage = SUMMARY_TOTALS;
        shutdownRuntimeHardware();

        // Multi-step 2.5s / 5.0s / 8.0s settle poll (radios stay 100% OFF!)
        mPostSaveStep = 0;
        scheduleNextPostSaveSettle();

        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([
                        new Attention.VibeProfile(80, 120),
                        new Attention.VibeProfile(0, 70),
                        new Attention.VibeProfile(100, 180)
                    ]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_SUCCESS);
                }
            }
        } catch (e) {
        }
        WatchUi.requestUpdate();
    }

    private function refreshPostSaveNativeFields() as Void {
        try {
            var postAi = Activity.getActivityInfo();
            if (postAi != null && postAi.trainingEffect != null && (postAi.trainingEffect as Float) > mSavedTe) {
                mSavedTe = postAi.trainingEffect as Float;
            }
        } catch (e) {
        }
        try {
            var ami = ActivityMonitor.getInfo();
            if (ami != null && (ami has :timeToRecovery) && ami.timeToRecovery != null) {
                mSavedRecHrs = ami.timeToRecovery as Number;
            }
        } catch (e) {
        }
    }

    private function scheduleNextPostSaveSettle() as Void {
        if (mPhase != PHASE_SAVED) {
            return;
        }
        var delayMs = (mPostSaveStep == 0) ? 2500 : ((mPostSaveStep == 1) ? 2500 : 3000);
        try {
            mPostSaveTimer.start(method(:onPostSaveSettleTimer), delayMs, false);
            mPostSaveTimerRunning = true;
        } catch (e) {
            mPostSaveTimerRunning = false;
        }
    }

    public function onPostSaveSettleTimer() as Void {
        mPostSaveTimerRunning = false;
        if (mPhase != PHASE_SAVED) {
            return;
        }
        refreshPostSaveNativeFields();
        mPostSaveStep += 1;
        if (mPostSaveStep < 3) {
            scheduleNextPostSaveSettle();
        }
        WatchUi.requestUpdate();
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
        clearFitFieldHandles();
        returnToLobby();
    }

    public function exitSavedApp() as Void {
        stopAppServices();
        System.exit();
    }

    public function returnToLobby() as Void {
        stopPostSaveTimer();
        mPhase = PHASE_LOBBY;
        mPage = PAGE_HR_TREND;
        mSummaryPage = SUMMARY_TOTALS;
        mArmWristStartAtMs = null;
        hrm.resetForLobby();
        startAppServices();
        WatchUi.requestUpdate();
    }

    // --- Live & Summary Telemetry Getters ---

    public function activityInfo() as Activity.Info? {
        return Activity.getActivityInfo();
    }

    public function effectiveHeartRate() as Number? {
        var strapHr = hrm.strapBpm();
        if (strapHr != null && (strapHr as Number) > 0) {
            return strapHr;
        }
        if (mSystemHr != null && mLastSystemHrMs != null && Fmt.elapsedMs(System.getTimer(), mLastSystemHrMs) <= 6000) {
            return mSystemHr;
        }
        return null;
    }

    public function liveAverageHeartRate() as Number? {
        var ai = activityInfo();
        if (ai != null && ai.averageHeartRate != null && (ai.averageHeartRate as Number) > 0) {
            return ai.averageHeartRate as Number;
        }
        if (mAvgHrCount > 0) {
            return Fmt.round(mAvgHrSum.toFloat() / mAvgHrCount.toFloat());
        }
        return null;
    }

    public function liveSpeedMps() as Float? {
        var ai = activityInfo();
        if (ai != null && ai.currentSpeed != null && (ai.currentSpeed as Float) >= 0.0f) {
            return ai.currentSpeed as Float;
        }
        return mPosSpeedMps;
    }

    public function liveDistanceMeters() as Float? {
        var ai = activityInfo();
        if (ai != null && ai.elapsedDistance != null && (ai.elapsedDistance as Float) >= 0.0f) {
            return ai.elapsedDistance as Float;
        }
        return (mPhase == PHASE_ACTIVE || mPhase == PHASE_PAUSED) ? mPrevElapsedDistM : null;
    }

    public function liveAscentMeters() as Number? {
        var ai = activityInfo();
        if (ai != null && ai.totalAscent != null && (ai.totalAscent as Numeric).toFloat() >= 0.0f) {
            return Fmt.round((ai.totalAscent as Numeric).toFloat());
        }
        return null;
    }

    // Effective 2-Layer Stamina (0..100%) = min(live DFA+BR Stamina, Climb Durability Ceiling)
    public function effectiveStaminaPct() as Number? {
        var rawStam = cardio.staminaPct();
        if (rawStam == null) {
            return null;
        }
        var sv = rawStam as Number;
        var cap = power.durabilityCeilingPct();
        return (sv < cap) ? sv : cap;
    }

    public function gpsQuality() as Position.Quality { return mGpsQuality; }
    public function isGpsLocked() as Boolean { return mGpsQuality >= Position.QUALITY_USABLE; }
    public function activeSeconds() as Number { return mActiveSeconds; }
    public function areRuntimeServicesActive() as Boolean { return mServicesRunning; }
    public function isGpsHardwareEnabled() as Boolean { return mGpsEnabled; }
    public function isBeatIntervalListenerActive() as Boolean { return mHighRateListenerActive; }
    public function isOnboardOpticalHrSuppressed() as Boolean { return mOnboardHrSuppressed; }
    public function isPostSaveSettlePending() as Boolean { return mPostSaveTimerRunning; }
    public function weatherWindMps() as Float? { return mWxWindSpeedMps; }
    public function weatherTempC() as Float? { return mWxTempC; }

    public function savedDistM() as Float? { return mSavedDistM; }
    public function savedTimerMs() as Number { return mSavedSummaryTimerMs; }
    public function savedAvgSpd() as Float { return mSavedAvgSpd; }
    public function savedCalories() as Number { return mSavedCalories; }
    public function savedAvgHr() as Number { return mSavedAvgHr; }
    public function savedMaxHr() as Number { return mSavedMaxHr; }
    public function savedAscentM() as Number { return mSavedAscentM; }
    public function savedDescentM() as Number { return mSavedDescentM; }
    public function savedTe() as Float { return mSavedTe; }
    public function savedRecHrs() as Number { return mSavedRecHrs; }
    public function savedClimbAvgW() as Number? { return mSavedClimbAvgW; }
    public function savedDurabilityPct() as Number { return mSavedDurabilityPct; }
    public function savedHasDurability() as Boolean { return mSavedHasDurability; }
}
