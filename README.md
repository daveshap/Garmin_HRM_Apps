# Garmin HRM Apps — HRM-Centric Workout Suite (`fr965` + `HRM 600`)

A single-source-of-truth monorepo of custom **Garmin Forerunner 965 (`454 × 454` AMOLED, Connect IQ 5.2 / SDK 9.2.0)** workout applications designed from first principles around a **hardware-verified external Garmin HRM 600 chest strap**.

<p align="center">
  <img src="docs/images/suite-overview.png" alt="Garmin HRM-Centric App Suite Overview: Walk & Hike Stamina Gauge, 4x4 & Hill Intervals Stride Cockpit, Cycling Speed/Power & 2-Layer Stamina Cap, Breath & IMST 15 Hz RSA Biofeedback, and Mobility 72-Zone 3D ROM Sphere" width="960">
</p>

---

## Why HRM-Centric Design?

Garmin's built-in activity profiles treat chest straps as optional accessories—hiding strap dropouts until after a workout is ruined and leaving 1-millisecond beat-to-beat (`R-R`) cardiac intervals, exercise respiration rate, and torso flight-phase dynamics buried in post-run charts.

Every application in this repository assumes the chest strap is primary:
1. **Verified Pre-Start Lock Gate & Live Strap Annunciator:** Dedicated hardware-verified `[ STRAP ]` / `[ HRM ]` status tiles on every active page, one-tap in-activity reconnection, automatic wrist optical HR (`SENSOR_ONBOARD_HEARTRATE`) suppression with a `3.5s` safety watchdog while the strap is locked, and unmistakable solid-crimson `[ NO HRM ]` master warnings on dropout.
2. **Real-Time Beat-to-Beat Physiology (Zero Guesswork):** Unlocks live `120s` Peng / Rogers–Gronwald **DFA α1** (`300`-beat ring, centered `Float32` residuals, Zone-1 RSA floor guard) + native Firstbeat **Respiration Rate (`BR / MIN`)** video-game Stamina gauges, `15 Hz` **Respiratory Sinus Arrhythmia (`RSA`)** OLS harmonic coherence, multi-breath **parasympathetic stretch-release** verification, **5-second sustained ECG HRmax** hill calibration, `HRR60` interval recovery, and **flight-phase running-stride** interval triggers.
3. **Fighter-Pilot Avionics Glanceability:** Pure `#000000` AMOLED surfaces, strict single-source deduplication (every metric shown once in oversized `RobotoCondensedBold` typography up to `134 px`), single-detent touch + 5-button coexistence, zero automatic `.FIT` lap phone voice callouts, and `0 Hz` post-save hardware shutdown.
4. **100% Native Garmin Connect `.FIT` Compatibility:** Records genuine native Garmin sport profiles (`SPORT_WALKING`, `SPORT_HIKING`, `SPORT_RUNNING`, `SPORT_CYCLING` — Road/Gravel/MTB, `SUB_SPORT_BREATHING`, `SUB_SPORT_FLEXIBILITY_TRAINING`, `SUB_SPORT_YOGA`) so Garmin's firmware Firstbeat engine computes real **VO2 Max, Exercise Load / EPOC, Acute:Chronic Load Ratio, Training Effect, and Recovery Time**.

---

## Canonical Design & Engineering Bibles (Single Source of Truth)

All applications in this repository share one standardized pair of living specification & post-mortem Bibles in [`docs/`](docs/):

