# Walk & Hike HRM (`Garmin_HRM_Walk_Hike`)

HRM-centric **Walk** (`Activity.SPORT_WALKING`) and **Hike** (`Activity.SPORT_HIKING`) workout application for **Garmin Forerunner 965 (`fr965`, `454 × 454` AMOLED)** paired with an external **Garmin HRM 600** chest strap.

Built around hardware-verified chest-strap visibility, one-tap in-activity reconnection, oversized fighter-pilot avionics readouts (`up to 134 px` `RobotoCondensedBold`), a real-time **Video-Game Stamina / Overexertion Gauge (`DFA α1` + `BR / MIN`)**, and Hike's **Climb & Strain Correlation Chart**—while preserving 100% of Garmin's native Firstbeat `.FIT` analytics (**VO2 Max, Exercise Load / EPOC, Training Effect, Acute:Chronic Load, Calories, and Recovery Time**).

<p align="center">
  <img src="docs/images/screens-preview.png" alt="Walk & Hike HRM 8-Screen Overview" width="940">
</p>

---

## Screen Walkthrough

### 1. Pre-Start Lobby
Tappable **HRM 600** lock card with live BPM, non-starting **`WALK` | `HIKE`** mode selector, independent **`GPS READY`** status, clock + watch battery, and guarded **`START WALK` / `START HIKE`** button (double-press warning gate if starting on wrist optical HR).

<p align="center">
  <img src="docs/images/01-lobby.png" alt="Walk & Hike HRM Pre-Start Lobby" width="300">
</p>

### 2. Active Workout Screens (`4` Core in Walk · `5` Core in Hike)
Every active page carries persistent top **`[ STRAP ]`** and **`[ GPS ]`** annunciator pills (`[ STRAP ]` flips immediately to solid master-warning crimson **`[ NO HRM ]`** on dropout and supports one-tap reconnect without leaving the activity):
- **Page 1 — Live HR, Avg HR & Full Trend:** `134 px` zone-colored BPM + `Z1..Z5` badge (explicit crimson `WRIST` degraded badge on strap loss) + whole-activity **`AVG HR`** strip + full-session (`0:00 → now`) HR trend curve.
- **Page 2 — Distance, Time & Steps:** Giant GPS Distance (`MI` / `KM`) above Active Timer and pause-aware Activity Steps.
- **Page 3 — Cumulative Zone Minutes:** Full-span `Z5..Z1` proportional bars with tabular colon-aligned cumulative times (`MM:SS` / `XhYYm`).
- **Page 4 — Video-Game Stamina Gauge (`DFA A1` + `BR / MIN`):** Fuses rolling `120s` chest-strap **DFA α1** (`n ∈ [4, 6, 8, 12, 16]` with odd-reflected 33-beat high-pass ramp detrending) and `15s`-smoothed unmodified native Firstbeat **Respiration Rate** into a 4-state Wall Detector (`ALL-DAY CRUISE`, `CLIMB/PACE SURGE`, `HEAT · DRIFT`, `REDLINE · WALL`), giant **`STAMINA %`**, and a **12-segment armor/RPM bar** (`VT2` & `VT1` threshold ticks).
- **Page 5 — Climb & Strain Correlation (`HIKE` Core):** Overlays the rising `0..100%` cardiopulmonary **Strain** curve (`STRAIN XX%`) onto the shaded sky-blue **Elevation** silhouette (`ELEV +grade%`) above giant **`↑ ASCENT`** and **`↓ DESCENT`**.
- **On-Demand Field Utility (`Hold UP → HRM & OPTIONS`):** Toggle **`Nav & Sunset Pages`** anytime without pausing to reveal **Compass Tape & Giant Pace** and **Clock, Date & Sunset Countdown**.

<p align="center">
  <img src="docs/images/02-activity-pages.png" alt="Walk & Hike HRM Active Workout Screens" width="880">
</p>

### 3. Post-Activity After-Action Report (`0 Hz` Radio/GPS Shutdown)
Three distinct zero-guesswork native `.FIT` debrief screens:
- **Saved 1/3 (`WALK SAVED` / `HIKE SAVED`):** Hero Distance + 3-bay mission deck (`TIME | PACE | STEPS`).
- **Saved 2/3 (`TRAINING EFFECT`):** Native Garmin Firstbeat Aerobic Training Effect (`0.0–5.0` color-segmented ruler) + `RECOVERY` (`ActivityMonitor.timeToRecovery`) and `CALORIES`.
- **Saved 3/3 (`HEART & CLIMB`):** Recorded crimson HR curve + native `.FIT` `AVG / MAX BPM` + `↑ ASCENT | ↓ DESCENT`.

<p align="center">
  <img src="docs/images/03-post-activity.png" alt="Walk & Hike HRM Post-Activity After-Action Report" width="880">
</p>

---

## Standards, Engineering Logs & Verification

- **Suite Bibles:** [Design, UI & UX Bible (`../docs/GARMIN_DESIGN_UI_UX_BIBLE.md`)](../docs/GARMIN_DESIGN_UI_UX_BIBLE.md) · [Engineering Bible (`../docs/GARMIN_ENGINEERING_BIBLE.md`)](../docs/GARMIN_ENGINEERING_BIBLE.md)
- **App Changelogs:** [`changelog/`](changelog/) (`2026-12-15` through `2026-12-27`)
- **Deep Docs:** [Architecture](docs/ARCHITECTURE.md) · [Display & Input Guide](docs/DISPLAY_GUIDE.md) · [Findings & Limitations](docs/FINDINGS_AND_LIMITATIONS.md) · [Build on Windows](docs/BUILD_WINDOWS.md) · [Validation](docs/VALIDATION.md)

```powershell
node .\tools\check_walk_hike.js
monkeyc -f .\monkey.jungle -d fr965 -y C:\Users\daves\developer_key -r -O 2p -w -o .\bin\Garmin_HRM_Walk_Hike.prg
```
