import Toybox.AntPlus;
import Toybox.Application;
import Toybox.Attention;
import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.System;
import Toybox.WatchUi;

// Passive BLE Advertisement Delegate forwarding non-connecting scan results & scan-state changes to HrmManager.
// NEVER calls BluetoothLowEnergy.pairDevice() so Garmin's native Toybox.Sensor & ActivityRecording
// stack retains 100% exclusive ownership of the HRM 600 connection for R-R intervals and .FIT recording.
class HrmBleDelegate extends BluetoothLowEnergy.BleDelegate {
    private var mOwner as HrmManager?;

    public function initialize(owner as HrmManager?) {
        BleDelegate.initialize();
        mOwner = owner;
    }

    public function detach() as Void {
        mOwner = null;
    }

    public function onScanResults(scanResults as BluetoothLowEnergy.Iterator) as Void {
        var owner = mOwner;
        if (owner != null) {
            owner.handleBleScanResults(scanResults);
        }
    }

    public function onScanStateChange(
        scanState as BluetoothLowEnergy.ScanState,
        status as BluetoothLowEnergy.Status
    ) as Void {
        var owner = mOwner;
        if (owner != null) {
            owner.handleBleScanStateChange(scanState, status);
        }
    }
}

// Canonical Zero-Hijack External HRM 600 Verifier (shared across all 5 FR965 HRM apps).
//
// HARDWARE INVARIANTS:
//   1. Never calls `BluetoothLowEnergy.pairDevice()` or opens raw `Ant.GenericChannel` (120),
//      leaving Garmin's native OS `Toybox.Sensor` stream (`:heartBeatIntervals` + `.FIT`) intact.
//   2. `Toybox.Sensor.getRegisteredSensors()` returns 0 items for straps paired in Garmin's native
//      system Sensors & Accessories menu, so it is used ONLY as an identity hint (ENG-003).
//   3. All timestamps are nullable `Number? = null` measured with zero-alloc `CoreFmt.elapsedMs()`.
//   4. All BLE iterator/AD-payload reads are null-checked inside try/catch (ENG-007) and never
//      write unconfirmed stranger strap names into Application.Storage.
//   5. Candidate-packet scan rest (`1.5s`) + `22s` window + stop-scan-only-when-connected prevents
//      the paused/active BLE reconnect livelock; `teardownBle()` unconditionally forces SCAN_STATE_OFF.
class HrmManager {
    public static const STATE_SEARCHING    = 0;
    public static const STATE_CONNECTED    = 1;
    public static const STATE_DROPPED      = 2;
    public static const STATE_RECONNECTING = 3;

    public static const EVT_NONE        = 0;
    public static const EVT_DROPPED     = 1;
    public static const EVT_RECONNECTED = 2;

    public static const PACKET_TIMEOUT_MS          = 6500;
    public static const PASSIVE_BLE_TIMEOUT_MS     = 30000;

    public static const PASSIVE_SCAN_MAX_ON_MS          = 3500;
    public static const PASSIVE_SCAN_REST_CONNECTED_MS  = 10000;
    public static const PASSIVE_SCAN_REST_PAUSED_MS     = 14000;
    public static const PASSIVE_SCAN_REST_DROPPED_MS    = 5000;
    public static const PASSIVE_SCAN_REST_CANDIDATE_MS  = 1500;
    public static const PASSIVE_SCAN_REST_SEARCH_MS     = 1200;
    public static const PASSIVE_SCAN_REST_RECONNECT_MS  = 1000;

    public static const NATIVE_CONNECT_HEADSTART_MS = 2000;
    public static const NATIVE_HR_FRESH_MS          = 6000;
    public static const BEACON_LATCH_HOLD_MS        = 4500;
    public static const REG_SENSOR_REFRESH_MS       = 30000;

    public static const LOCK_CONFIRM_SPAN_MS   = 600;
    public static const CANDIDATE_MAX_SPAN_MS  = 22000;
    public static const RECONNECT_WINDOW_MS    = 15000;
    public static const ALERT_COOLDOWN_MS      = 30000;

    public var hrServiceUuid as BluetoothLowEnergy.Uuid;

    private var mBleDelegate as HrmBleDelegate?;
    private var mBleReady as Boolean = false;
    private var mBleScanning as Boolean = false;
    private var mLastScanStartMs as Number? = null;
    private var mLastScanStopMs as Number? = null;

    private var mRunningDynamics as AntPlus.RunningDynamics? = null;
    private var mRdWalkingFlag as Boolean? = null;
    private var mLastRdFlagMs as Number? = null;
    private var mKeepAntRdOnBle as Boolean = false;
    private var mEmitOwnAlerts as Boolean = true;
    private var mHapticSuppressUntilMs as Number? = null;

