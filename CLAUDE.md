# Garmin HRM Apps — Agent & Maintainer Standards (`C:\Garmin_HRM_Apps`)

This monorepo is the **single source of truth** for all HRM-centric Garmin Forerunner 965 (`fr965`, `454 × 454` AMOLED, Connect IQ 5.2 / SDK 9.2.0) + Garmin HRM 600 workout applications.

## Mandatory Reading Before Any Code or UI Edit
1. **[Design, UI & UX Bible (`docs/GARMIN_DESIGN_UI_UX_BIBLE.md`)](docs/GARMIN_DESIGN_UI_UX_BIBLE.md)** — Fighter-pilot avionics deduplication, `454 × 454` circular safe-chord geometry, hard font floors (`>= 26 px` Bold outdoor / `>= 23–24 px` Bold gym), `VectorFont` explicit right-alignment, pure-black `#000000` AMOLED + `~60%` AOD palette, canonical Lobby / Cockpit / Stamina / AAR archetypes, single-detent touch + 5-button coexistence, and the blind visual verification gate.
2. **[Engineering Bible (`docs/GARMIN_ENGINEERING_BIBLE.md`)](docs/GARMIN_ENGINEERING_BIBLE.md)** — Zero-hijack HRM 600 radio coexistence, onboard wrist OHR suppression + watchdog, 32-bit signed `System.getTimer()` wraparound math, anti-harmonic split-beat R-R DSP, closed-form $O(N)$ unboxed `Float32` DFA $\alpha_1$ + Firstbeat respiration Stamina engine, zero-guesswork `.FIT` recording (`<= 15`-char session names, zero auto-laps), 6-subsystem battery architecture, and complete post-mortem bug catalog (`ENG-001` – `ENG-029`).

## App Master Folders (Independent Builds & Changelogs)
- `Garmin_HRM_Walk_Hike/` — Walk & Hike HRM (`SPORT_WALKING` / `SPORT_HIKING`)
- `Garmin_HRM_Breathing_Biofeedback/` — Breath & IMST Biofeedback HRM (`SPORT_TRAINING` + `SUB_SPORT_BREATHING`)
- `Garmin_HRM_Mobility/` — 3D Posture Sphere & Autonomic Mobility HRM (`SUB_SPORT_FLEXIBILITY_TRAINING` / `SUB_SPORT_YOGA`)
- `Garmin_HRM_4x4/` — Norwegian 4x4, Auto-Hill Max HR Calibration & Hill Intervals HRM (`SPORT_RUNNING`)

## Suite-Wide Verification
Run `node .\tools\check_all.js` from `C:\Garmin_HRM_Apps` to execute static, binary, and single-source-of-truth Bible checks across all four applications.
