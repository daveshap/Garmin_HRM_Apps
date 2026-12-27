# Breath & IMST Biofeedback HRM (`Garmin_HRM_Breathing_Biofeedback`)

Strict chest-strap **1-ms ECG R-R Heart Rate Variability (`HRV`) & Respiratory Sinus Arrhythmia (`RSA`) Biofeedback** application for **Garmin Forerunner 965 (`fr965`, `454 × 454` AMOLED)** paired with an external **Garmin HRM 600**.

Replaces wrist-optical breath timers with genuine beat-to-beat cardiorespiratory fusion, silky **`15 Hz` (`66 ms`)** concentric diaphragm pacer animations, eyes-closed tactile phase haptics, **Personal Resonance Frequency calibration (`120s`/stage)**, and **CU Boulder High-Resistance IMST 30** set monitoring—logging cleanly to Garmin Connect as native **Breathwork** (`Activity.SPORT_TRAINING` + `Activity.SUB_SPORT_BREATHING`) with zero GPS drain.

<p align="center">
  <img src="docs/images/screens-preview.png" alt="Breath & IMST Biofeedback HRM 8-Screen Overview" width="940">
</p>

---

## Screen Walkthrough

### 1. Pre-Start Lobby (Strict HRM 600 Lock Gate)
Requires a verified external HRM 600 lock before starting (wrist PPG smooths away beat-by-beat RSA swings and is suppressed once locked). Cycle all five clinical protocols (`< RESONANCE / BOX BREATH / DOWNSHIFT / RES FINDER / IMST 30 >`), target duration (`3 MIN / 5 MIN / 10 MIN / 15 MIN / OPEN`), and haptic cues right from the Lobby or `Hold UP → Tune`.

<p align="center">
  <img src="docs/images/01-lobby.png" alt="Breath & IMST Biofeedback Pre-Start Lobby" width="300">
</p>

### 2. Active Biofeedback Screens
- **Page 1 — `15 Hz` Concentric Pacer Ring (`RESONANCE` / `BOX` / `DOWNSHIFT` / `RES FINDER` / `IMST 30`):**
  - Outer `R = 112 px` phase-progress arc + inner expanding/contracting diaphragm ring (`R = 76..96 px`) above live `HR`, `ΔHR` (or inter-set `HR DROP` in IMST), and textbook `HRV MS` (`rMSSD`).
  - **IMST 30 (`5 × 6` default, `2.0s POWER IN` + `2.5s RELEASE`):** Displays live inside-ring breaths-left countdown (`6 LEFT` → `1 LEFT` → `LAST!`) and flips immediately to emerald **`SET DONE` / `0 LEFT`** as soon as the 6th inhalation completes.
- **Page 2 — Live `29s` Breath Guide vs. ECG HR Dual-Wave Oscilloscope:** Plots the cyan target lung wave directly behind your coral-crimson instantaneous beat-by-beat ECG heart-rate wave with phase-invariant harmonic **Coherence (`COH 0–100%`)**.
- **Page 3 — Session `rMSSD` Vagal Progression (or 5-Stage Resonance Bars):** Full-session `rMSSD` curve + measured vagal gain (`+MS` vs. first-30s baseline), Peak `ΔHR`, and completed breaths.

<p align="center">
  <img src="docs/images/02-activity-pages.png" alt="Breath & IMST Biofeedback Active Screens" width="940">
</p>

### 3. Post-Activity After-Action Report (`0 Hz` Hardware Shutdown)
- **Saved 1/3 (`Hero Outcome`):** Final `rMSSD` (`+MS GAIN`), Average Coherence `%`, and Peak `ΔHR` (or winning personal resonance rate `X.X BR/MIN` after `RES FINDER`, automatically saved to `RESONANCE`).
- **Saved 2/3 (`Vagal & Heart Response`):** Full recorded `rMSSD` / `HR` curve + `MIN HR | AVG HR | AVG ΔHR`.
- **Saved 3/3 (`Garmin Connect .FIT Recap`):** Protocol & duration plaque + one-tap **`NEW SESSION`**.

<p align="center">
  <img src="docs/images/03-post-activity.png" alt="Breath & IMST Biofeedback Post-Activity Screens" width="880">
</p>

---

## Five Clinical Protocols

1. **`RESONANCE` (`4.5 – 6.5 br/min`, `45% Inhale / 55% Exhale`):** Targets `~0.1 Hz` arterial baroreflex resonance (Lehrer & Vaschillo) to maximize `RSA ΔHR`, `rMSSD`, and harmonic coherence.
2. **`BOX BREATH` (`4-4-4-4` default, tunable `3s..6s`):** Equal 4-phase square breathing for CO2 tolerance and autonomic stabilization.
3. **`DOWNSHIFT` (`4-0-8` / `4-7-8` / `4-0-6`):** Extended-exhale vagal braking for post-workout or pre-sleep recovery.
4. **`RES FINDER` (`10:00` Guided 5-Stage Sweep):** Steps across `6.5 → 6.0 → 5.5 → 5.0 → 4.5 br/min` (`2:00` / `120s` per stage with `20s` transition washout = `100s` steady-state scored window) and saves your personal peak-HRV cadence.
5. **`IMST 30` (`5 × 6` default, tunable `3 × 10` / `1 × 30`):** High-resistance inspiratory muscle strength training timer tracking intrathoracic HR response and `60s` inter-set Heart Rate Recovery (`HR DROP`).

---

## Standards, Engineering Logs & Verification

- **Suite Bibles:** [Design, UI & UX Bible (`../docs/GARMIN_DESIGN_UI_UX_BIBLE.md`)](../docs/GARMIN_DESIGN_UI_UX_BIBLE.md) · [Engineering Bible (`../docs/GARMIN_ENGINEERING_BIBLE.md`)](../docs/GARMIN_ENGINEERING_BIBLE.md)
- **App Changelogs:** [`changelog/`](changelog/)
- **Deep Docs:** [Architecture](docs/ARCHITECTURE.md) · [Build on Windows](docs/BUILD_WINDOWS.md)

```powershell
node .\tools\check_biofeedback.js
monkeyc -f .\monkey.jungle -d fr965 -y C:\Users\daves\developer_key -r -O 2p -w -o .\bin\Garmin_HRM_Breathing_Biofeedback.prg
```
