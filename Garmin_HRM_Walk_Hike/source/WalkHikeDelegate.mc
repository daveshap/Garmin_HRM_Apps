import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Discard confirmation dialog delegate so a workout is never discarded accidentally.
class DiscardConfirmDelegate extends WatchUi.ConfirmationDelegate {
    private var mSession as WorkoutSession;

    public function initialize(session as WorkoutSession) {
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

// Menu2 handler for both Pause Menu (Resume / Reconnect / Save / Discard)
// and Quick Action Menu (Reconnect / Mark Lap / Switch Mode / Clear Saved Strap).
class WalkHikeMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as WorkoutSession;

    public function initialize(session as WorkoutSession) {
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
        } else if (id == :reconnect) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.hrm.reconnectNow(true);
        } else if (id == :lap) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.markLap();
        } else if (id == :save) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.saveSession();
        } else if (id == :discard) {
            var msg = WatchUi.loadResource(Rez.Strings.ConfirmDiscard) as String;
            TouchSwipeRouter.switchToDiscardConfirmation(msg, new DiscardConfirmDelegate(mSession));
        } else if (id == :toggleMode) {
            mSession.toggleMode();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        } else if (id == :toggleExtraPages) {
            mSession.toggleExtraPages();
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        } else if (id == :clearStrap) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.hrm.clearSavedStrap();
        }
    }

    public function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        // Keeping session paused when backing out of pause menu gives user a chance
        // to inspect pages while paused; pressing START resumes or re-opens pause menu.
    }
}

// Primary touch & 5-button input handler for Forerunner 965 (454x454 touchscreen).
//
// IMPORTANT FR965 TOUCH ARCHITECTURE (from devices/fr965/simulator.json & BehaviorDelegate docs):
//   - Garmin maps BOTH `CLICK_TYPE_TAP` touchscreen taps AND the physical `KEY_ENTER` button
//     to `BehaviorDelegate.onSelect()` first! If `onSelect()` returns `true`, `onTap(clickEvent)`
//     is NEVER called and every screen tap anywhere in the Lobby starts the workout.
//   - Similarly, `SWIPE_RIGHT` maps to `onBack()` alongside physical `KEY_ESC`.
//   - Therefore, `onSelect()` MUST return `false` so physical START/STOP (`KEY_ENTER`/`KEY_START`)
//     routes exclusively to `onKey(keyEvent)` while touchscreen taps route exclusively to
//     coordinate-checked `onTap(clickEvent)`.
class WalkHikeDelegate extends WatchUi.BehaviorDelegate {
    private var mSession as WorkoutSession;
    private var mRouter as TouchSwipeRouter;

    public function initialize(session as WorkoutSession) {
        BehaviorDelegate.initialize();
        mSession = session;
        mRouter = new TouchSwipeRouter();
    }

    // Always return false so touchscreen taps reach `onTap(clickEvent)` with (x, y) coordinates,
    // while physical START/STOP presses fall through to `onKey(KEY_ENTER)`.
    public function onSelect() as Boolean {
        return false;
    }

