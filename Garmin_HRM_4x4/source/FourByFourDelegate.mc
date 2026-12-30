import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Single-Detent FR965 Touchscreen + Pure 5-Button Hardware Input Delegate, Live Options Menu,
// Synced Tune 4x4 Menu2, and Safe Pause/Discard Menu2.
//
// FR965 Event Dispatch Invariants:
//   - Physical key presses are stamped in `onKeyPressed()` so `onBack()` cleanly separates
//     touchscreen left-edge `SWIPE_RIGHT` (always turns page back, NEVER pauses/exits!) from
//     physical `KEY_ESC`/`KEY_LAP` presses.
//   - Time-bounded `mDragSuppressUntilMs` (280 ms) replaces sticky booleans so slow drags NEVER
//     swallow subsequent physical `UP`/`DOWN` button presses.
//   - `START/STOP` (`KEY_ENTER`/`KEY_START`) is the sole pause/resume button during runs; `Hold UP`
//     opens non-pausing Live Run Options; physical `BACK` jumps to Page 1 Cockpit without pausing.
class FourByFourDelegate extends WatchUi.BehaviorDelegate {
    private var mSession as FourByFourSession;
    private var mRouter as TouchSwipeRouter;

    public function initialize(session as FourByFourSession) {
        BehaviorDelegate.initialize();
        mSession = session;
        mRouter = new TouchSwipeRouter();
    }

    // Always return false so touchscreen taps reach coordinate-checked `onTap()` while physical START reaches `onKey()`.
    public function onSelect() as Boolean {
        return false;
    }

    // Stamp physical button presses without consuming them so `onBack`/`onNextPage`/`onPreviousPage`
    // can distinguish genuine hardware buttons from FR965 synthesized touch swipe behaviors!
    public function onKeyPressed(keyEvent as WatchUi.KeyEvent) as Boolean {
        var nowMs = System.getTimer();
        mSession.notifyUserInteraction(nowMs);
        mRouter.noteKeyPressed(keyEvent.getKey(), nowMs);
        return false;
    }

    // Separates FR965 left-edge touchscreen `SWIPE_RIGHT` (page back, NEVER pauses/exits) from physical `BACK`.
    public function onBack() as Boolean {
        var nowMs = System.getTimer();
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }

        if (!mRouter.consumePhysicalBack(nowMs)) {
            // Touchscreen SWIPE_RIGHT: step page back cleanly (deduplicated if onDrag already stepped!)
            if (mRouter.isDragSuppressActive(nowMs)) {
                return true;
            }
            return handleTouchTurn(-1, nowMs);
        }

