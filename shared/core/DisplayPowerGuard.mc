import Toybox.Attention;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;

// Canonical AMOLED Display-Mode, Backlight Hold, Lobby Sleep, Paused Inactivity Prompt, & Saved Auto-Exit Guard.
// Shared across all 5 HRM apps (ENG-021, ENG-022, ENG-031, ENG-032):
//  1. Native FR965 `AppBase.onDisplayModeChanged()` support: wakes sleeping Lobby on wrist raise
//     and updates display-mode state immediately without waiting for a 1 Hz timer tick.
//  2. Fixed 15-min Hands-Free Backlight Cap (`MAX_HANDSFREE_AWAKE_MS`): tracks `mLastAutoWakeAtMs` so
//     an AOD auto-rewake (`LOW_POWER -> HIGH_POWER`) NEVER fools the guard into refreshing user interaction!
//  3. Fixed Active-Ride 48s Backlight Reset: genuine wrist raises during `PHASE_ACTIVE` reset cooldown cleanly.
//  4. First-Tap Lobby Wake Guard: waking a sleeping Lobby consumes the first tap/press so it NEVER
//     accidentally starts a workout or triggers a reconnect sweep.
//  5. 15-Minute Paused Prompt (`PAUSED_PROMPT_MS = 900,000 ms`): triggers "Are you still exercising?"
//     prompt + radio/GPS conservation once paused >= 15 minutes.
//  6. 5-Minute Saved Auto-Exit (`SAVED_AUTO_EXIT_MS = 300,000 ms`): lightweight one-shot timer exits
//     cleanly after 5 minutes on the Saved After-Action Report (zero 1 Hz timer burn).
class DisplayPowerGuard {
    public static const DISPLAY_HIGH_POWER = 0;
    public static const DISPLAY_LOW_POWER  = 1;
    public static const DISPLAY_OFF        = 2;
    public static const LOW_POWER_REDRAW_PERIOD_SEC = 5; // 0.2 Hz AOD across all 5 apps

    public static const LOBBY_IDLE_SLEEP_MS       = 180000; // 3 min screen-off Lobby sleep
    public static const LOBBY_IDLE_AWAKE_SLEEP_MS = 300000; // 5 min awake Lobby sleep
    public static const PAUSED_PROMPT_MS          = 900000; // 15 min paused -> "Still exercising?"
    public static const SAVED_AUTO_EXIT_MS        = 300000; // 5 min saved AAR -> System.exit()

    // ENG-022: Strictly < 60s Garmin BacklightOnTooLongException ceiling
    public static const KEEP_AWAKE_MAX_WINDOW_MS     = 48000;
    public static const KEEP_AWAKE_PULSE_INTERVAL_MS = 3000;
    public static const KEEP_AWAKE_REST_RESET_MS     = 5000;
    public static const MAX_HANDSFREE_AWAKE_MS       = 900000; // 15 min cap on AOD auto-rewakes

    private var mAllowAodAutoRewake as Boolean;
    private var mLastDisplayMode as Number = DISPLAY_HIGH_POWER;
    private var mLobbySleeping as Boolean = false;
    private var mLobbyWakeSuppressAtMs as Number? = null;
    private var mLastRealUserInteractMs as Number? = null;

    // Burn-in-safe 48s backlight hold state
    private var mKeepAwakeWindowStartMs as Number? = null;
    private var mLastBacklightPulseMs as Number? = null;
    private var mKeepAwakeRestStartMs as Number? = null;
    private var mLastAutoWakeAtMs as Number? = null;
    private var mKeepAwakeCoolingDown as Boolean = false;
    private var mBacklightPulseCount as Number = 0;

    // 15-minute Paused prompt state
    private var mPausedAtMs as Number? = null;
    private var mPausePromptFired as Boolean = false;
    private var mPausePromptPending as Boolean = false;
    private var mPauseRadiosConserved as Boolean = false;

    // 5-minute Saved AAR one-shot auto-exit timer
    private var mSavedExitTimer as Timer.Timer;
    private var mSavedExitArmed as Boolean = false;