    public function onKeyPressed(keyEvent as WatchUi.KeyEvent) as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);
        mRouter.noteKeyPressed(keyEvent.getKey(), nowMs);
        return false;
    }

    // Advances (+1) or rewinds (-1) the active page carousel across Lobby, Workout, Paused, and Saved AAR.
    public function stepPageByDirection(delta as Number) as Boolean {
        var phase = mSession.phase();
        if (phase == WorkoutSession.PHASE_LOBBY) {
            mSession.toggleMode();
            return true;
        }
        if (phase == WorkoutSession.PHASE_ACTIVE || phase == WorkoutSession.PHASE_PAUSED) {
            if (delta > 0) {
                mSession.nextPage();
            } else {
                mSession.prevPage();
            }
            return true;
        }
        if (phase == WorkoutSession.PHASE_SAVED) {
            if (delta > 0) {
                mSession.nextSummaryPage();
            } else {
                mSession.prevSummaryPage();
            }
            return true;
        }
        return false;
    }

    private function triggerTouchPageTurn(delta as Number, nowMs as Number) as Boolean {
        if (!mRouter.tryStartTouchTurn(nowMs)) {
            return true;
        }
        var ok = stepPageByDirection(delta);
        if (ok && mSession.phase() != WorkoutSession.PHASE_LOBBY) {
            mSession.hrm.feedbackTick();
        }
        return ok;
    }

    // Physical hardware buttons ONLY (FR965 SWIPE_RIGHT alias to KEY_ESC is intercepted via TouchSwipeRouter!).
    public function onKey(keyEvent as WatchUi.KeyEvent) as Boolean {
        var nowMs = System.getTimer();
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }
        var key = keyEvent.getKey();

        // Top-right physical START/STOP button
        if (key == WatchUi.KEY_ENTER || key == WatchUi.KEY_START) {
            return handleStartStopButton();
        }

        // Physical UP / DOWN buttons (fallback if BehaviorDelegate returns false)
        if (key == WatchUi.KEY_UP) {
            return stepPageByDirection(-1);
        }
        if (key == WatchUi.KEY_DOWN) {
            return stepPageByDirection(1);
        }

        // Bottom-right physical BACK/LAP button (or OS-aliased touchscreen SWIPE_RIGHT)
        if (key == WatchUi.KEY_ESC || key == WatchUi.KEY_LAP) {
            if (!mRouter.consumePhysicalBack(nowMs)) {
                return triggerTouchPageTurn(-1, nowMs);
            }
            var phase = mSession.phase();
            if (phase == WorkoutSession.PHASE_ACTIVE) {
                mSession.markLap();
                return true;
            }
            if (phase == WorkoutSession.PHASE_PAUSED) {
                pushPauseMenu();
                return true;
            }
            if (phase == WorkoutSession.PHASE_SAVED) {
                mSession.stopAppServices();
                return false;
            }
            // In PHASE_LOBBY, return false so the system exits the watch-app cleanly.
            return false;
        }

        return false;
    }

    private function handleStartStopButton() as Boolean {
        mSession.notifyUserInteraction(System.getTimer());
        var phase = mSession.phase();
        if (phase == WorkoutSession.PHASE_LOBBY) {
            mSession.requestStartFromLobby();
            return true;
        }
        if (phase == WorkoutSession.PHASE_ACTIVE) {
            mSession.pauseSession();
            pushPauseMenu();
            return true;
        }
        if (phase == WorkoutSession.PHASE_PAUSED) {
            pushPauseMenu();
            return true;
        }
        if (phase == WorkoutSession.PHASE_SAVED) {
            mSession.exitSavedApp();
            return true;
        }
        return false;
    }

    // Middle-left UP button or touch swipe down -> previous page
    public function onPreviousPage() as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);
        if (mRouter.consumePhysicalNav(nowMs)) {
            return stepPageByDirection(-1);
        }
        if (mRouter.isDragSuppressActive(nowMs)) {
            return true;
        }
        return triggerTouchPageTurn(-1, nowMs);
    }

    // Bottom-left DOWN button or touch swipe up -> next page
    public function onNextPage() as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);
        if (mRouter.consumePhysicalNav(nowMs)) {
            return stepPageByDirection(1);
        }
        if (mRouter.isDragSuppressActive(nowMs)) {
            return true;
        }
        return triggerTouchPageTurn(1, nowMs);
    }

    // Long-press UP (MENU) -> quick action menu (Reconnect HRM, Mark Lap, Mode, Forget Strap)
    public function onMenu() as Boolean {
        mSession.notifyUserInteraction(System.getTimer());
        var phase = mSession.phase();
        if (phase == WorkoutSession.PHASE_SAVED) {
            return true;
        }
        pushActionMenu();
        return true;
    }

    // Return false so physical BACK/LAP routes to `onKey(KEY_ESC)` (and SWIPE_RIGHT turns pages!).
    public function onBack() as Boolean {
        return false;
    }

    // Omnidirectional touchscreen swipe navigation (Vertical UP/DOWN + Horizontal LEFT/RIGHT):
    public function onSwipe(swipeEvent as WatchUi.SwipeEvent) as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);
        var act = mRouter.processSwipe(swipeEvent, nowMs);
        if (act == TouchSwipeRouter.TURN_NEXT) {
            return triggerTouchPageTurn(1, nowMs);
        }
        if (act == TouchSwipeRouter.TURN_PREV) {
            return triggerTouchPageTurn(-1, nowMs);
        }
        return (act == TouchSwipeRouter.TURN_CONSUMED);
    }

    // Handles walking-speed thumb drags via canonical 68px single-detent TouchSwipeRouter.
    public function onDrag(dragEvent as WatchUi.DragEvent) as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);
        var act = mRouter.processDrag(dragEvent, nowMs);
        if (act == TouchSwipeRouter.TURN_NEXT) {
            return triggerTouchPageTurn(1, nowMs);
        }
        if (act == TouchSwipeRouter.TURN_PREV) {
            return triggerTouchPageTurn(-1, nowMs);
        }
        return (act == TouchSwipeRouter.TURN_CONSUMED);
    }

    // Touchscreen tap hit-testing (454x454 FR965 AMOLED):
    //   - Top HRM Banner / Gate Card: immediate one-tap Reconnect HRM Now!
    //   - Lobby Sport Switcher: switch WALK <-> HIKE and remain in Lobby
    //   - Lobby Bottom Start Pill: start workout
    //   - Saved After-Action Report: bottom [ DONE ] pill returns to Lobby; left/right edge taps flip pages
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
        var phase = mSession.phase();

        if (phase == WorkoutSession.PHASE_LOBBY) {
            // Top HRM 600 gate card (y: 24..158) -> reconnect when searching/dropped
            if (y >= 24 && y <= 158) {
                if (!mSession.hrm.isConnected()) {
                    mSession.hrm.reconnectNow(true);
                } else {
                    mSession.hrm.feedbackTick();
                }
                return true;
            }
            // Middle WALK | HIKE pill (y: 162..236) -> select tapped side and stay in Lobby
            if (y >= 162 && y <= 236) {
                if (x < 227) {
                    mSession.setMode(WorkoutSession.MODE_WALK);
                } else {
                    mSession.setMode(WorkoutSession.MODE_HIKE);
                }
                return true;
            }
            // Bottom START button only (y: 312..428, x: 92..362)
            if (y >= 312 && y <= 428 && x >= 92 && x <= 362) {
                mSession.requestStartFromLobby();
                return true;
            }
            return true;
        }

        if (phase == WorkoutSession.PHASE_ACTIVE || phase == WorkoutSession.PHASE_PAUSED) {
            // Persistent top HRM status / drop banner (y <= 96):
            if (y <= 96) {
                if (!mSession.hrm.isConnected()) {
                    mSession.hrm.reconnectNow(true);
                } else {
                    mSession.hrm.feedbackTick();
                }
                return true;
            }
            // If paused, tapping bottom-center opens pause menu
            if (phase == WorkoutSession.PHASE_PAUSED && y >= 340) {
                pushPauseMenu();
                return true;
            }
            return true;
        }

        if (phase == WorkoutSession.PHASE_SAVED) {
            // Dedicated bottom [ DONE ] pill (y >= 364, x: 108..346) exits cleanly to watch face
            // with all radios OFF (never silently re-igniting SatIQ GPS / BLE in PHASE_LOBBY!).
            if (y >= 364 && x >= 108 && x <= 346) {
                mSession.hrm.feedbackTick();
                mSession.exitSavedApp();
                return true;
            }
            // Convenient left/right edge tap to step through the 3 After-Action Report screens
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

    // Pause menu item order:
    //   1. Resume
    //   2. Save Activity (always directly below Resume for instant STOP -> DOWN -> START muscle memory)
    //   3. Reconnect HRM Now (ONLY shown when external HRM is NOT actively connected)
    //   4. Discard
    public static function shouldShowPauseReconnect(strapConnected as Boolean) as Boolean {
        return !strapConnected;
    }

    private function pushPauseMenu() as Void {
        var title = mSession.isPausePromptPending() ? "STILL EXERCISING?" : (mSession.modeName() + " PAUSED");
        var menu = new WatchUi.Menu2({:title => title});
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuResume) as String,
            null, :resume, null
        ));
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuSave) as String,
            null, :save, null
        ));
        if (mSession.isPausePromptPending()) {
            menu.addItem(new WatchUi.MenuItem(
                "Keep Paused", "Reset 15m timer", :keepPaused, null
            ));
        }
        if (shouldShowPauseReconnect(mSession.hrm.isConnected())) {
            menu.addItem(new WatchUi.MenuItem(
                WatchUi.loadResource(Rez.Strings.MenuReconnect) as String,
                hrmSubLabel(), :reconnect, null
            ));
        }
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuDiscard) as String,
            null, :discard, null
        ));
        WatchUi.pushView(menu, new WalkHikeMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }

    private function pushActionMenu() as Void {
        var menu = new WatchUi.Menu2({:title => "HRM & OPTIONS"});
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuReconnect) as String,
            hrmSubLabel(), :reconnect, null
        ));
        if (mSession.phase() == WorkoutSession.PHASE_ACTIVE) {
            menu.addItem(new WatchUi.MenuItem(
                WatchUi.loadResource(Rez.Strings.MenuLap) as String,
                "Lap " + (mSession.lapCount() + 1).format("%d"), :lap, null
            ));
        } else if (mSession.phase() == WorkoutSession.PHASE_LOBBY) {
            var modeStr = (mSession.mode() == WorkoutSession.MODE_HIKE)
                ? (WatchUi.loadResource(Rez.Strings.MenuSwitchHike) as String)
                : (WatchUi.loadResource(Rez.Strings.MenuSwitchWalk) as String);
            menu.addItem(new WatchUi.MenuItem(
                modeStr, "Tap to toggle", :toggleMode, null
            ));
        }
        var extraSub = mSession.extraPagesEnabled()
            ? "Shown (Nav & Sunset ON)"
            : ((mSession.mode() == WorkoutSession.MODE_HIKE) ? "Hidden (5 core screens)" : "Hidden (4 core screens)");
        menu.addItem(new WatchUi.MenuItem(
            "Nav & Sunset Pages", extraSub, :toggleExtraPages, null
        ));
        menu.addItem(new WatchUi.MenuItem(
            WatchUi.loadResource(Rez.Strings.MenuClearStrap) as String,
            "Re-scan all HRMs", :clearStrap, null
        ));
        WatchUi.pushView(menu, new WalkHikeMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }

    private function hrmSubLabel() as String {
        if (mSession.hrm.isConnected()) {
            var b = mSession.hrm.strapBpm();
            var bStr = (b != null) ? (b.format("%d") + " bpm · ") : "";
            return "Connected (" + bStr + mSession.hrm.protocol() + ")";
        }
        return "Cycle BLE + ANT+ + OS HR";
    }
}
