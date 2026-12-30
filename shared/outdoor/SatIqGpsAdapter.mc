import Toybox.Lang;
import Toybox.Position;

// Canonical SatIQ GNSS Lifecycle Adapter (shared across Walk/Hike, 4x4, Cycling; NEVER included in indoor apps).
//  - Checks `Position.hasConfigurationSupport(CONFIGURATION_SAT_IQ)` cleanly before enabling SatIQ.
//  - Polls `Position.getInfo()` at 1 Hz so canopy/tunnel accuracy drops show immediately and honestly.
//  - Disables hardware cleanly with `Position.enableLocationEvents(Position.LOCATION_DISABLE, null)` AND
//    resets `mQuality = Position.QUALITY_NOT_AVAILABLE` so post-save / post-pause never flashes stale GPS lock.
class SatIqGpsAdapter {
    private var mEnabled as Boolean = false;
    private var mQuality as Position.Quality = Position.QUALITY_NOT_AVAILABLE;
    private var mSpeedMps as Float? = null;
    private var mHeadingRad as Float? = null;
    private var mAltM as Float? = null;

    public function initialize() {
    }

    public function enable(callback as Method(info as Position.Info) as Void) as Boolean {
        if (mEnabled) {
            return true;
        }
        try {
            var useSatIq = (Position has :CONFIGURATION_SAT_IQ)
                && (!(Position has :hasConfigurationSupport)
                    || Position.hasConfigurationSupport(Position.CONFIGURATION_SAT_IQ));
            if (useSatIq) {
                var satOpts = {
                    :acquisitionType => Position.LOCATION_CONTINUOUS,
                    :configuration => Position.CONFIGURATION_SAT_IQ
                } as Dictionary;
                Position.enableLocationEvents(satOpts, callback);
            } else {
                Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, callback);
            }
            mEnabled = true;
        } catch (e) {
            try {
                Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, callback);
                mEnabled = true;
            } catch (e2) {
                mEnabled = false;
            }
        }
        // Pick up an already-warm fix immediately if available
        if (mEnabled) {
            pollInfo();
        }
        return mEnabled;
    }

    public function disable() as Void {
        mQuality = Position.QUALITY_NOT_AVAILABLE;
        mSpeedMps = null;
        mHeadingRad = null;
        mAltM = null;
        try {
            Position.enableLocationEvents(Position.LOCATION_DISABLE, null);
        } catch (e) {
        }
        mEnabled = false;
    }

    public function onPositionEvent(info as Position.Info) as Void {
        if (info.accuracy != null) {
            mQuality = info.accuracy as Position.Quality;
        }
        if (info.speed != null && (info.speed as Numeric).toFloat() >= 0.0f) {
            mSpeedMps = (info.speed as Numeric).toFloat();
        }
        if (info.heading != null) {
            mHeadingRad = (info.heading as Numeric).toFloat();
        }
        if (info.altitude != null) {
            mAltM = (info.altitude as Numeric).toFloat();
        }
    }

    public function pollInfo() as Position.Info? {
        if (!mEnabled) {
            return null;
        }
        try {
            var pi = Position.getInfo();
            if (pi != null) {
                onPositionEvent(pi);
                return pi;
            }
        } catch (e) {
        }
        return null;
    }

    public function isEnabled() as Boolean { return mEnabled; }
    public function quality() as Position.Quality { return mQuality; }
    public function isLocked() as Boolean {
        return mQuality == Position.QUALITY_USABLE || mQuality == Position.QUALITY_GOOD;
    }
    public function speedMps() as Float? { return mSpeedMps; }
    public function headingRad() as Float? { return mHeadingRad; }
    public function altM() as Float? { return mAltM; }

    public function setQualityForTest(q as Position.Quality) as Void {
        mQuality = q;
    }
}
