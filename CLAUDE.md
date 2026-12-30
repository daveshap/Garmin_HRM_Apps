# Garmin HRM Apps — Agent & Maintainer Standards (`C:\Garmin_HRM_Apps`)

This monorepo is the **single source of truth** for all HRM-centric Garmin Forerunner 965 (`fr965`, `454 × 454` AMOLED, Connect IQ 5.2 / SDK 9.2.0) + Garmin HRM 600 workout applications.

## Mandatory Reading Before Any Code or UI Edit
1. **[Design, UI & UX Bible (`docs/GARMIN_DESIGN_UI_UX_BIBLE.md`)](docs/GARMIN_DESIGN_UI_UX_BIBLE.md)** — Fighter-pilot avionics deduplication, `454 × 454` circular safe-chord geometry, hard font floors (`>= 26 px` Bold outdoor / `>= 23–24 px` Bold gym), `VectorFont` explicit right-alignment, pure-black `#000000` AMOLED + `~60%` AOD palette, canonical Lobby / Cockpit / Stamina / AAR archetypes, single-detent touch + 5-button coexistence, and the blind visual verification gate.
2. **[Engineering Bible (`docs/GARMIN_ENGINEERING_BIBLE.md`)](docs/GARMIN_ENGINEERING_BIBLE.md)** — Zero-hijack HRM 600 radio coexistence, onboard wrist OHR suppression + watchdog, zero-alloc 32-bit signed `System.getTimer()` wraparound math, anti-harmonic split-beat R-R DSP, centered-residual `Float32` DFA $\alpha_1$ + Firstbeat respiration Stamina engine, zero-guesswork `.FIT` recording (`<= 15`-char session names, zero auto-laps, matching `fitcontributions.xml`), 6-subsystem battery architecture (`3m` Lobby sleep, `15m` Paused prompt, `5m` Saved auto-exit), and complete post-mortem bug catalog (`ENG-001` – `ENG-034`).

## Shared Source Architecture (`monkey.jungle` Multi-Root)
- `shared/core/` — Zero-GPS, zero-`UserProfile`, zero-`Rez` shared primitives compiled into **all 5 apps** (`CoreFmt`, `FullSeriesBuffer`, `RrArtifactFilter`, `HrSanitizer`, `HrmManager`, `TouchSwipeRouter`, `DisplayPowerGuard`, `SensorPowerController`, `FitFieldWriter`, `HudPrimitives`).
- `shared/outdoor/` — Outdoor-only shared modules compiled into **Walk/Hike, 4x4, and Cycling** (`DfaStaminaEngine`, `ZoneTracker`, `SatIqGpsAdapter`, `StaminaWidgets`).
- `shared/tests/` & `shared/outdoor_tests/` — Canonical unit tests verifying shared core and outdoor modules in the FR965 simulator.
- `tools/gen_icons.py` — Single parameterized 8-bit grayscale BMFont generator (`--app walk|4x4|biofeedback|mobility|cycling|all`) outputting separate lean per-app `resources/fonts/icons24.{png,fnt}` atlases.

## App Master Folders (Independent Builds & Changelogs)
- `Garmin_HRM_Walk_Hike/` — Walk & Hike HRM (`SPORT_WALKING` / `SPORT_HIKING`)
- `Garmin_HRM_Breathing_Biofeedback/` — Breath & IMST Biofeedback HRM (`SPORT_TRAINING` + `SUB_SPORT_BREATHING`)
- `Garmin_HRM_Mobility/` — 3D Posture Sphere & Autonomic Mobility HRM (`SUB_SPORT_FLEXIBILITY_TRAINING` / `SUB_SPORT_YOGA`)
- `Garmin_HRM_4x4/` — Norwegian 4x4, Auto-Hill Max HR Calibration & Hill Intervals HRM (`SPORT_RUNNING`)
- `Garmin_HRM_Cycling/` — Road, Gravel & MTB Cycling HRM with Martin (1998) Virtual Power & Layer-2 Durability (`SPORT_CYCLING`)

## Suite-Wide Build, Test & Verification
Run `powershell -ExecutionPolicy Bypass -File .\tools\build_and_test.ps1` from `C:\Garmin_HRM_Apps` to compile all 5 release `bin/*.prg` binaries (`-r -O 2p -w`, `0` warnings), run all FR965 simulator `(:test)` suites in a single simulator launch, and run `node .\tools\check_all.js`.
