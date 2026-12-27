# Architecture and Maintenance

## Design Intent

**Breath HRM** (`Garmin_HRM_Breathing_Biofeedback`) is a **Forerunner 965 (`fr965`, `454 × 454` AMOLED)** biofeedback workout application (`type="watch-app"`, unique UUID `4b7e31d8c2a946f18e50b39d7a24c6f8`) that fuses real-time **1-ms ECG R-R beat-to-beat intervals** from an external **Garmin HRM 600** chest strap with a **`15 Hz` (`66 ms`)** visual and tactile breathing pacer.

### Core Engineering Invariants Inherited from `SkyRingGarmin` & `Garmin_HRM_Walk_Hike`
1. **Zero-Hijack Native `.FIT` & R-R Ownership (`HrmManager.mc` + `BiofeedbackSession.mc`):**
   - Never calls `BluetoothLowEnergy.pairDevice()` or opens a raw `Ant.GenericChannel` (Device Type `120`), preserving 100% native `Toybox.Sensor` ownership for `:heartBeatIntervals` and `ActivityRecording`.
   - Never blocks BLE scanning or `AntPlus.RunningDynamics` when `Toybox.Sensor.getRegisteredSensors()` returns `0` items (straps paired in Garmin's built-in *Sensors & Accessories* menu are not CIQ `SensorDelegate` entries).
   - Explicitly calls `Sensor.disableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE)` once the HRM 600 locks (with a `3.5s` hardware proof-window watchdog) so wrist optical PPG is turned off during chest-strap biofeedback.
2. **Zero GPS, Burn-In-Safe Max-Awake Screen Hold & Dynamic `15 Hz ↔ 1 Hz ↔ 0 Hz` AMOLED Power Discipline:**
   - `Positioning` permission is omitted completely from `manifest.xml`.
   - Holds the AMOLED screen awake for active monitoring in managed **`48-second` high-power windows** (`KEEP_AWAKE_MAX_WINDOW_MS = 48000`, pulsing `Attention.backlight(true)` every `3s` inside `try / catch` safely below Garmin's `60s` `BacklightOnTooLongException` limit), resting `5s` in live `1 Hz` Low-Power AOD to reset hardware burn-in protection before automatically re-waking (and latching a full `48s` bright window on any wrist tilt, tap, or button press; user-toggleable via `Screen Hold: Max Awake / Standard`).
   - Runs at `66 ms` (`~15 Hz`) **only** during `PHASE_ACTIVE && DISPLAY_MODE_HIGH_POWER`; automatically downshifts to `1000 ms` (`1 Hz`) in `PHASE_LOBBY`, `PHASE_PAUSED`, `DISPLAY_MODE_LOW_POWER` (`<3%` lit-pixel orbiting AOD), and `DISPLAY_MODE_OFF` (`0 Hz` screen redraws while background haptics & R-R recording continue); and shuts down to **`0 Hz`** (`mLoopTimer.stop()`, BLE/ANT+/Sensors `100% OFF`) in `PHASE_SAVED` and `onStop()`.
3. **Wraparound-Safe Signed 32-bit Timestamps & Zero-Guesswork Telemetry:**
   - All `System.getTimer()` timestamps are nullable `Number? = null` measured via 64-bit masked `Fmt.elapsedMs()`.
   - Every unmeasured metric starts `null` and renders `--`—never seeded with fake baselines or placeholder numbers.
   - `stopAppServices()` auto-saves active/paused sessions (`>= 10s`) if the user exits directly via a watch-face hotkey.

---

## Source Map

| File | Responsibility |
| --- | --- |
| `source/BiofeedbackApp.mc` | `Application.AppBase` lifecycle entry point (`onStart` / `onStop`). |
| `source/BiofeedbackSession.mc` | Strict HRM 600 start gate, pause-exact millisecond pacer clock, burn-in-safe `48s` screen hold + `5s` AOD reset, dynamic `15 Hz / 1 Hz / 0 Hz` timer scaling, onboard OHR suppression + `3.5s` watchdog, distinct phase haptics, and native `Activity.SUB_SPORT_BREATHING` `.FIT` + `FitContributor` recording. |
| `source/BreathProtocol.mc` | Pure millisecond-exact state machine for **Resonance**, **Box**, **Downshift**, **Resonance Finder** (`5 × 90s` stages with `20s` washout), and **IMST** (`5×6 CU Boulder`, `3×10`, `1×30`). |
| `source/BiofeedbackEngine.mc` | 3-layer beat-by-beat R-R DSP engine: split-beat double-trigger recombiner (`[440, 440] -> 880 ms`), asymmetric `0.74x..1.42x` step / `0.66x..1.58x` 5-beat median filter with 4-beat consistent re-anchoring, 3-beat median + `~2.5s` rolling display BPM, rolling `rMSSD` + within-session gain, per-breath `RSA ΔHR`, exact `2×2` centered OLS Quadrature Coherence (`R² ∈ [0..100%]`), 5-stage Resonance Finder scorer, IMST inter-set HR recovery tracker, and `72`-point (`28.8s`) dual-wave oscilloscope buffer. |
| `source/HrmManager.mc` | Zero-hijack dual-channel (`AntPlus.RunningDynamics` + `3.5s` max ON / `15s` connected OFF passive BLE `0x180D`) HRM 600 verifier. |
| `source/FullSeriesBuffer.mc` | `O(1)` 180-slot pairwise-decimated full-session `HR` and `rMSSD` history buffer. |
| `source/BiofeedbackView.mc` | Circular-chord-safe `454 × 454` AMOLED renderer (Lobby, Page 1 Concentric Pacer Ring, Page 2 Dual-Wave Breath/ECG Oscilloscope, Page 3 rMSSD Trend / 5-Stage Resonance Bars, Low-Power Orbiting AOD, and 3-Page Swipable Post-Session Report). |
| `source/BiofeedbackDelegate.mc` | FR965 single-detent touchscreen (`onTap`, `onSwipe`, `onDrag` with gesture-locked trailing-swipe suppression + `450 ms` page-turn cooldown) and 5-button navigation, `Tune Biofeedback` `Menu2`, and `Paused` `Menu2`. |
| `source/Fmt.mc` | High-contrast AMOLED `Pal` colors, 32-bit wraparound-safe `elapsedMs`, and formatters. |
| `tools/gen_icons.py` | `16x` supersampled box-filtered 8-bit grayscale (`mode="L"`, `alphaChnl=1`) BMFont generator. |
| `tools/check_biofeedback.js` | Static & binary invariant audit (`String.equals()`, 32-bit timer guards, zero-GPS, zero-hijack radio, `<=50s` `try/catch`-guarded `Attention.backlight`, `.mbc` 4-level AA check). |
| `tests/` | FR965 simulator Monkey C unit-test suite covering protocols, quadrature coherence, resonance finder, IMST recovery, strict HRM gate, and onboard OHR suppression. |