| Canonical Standard | Version | Scope |
| --- | :---: | --- |
| **[Garmin AMOLED Design, UI & UX Bible](docs/GARMIN_DESIGN_UI_UX_BIBLE.md)** | `1.06` | Avionics single-source deduplication, `454 × 454` circular safe-chord table, hard typography floors (`>= 26 px` Bold outdoor / `>= 23–24 px` Bold gym), `VectorFont` right-alignment workaround, semantic AMOLED & `~60%` AOD color dictionary, canonical Lobby (`SLEEPING / TAP TO WAKE`) / Cockpit / 2-Layer Stamina (`TEMPO · HEAVY`) / 15-min Paused Prompt / AAR screen archetypes, shared `HudPrimitives` & `StaminaWidgets`, touch + 5-button rules, and mandatory blind visual audit gate. |
| **[Garmin Connect IQ & HRM 600 Engineering Bible](docs/GARMIN_ENGINEERING_BIBLE.md)** | `1.09` | Zero-hijack BLE/ANT+ coexistence, wrist OHR suppression + watchdog, zero-alloc signed 32-bit `System.getTimer()` `24.85`-day wraparound math, anti-harmonic split-beat R-R DSP, centered-residual `Float32` DFA α1 + Firstbeat respiration Stamina engine, Martin (1998) gravity-gated cycling virtual power & HR-Reserve durability ceiling, 4-phase relative hill kinematics, 6-subsystem battery architecture (`3m` Lobby sleep, `15m` Paused prompt, `5m` Saved auto-exit), shared `shared/core` & `shared/outdoor` architecture, and complete bug post-mortem catalog (`ENG-001` – `ENG-034`). |

---

## Applications in This Repository

Each application lives in its own self-contained master folder with independent `manifest.xml` UUIDs, `monkey.jungle` builds, FR965 simulator `(:test)` suites, static verification scripts, and per-app `changelog/` engineering logs.

### 1. [`Garmin_HRM_Walk_Hike/`](Garmin_HRM_Walk_Hike/) — Walk & Hike HRM
Streamlined `4`-page **Walk** (`SPORT_WALKING`) and `5`-page **Hike** (`SPORT_HIKING`) cockpit featuring live HR + whole-activity `AVG HR` + full-session HR curve, Distance/Time/Steps, cumulative Zone Minutes (`Z5..Z1`), a **12-segment Video-Game Stamina / Overexertion Gauge (`DFA α1` + `BR / MIN`)**, and Hike's **Climb & Strain Correlation Chart** overlaying rising `0..100%` cardiopulmonary strain directly over the shaded terrain elevation silhouette (plus on-demand `Compass/Pace` and `Clock/Sunset` pages via `Hold UP → Options`).

<p align="center">
  <a href="Garmin_HRM_Walk_Hike/">
    <img src="Garmin_HRM_Walk_Hike/docs/images/screens-preview.png" alt="Walk & Hike HRM FR965 Screens: Lobby, HR & Trend, Distance/Time/Steps, Zone Minutes, DFA a1 + BR Stamina Gauge, Climb & Strain Correlation Chart, and Native Post-Activity Summary" width="940">
  </a>
</p>

---

### 2. [`Garmin_HRM_4x4/`](Garmin_HRM_4x4/) — Norwegian 4x4, Auto-Hill Max HR Cal & Hill Intervals
Dedicated `SPORT_RUNNING` interval and hill-training cockpit gated on both **HRM 600 + SatIQ GPS**:
- **Clinical NTNU CERG Stride-Triggered `NORWEGIAN 4x4`:** Detects a confirmed `4s` break into running stride (`AntPlus.RunningDynamicsData.walkingFlag` + wrist cadence/GPS fallback) to start the `4:00` interval clock immediately, fires an ascending R2-D2 lock-in chirp on crossing `85% HRmax`, guards `> 95%` redline overshoot, and uses CERG's `60–70% HRmax` active recovery band.
- **Open-Ended 4-Phase `HILL MAX HR` Calibration:** Relative slope detector (`AT BOTTOM` → `ASCEND #N` → `AT THE TOP` → `DESCENDING`) with `5-second` sustained rolling ECG mean, submaximal-effort downward guard, and giant post-run blocky binary confirmation (`SET MAX <Y>` vs `KEEP <X>`).
- **Cumulative `HILL INTERVALS`:** Open-ended hill repeats targeting `16:00` cumulative `>= 80% HRmax` + `25:00` cumulative `>= 60% HRmax` (zero fixed 4-minute stop timer), plus real-time **Video-Game Stamina Gauge** and **Terrain + Strain Overlay**.

