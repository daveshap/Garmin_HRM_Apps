import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// FR965 Touchscreen + 5-Button Input Delegate, Tune Protocol Menu2, and Pause Menu2.
class BiofeedbackDelegate extends WatchUi.BehaviorDelegate {
    public static const DRAG_SWIPE_THRESHOLD_PX = 68;
    public static const TOUCH_TURN_COOLDOWN_MS = 450;

    private var mSession as BiofeedbackSession;
    private var mDragStartX as Number? = null;
    private var mDragStartY as Number? = null;
    private var mDragConsumed as Boolean = false;
    private var mSwipeSuppressedForGesture as Boolean = false;
    private var mLastTouchTurnAtMs as Number? = null;

    public function initialize(session as BiofeedbackSession) {
        BehaviorDelegate.initialize();
        mSession = session;
    }

    // Return false so FR965 touch taps route through coordinate-checked onTap(clickEvent),
    // while physical START/STOP button handled via onKey(KEY_ENTER).
    public function onSelect() as Boolean {
        return false;
    }

    public function onBack() as Boolean {
        var ph = mSession.phase();
        if (ph == BiofeedbackSession.PHASE_ACTIVE) {
            mSession.pauseSession();
            pushPauseMenu();
            return true;
        }
        if (ph == BiofeedbackSession.PHASE_PAUSED) {
            pushPauseMenu();
            return true;
        }
        mSession.stopAppServices();
        return false; // Allow clean app exit from Lobby or Saved Summary
    }

    public function onMenu() as Boolean {
        var ph = mSession.phase();
        if (ph == BiofeedbackSession.PHASE_LOBBY) {
            pushLobbyTuneMenu();
            return true;
        }
        if (ph == BiofeedbackSession.PHASE_ACTIVE) {
            mSession.pauseSession();
            pushPauseMenu();
            return true;
        }
        if (ph == BiofeedbackSession.PHASE_PAUSED) {
            pushPauseMenu();
            return true;
        }
        return false;
    }

    public function onNextPage() as Boolean {
        mSession.notifyUserInteraction(System.getTimer());
        return stepByDirection(1);
    }

    public function onPreviousPage() as Boolean {
        mSession.notifyUserInteraction(System.getTimer());
        return stepByDirection(-1);
    }

    // Single-detent touch page turner: guarantees 1 swipe = 1 page so middle Page 2/3 can never be
    // double-skipped when Garmin OS fires both onDrag() and onSwipe() on the same finger gesture.
    public function handleTouchTurn(dir as Number, nowMs as Number) as Boolean {
        mSession.notifyUserInteraction(nowMs);
        if (mLastTouchTurnAtMs != null && Fmt.elapsedMs(nowMs, mLastTouchTurnAtMs) < TOUCH_TURN_COOLDOWN_MS) {
            return true;
        }
        var ph = mSession.phase();
        var turned = stepByDirection(dir);
        if (turned) {
            mLastTouchTurnAtMs = nowMs;
            // Lobby stepProtocol() already emits feedbackTick(); add matching tactile detent to Active & Saved pages!
            if (ph != BiofeedbackSession.PHASE_LOBBY) {
                mSession.hrm.feedbackTick();
            }
        }
        return turned;
    }

    public function stepByDirection(dir as Number) as Boolean {
        var ph = mSession.phase();
        if (ph == BiofeedbackSession.PHASE_LOBBY) {
            mSession.stepProtocol(dir);
            return true;
        }
        if (ph == BiofeedbackSession.PHASE_ACTIVE || ph == BiofeedbackSession.PHASE_PAUSED) {
            if (dir >= 0) {
                mSession.nextPage();
            } else {
                mSession.prevPage();
            }
            return true;
        }
        if (ph == BiofeedbackSession.PHASE_SAVED) {
            if (dir >= 0) {
                mSession.nextSummaryPage();
            } else {
                mSession.prevSummaryPage();
            }
            return true;
        }
        return false;
    }

