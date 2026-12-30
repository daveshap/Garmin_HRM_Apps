import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class WalkHikeApp extends Application.AppBase {
    private var mWorkout as WorkoutSession?;

    public function initialize() {
        AppBase.initialize();
    }

    public function onStart(state as Dictionary?) as Void {
        mWorkout = new WorkoutSession();
        mWorkout.startAppServices();
    }

    public function onStop(state as Dictionary?) as Void {
        if (mWorkout != null) {
            mWorkout.stopAppServices();
        }
    }

    public function onInactive(state as Dictionary?) as Void {
        if (mWorkout != null) {
            (mWorkout as WorkoutSession).setAppActive(false);
        }
    }

    public function onActive(state as Dictionary?) as Void {
        if (mWorkout != null) {
            (mWorkout as WorkoutSession).setAppActive(true);
        }
    }

    public function onDisplayModeChanged() as Void {
        if (mWorkout != null) {
            (mWorkout as WorkoutSession).onDisplayModeChanged();
        }
    }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        if (mWorkout == null) {
            mWorkout = new WorkoutSession();
            mWorkout.startAppServices();
        }
        var session = mWorkout as WorkoutSession;
        var view = new WalkHikeView(session);
        var delegate = new WalkHikeDelegate(session);
        return [view, delegate];
    }
}