    private var mSavedBleName as String? = null;
    private var mPendingBleName as String? = null;
    private var mSavedAntId as Number = 0;

    private var mNativeBleAddress as ByteArray? = null;
    private var mNativeSensorName as String? = null;
    private var mLastRegCheckMs as Number? = null;

    private var mRadioActive as Boolean = false;
    private var mState as Number = STATE_SEARCHING;
    private var mEverConnected as Boolean = false;
    private var mIsSessionActive as Boolean = false;
    private var mIsSessionPaused as Boolean = false;
    private var mConfirmedWristOnly as Boolean = false;
    private var mWarnedNoStrapOnStart as Boolean = false;

    private var mLatestSystemHr as Number? = null;
    private var mLastSystemHrMs as Number? = null;
    private var mObservedSystemHrStream as Boolean = false;
    private var mExternalProofAlive as Boolean = false;

    private var mLastRadioBeaconMs as Number? = null;
    private var mLastRadioProto as String = "";
    private var mLastRadioAntId as Number = 0;

    private var mCandidateFirstMs as Number? = null;
    private var mCandidatePackets as Number = 0;

    private var mStrapBpm as Number? = null;
    private var mProtocol as String = "";
    private var mLastPacketMs as Number? = null;
    private var mPacketCount as Number = 0;

    private var mLastDropAlertMs as Number? = null;
    private var mLastConnectAlertMs as Number? = null;
    private var mPendingEvent as Number = EVT_NONE;
    private var mReconnectStartedMs as Number? = null;
    private var mPendingNativeReenable as Boolean = false;
    private var mNativeHeadstartFromMs as Number? = null;
    private var mNeedBeatListenerRefresh as Boolean = false;

    public function initialize() {
        hrServiceUuid = BluetoothLowEnergy.longToUuid(0x0000180D00001000L, 0x800000805F9B34FBL);
        loadSavedIdentity();
        refreshNativeRegisteredHrm();
    }

    // Apps that consume HRM 600 ANT+ flight-phase gait (`walkingFlag`, e.g., 4x4) enable this;
    // all other apps leave it false so ANT+ RunningDynamics shuts down once locked over BLE.
    public function setKeepRunningDynamicsOnBle(enabled as Boolean) as Void {
        mKeepAntRdOnBle = enabled;
        syncRunningDynamics();
    }

    // Apps with an external audio/haptic arbiter (e.g., 4x4 IntervalAudio) set false and poll
    // `consumeHrmEvent()`; apps without an external arbiter keep true for built-in drop/lock alerts.
    public function setEmitOwnAlerts(enabled as Boolean) as Void {
        mEmitOwnAlerts = enabled;
    }

    // Suppresses minor tick haptics while a higher-priority app vibration is in flight.
    public function suppressHapticsUntil(untilMs as Number) as Void {
        mHapticSuppressUntilMs = untilMs;
    }

    private function isHapticSuppressed(nowMs as Number) as Boolean {
        if (mHapticSuppressUntilMs == null) {
            return false;
        }
        var rem = CoreFmt.elapsedMs(mHapticSuppressUntilMs as Number, nowMs);
        if (rem > 0 && rem <= 5000) {
            return true;
        }
        mHapticSuppressUntilMs = null;
        return false;
    }

    public static function isHrmDeviceName(name as String?) as Boolean {
        if (name == null) {
            return false;
        }
        var up = name.toUpper();
        return (up.find("HRM") != null) || (up.find("HEART") != null);
    }

    private function loadSavedIdentity() as Void {
        try {
            var n = Application.Storage.getValue("hrmBleName");
            if (n instanceof String && (n as String).length() > 0 && (n as String).length() <= 64) {
                mSavedBleName = n as String;
            }
        } catch (e1) {
        }
        try {
            var aid = Application.Storage.getValue("hrmAntId");
            if (aid instanceof Number && (aid as Number) > 0) {
                mSavedAntId = aid as Number;
            }
        } catch (e2) {
        }
    }

    public function refreshNativeRegisteredHrm() as Void {
        mNativeBleAddress = null;
        mNativeSensorName = null;

        if (!(Sensor has :getRegisteredSensors)) {
            syncRunningDynamics();
            return;
        }
        try {
            var iter = Sensor.getRegisteredSensors(Sensor.SENSOR_HEARTRATE);
            if (iter != null) {
                for (var info = iter.next(); info != null; info = iter.next()) {
                    if (info instanceof Sensor.SensorInfo) {
                        var tech = info.technology;
                        var isExternal = (tech == Sensor.SENSOR_TECHNOLOGY_BLE) || (tech == Sensor.SENSOR_TECHNOLOGY_ANT);
                        if (!isExternal || !info.enabled) {
                            continue;
                        }
                        if (info.name != null && info.name.length() > 0 && mNativeSensorName == null) {
                            mNativeSensorName = info.name;
                        }
                        if (info.data != null) {
                            var d = info.data as Dictionary;
                            if (d.hasKey(:bleAddress) && (d[:bleAddress] instanceof ByteArray) && mNativeBleAddress == null) {
                                mNativeBleAddress = d[:bleAddress] as ByteArray;
                            }
                            if (d.hasKey(:antSerialNumber) && (d[:antSerialNumber] instanceof Number) && mSavedAntId == 0) {
                                var sn = d[:antSerialNumber] as Number;
                                if (sn > 0) {
                                    mSavedAntId = sn & 0xFFFF;
                                }
                            }
                        }
                    }
                }
            }
        } catch (e) {
        }
        syncRunningDynamics();
    }