<p align="center">
  <a href="Garmin_HRM_4x4/">
    <img src="Garmin_HRM_4x4/docs/images/screens-preview.png" alt="4x4 & Hill Intervals HRM FR965 Screens: Dual HRM+GPS Lobby, Stride 4x4 Cockpit, HR Target Band, DFA a1 + BR Stamina Gauge, Terrain & Strain Overlay, and After-Action Max HR Binary Choice" width="940">
  </a>
</p>

---

### 3. [`Garmin_HRM_Cycling/`](Garmin_HRM_Cycling/) — Road, Gravel & MTB Cycling HRM
Streamlined `5`-page **Cycling** cockpit (`SUB_SPORT_ROAD` / `SUB_SPORT_GRAVEL_CYCLING` / `SUB_SPORT_MOUNTAIN`) using FR965 **Biking HR zones (`HR_ZONE_SPORT_BIKING`)**, a crisp Speed + equator **Current Power (`W`)** + Distance/Time dashboard, **Martin (1998) Virtual Power** with `15s` barometric grade, local barometric air density $\rho$, and sheltered `Toybox.Weather` wind projection (auto-upgrading seamlessly to any paired ANT+/BLE power meter or cadence sensor), a **Unified 2-Layer Video-Game Stamina Bar** whose right-end **Durability Max-Tank Cap** locks in strictly on **Gravity Fraction ≥ 65%** climbs via HR-Reserve efficiency (`W / (HR - HR_rest)` with `±20%` power-band matching), and a **Climb, Power & Strain** terrain correlation screen.

<p align="center">
  <a href="Garmin_HRM_Cycling/">
    <img src="Garmin_HRM_Cycling/docs/images/screens-preview.png" alt="Cycling HRM FR965 Screens: Road/Gravel/MTB Lobby, HR & Trend, Speed & Current Power, Biking Zone Minutes, 2-Layer Stamina + Durability Cap Bar, Climb/Power/Strain Chart, and Post-Activity Summary" width="940">
  </a>
</p>

---

### 4. [`Garmin_HRM_Breathing_Biofeedback/`](Garmin_HRM_Breathing_Biofeedback/) — Breath & IMST Biofeedback HRM
Strict chest-strap **1-ms ECG R-R HRV & Respiratory Sinus Arrhythmia (`RSA`) Biofeedback** app logging natively as Garmin **Breathwork** (`SPORT_TRAINING` + `SUB_SPORT_BREATHING`) with silky `15 Hz` (`66 ms`) concentric diaphragm pacer rings, live `29s` **Breath Guide vs. Beat-by-Beat ECG HR** dual-wave oscilloscope, phase-invariant harmonic **Coherence (`0–100%`)**, five clinical protocols (**Resonance**, **Box Breath**, **Downshift**, **`10:00` 5-Stage Personal Resonance Finder** at `120s`/stage, and **CU Boulder `5 × 6` IMST 30** with `2.5s` exhale and inside-ring `6 LEFT → LAST! → SET DONE` countdown).

<p align="center">
  <a href="Garmin_HRM_Breathing_Biofeedback/">
    <img src="Garmin_HRM_Breathing_Biofeedback/docs/images/screens-preview.png" alt="Breath & IMST Biofeedback HRM FR965 Screens: Strict HRM Gate Lobby, 15 Hz Resonance Pacer, IMST Breaths-Left Countdown, Dual-Wave Breath vs ECG HR Oscilloscope, Session HRV rMSSD Trend, and 3-Page Breathwork Debrief" width="940">
  </a>
</p>

---

