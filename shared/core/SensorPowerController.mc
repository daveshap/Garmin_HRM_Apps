import Toybox.Lang;
import Toybox.Sensor;

// Canonical HR & Peripheral Sensor Lifecycle + Wrist OHR Suppression Controller (ENG-005, ENG-031).
// Shared across all 5 HRM apps:
//  - Enables requested sensors cleanly (with `SENSOR_HEARTRATE`-only fallback if bike peripherals throw).
//  - Suppresses `SENSOR_ONBOARD_HEARTRATE` ONLY when external strap is verified connected (checking boolean return),
//    guarded by a 3.5s..10.0s live-HR hardware watchdog.
//  - Canonical ENG-031 teardown restores `SENSOR_ONBOARD_HEARTRATE` ONLY when actually suppressed, disables
//    granular `SENSOR_HEARTRATE` (+ any extra bike sensors), detaches `enableSensorEvents(null)`, and clears
//    `setEnabledSensors([])`.
class SensorPowerController {
    public static const ONBOARD_SUPPRESS_WATCHDOG_MS     = 3500;
    public static const ONBOARD_SUPPRESS_PROVE_WINDOW_MS = 10000;

    private var mEnabled as Boolean = false;
    private var mActiveTypes as Array<Sensor.SensorType>;
    private var mOnboardHrSuppressed as Boolean = false;
    private var mOnboardSuppressedAtMs as Number? = null;
    private var mOnboardSuppressionBlocked as Boolean = false;

    public function initialize() {
        mActiveTypes = [] as Array<Sensor.SensorType>;
    }

    public function enable(
        sensorTypes as Array<Sensor.SensorType>,
        callback as Method(info as Sensor.Info) as Void
    ) as Boolean {
        if (mEnabled) {
            return true;
        }
        try {
            Sensor.setEnabledSensors(sensorTypes);
            Sensor.enableSensorEvents(callback);
            mActiveTypes = sensorTypes;
            mEnabled = true;
            return true;
        } catch (e) {
            try {
                var hrOnly = [Sensor.SENSOR_HEARTRATE] as Array<Sensor.SensorType>;
                Sensor.setEnabledSensors(hrOnly);
                Sensor.enableSensorEvents(callback);
                mActiveTypes = hrOnly;
                mEnabled = true;
                return true;
            } catch (e2) {
                mActiveTypes = [] as Array<Sensor.SensorType>;
                mEnabled = false;
                return false;
            }
        }
    }

    public function disable() as Void {
        try {
            Sensor.enableSensorEvents(null);
        } catch (eEv) {
        }
        if (mOnboardHrSuppressed && (Sensor has :enableSensorType) && (Sensor has :SENSOR_ONBOARD_HEARTRATE)) {
            try {
                Sensor.enableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
            } catch (eOhr) {
            }
        }
        if (Sensor has :disableSensorType) {
            var disabledHr = false;
            for (var i = 0; i < mActiveTypes.size(); i++) {
                var st = mActiveTypes[i];
                if (st == Sensor.SENSOR_HEARTRATE) {
                    disabledHr = true;
                }
                try {
                    Sensor.disableSensorType(st);
                } catch (eDis) {
                }
            }
            if (!disabledHr) {
                try {
                    Sensor.disableSensorType(Sensor.SENSOR_HEARTRATE);
                } catch (eDisHr) {
                }
            }
        }
        try {
            Sensor.setEnabledSensors([] as Array<Sensor.SensorType>);
        } catch (eClr) {
        }
        mActiveTypes = [] as Array<Sensor.SensorType>;
        mEnabled = false;
        mOnboardHrSuppressed = false;
        mOnboardSuppressedAtMs = null;
    }

    public function syncOnboardOpticalHr(
        nowMs as Number,
        servicesRunning as Boolean,
        strapConnected as Boolean,
        reconnecting as Boolean,
        wristOnlyConfirmed as Boolean,
        lastSanitizedHrMs as Number?
    ) as Void {
        if (!servicesRunning || !mEnabled) {
            mOnboardHrSuppressed = false;
            mOnboardSuppressedAtMs = null;
            return;
        }
        if (!(Sensor has :disableSensorType) || !(Sensor has :enableSensorType) || !(Sensor has :SENSOR_ONBOARD_HEARTRATE)) {
            return;
        }

        // Zero-regression 3.5s..10.0s live-HR hardware watchdog
        if (mOnboardHrSuppressed && strapConnected && mOnboardSuppressedAtMs != null) {
            var sinceSuppressMs = CoreFmt.elapsedMs(nowMs, mOnboardSuppressedAtMs);
            var hrStale = (lastSanitizedHrMs == null)
                || (CoreFmt.elapsedMs(nowMs, lastSanitizedHrMs) >= ONBOARD_SUPPRESS_WATCHDOG_MS);
            if (sinceSuppressMs >= ONBOARD_SUPPRESS_WATCHDOG_MS
                && sinceSuppressMs <= ONBOARD_SUPPRESS_PROVE_WINDOW_MS
                && hrStale) {
                mOnboardSuppressionBlocked = true;
                restoreOnboardOpticalHr();
                return;
            }
        }

        var wantSuppress = !mOnboardSuppressionBlocked
            && !wristOnlyConfirmed
            && (strapConnected || (mOnboardHrSuppressed && reconnecting));

        if (wantSuppress && !mOnboardHrSuppressed) {
            try {
                Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE);
                var disabled = Sensor.disableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
                if (disabled == true) {
                    mOnboardHrSuppressed = true;
                    mOnboardSuppressedAtMs = nowMs;
                }
            } catch (e) {
                mOnboardHrSuppressed = false;
                mOnboardSuppressedAtMs = null;
            }
        } else if (!wantSuppress && mOnboardHrSuppressed) {
            restoreOnboardOpticalHr();
        }
    }

    public function restoreOnboardOpticalHr() as Void {
        try {
            if ((Sensor has :enableSensorType) && (Sensor has :SENSOR_ONBOARD_HEARTRATE)) {
                Sensor.enableSensorType(Sensor.SENSOR_HEARTRATE);
                Sensor.enableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE);
            }
        } catch (e) {
        }
        mOnboardHrSuppressed = false;
        mOnboardSuppressedAtMs = null;
    }

    // Called immediately after HrmManager.consumeBeatListenerRefreshNeeded() cycles native SENSOR_HEARTRATE.
    public function onReconnectRefresh(callback as Method(info as Sensor.Info) as Void) as Void {
        mOnboardHrSuppressed = false;
        mOnboardSuppressedAtMs = null;
        if (mEnabled) {
            try {
                Sensor.enableSensorEvents(callback);
            } catch (e) {
            }
        }
    }

    public function resetSuppressionBlock() as Void {
        mOnboardSuppressionBlocked = false;
    }

    public function isEnabled() as Boolean { return mEnabled; }
    public function isOnboardHrSuppressed() as Boolean { return mOnboardHrSuppressed; }
}
