import Toybox.Lang;
import Toybox.WatchUi;

// Canonical FR965 Single-Detent Touch + 5-Button Input Router (ENG-023).
// Eliminates all 5 FR965 BehaviorDelegate hardware traps across all 5 HRM apps:
//  1. Physical-key timestamping (`onKeyPressed`): isolates left-edge touchscreen `SWIPE_RIGHT`
//     (which FR965 OS aliases to `onBack()`/`KEY_ESC`) from genuine physical BACK button presses.
//  2. Time-bounded drag suppression (`280 ms` `mDragSuppressUntilMs`): prevents OS trailing
//     `onSwipe` / `onNextPage` double-stepping without a sticky boolean that swallows future swipes.
//  3. Unified `68 px` drag threshold & `450 ms` single-detent turn cooldown + `350 ms` post-swipe tap lock.
//  4. Atomic `WatchUi.switchToView()` Confirmation helper (eliminates double-pop stack corruption).
class TouchSwipeRouter {
    public static const DRAG_SWIPE_THRESHOLD_PX  = 68;
    public static const TOUCH_TURN_COOLDOWN_MS   = 450;
    public static const POST_SWIPE_TAP_LOCK_MS   = 350;
    public static const DRAG_SUPPRESS_WINDOW_MS  = 280;
    public static const PHYSICAL_ESC_WINDOW_MS   = 1500;
    public static const PHYSICAL_NAV_WINDOW_MS   = 500;
    public static const RECENT_DRAG_GUARD_MS     = 450;

    public static const TURN_NONE     = 0;
    public static const TURN_NEXT     = 1;
    public static const TURN_PREV     = -1;
    public static const TURN_CONSUMED = 2; // Event handled/suppressed without changing page

    private var mDragStartX as Number? = null;
    private var mDragStartY as Number? = null;
    private var mDragConsumed as Boolean = false;
    private var mDragSuppressUntilMs as Number? = null;
    private var mLastTouchDragMs as Number? = null;
    private var mLastTouchTurnAtMs as Number? = null;
    private var mLastPhysicalEscMs as Number? = null;
    private var mLastPhysicalNavMs as Number? = null;

    public function initialize() {
    }

    // Call from Delegate.onKeyPressed(keyEvent) to distinguish physical hardware buttons from touch aliases.
    public function noteKeyPressed(key as WatchUi.Key, nowMs as Number) as Void {
        if (key == WatchUi.KEY_ESC || key == WatchUi.KEY_LAP) {
            mLastPhysicalEscMs = nowMs;
        } else if (key == WatchUi.KEY_UP || key == WatchUi.KEY_DOWN) {
            mLastPhysicalNavMs = nowMs;
        }
    }

    // Returns true ONLY for a genuine physical BACK/LAP press (false for FR965 touchscreen SWIPE_RIGHT!).
    public function consumePhysicalBack(nowMs as Number) as Boolean {
        var recentDrag = (mLastTouchDragMs != null && CoreFmt.elapsedMs(nowMs, mLastTouchDragMs) <= RECENT_DRAG_GUARD_MS);
        var isPhysical = (mLastPhysicalEscMs != null
            && CoreFmt.elapsedMs(nowMs, mLastPhysicalEscMs) <= PHYSICAL_ESC_WINDOW_MS
            && !recentDrag);
        mLastPhysicalEscMs = null;
        return isPhysical;
    }

    // Returns true if physical UP/DOWN button was just pressed (bypasses touch cooldown).
    public function consumePhysicalNav(nowMs as Number) as Boolean {
        var isPhysical = (mLastPhysicalNavMs != null
            && CoreFmt.elapsedMs(nowMs, mLastPhysicalNavMs) <= PHYSICAL_NAV_WINDOW_MS);
        mLastPhysicalNavMs = null;
        return isPhysical;
    }

    public function isDragSuppressActive(nowMs as Number) as Boolean {
        if (mDragSuppressUntilMs == null) {
            return false;
        }
        var rem = CoreFmt.elapsedMs(mDragSuppressUntilMs as Number, nowMs);
        if (rem > 0 && rem <= 1000) {
            return true;
        }
        mDragSuppressUntilMs = null;
        return false;
    }

    public function isTapBlocked(nowMs as Number) as Boolean {
        return mLastTouchTurnAtMs != null && CoreFmt.elapsedMs(nowMs, mLastTouchTurnAtMs) < POST_SWIPE_TAP_LOCK_MS;
    }

    // Enforces 450ms single-detent cooldown. Returns true if a page turn is permitted and stamps the cooldown.
    public function tryStartTouchTurn(nowMs as Number) as Boolean {
        if (mLastTouchTurnAtMs != null && CoreFmt.elapsedMs(nowMs, mLastTouchTurnAtMs) < TOUCH_TURN_COOLDOWN_MS) {
            return false;
        }
        mLastTouchTurnAtMs = nowMs;
        return true;
    }