    public function onKey(keyEvent as WatchUi.KeyEvent) as Boolean {
        mSession.notifyUserInteraction(System.getTimer());
        var key = keyEvent.getKey();
        if (key == WatchUi.KEY_ENTER) {
            var ph = mSession.phase();
            if (ph == BiofeedbackSession.PHASE_LOBBY) {
                mSession.requestStartFromLobby();
                return true;
            }
            if (ph == BiofeedbackSession.PHASE_ACTIVE) {
                mSession.pauseSession();
                pushPauseMenu();
                return true;
            }
            if (ph == BiofeedbackSession.PHASE_PAUSED) {
                pushPauseMenu();
                return true;
            }
            if (ph == BiofeedbackSession.PHASE_SAVED) {
                if (mSession.summaryPage() == BiofeedbackSession.SUMMARY_DONE) {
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
        mSession.notifyUserInteraction(nowMs);
        if (mLastTouchTurnAtMs != null && Fmt.elapsedMs(nowMs, mLastTouchTurnAtMs) < 350) {
            return true;
        }
        var coords = clickEvent.getCoordinates();
        var x = coords[0];
        var y = coords[1];
        var ph = mSession.phase();

        if (ph == BiofeedbackSession.PHASE_LOBBY) {
            // 1. Top HRM 600 Card (y <= 140): manual Reconnect HRM Now
            if (y <= 140) {
                mSession.hrm.reconnectNow(true);
                return true;
            }
            // 2. Protocol selector card (144..256): left half steps prev, right half steps next
            if (y >= 144 && y <= 256) {
                mSession.stepProtocol((x < 227) ? -1 : 1);
                return true;
            }
            // 3. Duration / Variant & Haptics pills (260..320)
            if (y >= 260 && y <= 320) {
                if (x < 227) {
                    mSession.cycleLobbyOptionPill();
                } else {
                    mSession.toggleHaptics();
                }
                return true;
            }
            // 4. Bottom START Gate Pill (y >= 324)
            if (y >= 324) {
                mSession.requestStartFromLobby();
                return true;
            }
            return false;
        }

        if (ph == BiofeedbackSession.PHASE_ACTIVE || ph == BiofeedbackSession.PHASE_PAUSED) {
            // Top HRM banner tap (y <= 76): force reconnect if strap dropped/searching
            if (y <= 76 && !mSession.hrm.isConnected()) {
                mSession.hrm.reconnectNow(true);
                return true;
            }
            if (ph == BiofeedbackSession.PHASE_PAUSED) {
                pushPauseMenu();
                return true;
            }
            return false;
        }

        if (ph == BiofeedbackSession.PHASE_SAVED) {
            if (mSession.summaryPage() == BiofeedbackSession.SUMMARY_DONE && y >= 295) {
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
        if (mSwipeSuppressedForGesture) {
            mSwipeSuppressedForGesture = false;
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
        var type = dragEvent.getType();
        var coords = dragEvent.getCoordinates();
        if (type == WatchUi.DRAG_TYPE_START) {
            mDragStartX = coords[0];
            mDragStartY = coords[1];
            mDragConsumed = false;
            mSwipeSuppressedForGesture = false;
            return false;
        }
        if (type == WatchUi.DRAG_TYPE_STOP) {
            var wasConsumed = mDragConsumed;
            mDragStartX = null;
            mDragStartY = null;
            mDragConsumed = false;
            // Note: leave mSwipeSuppressedForGesture intact because Garmin OS fires onSwipe AFTER DRAG_TYPE_STOP!
            return wasConsumed;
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
            mSwipeSuppressedForGesture = true;
            var nowMs = System.getTimer();
            if (ady >= adx) {
                return handleTouchTurn((dy < 0) ? 1 : -1, nowMs);
            }
            return handleTouchTurn((dx < 0) ? 1 : -1, nowMs);
        }
        return false;
    }

    // Test seam verifying exact FR965 DRAG_START -> DRAG_CONTINUE -> DRAG_STOP -> SWIPE single-page detent behavior.
    public function simulateDragThenTrailingSwipeForTest(
        startX as Number,
        startY as Number,
        endX as Number,
        endY as Number,
        nowMs as Number
    ) as Void {
        mDragStartX = startX;
        mDragStartY = startY;
        mDragConsumed = false;
        mSwipeSuppressedForGesture = false;

        var dx = endX - startX;
        var dy = endY - startY;
        if (dx.abs() >= DRAG_SWIPE_THRESHOLD_PX || dy.abs() >= DRAG_SWIPE_THRESHOLD_PX) {
            mDragConsumed = true;
            mSwipeSuppressedForGesture = true;
            if (dy.abs() >= dx.abs()) {
                handleTouchTurn((dy < 0) ? 1 : -1, nowMs);
            } else {
                handleTouchTurn((dx < 0) ? 1 : -1, nowMs);
            }
        }
        // DRAG_TYPE_STOP
        mDragStartX = null;
        mDragStartY = null;
        mDragConsumed = false;
        // Trailing OS SWIPE event 40ms later
        if (mSwipeSuppressedForGesture) {
            mSwipeSuppressedForGesture = false;
        } else {
            handleTouchTurn((dy < 0) ? 1 : -1, nowMs + 40);
        }
    }

    public function pushPauseMenu() as Void {
        var menu = new WatchUi.Menu2({ :title => "Paused" });
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuResume) as String, null, :resume, null));
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuSave) as String, null, :save, null));
        if (!mSession.hrm.isConnected()) {
            menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuReconnect) as String, null, :reconnect, null));
        }
        menu.addItem(new WatchUi.MenuItem("Haptics", mSession.hapticsEnabled() ? "On" : "Off", :toggleHaptics, null));
        menu.addItem(new WatchUi.MenuItem("Screen Hold", mSession.keepAwakeEnabled() ? "Max Awake" : "Standard", :toggleKeepAwake, null));
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuDiscard) as String, null, :discard, null));
        WatchUi.pushView(menu, new BioPauseMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }

    public function pushLobbyTuneMenu() as Void {
        var menu = new WatchUi.Menu2({ :title => "Tune Biofeedback" });
        menu.addItem(new WatchUi.MenuItem(
            "Resonance Rate",
            Fmt.rateX10Str(mSession.resRateX10()) + " br/min",
            :tuneRes,
            null
        ));
        var bs = mSession.boxSeconds().toString();
        menu.addItem(new WatchUi.MenuItem(
            "Box Side",
            bs + "-" + bs + "-" + bs + "-" + bs + " sec",
            :tuneBox,
            null
        ));
        var dv = mSession.downshiftVariant();
        var dvSub = (dv == BreathProtocol.DOWN_4_7_8) ? "4-7-8" : ((dv == BreathProtocol.DOWN_4_0_6) ? "4-0-6" : "4-0-8");
        menu.addItem(new WatchUi.MenuItem("Downshift Ratio", dvSub, :tuneDown, null));

        var iv = mSession.imstVariant();
        var ivSub = (iv == BreathProtocol.IMST_CONT_30) ? "1x30 Continuous" : ((iv == BreathProtocol.IMST_3X10) ? "3x10 (45s Rest)" : "5x6 CU Boulder");
        menu.addItem(new WatchUi.MenuItem("IMST Structure", ivSub, :tuneImst, null));

        menu.addItem(new WatchUi.MenuItem("Phase Haptics", mSession.hapticsEnabled() ? "On" : "Off", :toggleHaptics, null));
        menu.addItem(new WatchUi.MenuItem("Screen Hold", mSession.keepAwakeEnabled() ? "Max Awake" : "Standard", :toggleKeepAwake, null));
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuReconnect) as String, null, :reconnect, null));
        menu.addItem(new WatchUi.MenuItem(WatchUi.loadResource(Rez.Strings.MenuClearStrap) as String, null, :clearStrap, null));
        WatchUi.pushView(menu, new BioTuneMenuDelegate(mSession), WatchUi.SLIDE_UP);
    }
}

class BioPauseMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as BiofeedbackSession;

    public function initialize(session as BiofeedbackSession) {
        Menu2InputDelegate.initialize();
        mSession = session;
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :resume) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.resumeSession();
        } else if (id == :save) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.saveSession();
        } else if (id == :reconnect) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            mSession.hrm.reconnectNow(true);
        } else if (id == :toggleHaptics) {
            mSession.toggleHaptics();
            item.setSubLabel(mSession.hapticsEnabled() ? "On" : "Off");
        } else if (id == :toggleKeepAwake) {
            mSession.toggleKeepAwake();
            item.setSubLabel(mSession.keepAwakeEnabled() ? "Max Awake" : "Standard");
        } else if (id == :discard) {
            var prompt = WatchUi.loadResource(Rez.Strings.ConfirmDiscard) as String;
            WatchUi.pushView(
                new WatchUi.Confirmation(prompt),
                new BioDiscardConfirmDelegate(mSession),
                WatchUi.SLIDE_IMMEDIATE
            );
        }
    }

    public function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}

class BioDiscardConfirmDelegate extends WatchUi.ConfirmationDelegate {
    private var mSession as BiofeedbackSession;

    public function initialize(session as BiofeedbackSession) {
        ConfirmationDelegate.initialize();
        mSession = session;
    }

    public function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            mSession.discardSession();
            return true;
        }
        return false;
    }
}

class BioTuneMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var mSession as BiofeedbackSession;

    public function initialize(session as BiofeedbackSession) {
        Menu2InputDelegate.initialize();
        mSession = session;
    }

    public function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :tuneRes) {
            mSession.cycleResonanceRate();
            item.setSubLabel(Fmt.rateX10Str(mSession.resRateX10()) + " br/min");
        } else if (id == :tuneBox) {
            mSession.cycleBoxSeconds();
            var bs = mSession.boxSeconds().toString();
            item.setSubLabel(bs + "-" + bs + "-" + bs + "-" + bs + " sec");
        } else if (id == :tuneDown) {
            mSession.setDownshiftVariant(mSession.downshiftVariant() + 1);
            var dv = mSession.downshiftVariant();
            item.setSubLabel((dv == BreathProtocol.DOWN_4_7_8) ? "4-7-8" : ((dv == BreathProtocol.DOWN_4_0_6) ? "4-0-6" : "4-0-8"));
        } else if (id == :tuneImst) {
            mSession.setImstVariant(mSession.imstVariant() + 1);
            var iv = mSession.imstVariant();
            item.setSubLabel((iv == BreathProtocol.IMST_CONT_30) ? "1x30 Continuous" : ((iv == BreathProtocol.IMST_3X10) ? "3x10 (45s Rest)" : "5x6 CU Boulder"));
        } else if (id == :toggleHaptics) {
            mSession.toggleHaptics();
            item.setSubLabel(mSession.hapticsEnabled() ? "On" : "Off");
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
