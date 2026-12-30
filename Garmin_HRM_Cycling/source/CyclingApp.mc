import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

// Entry point for "Cycling HRM" — Road / Gravel / MTB HRM-First WatchApp (FR965).
class CyclingApp extends Application.AppBase {
    private var mSession as CyclingSession;

    public function initialize() {
        AppBase.initialize();
        mSession = new CyclingSession();
    }

    public function onStart(state as Dictionary?) as Void {
        mSession.setAppActive(true);
        mSession.startAppServices();
    }

    public function onStop(state as Dictionary?) as Void {
        mSession.setAppActive(false);
        mSession.stopAppServices();
    }

    // CIQ 5.2 multitasking hooks: pause restricted Sensor/BLE/backlight mutations while obscured.
    public function onInactive(state as Dictionary?) as Void {
        mSession.setAppActive(false);
    }

    public function onActive(state as Dictionary?) as Void {
        mSession.setAppActive(true);
    }

    // CIQ 5.0+ native FR965 display-mode transition hook (wakes sleeping Lobby on wrist raise).
    public function onDisplayModeChanged() as Void {
        mSession.onDisplayModeChanged();
    }

    public function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        return [
            new CyclingView(mSession),
            new CyclingDelegate(mSession)
        ];
    }
}
