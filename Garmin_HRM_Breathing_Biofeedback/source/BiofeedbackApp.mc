import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class BiofeedbackApp extends Application.AppBase {
    private var mSession as BiofeedbackSession?;

    public function initialize() {
        AppBase.initialize();
    }

    public function onStart(state as Dictionary?) as Void {
        mSession = new BiofeedbackSession();
        (mSession as BiofeedbackSession).startAppServices();
    }

    public function onStop(state as Dictionary?) as Void {
        if (mSession != null) {
            (mSession as BiofeedbackSession).stopAppServices();
        }
    }

    public function onInactive(state as Dictionary?) as Void {
        if (mSession != null) {
            (mSession as BiofeedbackSession).setAppActive(false);
        }
    }

    public function onActive(state as Dictionary?) as Void {
        if (mSession != null) {
            (mSession as BiofeedbackSession).setAppActive(true);
        }
    }

    // CIQ 5.0+ native FR965 display-mode transition hook (wakes sleeping Lobby on wrist raise).
    public function onDisplayModeChanged() as Void {
        if (mSession != null) {
            (mSession as BiofeedbackSession).onDisplayModeChanged();
        }
    }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        if (mSession == null) {
            mSession = new BiofeedbackSession();
            (mSession as BiofeedbackSession).startAppServices();
        }
        var sess = mSession as BiofeedbackSession;
        var view = new BiofeedbackView(sess);
        var del = new BiofeedbackDelegate(sess);
        return [view, del];
    }
}