    // Processes WatchUi.DragEvent. Returns TURN_NEXT (+1), TURN_PREV (-1), TURN_CONSUMED (2), or TURN_NONE (0).
    public function processDrag(dragEvent as WatchUi.DragEvent, nowMs as Number) as Number {
        mLastTouchDragMs = nowMs;
        var dtype = dragEvent.getType();
        var coords = dragEvent.getCoordinates();

        if (dtype == WatchUi.DRAG_TYPE_STOP) {
            var wasConsumed = mDragConsumed;
            mDragStartX = null;
            mDragStartY = null;
            mDragConsumed = false;
            if (wasConsumed) {
                mDragSuppressUntilMs = nowMs + DRAG_SUPPRESS_WINDOW_MS;
                return TURN_CONSUMED;
            }
            return TURN_NONE;
        }
        if (coords == null || coords.size() < 2) {
            return TURN_NONE;
        }
        if (dtype == WatchUi.DRAG_TYPE_START) {
            mDragStartX = coords[0];
            mDragStartY = coords[1];
            mDragConsumed = false;
            return TURN_NONE;
        }
        if (mDragConsumed || mDragStartX == null || mDragStartY == null) {
            return mDragConsumed ? TURN_CONSUMED : TURN_NONE;
        }
        var dx = coords[0] - (mDragStartX as Number);
        var dy = coords[1] - (mDragStartY as Number);
        var adx = dx.abs();
        var ady = dy.abs();
        if (adx >= DRAG_SWIPE_THRESHOLD_PX || ady >= DRAG_SWIPE_THRESHOLD_PX) {
            mDragConsumed = true;
            mDragSuppressUntilMs = nowMs + DRAG_SUPPRESS_WINDOW_MS;
            if (ady >= adx) {
                return (dy < 0) ? TURN_NEXT : TURN_PREV;
            }
            return (dx < 0) ? TURN_NEXT : TURN_PREV;
        }
        return TURN_NONE;
    }

    // Processes WatchUi.SwipeEvent. Returns TURN_NEXT (+1), TURN_PREV (-1), TURN_CONSUMED (2), or TURN_NONE (0).
    public function processSwipe(swipeEvent as WatchUi.SwipeEvent, nowMs as Number) as Number {
        if (isDragSuppressActive(nowMs)) {
            return TURN_CONSUMED;
        }
        var dir = swipeEvent.getDirection();
        if (dir == WatchUi.SWIPE_UP || dir == WatchUi.SWIPE_LEFT) {
            return TURN_NEXT;
        }
        if (dir == WatchUi.SWIPE_DOWN || dir == WatchUi.SWIPE_RIGHT) {
            return TURN_PREV;
        }
        return TURN_NONE;
    }

    // Deterministic test helper simulating FR965's real DRAG_START -> DRAG_CONTINUE -> DRAG_STOP -> trailing SWIPE.
    public function simulateDragThenTrailingSwipeForTest(
        startX as Number,
        startY as Number,
        endX as Number,
        endY as Number,
        nowMs as Number
    ) as Number {
        mLastTouchDragMs = nowMs;
        mDragStartX = startX;
        mDragStartY = startY;
        mDragConsumed = false;

        var dx = endX - startX;
        var dy = endY - startY;
        var adx = dx.abs();
        var ady = dy.abs();
        var step = TURN_NONE;

        if (adx >= DRAG_SWIPE_THRESHOLD_PX || ady >= DRAG_SWIPE_THRESHOLD_PX) {
            mDragConsumed = true;
            mDragSuppressUntilMs = nowMs + DRAG_SUPPRESS_WINDOW_MS;
            step = (ady >= adx) ? ((dy < 0) ? TURN_NEXT : TURN_PREV) : ((dx < 0) ? TURN_NEXT : TURN_PREV);
        }
        mDragStartX = null;
        mDragStartY = null;
        mDragConsumed = false;

        // Trailing OS swipe 40ms later MUST be suppressed if drag fired!
        var trailMs = nowMs + 40;
        if (step != TURN_NONE) {
            return step;
        }
        if (isDragSuppressActive(trailMs)) {
            return TURN_CONSUMED;
        }
        return (ady >= adx) ? ((dy < 0) ? TURN_NEXT : TURN_PREV) : ((dx < 0) ? TURN_NEXT : TURN_PREV);
    }

    // Atomic replacement of a Pause Menu2 with a native Confirmation dialog (ENG-023 #5).
    // Note: WatchUi.Confirmation pops itself automatically after onResponse(); NEVER call WatchUi.popView() inside onResponse()!
    public static function switchToDiscardConfirmation(
        prompt as String,
        delegate as WatchUi.ConfirmationDelegate
    ) as Void {
        WatchUi.switchToView(
            new WatchUi.Confirmation(prompt),
            delegate,
            WatchUi.SLIDE_IMMEDIATE
        );
    }
}