        // Genuine physical BACK/LAP button:
        var ph = mSession.phase();
        if (ph == FourByFourSession.PHASE_ACTIVE) {
            // Never accidentally pause an active 4x4 on BACK; jump to Cockpit Page 1 from Page 2/3!
            mSession.jumpToCockpitPage();
            return true;
        }
        if (ph == FourByFourSession.PHASE_PAUSED) {
            pushPauseMenu();
            return true;
        }
        if (ph == FourByFourSession.PHASE_SAVED && mSession.isSummaryMaxChoicePending()) {
            // Never let physical BACK accidentally quit before answering SET MAX vs KEEP!
            if (mSession.summaryPage() != FourByFourSession.SUMMARY_DONE) {
                mSession.jumpToSummaryDonePage();
            } else {
                mSession.resolveSummaryMaxHrChoice(false);
            }
            return true;
        }
        // In PHASE_LOBBY and resolved PHASE_SAVED, stop hardware and return false so physical BACK exits cleanly.
        mSession.stopAppServices();
        return false;
    }

    public function onMenu() as Boolean {
        if (mSession.notifyUserInteraction(System.getTimer())) {
            return true;
        }
        var ph = mSession.phase();
        if (ph == FourByFourSession.PHASE_LOBBY) {
            pushLobbyTuneMenu();
            return true;
        }
        if (ph == FourByFourSession.PHASE_ACTIVE) {
            // Non-pausing Live Run Options menu (does NOT stop .FIT recording!)
            pushLiveOptionsMenu();
            return true;
        }
        if (ph == FourByFourSession.PHASE_PAUSED) {
            pushPauseMenu();
            return true;
        }
        if (ph == FourByFourSession.PHASE_SAVED && mSession.summaryPage() == FourByFourSession.SUMMARY_DONE) {
            if (mSession.applyObservedNewMaxHrFromSummary()) {
                return true;
            }
        }
        return false;
    }

    public function onNextPage() as Boolean {
        var nowMs = System.getTimer();
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }
        if (mRouter.consumePhysicalNav(nowMs)) {
            return stepByDirection(1);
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
            return stepByDirection(-1);
        }
        if (mRouter.isDragSuppressActive(nowMs)) {
            return true;
        }
        return handleTouchTurn(-1, nowMs);
    }

    public function stepByDirection(dir as Number) as Boolean {
        var ph = mSession.phase();
        if (ph == FourByFourSession.PHASE_LOBBY) {
            mSession.stepMode(dir);
            return true;
        }
        if (ph == FourByFourSession.PHASE_ACTIVE || ph == FourByFourSession.PHASE_PAUSED) {
            if (dir >= 0) {
                mSession.nextPage();
            } else {
                mSession.prevPage();
            }
            return true;
        }
        if (ph == FourByFourSession.PHASE_SAVED) {
            if (dir >= 0) {
                mSession.nextSummaryPage();
            } else {
                mSession.prevSummaryPage();
            }
            return true;
        }
        return false;
    }

    // Single-detent touch page turner: guarantees 1 swipe = 1 page across all active & saved pages.
    public function handleTouchTurn(dir as Number, nowMs as Number) as Boolean {
        mSession.notifyUserInteraction(nowMs);
        if (!mRouter.tryStartTouchTurn(nowMs)) {
            return true;
        }
        var ph = mSession.phase();
        var turned = stepByDirection(dir);
        if (turned && ph != FourByFourSession.PHASE_LOBBY) {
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
            if (ph == FourByFourSession.PHASE_LOBBY) {
                mSession.requestStartFromLobby();
                return true;
            }
            if (ph == FourByFourSession.PHASE_ACTIVE) {
                mSession.pauseSession();
                pushPauseMenu();
                return true;
            }
            if (ph == FourByFourSession.PHASE_PAUSED) {
                // Native Garmin Run UX: START resumes immediately!
                mSession.resumeSession();
                return true;
            }
            if (ph == FourByFourSession.PHASE_SAVED) {
                if (mSession.summaryPage() == FourByFourSession.SUMMARY_DONE) {
                    if (mSession.isSummaryMaxChoicePending()) {
                        mSession.resolveSummaryMaxHrChoice(true);
                    } else {
                        mSession.returnToLobby();
                    }
                } else {
                    mSession.nextSummaryPage();
                    mSession.hrm.feedbackTick();
                }
                return true;
            }
        }
        return false;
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
            return false;
        }
        var x = coords[0];
        var y = coords[1];
        var ph = mSession.phase();

        if (ph == FourByFourSession.PHASE_LOBBY) {
            // Top-left HRM tile: reconnect ONLY when disconnected; connected tile stays protected!
            if (y >= 42 && y <= 138 && x >= 76 && x < 227) {
                if (!mSession.hrm.isConnected()) {
                    mSession.forceReconnectHrm(true);
                } else {
                    mSession.hrm.feedbackTick();
                }
                return true;
            }
            if (y >= 140 && y <= 262) {
                mSession.stepMode((x < 227) ? -1 : 1);
                return true;
            }
            if (y >= 264 && y <= 322) {
                if (x < 227) {
                    pushLobbyTuneMenu();
                } else {
                    mSession.cycleAudioMode();
                }
                return true;
            }
            if (y >= 324 && y <= 410 && x >= 80 && x <= 374) {
                mSession.requestStartFromLobby();
                return true;
            }
            return false;
        }

        if (ph == FourByFourSession.PHASE_ACTIVE || ph == FourByFourSession.PHASE_PAUSED) {
            if (y <= 84 && x < 227 && !mSession.hrm.isConnected()) {
                mSession.forceReconnectHrm(true);
                return true;
            }
            if (ph == FourByFourSession.PHASE_PAUSED) {
                pushPauseMenu();
                return true;
            }
            return false;
        }

        if (ph == FourByFourSession.PHASE_SAVED) {
            if (mSession.summaryPage() == FourByFourSession.SUMMARY_DONE) {
                if (mSession.isSummaryMaxChoicePending()) {
                    // Giant Block 1 (SET MAX Y: y=140..238) & Giant Block 2 (KEEP X: y=254..352)
                    if (y >= 136 && y <= 244 && x >= 55 && x <= 399) {
                        mSession.resolveSummaryMaxHrChoice(true);
                        return true;
                    }
                    if (y >= 248 && y <= 360 && x >= 55 && x <= 399) {
                        mSession.resolveSummaryMaxHrChoice(false);
                        return true;
                    }
                    return true;
                }
                if (y >= 254 && y <= 340 && x >= 84 && x <= 370) {
                    mSession.returnToLobby();
                    return true;
                }
                return true;
            }
            mSession.nextSummaryPage();
            mSession.hrm.feedbackTick();
            return true;
        }
        return false;
    }

    public function onSwipe(swipeEvent as WatchUi.SwipeEvent) as Boolean {
        var nowMs = System.getTimer();
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }
        var act = mRouter.processSwipe(swipeEvent, nowMs);
        if (act == TouchSwipeRouter.TURN_NEXT) {
            return handleTouchTurn(1, nowMs);
        }
        if (act == TouchSwipeRouter.TURN_PREV) {
            return handleTouchTurn(-1, nowMs);
        }
        return (act == TouchSwipeRouter.TURN_CONSUMED);
    }

    public function onDrag(dragEvent as WatchUi.DragEvent) as Boolean {
        var nowMs = System.getTimer();
        if (mSession.notifyUserInteraction(nowMs)) {
            return true;
        }
        var act = mRouter.processDrag(dragEvent, nowMs);
        if (act == TouchSwipeRouter.TURN_NEXT) {
            return handleTouchTurn(1, nowMs);
        }
        if (act == TouchSwipeRouter.TURN_PREV) {
            return handleTouchTurn(-1, nowMs);
        }
        return (act == TouchSwipeRouter.TURN_CONSUMED);
    }

    public function simulateTouchSwipeRightForTest(nowMs as Number) as Boolean {
        return onBack();
    }

    public function simulateSlowDragThenPhysicalKeyForTest(nowMs as Number) as Void {
        // Simulate a slow drag followed 2s later by physical DOWN press
        mRouter.simulateDragThenTrailingSwipeForTest(227, 340, 227, 220, nowMs);
        handleTouchTurn(1, nowMs);
        mRouter.noteKeyPressed(WatchUi.KEY_DOWN, System.getTimer());
    }

    // --- Menus ---

    public function pushPauseMenu() as Void {
        var title = mSession.isPausePromptPending() ? "Still Exercising?" : "Paused";
        var menu = new WatchUi.Menu2({ :title => title });
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuResume) as String, null, :resume, null));
        if (mSession.isPausePromptPending()) {
            menu.addItem(new WatchUi.MenuItem("Keep Paused", "Reset 15m timer", :keepPaused, null));
        }
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuSave) as String, null, :save, null));
        if (!mSession.hrm.isConnected()) {
            menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuReconnect) as String, "Tap to sync", :reconnect, null));
        }
        menu.addItem(new WatchUi.MenuItem("Audio Alerts", IntervalAudio.audioModeMenuLabel(mSession.audioMode()), :cycleAudio, null));
        menu.addItem(new WatchUi.MenuItem("Screen Hold", mSession.keepAwakeEnabled() ? "Max Awake" : "Standard", :toggleKeepAwake, null));
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuDiscard) as String, null, :discard, null));
        WatchUi.pushView(menu, new FourByFourPauseMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }

    public function pushLiveOptionsMenu() as Void {
        var menu = new WatchUi.Menu2({ :title => "Run Options" });
        menu.addItem(new WatchUi.MenuItem("Audio Alerts", IntervalAudio.audioModeMenuLabel(mSession.audioMode()), :cycleAudio, null));
        menu.addItem(new WatchUi.MenuItem("Screen Hold", mSession.keepAwakeEnabled() ? "Max Awake" : "Standard", :toggleKeepAwake, null));
        if (!mSession.hrm.isConnected()) {
            menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuReconnect) as String, "Sync strap", :reconnect, null));
        }
        WatchUi.pushView(menu, new FourByFourLiveOptionsDelegate(mSession), WatchUi.SLIDE_UP);
    }

    public function pushLobbyTuneMenu() as Void {
        var menu = new WatchUi.Menu2({ :title => "Tune 4x4" });
        var maxSub = mSession.maxHr().toString() + " BPM" + (mSession.isCalibratedMaxHr() ? " (Cal)" : " (Z5)");
        var watchSub = FourByFourSession.readWatchProfileMaxHr().toString() + " BPM" + (mSession.isCalibratedMaxHr() ? "" : " (Active)");
        menu.addItem(new WatchUi.MenuItem("Max HR +1", maxSub, :maxUp, null));
        menu.addItem(new WatchUi.MenuItem("Max HR -1", maxSub, :maxDown, null));
        menu.addItem(new WatchUi.MenuItem("Use Watch Max HR", watchSub, :resetMax, null));
        menu.addItem(new WatchUi.MenuItem("Auto-End After R4", mSession.autoEndEnabled() ? "On" : "Off", :toggleAutoEnd, null));
        menu.addItem(new WatchUi.MenuItem("Audio Alerts", IntervalAudio.audioModeMenuLabel(mSession.audioMode()), :cycleAudio, null));
        menu.addItem(new WatchUi.MenuItem("Screen Hold", mSession.keepAwakeEnabled() ? "Max Awake" : "Standard", :toggleKeepAwake, null));
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuReconnect) as String, null, :reconnect, null));
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuClearStrap) as String, null, :clearStrap, null));
        WatchUi.pushView(menu, new FourByFourTuneMenuDelegate(mSession, menu), WatchUi.SLIDE_UP);
    }
}

class FourByFourLiveOptionsDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as FourByFourSession;

    public function initialize(session as FourByFourSession) {
        Menu2InputDelegate.initialize();
        mSession = session;
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :cycleAudio) {
            mSession.cycleAudioMode();
            item.setSubLabel(IntervalAudio.audioModeMenuLabel(mSession.audioMode()));
        } else if (id == :toggleKeepAwake) {
            mSession.toggleKeepAwake();
            item.setSubLabel(mSession.keepAwakeEnabled() ? "Max Awake" : "Standard");
        } else if (id == :reconnect) {
            mSession.forceReconnectHrm(true);
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
    }

    public function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}

class FourByFourPauseMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as FourByFourSession;

    public function initialize(session as FourByFourSession) {
        Menu2InputDelegate.initialize();
        mSession = session;
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :resume) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.resumeSession();
        } else if (id == :keepPaused) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.acknowledgeStillExercising();
        } else if (id == :save) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.saveSession();
        } else if (id == :reconnect) {
            // Keep Pause menu open so user explicitly chooses Resume (never stranded paused!)
            mSession.forceReconnectHrm(true);
            item.setSubLabel("Syncing...");
        } else if (id == :cycleAudio) {
            mSession.cycleAudioMode();
            item.setSubLabel(IntervalAudio.audioModeMenuLabel(mSession.audioMode()));
        } else if (id == :toggleKeepAwake) {
            mSession.toggleKeepAwake();
            item.setSubLabel(mSession.keepAwakeEnabled() ? "Max Awake" : "Standard");
        } else if (id == :discard) {
            var md = mSession.mode();
            var prompt = (md == IntervalEngine.MODE_HILL_CAL)
                ? "Discard hill test?"
                : ((md == IntervalEngine.MODE_HILL_INTERVALS)
                    ? "Discard hill intervals?"
                    : (WatchUi.loadResource(Rez.Strings.ConfirmDiscard) as String));
            TouchSwipeRouter.switchToDiscardConfirmation(prompt, new FourByFourDiscardConfirmDelegate(mSession));
        }
    }

    public function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}

