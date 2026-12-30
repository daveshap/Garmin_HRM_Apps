import Toybox.Lang;
import Toybox.UserProfile;

// Canonical Personal 5-Zone HR Calculator & Cumulative Time + Distance Accumulator (shared across outdoor apps).
// Parameterized by preferred HR_ZONE_SPORT_* (e.g., BIKING -> GENERIC -> RUNNING for Cycling,
// GENERIC -> RUNNING for Walk/Hike) with zero fabricated fallback zones when profile data is absent.
class ZoneTracker {
    private var mPreferredSport as UserProfile.SportHrZone;
    private var mThresholds as Array<Number>;
    private var mHasValidZones as Boolean = false;
    private var mZoneSec as Array<Number>;
    private var mZoneDistM as Array<Float>;
    private var mBelowSec as Number = 0;
    private var mBelowDistM as Float = 0.0f;
    private var mTrackedSec as Number = 0;

    public function initialize(customThresholds as Array<Number>?) {
        mPreferredSport = UserProfile.HR_ZONE_SPORT_GENERIC;
        mThresholds = [0, 0, 0, 0, 0, 0];
        mZoneSec = [0, 0, 0, 0, 0, 0];
        mZoneDistM = [0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f];

        if (customThresholds != null && isValidThresholds(customThresholds)) {
            copyThresholds(customThresholds);
            mHasValidZones = true;
        } else {
            loadFromProfile();
        }
        reset();
    }

    public function setPreferredSport(preferredSport as UserProfile.SportHrZone) as Void {
        mPreferredSport = preferredSport;
        loadFromProfile();
    }

    public static function isValidThresholds(arr as Array<Number>?) as Boolean {
        if (arr == null || arr.size() < 6) {
            return false;
        }
        if (arr[0] < 30 || arr[5] > 240) {
            return false;
        }
        for (var i = 1; i < 6; i++) {
            if (arr[i] <= arr[i - 1]) {
                return false;
            }
        }
        return true;
    }

    private function copyThresholds(src as Array<Number>) as Void {
        for (var i = 0; i < 6; i++) {
            mThresholds[i] = src[i];
        }
    }

    public function loadFromProfile() as Void {
        try {
            if (Toybox has :UserProfile) {
                var zPref = UserProfile.getHeartRateZones(mPreferredSport);
                if (isValidThresholds(zPref)) {
                    copyThresholds(zPref);
                    mHasValidZones = true;
                    return;
                }
                if (mPreferredSport != UserProfile.HR_ZONE_SPORT_GENERIC) {
                    var zGen = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_GENERIC);
                    if (isValidThresholds(zGen)) {
                        copyThresholds(zGen);
                        mHasValidZones = true;
                        return;
                    }
                }
                if (mPreferredSport != UserProfile.HR_ZONE_SPORT_RUNNING) {
                    var zRun = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_RUNNING);
                    if (isValidThresholds(zRun)) {
                        copyThresholds(zRun);
                        mHasValidZones = true;
                        return;
                    }
                }
            }
        } catch (e) {
        }
    }

    public function hasValidZones() as Boolean {
        return mHasValidZones;
    }

    public function reset() as Void {
        for (var i = 0; i < 6; i++) {
            mZoneSec[i] = 0;
            mZoneDistM[i] = 0.0f;
        }
        mBelowSec = 0;
        mBelowDistM = 0.0f;
        mTrackedSec = 0;
    }

    public function thresholds() as Array<Number> {
        return mThresholds;
    }

    // Personal Zone 1 ceiling BPM (used by DfaStaminaEngine to neutralize the Zone-1 RSA paradox).
    public function zone1CeilingBpm() as Number? {
        return mHasValidZones ? mThresholds[1] : null;
    }

    public function zoneForBpm(bpm as Number?) as Number {
        if (!mHasValidZones || bpm == null || bpm <= 0) {
            return -1;
        }
        if (bpm < mThresholds[0]) { return 0; }
        if (bpm <= mThresholds[1]) { return 1; }
        if (bpm <= mThresholds[2]) { return 2; }
        if (bpm <= mThresholds[3]) { return 3; }
        if (bpm <= mThresholds[4]) { return 4; }
        return 5;
    }

    public function recordTick(bpm as Number?, dtSec as Number, deltaDistM as Float) as Void {
        if (dtSec <= 0) {
            return;
        }
        var dM = (deltaDistM > 0.0f) ? deltaDistM : 0.0f;
        var z = zoneForBpm(bpm);
        if (z < 0) {
            return;
        }
        mTrackedSec += dtSec;
        if (z == 0) {
            mBelowSec += dtSec;
            mBelowDistM += dM;
        } else {
            mZoneSec[z] += dtSec;
            mZoneDistM[z] += dM;
        }
    }

    public function zoneSeconds(zone as Number) as Number {
        if (zone == 0) { return mBelowSec; }
        if (zone < 1 || zone > 5) { return 0; }
        return mZoneSec[zone];
    }

    public function zoneDistanceMeters(zone as Number) as Float {
        if (zone == 0) { return mBelowDistM; }
        if (zone < 1 || zone > 5) { return 0.0f; }
        return mZoneDistM[zone];
    }

    public function totalInZonesSeconds() as Number {
        var sum = 0;
        for (var z = 1; z <= 5; z++) {
            sum += mZoneSec[z];
        }
        return sum;
    }

    public function maxZoneSeconds() as Number {
        var mx = 0;
        for (var z = 1; z <= 5; z++) {
            if (mZoneSec[z] > mx) {
                mx = mZoneSec[z];
            }
        }
        return mx;
    }
}