    public function initialize(allowAodAutoRewake as Boolean) {
        mAllowAodAutoRewake = allowAodAutoRewake;
        mSavedExitTimer = new Timer.Timer();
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

    public static function shouldRequestDisplayUpdate(
        displayMode as Number,
        tickCounter as Number,
        prevDisplayMode as Number,
        stateChanged as Boolean
    ) as Boolean {
        if (displayMode == DISPLAY_OFF) {
            return false;
        }
        if (displayMode == DISPLAY_LOW_POWER) {
            if (prevDisplayMode != DISPLAY_LOW_POWER || stateChanged) {
                return true;
            }
            return (tickCounter % LOW_POWER_REDRAW_PERIOD_SEC) == 0;
        }
        return true;
    }

    public function lastDisplayMode() as Number {
        return mLastDisplayMode;
    }

    public function setLastDisplayMode(mode as Number) as Void {
        mLastDisplayMode = mode;
    }

    // --- Lobby Sleep & Genuine User Interaction Tracking ---

    public function isLobbySleeping() as Boolean {
        return mLobbySleeping;
    }

    public function setLobbySleeping(sleeping as Boolean) as Void {
        mLobbySleeping = sleeping;
        if (!sleeping) {
            mLobbyWakeSuppressAtMs = null;
        }
    }

    public function lastRealUserInteractMs() as Number? {
        return mLastRealUserInteractMs;
    }

    // Records a genuine physical button press, tap, or swipe.
    // Returns `true` if this call JUST woke a sleeping Lobby (or falls within the 350ms double-dispatch
    // window of that wake press, e.g. onKeyPressed -> onKey) so the caller consumes the wake event
    // instead of accidentally starting an activity or triggering a reconnect!
    public function noteRealUserInteraction(nowMs as Number, isLobby as Boolean) as Boolean {
        mLastRealUserInteractMs = nowMs;
        mLastAutoWakeAtMs = null;
        if (isLobby && mLobbySleeping) {
            mLobbySleeping = false;
            mLobbyWakeSuppressAtMs = nowMs;
            return true;
        }
        if (isLobby && mLobbyWakeSuppressAtMs != null) {
            if (CoreFmt.elapsedMs(nowMs, mLobbyWakeSuppressAtMs) <= 350) {
                return true;
            }
            mLobbyWakeSuppressAtMs = null;
        }
        return false;
    }

    // Called from `AppBase.onDisplayModeChanged()` on FR965 (CIQ 5.0+).
    // Returns `true` if a wrist-raise into HIGH_POWER just woke a sleeping Lobby.
    public function onDisplayModeChanged(nowMs as Number, isLobby as Boolean) as Boolean {
        var dispMode = currentSystemDisplayMode();
        var prevMode = mLastDisplayMode;
        mLastDisplayMode = dispMode;

        if (dispMode == DISPLAY_HIGH_POWER && prevMode != DISPLAY_HIGH_POWER) {
            var wasOwnAutoWake = (mLastAutoWakeAtMs != null
                && CoreFmt.elapsedMs(nowMs, mLastAutoWakeAtMs) <= 2500);
            if (!wasOwnAutoWake) {
                mLastRealUserInteractMs = nowMs;
            }
            if (isLobby && mLobbySleeping) {
                mLobbySleeping = false;
                mLobbyWakeSuppressAtMs = null;
                return true;
            }
        }
        return false;
    }

    public function checkLobbyIdleSleep(nowMs as Number, dispMode as Number, servicesRunning as Boolean) as Boolean {
        if (!servicesRunning) {
            return false;
        }
        if (mLastRealUserInteractMs == null) {
            mLastRealUserInteractMs = nowMs;
            return false;
        }
        var idleMs = CoreFmt.elapsedMs(nowMs, mLastRealUserInteractMs as Number);
        var limitMs = (dispMode == DISPLAY_HIGH_POWER) ? LOBBY_IDLE_AWAKE_SLEEP_MS : LOBBY_IDLE_SLEEP_MS;
        if (idleMs >= limitMs) {
            mLobbySleeping = true;
            return true;
        }
        return false;
    }

    // --- Burn-In-Safe 48s Backlight Hold (Fixes Biofeedback/Mobility Self-Reset & Cycling 48s Lockout!) ---

    public function resetKeepAwake() as Void {
        mKeepAwakeCoolingDown = false;
        mKeepAwakeWindowStartMs = null;
        mKeepAwakeRestStartMs = null;
        mLastBacklightPulseMs = null;
        mLastAutoWakeAtMs = null;
    }

    public function startFreshKeepAwakeWindow(nowMs as Number, enabled as Boolean) as Void {
        resetKeepAwake();
        mLastRealUserInteractMs = nowMs;
        if (enabled) {
            mKeepAwakeWindowStartMs = nowMs;
            pulseBacklightSafe(nowMs);
        }
    }

    public function pulseOnUserInteraction(
        nowMs as Number,
        appActive as Boolean,
        enabled as Boolean,
        isActivePhase as Boolean
    ) as Void {
        if (!appActive || !enabled || !isActivePhase) {
            return;
        }
        if (mKeepAwakeCoolingDown) {
            if (mKeepAwakeRestStartMs != null && CoreFmt.elapsedMs(nowMs, mKeepAwakeRestStartMs) >= 1500) {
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
        if (CoreFmt.elapsedMs(nowMs, mKeepAwakeWindowStartMs) < KEEP_AWAKE_MAX_WINDOW_MS) {
            if (mLastBacklightPulseMs == null || CoreFmt.elapsedMs(nowMs, mLastBacklightPulseMs) >= 1000) {
                pulseBacklightSafe(nowMs);
            }
        }
    }

    public function manageKeepAwake(
        nowMs as Number,
        dispMode as Number,
        prevDispMode as Number,
        appActive as Boolean,
        enabled as Boolean,
        isActivePhase as Boolean
    ) as Void {
        if (!appActive || !enabled || !isActivePhase) {
            return;
        }

        // Detect wrist-raise into HIGH_POWER; NEVER confuse our own AOD auto-rewake with a user wrist-raise!
        if (prevDispMode != DISPLAY_HIGH_POWER && dispMode == DISPLAY_HIGH_POWER) {
            var wasOwnAutoWake = (mLastAutoWakeAtMs != null
                && CoreFmt.elapsedMs(nowMs, mLastAutoWakeAtMs) <= 2500);
            if (!wasOwnAutoWake) {
                mLastRealUserInteractMs = nowMs;
            }
            if (!mKeepAwakeCoolingDown
                || (mKeepAwakeRestStartMs != null && CoreFmt.elapsedMs(nowMs, mKeepAwakeRestStartMs) >= 2000)) {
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
                } else if (mAllowAodAutoRewake
                    && CoreFmt.elapsedMs(nowMs, mKeepAwakeRestStartMs) >= KEEP_AWAKE_REST_RESET_MS) {
                    // Strictly bounded by 15 min from LAST GENUINE USER INTERACTION (never reset by auto-wake!)
                    var withinHandsfreeCap = (mLastRealUserInteractMs == null)
                        || (CoreFmt.elapsedMs(nowMs, mLastRealUserInteractMs as Number) <= MAX_HANDSFREE_AWAKE_MS);
                    if (withinHandsfreeCap) {
                        mKeepAwakeCoolingDown = false;
                        mKeepAwakeRestStartMs = null;
                        mKeepAwakeWindowStartMs = nowMs;
                        mLastAutoWakeAtMs = nowMs;
                        pulseBacklightSafe(nowMs);
                    }
                }
            }
            return;
        }

        if (dispMode != DISPLAY_HIGH_POWER) {
            mKeepAwakeWindowStartMs = null;
            return;
        }

        if (mKeepAwakeWindowStartMs == null) {
            mKeepAwakeWindowStartMs = nowMs;
        }
        if (CoreFmt.elapsedMs(nowMs, mKeepAwakeWindowStartMs) >= KEEP_AWAKE_MAX_WINDOW_MS) {
            mKeepAwakeCoolingDown = true;
            mKeepAwakeRestStartMs = null;
            return;
        }
        if (mLastBacklightPulseMs == null
            || CoreFmt.elapsedMs(nowMs, mLastBacklightPulseMs) >= KEEP_AWAKE_PULSE_INTERVAL_MS) {
            pulseBacklightSafe(nowMs);
        }
    }

    private function pulseBacklightSafe(nowMs as Number) as Void {
        mLastBacklightPulseMs = nowMs;
        mBacklightPulseCount += 1;
        if ((Toybox has :Attention) && (Attention has :backlight)) {
            try {
                Attention.backlight(true);
            } catch (e) {
                mKeepAwakeCoolingDown = true;
                mKeepAwakeRestStartMs = null;
            }
        }
    }

    public function isCoolingDown() as Boolean { return mKeepAwakeCoolingDown; }
    public function backlightPulseCount() as Number { return mBacklightPulseCount; }

    // --- 15-Minute Paused Inactivity Prompt ("Are you still exercising?") ---

    public function onEnterPaused(nowMs as Number) as Void {
        mPausedAtMs = nowMs;
        mPausePromptFired = false;
        mPausePromptPending = false;
        mPauseRadiosConserved = false;
    }

    public function onLeavePaused() as Void {
        mPausedAtMs = null;
        mPausePromptFired = false;
        mPausePromptPending = false;
        mPauseRadiosConserved = false;
    }

    // Returns `true` exactly once when paused >= 15 minutes (`PAUSED_PROMPT_MS`).
    public function checkPausedTimeout(nowMs as Number) as Boolean {
        if (mPausedAtMs == null || mPausePromptFired) {
            return false;
        }
        if (CoreFmt.elapsedMs(nowMs, mPausedAtMs as Number) >= PAUSED_PROMPT_MS) {
            mPausePromptFired = true;
            mPausePromptPending = true;
            mPauseRadiosConserved = true;
            return true;
        }
        return false;
    }

    public function acknowledgeStillExercising(nowMs as Number) as Void {
        mPausedAtMs = nowMs;
        mPausePromptFired = false;
        mPausePromptPending = false;
        mPauseRadiosConserved = false;
    }

    public function isPausePromptPending() as Boolean { return mPausePromptPending; }
    public function arePauseRadiosConserved() as Boolean { return mPauseRadiosConserved; }

    public static function fireStillExercisingAlert() as Void {
        try {
            var ds = System.getDeviceSettings();
            if (Toybox has :Attention) {
                if (ds.vibrateOn && (Attention has :vibrate)) {
                    Attention.vibrate([
                        new Attention.VibeProfile(85, 160),
                        new Attention.VibeProfile(0, 120),
                        new Attention.VibeProfile(85, 160)
                    ]);
                }
                if (ds.tonesOn && (Attention has :playTone)) {
                    Attention.playTone(Attention.TONE_ALERT_LO);
                }
            }
        } catch (e) {
        }
    }

    // --- 5-Minute Saved After-Action Report One-Shot Auto-Exit ---

    public function armSavedAutoExit(callback as Method() as Void) as Void {
        cancelSavedAutoExit();
        try {
            mSavedExitTimer.start(callback, SAVED_AUTO_EXIT_MS, false);
            mSavedExitArmed = true;
        } catch (e) {
            mSavedExitArmed = false;
        }
    }

    public function bumpSavedAutoExit(callback as Method() as Void) as Void {
        if (mSavedExitArmed) {
            armSavedAutoExit(callback);
        }
    }

    public function cancelSavedAutoExit() as Void {
        if (mSavedExitArmed) {
            try {
                mSavedExitTimer.stop();
            } catch (e) {
            }
            mSavedExitArmed = false;
        }
    }

    public function isSavedAutoExitArmed() as Boolean {
        return mSavedExitArmed;
    }
}
