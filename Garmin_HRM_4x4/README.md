# 4x4 & Hill Intervals HRM (`Garmin_HRM_4x4`)

High-legibility fighter-pilot avionics **Norwegian 4x4**, **Auto-Hill Max HR Calibration**, and **Cumulative Hill Intervals** running cockpit (`Activity.SPORT_RUNNING`) for **Garmin Forerunner 965 (`fr965`, `454 × 454` AMOLED)** paired with an external **Garmin HRM 600** chest strap and **SatIQ GPS**.

Enforces a hard **`>= 26 px` `RobotoCondensedBold`** outdoor running typography floor (`zero` `FONT_XTINY`), silent internal phase transitions (zero automatic `.FIT` laps so your smartphone never shouts voice callouts), real-time **`DFA α1` + Respiration Video-Game Stamina**, and full native `SPORT_RUNNING` `.FIT` recording for Garmin Connect **VO2 Max, Weekly Exercise Load, Training Effect, and Recovery Time**.

<p align="center">
  <img src="docs/images/screens-preview.png" alt="4x4 & Hill Intervals HRM 8-Screen Overview" width="940">
</p>

---

## Screen Walkthrough

### 1. Pre-Start Lobby (Strict Dual HRM 600 + SatIQ GPS Gate)
Requires both verified **HRM 600** lock and usable **GPS** lock before starting. Cycle `< NORWEGIAN 4x4 / HILL MAX HR / HILL INTERVALS >`, tap `MAX <BPM>` to tune Max HR / Auto-End / Screen Hold, or tap the audio pill to cycle **`TONES ON` (`Piezo`) / `BT AUDIO` / `VIBE ONLY`**.

<p align="center">
  <img src="docs/images/01-lobby.png" alt="4x4 & Hill Intervals Pre-Start Lobby" width="300">
</p>

### 2. Active Running Screens (`4` Pages)
- **Page 1 — Mode Cockpit:**
  - **`NORWEGIAN 4x4` (Clinical NTNU CERG Stride-Triggered):** Confirms `4` consecutive seconds of running flight phase (`AntPlus.RunningDynamicsData.walkingFlag == false`, with FR965 wrist cadence + SatIQ GPS velocity fallback), plays a double-chirp **"Interval Timing Started"** cue, and starts the `4:00` interval clock immediately so the 1–2 min cardiac ramp occurs inside the 4-minute block. Plays the ascending **R2-D2 whistle** on locking `>= 85% HRmax`, warns on `> 95%` overshoot or `< 85%` drop, freezes cleanly on strap loss (`NO HRM`), and uses CERG's `60–70% HRmax` active `3:00` recovery band.
  - **`HILL MAX HR` (Open-Ended 4-Phase Hill Detector):** Tracks relative slope regimes (`AT BOTTOM` → `ASCEND #N` → `AT THE TOP` → `DESCENDING`) across any hill topology and records your highest **15-second consecutive sustained ECG mean** with a single 5s post-crest cardiac-lag chirp.
  - **`HILL INTERVALS` (Purely Cumulative `80%+` HIIT):** Zero 4-minute rep timer—run any hill for its natural duration until accumulating **`16:00` @ `>= 80% HRmax`** and **`25:00` @ `>= 60% HRmax`**, firing a completion celebration (`GOAL DONE · COOL`) without auto-ending your cooldown.
- **Page 2 — Full-Session HR Target Band:** Smooth 5-point binomial HR trace over a shaded `85–95%` (or `80–95%` Hill Intervals) target band + **`85%+ / 80%+ TIME | PEAK 15S`**.
- **Page 3 — Video-Game Stamina Gauge (`DFA A1` + `BR / MIN`):** 4-State Wall Detector + `104 px` Bold **`STAMINA %`** + **12-segment armor/RPM bar** (`VT2` & `VT1` ticks) + **`DFA A1 | BR / MIN`** so you can watch tank depletion on intervals and verify green autonomic recovery between reps.
- **Page 4 — Terrain Elevation & Rising Strain Overlay:** Shaded elevation profile (`ELEV +grade%`) overlaid with the `0..100%` rising cardiopulmonary **Strain** curve (`STRAIN XX%`) above **`GAIN · FT | MILES`**.

<p align="center">
  <img src="docs/images/02-activity-pages.png" alt="4x4 & Hill Intervals Active Running Screens" width="940">
</p>

### 3. Post-Activity After-Action Report (`0 Hz` Radio/GPS Shutdown)
- **Saved 1/3 (`Outcome Monument`):** Effective `85%+` / `80%+` Zone Work (or `15s` Sustained Peak HR in Hill Cal) + completed reps/climbs & distance.
- **Saved 2/3 (`Recorded HR Band & Effort`):** Full-session HR band chart + `AVG / PEAK BPM` & `AVG PACE` / `RECOVERY`.
- **Saved 3/3 (`Blocky Binary Max HR Choice` or `Saved Plaque`):** Whenever a new `15s` sustained Max HR is measured (upward or downward recalibration in `HILL MAX HR`, or an organic new high in `4x4`), dedicates the screen to two giant blocky buttons (**`SET MAX <Y>`** vs. **`KEEP <X>`**).

<p align="center">
  <img src="docs/images/03-post-activity.png" alt="4x4 & Hill Intervals Post-Activity Screens" width="880">
</p>

---

## Standards, Engineering Logs & Verification

- **Suite Bibles:** [Design, UI & UX Bible (`../docs/GARMIN_DESIGN_UI_UX_BIBLE.md`)](../docs/GARMIN_DESIGN_UI_UX_BIBLE.md) · [Engineering Bible (`../docs/GARMIN_ENGINEERING_BIBLE.md`)](../docs/GARMIN_ENGINEERING_BIBLE.md)
- **App Changelogs:** [`changelog/`](changelog/)
- **Deep Docs:** [Architecture](docs/ARCHITECTURE.md) · [Build on Windows](docs/BUILD_WINDOWS.md)

```powershell
node .\tools\check_4x4.js
monkeyc -f .\monkey.jungle -d fr965 -y C:\Users\daves\developer_key -r -O 2p -w -o .\bin\Garmin_HRM_4x4.prg
```
