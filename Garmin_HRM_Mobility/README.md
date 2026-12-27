# Mobility 3D HRM (`Garmin_HRM_Mobility`)

Rep-agnostic **3D Range-of-Motion, Spatial Dwell Entropy, Articular Fluidity & Autonomic Stretch-Release** workout application for **Garmin Forerunner 965 (`fr965`, `454 × 454` AMOLED)** paired with an external **Garmin HRM 600** chest strap.

Purpose-built for **joint CARs, dynamic & static stretching, machine-assisted flexibility, yoga flows, and bodyweight calisthenics**—fusing FR965's gym-steel-proof **6-axis Gyro + Gravity IMU** with **HRM 600 1-ms R-R intervals** and recording natively to Garmin Connect under **Flexibility** (`SUB_SPORT_FLEXIBILITY_TRAINING`) or **Yoga** (`SUB_SPORT_YOGA`) with `<= 15`-character `.FIT` session names and zero GPS drain.

<p align="center">
  <img src="docs/images/screens-preview.png" alt="Mobility 3D HRM 8-Screen Overview" width="940">
</p>

---

## Screen Walkthrough

### 1. Pre-Start Lobby
Strict **HRM 600** lock card, 4-mode selector (`< MOBILITY / STRETCH / YOGA FLOW / CALISTHENICS >`), session timer target (`OPEN TIME / 10M / 15M / 20M / 30M`), hands-free hold haptic intervals (`CUE 30/60S`, `15/30/45/60S`, `OFF`), and bold **`START`** button.

<p align="center">
  <img src="docs/images/01-lobby.png" alt="Mobility 3D HRM Pre-Start Lobby" width="300">
</p>

### 2. Active Gym-Floor Screens (Bold `>= 23–24 px` Floor)
- **Page 1 — `72`-Zone Equal-Area 3D ROM Sphere:** Projects quasi-static (`||a| - 1g| < 0.18g`) 6-axis orientation onto a Lambert/Archimedes 72-zone geodesic radar globe (requiring `>= 0.60s` controlled dwell `<= 95 °/s` to unlock zones, with singularity-free antipodal slerp) above **`ROM % | ENTROPY % | ZONES X/72`**.
- **Page 2 — Hands-Free Auto-Hold Clock & Autonomic Stretch Release:** Automatically clocks stationary holds (`>= 2.5s`) with eyes-free wrist micro-vibrations when inverted or folded over, comparing breath-cycle-smoothed chest-strap HR (`0.20/0.80` beat EMA) against a `6.5s` multi-beat entry baseline after `>= 10s` (`<= -3.0 BPM`) to confirm true parasympathetic relaxation (**`RELEASING`** vs. **`HOLDING`** vs. **`SOFTEN`**) above **`HR | HRV MS | TREMOR mG`**.
- **Page 3 — 3D Rotational Planes & Fluidity:** Orthonormal angular-energy balance across **`ELEV`** (sagittal/frontal), **`TWIST`** (axial pronation/supination), and **`TRANS`** (world-vertical transverse sweeps) above log-dimensionless-jerk **`FLUIDITY | HOLD | FLOW`**.
- **Page 4 — Live Cardiopulmonary & HRV Trend:** Dual-trace `HR` + `HRV rMSSD` session curves above **`AVG HR | KCAL | RELEASED`**.

<p align="center">
  <img src="docs/images/02-activity-pages.png" alt="Mobility 3D HRM Active Screens" width="940">
</p>

### 3. Post-Activity After-Action Report (`0 Hz` Hardware Shutdown)
- **Saved 1/3 (`3D Mobility Score`):** Completed 72-zone ROM radar globe + `ROM %`, `ENTROPY %`, `3D PLANES %`, and `FLUIDITY`.
- **Saved 2/3 (`Holds & Effort`):** Full-session dual `HR` / `HRV` trace + `2 × 2` summary (`HOLD TIME | RELEASED`, `FLOW TIME | ENERGY`).
- **Saved 3/3 (`Mobility Saved`):** Native `.FIT` duration, `BEST HOLD`, `PEAK HRV`, and **`NEW SESSION`**.

<p align="center">
  <img src="docs/images/03-post-activity.png" alt="Mobility 3D HRM Post-Activity Screens" width="880">
</p>

---

## Standards, Engineering Logs & Verification

- **Suite Bibles:** [Design, UI & UX Bible (`../docs/GARMIN_DESIGN_UI_UX_BIBLE.md`)](../docs/GARMIN_DESIGN_UI_UX_BIBLE.md) · [Engineering Bible (`../docs/GARMIN_ENGINEERING_BIBLE.md`)](../docs/GARMIN_ENGINEERING_BIBLE.md)
- **App Changelogs:** [`changelog/`](changelog/)

```powershell
node .\tools\check_mobility.js
monkeyc -f .\monkey.jungle -d fr965 -y C:\Users\daves\developer_key -r -O 2p -w -o .\bin\Garmin_HRM_Mobility.prg
```
