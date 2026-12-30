import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Discard confirmation dialog delegate (pushed via switchToView so auto-pop returns cleanly).
class CyclingDiscardDelegate extends WatchUi.ConfirmationDelegate {
    private var mSession as CyclingSession;

    public function initialize(session as CyclingSession) {
        ConfirmationDelegate.initialize();
        mSession = session;
    }

    public function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            mSession.discardSession();
        }
        return true;
    }
}

// Bike + Gear weight tuner submenu (6..22 kg + Reset to Mode Default).
class BikeWeightMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as CyclingSession;
    private var mMenu as WatchUi.Menu2;

    public function initialize(session as CyclingSession, menu as WatchUi.Menu2) {
        Menu2InputDelegate.initialize();
        mSession = session;
        mMenu = menu;
    }

    private function refreshSublabels() as Void {
        var isMetric = (System.getDeviceSettings().weightUnits == System.UNIT_METRIC);
        var wStr = Fmt.weightCompact(mSession.effectiveBikeKg(), isMetric);
        mMenu.setTitle("BIKE: " + wStr);
        var idx = mMenu.findItemById(:reset);
        if (idx >= 0) {
            var it = mMenu.getItem(idx);
            if (it != null) {
                var defKg = CyclingPowerEngine.defaultBikeKgForMode(mSession.mode());
                it.setSubLabel(mSession.modeName() + " default (" + Fmt.weightCompact(defKg, isMetric) + ")");
            }
        }
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :plus1) {
            mSession.adjustBikeKg(1);
            refreshSublabels();
        } else if (id == :minus1) {
            mSession.adjustBikeKg(-1);
            refreshSublabels();
        } else if (id == :reset) {
            mSession.resetBikeKgToModeDefault();
            refreshSublabels();
        } else if (id == :done) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
    }

    public function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }
}

// Menu2 handler for Pause Menu & Non-Pausing Live Options / Lobby Options.
class CyclingMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as CyclingSession;

    public function initialize(session as CyclingSession) {
        Menu2InputDelegate.initialize();
        mSession = session;
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :resume) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.resumeSession();
        } else if (id == :save) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.saveSession();
        } else if (id == :reconnect) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.hrm.reconnectNow(true);
        } else if (id == :discard) {
            // ENG-023: switchToView replaces Pause Menu2 with Confirmation so auto-pop returns cleanly
            var msg = WatchUi.loadResource(Rez.Strings.ConfirmDiscard) as String;
            WatchUi.switchToView(
                new WatchUi.Confirmation(msg),
                new CyclingDiscardDelegate(mSession),
                WatchUi.SLIDE_IMMEDIATE
            );
        } else if (id == :bikeWeight) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            CyclingDelegate.pushBikeWeightMenu(mSession);
        } else if (id == :screenHold) {
            mSession.toggleMaxAwake();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        } else if (id == :clearStrap) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.hrm.clearSavedStrap();
        }
    }

    public function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }
}

// Single-Detent FR965 Touchscreen + Pure 5-Button Input Delegate (ENG-023 hardened).
//   - Physical keys stamped in `onKeyPressed()` isolate left-edge `SWIPE_RIGHT` (always page back,
//     never pauses/exits) from physical `KEY_ESC`/`KEY_LAP`.
//   - Time-bounded 280ms `mDragSuppressUntilMs` + 450ms `TOUCH_TURN_COOLDOWN_MS` guarantees uniform
//     single-detent swiping (`1 gesture == 1 page`) without ever swallowing physical UP/DOWN buttons.
//   - `onSelect()` returns `false` so taps reach coordinate-checked `onTap()` while START reaches `onKey()`.
class CyclingDelegate extends WatchUi.BehaviorDelegate {
    public static const DRAG_SWIPE_THRESHOLD_PX = 68;
    public static const TOUCH_TURN_COOLDOWN_MS  = 450;
    public static const DRAG_SUPPRESS_WINDOW_MS = 280;

    private var mSession as CyclingSession;
    private var mDragStartX as Number? = null;
    private var mDragStartY as Number? = null;
    private var mDragConsumed as Boolean = false;
    private var mDragSuppressUntilMs as Number? = null;
    private var mLastTouchDragMs as Number? = null;
    private var mLastTouchTurnAtMs as Number? = null;
    private var mLastPhysicalEscMs as Number? = null;
    private var mLastPhysicalNavMs as Number? = null;