    public function consumeBeatListenerRefreshNeeded() as Boolean {
        var needed = mNeedBeatListenerRefresh;
        mNeedBeatListenerRefresh = false;
        return needed;
    }

    public function consumeHrmEvent() as Number {
        var evt = mPendingEvent;
        mPendingEvent = EVT_NONE;
        return evt;
    }

    public function clearSavedStrap() as Void {
        mSavedBleName = null;
        mPendingBleName = null;
        mSavedAntId = 0;
        try {
            Application.Storage.deleteValue("hrmBleName");
        } catch (e1) {
        }
        try {
            Application.Storage.deleteValue("hrmAntId");
        } catch (e2) {
        }
        reconnectNowAt(System.getTimer(), true);
    }

    public function setPassiveBleModeForTest(enabled as Boolean) as Void {
        // Passive non-hijacking BLE is permanently enforced (ENG-001).
    }

    public function isPassiveBleMode() as Boolean {
        return true;
    }

    public function effectiveTimeoutMs() as Number {
        if (mProtocol.equals("BLE")) {
            return PASSIVE_BLE_TIMEOUT_MS;
        }
        return PACKET_TIMEOUT_MS;
    }

    private function initBle() as Void {
        if (!(Toybox has :BluetoothLowEnergy)) {
            return;
        }
        if (mBleReady && mBleDelegate != null) {
            return;
        }
        try {
            var del = new HrmBleDelegate(self);
            mBleDelegate = del;
            BluetoothLowEnergy.setDelegate(del);
            mBleReady = true;
            releaseAnyLegacyCiqBlePairings();
        } catch (e) {
            mBleDelegate = null;
            mBleReady = false;
        }
    }

    private function teardownBle(nowMs as Number) as Void {
        stopBleScan(nowMs);
        if (Toybox has :BluetoothLowEnergy) {
            try {
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
            } catch (eOff) {
            }
        }
        mBleScanning = false;
        releaseAnyLegacyCiqBlePairings();
        if (mBleDelegate != null) {
            (mBleDelegate as HrmBleDelegate).detach();
            mBleDelegate = null;
        }
        if (mBleReady && (Toybox has :BluetoothLowEnergy)) {
            try {
                BluetoothLowEnergy.setDelegate(new BluetoothLowEnergy.BleDelegate());
            } catch (e) {
            }
        }
        mBleReady = false;
    }

    private function releaseAnyLegacyCiqBlePairings() as Void {
        if (!mBleReady) {
            return;
        }
        try {
            var it = BluetoothLowEnergy.getPairedDevices() as BluetoothLowEnergy.Iterator?;
            if (it == null) {
                return;
            }
            for (var d = (it as BluetoothLowEnergy.Iterator).next(); d != null; d = (it as BluetoothLowEnergy.Iterator).next()) {
                if (d instanceof BluetoothLowEnergy.Device) {
                    try {
                        BluetoothLowEnergy.unpairDevice(d);
                    } catch (e2) {
                    }
                }
            }
        } catch (e) {
        }
    }

    private function syncRunningDynamics() as Void {
        var suppressForBle = !mKeepAntRdOnBle && (mState == STATE_CONNECTED && mProtocol.equals("BLE"));
        var suppressForWrist = (mConfirmedWristOnly && mState != STATE_RECONNECTING);
        var shouldRunAnt = mRadioActive && !suppressForBle && !suppressForWrist;

        if (!shouldRunAnt) {
            mRunningDynamics = null;
            mRdWalkingFlag = null;
            mLastRdFlagMs = null;
            return;
        }
        if (mRunningDynamics != null) {
            return;
        }
        if (!(Toybox has :AntPlus) || !(AntPlus has :RunningDynamics)) {
            return;
        }
        try {
            mRunningDynamics = new AntPlus.RunningDynamics(null);
        } catch (e) {
            mRunningDynamics = null;
        }
    }

