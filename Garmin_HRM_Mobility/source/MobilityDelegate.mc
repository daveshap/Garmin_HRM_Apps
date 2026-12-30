import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Single-Detent FR965 Touchscreen + 5-Button Input Delegate, Tune Mobility Menu2, and Pause Menu2.
class MobilityDelegate extends WatchUi.BehaviorDelegate {
    private var mSession as MobilitySession;
    private var mRouter as TouchSwipeRouter;

    public function initialize(session as MobilitySession) {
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
        var ph = mSession.phase();
        if (ph == MobilitySession.PHASE_ACTIVE) {
            mSession.pauseSession();
            pushPauseMenu();
            return true;
        }
        if (ph == MobilitySession.PHASE_PAUSED) {
            pushPauseMenu();
            return true;
        }
        mSession.stopAppServices();
        return false;
    }

    public function onMenu() as Boolean {
        if (mSession.notifyUserInteraction(System.getTimer())) {
            return true;
        }
        var ph = mSession.phase();
        if (ph == MobilitySession.PHASE_LOBBY) {
            pushLobbyTuneMenu();
            return true;
        }
        if (ph == MobilitySession.PHASE_ACTIVE) {
            mSession.pauseSession();
            pushPauseMenu();
            return true;
        }
        if (ph == MobilitySession.PHASE_PAUSED) {
            pushPauseMenu();
            return true;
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
        if (ph == MobilitySession.PHASE_LOBBY) {
            mSession.stepMode(dir);
            return true;
        }
        if (ph == MobilitySession.PHASE_ACTIVE || ph == MobilitySession.PHASE_PAUSED) {
            if (dir >= 0) {
                mSession.nextPage();
            } else {
                mSession.prevPage();
            }
            return true;
        }
        if (ph == MobilitySession.PHASE_SAVED) {
            if (dir >= 0) {
                mSession.nextSummaryPage();
            } else {
                mSession.prevSummaryPage();
            }
            return true;
        }
        return false;
    }

    // Single-detent touch page turner via canonical TouchSwipeRouter.
    public function handleTouchTurn(dir as Number, nowMs as Number) as Boolean {
        mSession.notifyUserInteraction(nowMs);
        if (!mRouter.tryStartTouchTurn(nowMs)) {
            return true;
        }
        var ph = mSession.phase();
        var turned = stepByDirection(dir);
        if (turned && ph != MobilitySession.PHASE_LOBBY) {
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
            if (ph == MobilitySession.PHASE_LOBBY) {
                mSession.requestStartFromLobby();
                return true;
            }
            if (ph == MobilitySession.PHASE_ACTIVE) {
                mSession.pauseSession();
                pushPauseMenu();
                return true;
            }
            if (ph == MobilitySession.PHASE_PAUSED) {
                pushPauseMenu();
                return true;
            }
            if (ph == MobilitySession.PHASE_SAVED) {
                if (mSession.summaryPage() == MobilitySession.SUMMARY_DONE) {
                    mSession.returnToLobby();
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

        if (ph == MobilitySession.PHASE_LOBBY) {
            if (y <= 140) {
                mSession.hrm.reconnectNow(true);
                return true;
            }
            if (y >= 144 && y <= 256) {
                mSession.stepMode((x < 227) ? -1 : 1);
                return true;
            }
            if (y >= 260 && y <= 320) {
                if (x < 227) {
                    mSession.cycleDuration();
                } else {
                    mSession.cycleHoldCue();
                }
                return true;
            }
            if (y >= 324) {
                mSession.requestStartFromLobby();
                return true;
            }
            return false;
        }

        if (ph == MobilitySession.PHASE_ACTIVE || ph == MobilitySession.PHASE_PAUSED) {
            if (y <= 76 && !mSession.hrm.isConnected()) {
                mSession.hrm.reconnectNow(true);
                return true;
            }
            if (ph == MobilitySession.PHASE_PAUSED) {
                pushPauseMenu();
                return true;
            }
            return false;
        }

        if (ph == MobilitySession.PHASE_SAVED) {
            if (mSession.summaryPage() == MobilitySession.SUMMARY_DONE && y >= 295) {
                mSession.returnToLobby();
                return true;
            }
            mSession.nextSummaryPage();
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

    public function simulateDragThenTrailingSwipeForTest(
        startX as Number,
        startY as Number,
        endX as Number,
        endY as Number,
        nowMs as Number
    ) as Void {
        var act = mRouter.simulateDragThenTrailingSwipeForTest(startX, startY, endX, endY, nowMs);
        if (act == TouchSwipeRouter.TURN_NEXT) {
            handleTouchTurn(1, nowMs);
        } else if (act == TouchSwipeRouter.TURN_PREV) {
            handleTouchTurn(-1, nowMs);
        }
    }

    public function pushPauseMenu() as Void {
        var title = mSession.isPausePromptPending() ? "Still Exercising?" : "Paused";
        var menu = new WatchUi.Menu2({ :title => title });
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuResume) as String, null, :resume, null));
        if (mSession.isPausePromptPending()) {
            menu.addItem(new WatchUi.MenuItem("Keep Paused", "Reset 15m timer", :keepPaused, null));
        }
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuSave) as String, null, :save, null));
        if (!mSession.hrm.isConnected()) {
            menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuReconnect) as String, null, :reconnect, null));
        }
        menu.addItem(new WatchUi.MenuItem("Hold Haptics", MobilityMode.cueMenuLabel(mSession.holdCueIndex()), :cycleCue, null));
        menu.addItem(new WatchUi.MenuItem("Screen Hold", mSession.keepAwakeEnabled() ? "Max Awake" : "Standard", :toggleKeepAwake, null));
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuDiscard) as String, null, :discard, null));
        WatchUi.pushView(menu, new MobilityPauseMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }

    public function pushLobbyTuneMenu() as Void {
        var menu = new WatchUi.Menu2({ :title => "Tune Mobility" });
        menu.addItem(new WatchUi.MenuItem("Workout Mode", MobilityMode.modeTitle(mSession.mode()), :cycleMode, null));
        menu.addItem(new WatchUi.MenuItem("Target Time", MobilitySession.durationLabelForIndex(mSession.durationIndex()), :cycleDur, null));
        menu.addItem(new WatchUi.MenuItem("Hold Haptics", MobilityMode.cueMenuLabel(mSession.holdCueIndex()), :cycleCue, null));
        menu.addItem(new WatchUi.MenuItem("Screen Hold", mSession.keepAwakeEnabled() ? "Max Awake" : "Standard", :toggleKeepAwake, null));
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuReconnect) as String, null, :reconnect, null));
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuClearStrap) as String, null, :clearStrap, null));
        WatchUi.pushView(menu, new MobilityTuneMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }
}

class MobilityPauseMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as MobilitySession;

    public function initialize(session as MobilitySession) {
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
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.hrm.reconnectNow(true);
        } else if (id == :cycleCue) {
            mSession.cycleHoldCue();
            item.setSubLabel(MobilityMode.cueMenuLabel(mSession.holdCueIndex()));
        } else if (id == :toggleKeepAwake) {
            mSession.toggleKeepAwake();
            item.setSubLabel(mSession.keepAwakeEnabled() ? "Max Awake" : "Standard");
        } else if (id == :discard) {
            var prompt = WatchUi.loadResource(Rez.Strings.ConfirmDiscard) as String;
            TouchSwipeRouter.switchToDiscardConfirmation(prompt, new MobilityDiscardConfirmDelegate(mSession));
        }
    }

    public function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}

class MobilityDiscardConfirmDelegate extends WatchUi.ConfirmationDelegate {
    private var mSession as MobilitySession;

    public function initialize(session as MobilitySession) {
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

class MobilityTuneMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as MobilitySession;

    public function initialize(session as MobilitySession) {
        Menu2InputDelegate.initialize();
        mSession = session;
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :cycleMode) {
            mSession.stepMode(1);
            item.setSubLabel(MobilityMode.modeTitle(mSession.mode()));
        } else if (id == :cycleDur) {
            mSession.cycleDuration();
            item.setSubLabel(MobilitySession.durationLabelForIndex(mSession.durationIndex()));
        } else if (id == :cycleCue) {
            mSession.cycleHoldCue();
            item.setSubLabel(MobilityMode.cueMenuLabel(mSession.holdCueIndex()));
        } else if (id == :toggleKeepAwake) {
            mSession.toggleKeepAwake();
            item.setSubLabel(mSession.keepAwakeEnabled() ? "Max Awake" : "Standard");
        } else if (id == :reconnect) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.hrm.reconnectNow(true);
        } else if (id == :clearStrap) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.hrm.clearSavedStrap();
        }
    }
}