class FourByFourDiscardConfirmDelegate extends WatchUi.ConfirmationDelegate {
    private var mSession as FourByFourSession;

    public function initialize(session as FourByFourSession) {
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

class FourByFourTuneMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as FourByFourSession;
    private var mMenu as WatchUi.Menu2;

    public function initialize(session as FourByFourSession, menu as WatchUi.Menu2) {
        Menu2InputDelegate.initialize();
        mSession = session;
        mMenu = menu;
    }

    private function syncMaxHrSublabels() as Void {
        var maxSub = mSession.maxHr().toString() + " BPM" + (mSession.isCalibratedMaxHr() ? " (Cal)" : " (Z5)");
        var watchSub = FourByFourSession.readWatchProfileMaxHr().toString() + " BPM" + (mSession.isCalibratedMaxHr() ? "" : " (Active)");
        var idxUp = mMenu.findItemById(:maxUp);
        if (idxUp >= 0) {
            var itUp = mMenu.getItem(idxUp);
            if (itUp != null) { itUp.setSubLabel(maxSub); }
        }
        var idxDn = mMenu.findItemById(:maxDown);
        if (idxDn >= 0) {
            var itDn = mMenu.getItem(idxDn);
            if (itDn != null) { itDn.setSubLabel(maxSub); }
        }
        var idxRs = mMenu.findItemById(:resetMax);
        if (idxRs >= 0) {
            var itRs = mMenu.getItem(idxRs);
            if (itRs != null) { itRs.setSubLabel(watchSub); }
        }
        WatchUi.requestUpdate();
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :maxUp) {
            mSession.adjustMaxHr(1);
            syncMaxHrSublabels();
        } else if (id == :maxDown) {
            mSession.adjustMaxHr(-1);
            syncMaxHrSublabels();
        } else if (id == :resetMax) {
            mSession.resetMaxHrToWatch();
            syncMaxHrSublabels();
        } else if (id == :toggleAutoEnd) {
            mSession.toggleAutoEnd();
            item.setSubLabel(mSession.autoEndEnabled() ? "On" : "Off");
        } else if (id == :cycleAudio) {
            mSession.cycleAudioMode();
            item.setSubLabel(IntervalAudio.audioModeMenuLabel(mSession.audioMode()));
        } else if (id == :toggleKeepAwake) {
            mSession.toggleKeepAwake();
            item.setSubLabel(mSession.keepAwakeEnabled() ? "Max Awake" : "Standard");
        } else if (id == :reconnect) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.forceReconnectHrm(true);
        } else if (id == :clearStrap) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.hrm.clearSavedStrap();
        }
    }

    public function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}