    public function startListening() as Void {
        var nowMs = System.getTimer();
        mRadioActive = true;
        initBle();
        stopBleScan(nowMs);
        releaseAnyLegacyCiqBlePairings();
        refreshNativeRegisteredHrm();
        mLastRegCheckMs = nowMs;
        mNativeHeadstartFromMs = nowMs;
    }

    public function stopListening() as Void {
        var nowMs = System.getTimer();
        mRadioActive = false;
        mPendingNativeReenable = false;
        teardownBle(nowMs);
        mRunningDynamics = null;
        resetConnectionState();
    }

    public function suspendPassiveRadios() as Void {
        var nowMs = System.getTimer();
        stopBleScan(nowMs);
        if (Toybox has :BluetoothLowEnergy) {
            try {
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
            } catch (eOff) {
            }
        }
        mBleScanning = false;
        mRunningDynamics = null;
    }

    public function resetConnectionState() as Void {
        mState = STATE_SEARCHING;
        mStrapBpm = null;
        mProtocol = "";
        mLastPacketMs = null;
        mLatestSystemHr = null;
        mLastSystemHrMs = null;
        mObservedSystemHrStream = false;
        mExternalProofAlive = false;
        mLastRadioBeaconMs = null;
        mLastRadioProto = "";
        mLastRadioAntId = 0;
        mCandidateFirstMs = null;
        mCandidatePackets = 0;
        mReconnectStartedMs = null;
        mPendingNativeReenable = false;
        mPendingEvent = EVT_NONE;
        mPendingBleName = null;
        mRdWalkingFlag = null;
        mLastRdFlagMs = null;
    }

    public function resetForLobby() as Void {
        mConfirmedWristOnly = false;
        mWarnedNoStrapOnStart = false;
        mIsSessionActive = false;
        mIsSessionPaused = false;
        mPendingEvent = EVT_NONE;
        if (!mRadioActive || (mState == STATE_DROPPED && !mEverConnected)) {
            mState = STATE_SEARCHING;
        }
        syncRunningDynamics();
    }

    public function markStartedWithoutStrap() as Void {
        if (mState != STATE_CONNECTED) {
            mWarnedNoStrapOnStart = true;
            mConfirmedWristOnly = true;
            stopBleScan(System.getTimer());
            if (mState != STATE_RECONNECTING) {
                mState = STATE_DROPPED;
            }
            syncRunningDynamics();
        }
    }

    public function setSessionPaused(paused as Boolean) as Void {
        mIsSessionPaused = paused;
    }

    public function setWorkoutPaused(paused as Boolean) as Void {
        mIsSessionPaused = paused;
    }

    public function setExternalProofAlive(alive as Boolean) as Void {
        mExternalProofAlive = alive;
    }

    public function isRadioActive() as Boolean { return mRadioActive; }
    public function isBleScanning() as Boolean { return mBleScanning; }
    public function isAntSearchActive() as Boolean { return mRunningDynamics != null; }
    public function isWristOnlyConfirmed() as Boolean { return mConfirmedWristOnly; }