### 5. [`Garmin_HRM_Mobility/`](Garmin_HRM_Mobility/) — 3D Posture Sphere & Autonomic Mobility HRM
Rep-agnostic **3D Range-of-Motion, Spatial Entropy, Articular Fluidity & Autonomic Stretch-Release** app (`SUB_SPORT_FLEXIBILITY_TRAINING` / `SUB_SPORT_YOGA`) combining FR965's gym-steel-proof **6-axis Gyro + Gravity IMU** (`72`-zone equal-area geodesic ROM sphere, Shannon spatial entropy, orthonormal `ELEV / TWIST / TRANS` rotational planes, log-dimensionless-jerk fluidity, and `2.5–12.5 Hz` postural tremor) with **HRM 600 beat-to-beat R-R intervals** to detect genuine multi-breath parasympathetic release (**`RELEASING`**) during hands-free auto-timed holds.

<p align="center">
  <a href="Garmin_HRM_Mobility/">
    <img src="Garmin_HRM_Mobility/docs/images/screens-preview.png" alt="Mobility HRM FR965 Screens: Lobby, 72-Zone 3D ROM Sphere, Auto-Hold & Autonomic Release, 3D Rotational Planes & Fluidity, Dual HR/HRV Trend, and 3-Page Saved Summary" width="940">
  </a>
</p>

---

## One-Time Garmin HRM 600 Open-Mode Setup

Out of the box, the HRM 600 defaults to encrypted **Secure Mode** (**2 green LED blinks** every 5s), which blocks Connect IQ verification. Switch it once to **Open Mode** (**3 green LED blinks**):
1. Press the button on the HRM 600 module **once** to wake it.
2. **Double-press** the button so the LED blinks **green 3×** every 5 seconds (**Open Mode**, remembered permanently).
3. On your Forerunner 965, go to **Settings → Sensors & Accessories**, remove any old Secure entry, and **Add New → Heart Rate** in Open Mode.

---

## Repository Structure, Verification & Building

```text
Garmin_HRM_Apps/
├── docs/
│   ├── GARMIN_DESIGN_UI_UX_BIBLE.md      # Canonical Design, UI & UX Bible (v1.06)
│   ├── GARMIN_ENGINEERING_BIBLE.md       # Canonical Engineering & Post-Mortem Bible (v1.09)
│   └── images/suite-overview.png
├── shared/
│   ├── core/                             # 10 zero-GPS shared modules compiled into all 5 apps
│   ├── outdoor/                          # 4 outdoor-only modules (Walk/Hike, 4x4, Cycling)
│   ├── tests/                            # Shared core FR965 simulator (:test) suite
│   └── outdoor_tests/                    # Shared outdoor FR965 simulator (:test) suite
├── tools/
│   ├── build_and_test.ps1                # One-command 5-app release build, simulator tests & audit
│   ├── check_all.js                      # Suite-wide static, manifest, .mbc & single-Bible audit
│   └── gen_icons.py                      # Unified halo-free 8-bit grayscale BMFont icon generator
├── Garmin_HRM_Walk_Hike/                 # Walk & Hike HRM (+ changelog/ & docs/images/)
├── Garmin_HRM_4x4/                       # Norwegian 4x4, Hill Max HR & Hill Intervals HRM
├── Garmin_HRM_Cycling/                   # Road / Gravel / MTB Cycling HRM (+ Virtual Power & 2-Layer Cap)
├── Garmin_HRM_Breathing_Biofeedback/     # Breath & IMST Biofeedback HRM
└── Garmin_HRM_Mobility/                  # 3D Posture Sphere & Autonomic Mobility HRM
```

### Build All 5 Release PRGs, Run All 104 Simulator Tests & Audit
```powershell
powershell -ExecutionPolicy Bypass -File .\tools\build_and_test.ps1
```

### Regenerate Halo-Free Per-App Icon Atlases
```powershell
python .\tools\gen_icons.py --app all
```

### Sideload Any App to Forerunner 965
Copy the compiled `bin/<AppName>.prg` into `Internal Storage\GARMIN\APPS\` on your Forerunner 965 over USB.