    public function initialize(session as CyclingSession) {
        BehaviorDelegate.initialize();
        mSession = session;
    }

    public function onSelect() as Boolean {
        return false;
    }

    public function onKeyPressed(keyEvent as WatchUi.KeyEvent) as Boolean {
        var nowMs = System.getTimer();
        var key = keyEvent.getKey();
        if (key == WatchUi.KEY_ESC || key == WatchUi.KEY_LAP) {
            mLastPhysicalEscMs = nowMs;
        } else if (key == WatchUi.KEY_UP || key == WatchUi.KEY_DOWN) {
            mLastPhysicalNavMs = nowMs;
        }
        return false;
    }

    private function isPhysicalKeyRecent(stampMs as Number?, nowMs as Number, windowMs as Number) as Boolean {
        return stampMs != null && Fmt.elapsedMs(nowMs, stampMs) <= windowMs;
    }

    private function isDragSuppressActive(nowMs as Number) as Boolean {
        if (mDragSuppressUntilMs == null) {
            return false;
        }
        var rem = Fmt.elapsedMs(mDragSuppressUntilMs as Number, nowMs);
        if (rem > 0 && rem <= 1000) {
            return true;
        }
        mDragSuppressUntilMs = null;
        return false;
    }

    public function onBack() as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);

        var recentDrag = (mLastTouchDragMs != null && Fmt.elapsedMs(nowMs, mLastTouchDragMs) <= 450);
        var isPhysicalBack = isPhysicalKeyRecent(mLastPhysicalEscMs, nowMs, 1500) && !recentDrag;
        mLastPhysicalEscMs = null;

        if (!isPhysicalBack) {
            if (isDragSuppressActive(nowMs)) {
                return true;
            }
            return handleTouchTurn(-1, nowMs);
        }

        // Physical BACK/LAP: jump to Page 1 Home during active rides (zero auto-laps, zero accidental pause)
        var ph = mSession.phase();
        if (ph == CyclingSession.PHASE_ACTIVE) {
            mSession.jumpToHomePage();
            return true;
        }
        if (ph == CyclingSession.PHASE_PAUSED) {
            pushPauseMenu();
            return true;
        }
        if (ph == CyclingSession.PHASE_SAVED) {
            mSession.stopAppServices();
            return false;
        }
        return false;
    }

    public function onMenu() as Boolean {
        mSession.notifyUserInteraction(System.getTimer());
        var ph = mSession.phase();
        if (ph == CyclingSession.PHASE_SAVED) {
            return true;
        }
        if (ph == CyclingSession.PHASE_PAUSED) {
            pushPauseMenu();
            return true;
        }
        pushOptionsMenu();
        return true;
    }

    public function onNextPage() as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);
        if (isPhysicalKeyRecent(mLastPhysicalNavMs, nowMs, 500)) {
            mLastPhysicalNavMs = null;
            return stepPageByDirection(1);
        }
        if (isDragSuppressActive(nowMs)) {
            return true;
        }
        return handleTouchTurn(1, nowMs);
    }

    public function onPreviousPage() as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);
        if (isPhysicalKeyRecent(mLastPhysicalNavMs, nowMs, 500)) {
            mLastPhysicalNavMs = null;
            return stepPageByDirection(-1);
        }
        if (isDragSuppressActive(nowMs)) {
            return true;
        }
        return handleTouchTurn(-1, nowMs);
    }

    public function stepPageByDirection(delta as Number) as Boolean {
        var ph = mSession.phase();
        if (ph == CyclingSession.PHASE_LOBBY) {
            mSession.stepMode((delta >= 0) ? 1 : -1);
            return true;
        }
        if (ph == CyclingSession.PHASE_ACTIVE || ph == CyclingSession.PHASE_PAUSED) {
            if (delta >= 0) {
                mSession.nextPage();
            } else {
                mSession.prevPage();
            }
            return true;
        }
        if (ph == CyclingSession.PHASE_SAVED) {
            if (delta >= 0) {
                mSession.nextSummaryPage();
            } else {
                mSession.prevSummaryPage();
            }
            return true;
        }
        return false;
    }

    public function handleTouchTurn(dir as Number, nowMs as Number) as Boolean {
        mSession.notifyUserInteraction(nowMs);
        if (mLastTouchTurnAtMs != null && Fmt.elapsedMs(nowMs, mLastTouchTurnAtMs) < TOUCH_TURN_COOLDOWN_MS) {
            return true;
        }
        var ph = mSession.phase();
        var turned = stepPageByDirection(dir);
        if (turned) {
            mLastTouchTurnAtMs = nowMs;
            if (ph != CyclingSession.PHASE_LOBBY) {
                mSession.hrm.feedbackTick();
            }
        }
        return turned;
    }

    public function onKey(keyEvent as WatchUi.KeyEvent) as Boolean {
        mSession.notifyUserInteraction(System.getTimer());
        var key = keyEvent.getKey();
        if (key == WatchUi.KEY_ENTER || key == WatchUi.KEY_START) {
            var ph = mSession.phase();
            if (ph == CyclingSession.PHASE_LOBBY) {
                mSession.requestStartFromLobby();
                return true;
            }
            if (ph == CyclingSession.PHASE_ACTIVE) {
                mSession.pauseSession();
                pushPauseMenu();
                return true;
            }
            if (ph == CyclingSession.PHASE_PAUSED) {
                // One-press START resumes immediately while viewing paused watch screen
                mSession.resumeSession();
                return true;
            }
            if (ph == CyclingSession.PHASE_SAVED) {
                mSession.exitSavedApp();
                return true;
            }
        }
        return false;
    }

    public function onSwipe(swipeEvent as WatchUi.SwipeEvent) as Boolean {
        var nowMs = System.getTimer();
        if (isDragSuppressActive(nowMs)) {
            return true;
        }
        var dir = swipeEvent.getDirection();
        if (dir == WatchUi.SWIPE_UP || dir == WatchUi.SWIPE_LEFT) {
            return handleTouchTurn(1, nowMs);
        }
        if (dir == WatchUi.SWIPE_DOWN || dir == WatchUi.SWIPE_RIGHT) {
            return handleTouchTurn(-1, nowMs);
        }
        return false;
    }

    public function onDrag(dragEvent as WatchUi.DragEvent) as Boolean {
        var nowMs = System.getTimer();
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
            }
            return wasConsumed;
        }
        if (coords == null || coords.size() < 2) {
            return false;
        }
        if (dtype == WatchUi.DRAG_TYPE_START) {
            mDragStartX = coords[0];
            mDragStartY = coords[1];
            mDragConsumed = false;
            return false;
        }
        if (mDragConsumed || mDragStartX == null || mDragStartY == null) {
            return mDragConsumed;
        }
        var dx = coords[0] - (mDragStartX as Number);
        var dy = coords[1] - (mDragStartY as Number);
        var adx = dx.abs();
        var ady = dy.abs();
        if (adx >= DRAG_SWIPE_THRESHOLD_PX || ady >= DRAG_SWIPE_THRESHOLD_PX) {
            mDragConsumed = true;
            mDragSuppressUntilMs = nowMs + DRAG_SUPPRESS_WINDOW_MS;
            var step = (ady >= adx)
                ? ((dy < 0) ? 1 : -1)
                : ((dx < 0) ? 1 : -1);
            return handleTouchTurn(step, nowMs);
        }
        return false;
    }

    public function onTap(clickEvent as WatchUi.ClickEvent) as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);
        if (mLastTouchTurnAtMs != null && Fmt.elapsedMs(nowMs, mLastTouchTurnAtMs) < 350) {
            return true;
        }
        var coords = clickEvent.getCoordinates();
        if (coords == null || coords.size() < 2) {
            return true;
        }
        var x = coords[0];
        var y = coords[1];
        var ph = mSession.phase();

        if (ph == CyclingSession.PHASE_LOBBY) {
            // Top-left HRM tile (y: 44..136, x: 76..226): reconnect ONLY when disconnected
            if (y >= 44 && y <= 136 && x >= 76 && x < 227) {
                if (!mSession.hrm.isConnected()) {
                    mSession.hrm.reconnectNow(true);
                } else {
                    mSession.hrm.feedbackTick();
                }
                return true;
            }
            // Center Mode Carousel Card (y: 140..250): cycles ROAD / GRAVEL / MTB without starting
            if (y >= 140 && y <= 250) {
                mSession.stepMode((x < 227) ? -1 : 1);
                return true;
            }
            // Quick-Tap Option Row (y: 254..314): Left = Bike Weight Tuner | Right = Screen Hold
            if (y >= 254 && y <= 314) {
                if (x < 227) {
                    pushBikeWeightMenu(mSession);
                } else {
                    mSession.toggleMaxAwake();
                }
                return true;
            }
            // Bottom START CTA Pill ONLY (y: 314..410, x: 84..370)
            if (y >= 314 && y <= 410 && x >= 84 && x <= 370) {
                mSession.requestStartFromLobby();
                return true;
            }
            return true;
        }

        if (ph == CyclingSession.PHASE_ACTIVE || ph == CyclingSession.PHASE_PAUSED) {
            if (y <= 88 && x < 227 && !mSession.hrm.isConnected()) {
                mSession.hrm.reconnectNow(true);
                return true;
            }
            if (ph == CyclingSession.PHASE_PAUSED && y >= 336) {
                pushPauseMenu();
                return true;
            }
            return true;
        }

        if (ph == CyclingSession.PHASE_SAVED) {
            if (y >= 364 && x >= 108 && x <= 346) {
                mSession.hrm.feedbackTick();
                mSession.exitSavedApp();
                return true;
            }
            if (y >= 80 && y < 364) {
                if (x >= 330) {
                    mSession.hrm.feedbackTick();
                    mSession.nextSummaryPage();
                } else if (x <= 124) {
                    mSession.hrm.feedbackTick();
                    mSession.prevSummaryPage();
                }
            }
            return true;
        }

        return true;
    }

    public static function shouldShowPauseReconnect(strapConnected as Boolean) as Boolean {
        return !strapConnected;
    }

    private function hrmSubLabel() as String {
        if (mSession.hrm.isConnected()) { return "Connected"; }
        if (mSession.hrm.state() == HrmManager.STATE_RECONNECTING) { return "Reconnecting..."; }
        return "Tap to search";
    }

    private function pushPauseMenu() as Void {
        var menu = new WatchUi.Menu2({:title => mSession.modeName() + " PAUSED"});
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuResume) as String, null, :resume, null
        ));
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuSave) as String, null, :save, null
        ));
        if (shouldShowPauseReconnect(mSession.hrm.isConnected())) {
            menu.addItem(new WatchUi.MenuItem(
                WatchUi.loadResource(Rez.Strings.MenuReconnect) as String, hrmSubLabel(), :reconnect, null
            ));
        }
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuDiscard) as String, null, :discard, null
        ));
        WatchUi.pushView(menu, new CyclingMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }

    private function pushOptionsMenu() as Void {
        var isMetricW = (System.getDeviceSettings().weightUnits == System.UNIT_METRIC);
        var menu = new WatchUi.Menu2({:title => "RIDE OPTIONS"});
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuBikeWeight) as String,
            Fmt.weightCompact(mSession.effectiveBikeKg(), isMetricW),
            :bikeWeight,
            null
        ));
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuScreenHold) as String,
            mSession.maxAwakeEnabled() ? "Max Awake (48s)" : "Standard",
            :screenHold,
            null
        ));
        if (!mSession.hrm.isConnected()) {
            menu.addItem(new WatchUi.MenuItem(
                WatchUi.loadResource(Rez.Strings.MenuReconnect) as String, hrmSubLabel(), :reconnect, null
            ));
        }
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuClearStrap) as String, null, :clearStrap, null
        ));
        WatchUi.pushView(menu, new CyclingMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }

    public static function pushBikeWeightMenu(session as CyclingSession) as Void {
        var isMetricW = (System.getDeviceSettings().weightUnits == System.UNIT_METRIC);
        var wStr = Fmt.weightCompact(session.effectiveBikeKg(), isMetricW);
        var menu = new WatchUi.Menu2({:title => "BIKE: " + wStr});
        menu.addItem(new WatchUi.MenuItem("+1 kg (+2 lb)", "Heavier bike / bags", :plus1, null));
        menu.addItem(new WatchUi.MenuItem("-1 kg (-2 lb)", "Lighter bike / race", :minus1, null));
        var defKg = CyclingPowerEngine.defaultBikeKgForMode(session.mode());
        menu.addItem(new WatchUi.MenuItem(
            "Reset Default",
            session.modeName() + " default (" + Fmt.weightCompact(defKg, isMetricW) + ")",
            :reset,
            null
        ));
        menu.addItem(new WatchUi.MenuItem("Done", null, :done, null));
        WatchUi.pushView(menu, new BikeWeightMenuDelegate(session, menu), WatchUi.SLIDE_UP);
    }
}
