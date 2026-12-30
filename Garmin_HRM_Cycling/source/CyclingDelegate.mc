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
        } else if (id == :keepPaused) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.acknowledgeStillExercising();
        } else if (id == :save) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.saveSession();
        } else if (id == :reconnect) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.hrm.reconnectNow(true);
        } else if (id == :discard) {
            // ENG-023: switchToView replaces Pause Menu2 with Confirmation so auto-pop returns cleanly
            var msg = WatchUi.loadResource(Rez.Strings.ConfirmDiscard) as String;
            TouchSwipeRouter.switchToDiscardConfirmation(msg, new CyclingDiscardDelegate(mSession));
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
    private var mSession as CyclingSession;
    private var mRouter as TouchSwipeRouter;

    public function initialize(session as CyclingSession) {
        BehaviorDelegate.initialize();
        mSession = session;
        mRouter = new TouchSwipeRouter();
    }

    public function onSelect() as Boolean {
        return false;
    }

    public function onKeyPressed(keyEvent as WatchUi.KeyEvent) as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);
        mRouter.noteKeyPressed(keyEvent.getKey(), nowMs);
        return false;
    }

    public function onBack() as Boolean {
        var nowMs = System.getTimer();
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }

        if (!mRouter.consumePhysicalBack(nowMs)) {
            if (mRouter.isDragSuppressActive(nowMs)) {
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
        if (mSession.notifyUserInteraction(System.getTimer())) {
            return true;
        }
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
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }
        if (mRouter.consumePhysicalNav(nowMs)) {
            return stepPageByDirection(1);
        }
        if (mRouter.isDragSuppressActive(nowMs)) {
            return true;
        }
        return handleTouchTurn(1, nowMs);
    }

    public function onPreviousPage() as Boolean {
        var nowMs = System.getTimer();
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }
        if (mRouter.consumePhysicalNav(nowMs)) {
            return stepPageByDirection(-1);
        }
        if (mRouter.isDragSuppressActive(nowMs)) {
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
        if (!mRouter.tryStartTouchTurn(nowMs)) {
            return true;
        }
        var ph = mSession.phase();
        var turned = stepPageByDirection(dir);
        if (turned && ph != CyclingSession.PHASE_LOBBY) {
            mSession.hrm.feedbackTick();
        }
        return turned;
    }

    public function onKey(keyEvent as WatchUi.KeyEvent) as Boolean {
        if (mSession.notifyUserInteraction(System.getTimer())) {
            return true;
        }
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
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }
        var res = mRouter.processSwipe(swipeEvent, nowMs);
        if (res == TouchSwipeRouter.TURN_NEXT || res == TouchSwipeRouter.TURN_PREV) {
            return handleTouchTurn(res, nowMs);
        }
        return (res == TouchSwipeRouter.TURN_CONSUMED);
    }

    public function onDrag(dragEvent as WatchUi.DragEvent) as Boolean {
        var nowMs = System.getTimer();
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }
        var res = mRouter.processDrag(dragEvent, nowMs);
        if (res == TouchSwipeRouter.TURN_NEXT || res == TouchSwipeRouter.TURN_PREV) {
            return handleTouchTurn(res, nowMs);
        }
        return (res == TouchSwipeRouter.TURN_CONSUMED);
    }

    public function onTap(clickEvent as WatchUi.ClickEvent) as Boolean {
        var nowMs = System.getTimer();
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }
        if (mRouter.isTapBlocked(nowMs)) {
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
        var title = mSession.isPausePromptPending() ? "STILL EXERCISING?" : (mSession.modeName() + " PAUSED");
        var menu = new WatchUi.Menu2({:title => title});
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuResume) as String, null, :resume, null
        ));
        if (mSession.isPausePromptPending()) {
            menu.addItem(new WatchUi.MenuItem("Keep Paused", "Reset 15m timer", :keepPaused, null));
        }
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