    public function handleBleScanStateChange(
        scanState as BluetoothLowEnergy.ScanState,
        status as BluetoothLowEnergy.Status
    ) as Void {
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            mBleScanning = (scanState == BluetoothLowEnergy.SCAN_STATE_SCANNING);
        } else {
            mBleScanning = false;
        }
    }

    private function startBleScan(nowMs as Number) as Void {
        if (!mBleReady || mBleScanning) {
            return;
        }
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            mBleScanning = true;
            mLastScanStartMs = nowMs;
        } catch (e) {
            mBleScanning = false;
        }
    }

    private function stopBleScan(nowMs as Number) as Void {
        if (!mBleReady || !mBleScanning) {
            return;
        }
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        } catch (e) {
        }
        mBleScanning = false;
        mLastScanStopMs = nowMs;
    }

    public function reconnectNow(withHaptic as Boolean) as Void {
        reconnectNowAt(System.getTimer(), withHaptic);
    }

    public function reconnectNowAt(nowMs as Number, withHaptic as Boolean) as Void {
        if (withHaptic) {
            buzzTap();
        }
        mConfirmedWristOnly = false;
        mState = STATE_RECONNECTING;
        mStrapBpm = null;
        mLastPacketMs = null;
        mLatestSystemHr = null;
        mLastSystemHrMs = null;
        mCandidateFirstMs = null;
        mCandidatePackets = 0;
        mLastRadioBeaconMs = null;
        mReconnectStartedMs = nowMs;
        mPendingEvent = EVT_NONE;

        if (mRadioActive && !mBleReady) {
            initBle();
        }
        stopBleScan(nowMs);
        releaseAnyLegacyCiqBlePairings();
        refreshNativeRegisteredHrm();
        mLastRegCheckMs = nowMs;

        try {
            Sensor.disableSensorType(Sensor.SENSOR_HEARTRATE);
            mPendingNativeReenable = true;
        } catch (e) {
            mPendingNativeReenable = false;
            mNativeHeadstartFromMs = nowMs;
        }
        WatchUi.requestUpdate();
    }

    public function onSecondTick(nowMs as Number, isSessionActive as Boolean) as Void {
        onSecondTickWithHr(nowMs, isSessionActive, mLatestSystemHr);
    }

    // Accepts ONLY a freshly observed system HR sample (or null when no new sample arrived).
    public function onSecondTickWithHr(
        nowMs as Number,
        isSessionActive as Boolean,
        freshSystemHr as Number?
    ) as Void {
        mIsSessionActive = isSessionActive;

        if (freshSystemHr != null && (freshSystemHr as Number) > 0) {
            mLatestSystemHr = freshSystemHr;
            mLastSystemHrMs = nowMs;
            mObservedSystemHrStream = true;
        } else if (mLastSystemHrMs != null && CoreFmt.elapsedMs(nowMs, mLastSystemHrMs) > NATIVE_HR_FRESH_MS) {
            mLatestSystemHr = null;
        }

        if (mLastRegCheckMs == null || CoreFmt.elapsedMs(nowMs, mLastRegCheckMs) >= REG_SENSOR_REFRESH_MS) {
            refreshNativeRegisteredHrm();
            mLastRegCheckMs = nowMs;
        }

        if (mPendingNativeReenable) {
            mPendingNativeReenable = false;
            try {
                Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE);
            } catch (e) {
            }
            mNativeHeadstartFromMs = nowMs;
            mLastScanStopMs = nowMs;
            mNeedBeatListenerRefresh = true;
        }

        var nativeHrFresh = hasFreshNativeHr(nowMs);

        if (nativeHrFresh
            && mLastRadioBeaconMs != null
            && CoreFmt.elapsedMs(nowMs, mLastRadioBeaconMs) <= BEACON_LATCH_HOLD_MS
            && mLastRadioProto.length() > 0) {
            var latchedProto = mLastRadioProto;
            var latchedAntId = mLastRadioAntId;
            mLastRadioBeaconMs = null;
            onExternalHrPacket(mLatestSystemHr as Number, latchedProto, latchedAntId, nowMs);
        }

        if (mRadioActive) {
            syncRunningDynamics();
            pollManagedRunningDynamics(nowMs);
            drivePassiveBleScanner(nowMs);
        }

        if (mState == STATE_CONNECTED) {
            // Secure-BLE / multi-link HRM 600s may pause connectable BLE adverts while native HR
            // remains proven external (onboard wrist OHR suppressed OR live R-R intervals streaming).
            if (mProtocol.equals("BLE") && nativeHrFresh && mExternalProofAlive) {
                mLastPacketMs = nowMs;
            }
            var timeoutMs = effectiveTimeoutMs();
            var ageMs = CoreFmt.elapsedMs(nowMs, mLastPacketMs);
            var nativeStreamLost = mObservedSystemHrStream && !nativeHrFresh;
            if (mLastPacketMs == null || ageMs > timeoutMs || nativeStreamLost) {
                mState = STATE_DROPPED;
                mStrapBpm = null;
                mCandidateFirstMs = null;
                mCandidatePackets = 0;
                syncRunningDynamics();
                if (mIsSessionActive) {
                    recordDropAlert(nowMs);
                }
                mLastScanStopMs = nowMs;
            } else {
                if (mLatestSystemHr != null && (mLatestSystemHr as Number) > 0) {
                    mStrapBpm = mLatestSystemHr;
                }
                return;
            }
        }

        if (mState == STATE_RECONNECTING) {
            if (mReconnectStartedMs == null || CoreFmt.elapsedMs(nowMs, mReconnectStartedMs) >= RECONNECT_WINDOW_MS) {
                mReconnectStartedMs = null;
                mState = (mEverConnected || isSessionActive || mWarnedNoStrapOnStart)
                    ? STATE_DROPPED
                    : STATE_SEARCHING;
            }
        }
    }

    private function hasFreshNativeHr(nowMs as Number) as Boolean {
        return mLatestSystemHr != null
            && (mLatestSystemHr as Number) > 0
            && mLastSystemHrMs != null
            && CoreFmt.elapsedMs(nowMs, mLastSystemHrMs) <= NATIVE_HR_FRESH_MS;
    }

    private function pastNativeConnectHeadstart(nowMs as Number) as Boolean {
        if (mPendingNativeReenable) {
            return false;
        }
        if (mNativeHeadstartFromMs == null) {
            return true;
        }
        return CoreFmt.elapsedMs(nowMs, mNativeHeadstartFromMs) >= NATIVE_CONNECT_HEADSTART_MS;
    }

    public static function computeBleScanMaxOnMs(state as Number) as Number {
        return PASSIVE_SCAN_MAX_ON_MS;
    }

    public static function computeBleScanRestGapMs(state as Number, isPaused as Boolean) as Number {
        return computeBleScanRestGapMsEx(state, isPaused, false);
    }

    public static function computeBleScanRestGapMsEx(
        state as Number,
        isPaused as Boolean,
        hasCandidate as Boolean
    ) as Number {
        if (state == STATE_RECONNECTING) {
            return PASSIVE_SCAN_REST_RECONNECT_MS;
        }
        if (hasCandidate && state == STATE_DROPPED) {
            return PASSIVE_SCAN_REST_CANDIDATE_MS;
        }
        if (isPaused) {
            return PASSIVE_SCAN_REST_PAUSED_MS;
        }
        if (state == STATE_CONNECTED) {
            return PASSIVE_SCAN_REST_CONNECTED_MS;
        }
        if (state == STATE_DROPPED) {
            return PASSIVE_SCAN_REST_DROPPED_MS;
        }
        return PASSIVE_SCAN_REST_SEARCH_MS;
    }

    public function shouldRunPassiveBleScanner() as Boolean {
        if (!mRadioActive || !mBleReady) {
            return false;
        }
        if (mProtocol.equals("ANT+") && mState == STATE_CONNECTED) {
            return false;
        }
        if (mConfirmedWristOnly && mState != STATE_RECONNECTING) {
            return false;
        }
        return true;
    }

    private function drivePassiveBleScanner(nowMs as Number) as Void {
        if (!shouldRunPassiveBleScanner()) {
            if (mBleScanning) {
                stopBleScan(nowMs);
            }
            return;
        }
        if (!pastNativeConnectHeadstart(nowMs)) {
            return;
        }
        if (mBleScanning) {
            if (mLastScanStartMs == null || CoreFmt.elapsedMs(nowMs, mLastScanStartMs) >= PASSIVE_SCAN_MAX_ON_MS) {
                stopBleScan(nowMs);
            }
        } else {
            var restGapMs = computeBleScanRestGapMsEx(mState, mIsSessionPaused, mCandidatePackets > 0);
            if (mLastScanStopMs == null || CoreFmt.elapsedMs(nowMs, mLastScanStopMs) >= restGapMs) {
                startBleScan(nowMs);
            }
        }
    }

    private function pollManagedRunningDynamics(nowMs as Number) as Void {
        if (mRunningDynamics == null) {
            return;
        }
        try {
            var rd = mRunningDynamics as AntPlus.RunningDynamics;
            var ds = rd.getDeviceState();
            if (ds != null && ds.state == AntPlus.DEVICE_STATE_TRACKING) {
                var devNum = (ds.deviceNumber != null) ? (ds.deviceNumber as Number) : 0;
                if (mSavedAntId > 0 && devNum > 0 && devNum != mSavedAntId) {
                    return;
                }
                var rdData = rd.getRunningDynamics();
                if (rdData != null && (rdData has :walkingFlag) && rdData.walkingFlag != null) {
                    mRdWalkingFlag = rdData.walkingFlag as Boolean;
                    mLastRdFlagMs = nowMs;
                }
                if (mState == STATE_CONNECTED && mProtocol.equals("BLE")) {
                    return;
                }
                if (hasFreshNativeHr(nowMs)) {
                    mLastRadioBeaconMs = null;
                    onExternalHrPacket(mLatestSystemHr as Number, "ANT+", devNum, nowMs);
                } else {
                    mLastRadioBeaconMs = nowMs;
                    mLastRadioProto = "ANT+";
                    mLastRadioAntId = devNum;
                }
            }
        } catch (e) {
        }
    }

    public function handleBleScanResults(scanResults as BluetoothLowEnergy.Iterator) as Void {
        var nowMs = System.getTimer();

        if (mState == STATE_CONNECTED && mProtocol.find("ANT+") != null) {
            stopBleScan(nowMs);
            return;
        }

        var bestResult = null as BluetoothLowEnergy.ScanResult?;
        var bestScore = -9999;
        var minRssi = (mState == STATE_CONNECTED) ? -85 : -80;

        try {
            for (var r = scanResults.next(); r != null; r = scanResults.next()) {
                if (!(r instanceof BluetoothLowEnergy.ScanResult)) {
                    continue;
                }
                try {
                    var rssiRaw = r.getRssi() as Object?;
                    if (!(rssiRaw instanceof Number)) {
                        continue;
                    }
                    var rssi = rssiRaw as Number;
                    if (rssi < minRssi) {
                        continue;
                    }

                    var matchesNativeAddr = false;
                    if (mNativeBleAddress != null && (r has :hasAddress)) {
                        try {
                            matchesNativeAddr = r.hasAddress(mNativeBleAddress as ByteArray);
                        } catch (eAddr) {
                            matchesNativeAddr = false;
                        }
                    }

                    var devName = null as String?;
                    try {
                        devName = r.getDeviceName();
                    } catch (eName) {
                        devName = null;
                    }

                    var matchesNativeName = (mNativeSensorName != null && devName != null && devName.equals(mNativeSensorName));
                    var matchesSavedName = (mSavedBleName != null && devName != null && devName.equals(mSavedBleName));

                    if (mNativeBleAddress != null && !matchesNativeAddr) {
                        continue;
                    }
                    if (mNativeBleAddress == null && mSavedBleName != null && devName != null && devName.length() > 0 && !matchesSavedName && !matchesNativeName) {
                        continue;
                    }

                    var nameMatches = isHrmDeviceName(devName);
                    var advertisesHr = (matchesNativeAddr || matchesNativeName || matchesSavedName || nameMatches)
                        ? true
                        : scanAdvertisesHr(r);
                    if (!advertisesHr) {
                        continue;
                    }

                    var score = rssi;
                    if (matchesNativeAddr) { score += 260; }
                    if (matchesNativeName) { score += 160; }
                    if (matchesSavedName) { score += 140; }
                    if (devName != null) {
                        var up = devName.toUpper();
                        if (up.find("HRM 600") != null || up.find("HRM-600") != null || up.find("HRM600") != null) {
                            score += 80;
                        } else if (up.find("HRM") != null) {
                            score += 40;
                        }
                    }
                    if (score > bestScore) {
                        bestScore = score;
                        bestResult = r;
                    }
                } catch (eItem) {
                }
            }
        } catch (eIter) {
        }

        if (bestResult == null) {
            return;
        }

        try {
            var candidateName = bestResult.getDeviceName();
            if (candidateName != null && candidateName.length() > 0 && candidateName.length() <= 64) {
                mPendingBleName = candidateName;
            }
        } catch (eCand) {
        }

        if (hasFreshNativeHr(nowMs)) {
            mLastRadioBeaconMs = null;
            onExternalHrPacket(mLatestSystemHr as Number, "BLE", 0, nowMs);
        } else {
            mLastRadioBeaconMs = nowMs;
            mLastRadioProto = "BLE";
            mLastRadioAntId = 0;
        }

        // Only stop scan once connected (keeps active/paused recovery open for 2nd confirmation packet!)
        if (mState == STATE_CONNECTED) {
            stopBleScan(nowMs);
        }
    }

    private function scanAdvertisesHr(res as BluetoothLowEnergy.ScanResult) as Boolean {
        try {
            var uuids = res.getServiceUuids() as BluetoothLowEnergy.Iterator?;
            if (uuids == null) {
                return false;
            }
            for (var u = (uuids as BluetoothLowEnergy.Iterator).next(); u != null; u = (uuids as BluetoothLowEnergy.Iterator).next()) {
                if (u instanceof BluetoothLowEnergy.Uuid && u.equals(hrServiceUuid)) {
                    return true;
                }
            }
        } catch (e) {
        }
        return false;
    }

    public function onExternalHrPacket(
        bpm as Number,
        protocol as String,
        antDeviceId as Number,
        nowMs as Number
    ) as Void {
        if (bpm <= 0) {
            return;
        }
        if (protocol.find("ANT+") != null) {
            stopBleScan(nowMs);
        }
        if (antDeviceId > 0 && antDeviceId != mSavedAntId) {
            mSavedAntId = antDeviceId;
            try {
                Application.Storage.setValue("hrmAntId", antDeviceId);
            } catch (e) {
            }
        }

        mStrapBpm = bpm;
        mProtocol = protocol.equals("ANT+RD") ? "ANT+" : protocol;
        mLastPacketMs = nowMs;
        mPacketCount += 1;
        syncRunningDynamics();

        if (mState == STATE_CONNECTED) {
            persistConfirmedBleName();
            return;
        }

        if (mEverConnected && mIsSessionActive) {
            if (mCandidatePackets == 0 || mCandidateFirstMs == null) {
                mCandidateFirstMs = nowMs;
                mCandidatePackets = 1;
                return;
            }
            var spanMs = CoreFmt.elapsedMs(nowMs, mCandidateFirstMs);
            if (spanMs > CANDIDATE_MAX_SPAN_MS) {
                mCandidateFirstMs = nowMs;
                mCandidatePackets = 1;
                return;
            }
            mCandidatePackets += 1;
            if (spanMs < LOCK_CONFIRM_SPAN_MS) {
                return;
            }
        }

        var hadDroppedInSession = mIsSessionActive && (mState == STATE_DROPPED || mState == STATE_RECONNECTING);
        mState = STATE_CONNECTED;
        mConfirmedWristOnly = false;
        mReconnectStartedMs = null;
        mCandidateFirstMs = null;
        mCandidatePackets = 0;
        persistConfirmedBleName();
        syncRunningDynamics();

        if (!mEverConnected) {
            mEverConnected = true;
            buzzTap();
        } else if (hadDroppedInSession) {
            recordConnectAlert(nowMs);
        }
        WatchUi.requestUpdate();
    }

    private function persistConfirmedBleName() as Void {
        if (mSavedBleName == null && mPendingBleName != null && (mPendingBleName as String).length() > 0) {
            mSavedBleName = mPendingBleName;
            try {
                Application.Storage.setValue("hrmBleName", mSavedBleName as String);
            } catch (e) {
            }
        }
    }

    public function feedbackTick() as Void {
        if (isHapticSuppressed(System.getTimer())) {
            return;
        }
        try {
            var ds = System.getDeviceSettings();
            if (ds.vibrateOn && (Toybox has :Attention) && (Attention has :vibrate)) {
                Attention.vibrate([new Attention.VibeProfile(65, 50)]);
            }
        } catch (e) {
        }
    }

    private function buzzTap() as Void {
        if (isHapticSuppressed(System.getTimer())) {
            return;
        }
        try {
            var ds = System.getDeviceSettings();
            if (ds.vibrateOn && (Toybox has :Attention) && (Attention has :vibrate)) {
                Attention.vibrate([new Attention.VibeProfile(75, 70)]);
            }
        } catch (e) {
        }
    }

    private function recordConnectAlert(nowMs as Number) as Void {
        if (mLastConnectAlertMs != null && CoreFmt.elapsedMs(nowMs, mLastConnectAlertMs) < ALERT_COOLDOWN_MS) {
            return;
        }
        mLastConnectAlertMs = nowMs;
        mPendingEvent = EVT_RECONNECTED;
        if (mEmitOwnAlerts) {
            emitConnectionAlert(false);
        }
    }

    private function recordDropAlert(nowMs as Number) as Void {
        if (mLastDropAlertMs != null && CoreFmt.elapsedMs(nowMs, mLastDropAlertMs) < ALERT_COOLDOWN_MS) {
            return;
        }
        mLastDropAlertMs = nowMs;
        mPendingEvent = EVT_DROPPED;
        if (mEmitOwnAlerts) {
            emitConnectionAlert(true);
        }
    }

    private function emitConnectionAlert(isDrop as Boolean) as Void {
        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    if (isDrop) {
                        Attention.vibrate([
                            new Attention.VibeProfile(100, 260),
                            new Attention.VibeProfile(0, 100),
                            new Attention.VibeProfile(100, 260)
                        ]);
                    } else {
                        Attention.vibrate([
                            new Attention.VibeProfile(80, 100),
                            new Attention.VibeProfile(0, 60),
                            new Attention.VibeProfile(100, 140)
                        ]);
                    }
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_LOUD_BEEP);
                }
            }
        } catch (e) {
        }
    }

    public function state() as Number { return mState; }
    public function isConnected() as Boolean { return mState == STATE_CONNECTED; }
    public function strapBpm() as Number? { return (mState == STATE_CONNECTED) ? mStrapBpm : null; }
    public function protocol() as String { return mProtocol; }
    public function packetCount() as Number { return mPacketCount; }

    public function strapWalkingFlag(nowMs as Number) as Boolean? {
        if (mRdWalkingFlag != null && mLastRdFlagMs != null && CoreFmt.elapsedMs(nowMs, mLastRdFlagMs) <= 5000) {
            return mRdWalkingFlag;
        }
        return null;
    }

    public function displayStrapTitle() as String {
        var label = "HRM";
        var rawName = (mNativeSensorName != null && (mNativeSensorName as String).length() > 0)
            ? (mNativeSensorName as String)
            : mSavedBleName;
        if (rawName != null) {
            var up = (rawName as String).toUpper();
            if (up.find("HRM 600") != null || up.find("HRM-600") != null || up.find("HRM600") != null) {
                label = "HRM 600";
            } else if (up.find("HRM-PRO") != null || up.find("HRM PRO") != null) {
                label = "HRM PRO";
            } else if ((rawName as String).length() <= 11) {
                label = up;
            }
        }
        return (mProtocol.length() > 0) ? (label + " · " + mProtocol) : label;
    }

    public function reconnectSecondsLeft(nowMs as Number) as Number {
        if (mState != STATE_RECONNECTING || mReconnectStartedMs == null) {
            return 0;
        }
        var remMs = RECONNECT_WINDOW_MS - CoreFmt.elapsedMs(nowMs, mReconnectStartedMs);
        if (remMs <= 0) {
            return 0;
        }
        return ((remMs + 999) / 1000).toNumber();
    }
}
