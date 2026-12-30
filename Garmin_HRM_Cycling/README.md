# Cycling HRM (`Garmin_HRM_Cycling`)

A streamlined, **HRM-600-first Road, Gravel & MTB Cycling WatchApp** for **Garmin Forerunner 965 (`454 × 454` AMOLED, Connect IQ 5.2 / SDK 9.2.0)** combining real-time **Martin (1998) Virtual Power**, **120-second `DFA α1` + Firstbeat Respiration Stamina**, and a **Gravity-Gated 2-Layer Ride Durability Ceiling** inside a clean 5-screen cockpit.

<p align="center">
  <img src="docs/images/screens-preview.png" alt="Cycling HRM FR965 Preview Gallery: Lobby, 5 Active Screens, and Post-Activity Summary" width="920">
</p>

---

## Key Features

- **3 Native `.FIT` Cycling Profiles in the Lobby (`< ROAD | GRAVEL | MTB >`):**
  - **`ROAD` (`Road Cycling` / `SUB_SPORT_ROAD`):** $C_{rr}=0.0045$, $C_d A=0.34\text{ m}^2$, shelter $k=0.55$, default bike `9 kg` (`20 lb`).
  - **`GRAVEL` (`Gravel Ride` / `SUB_SPORT_GRAVEL_CYCLING`):** $C_{rr}=0.0068$, $C_d A=0.38\text{ m}^2$, shelter $k=0.45$, default bike `11 kg` (`24 lb`).
  - **`MTB` (`Mountain Bike` / `SUB_SPORT_MOUNTAIN`):** $C_{rr}=0.0110$, $C_d A=0.44\text{ m}^2$, shelter $k=0.35$, default bike `14 kg` (`31 lb`).
  - Rider weight pulls automatically from `UserProfile.getProfile().weight`; bike+gear weight is adjustable (`6..22 kg`) from the Lobby pill or `Hold UP → Ride Options`.
- **Zero-Guesswork Virtual Power + Hardware Sensor Auto-Upgrade:**
  - Computes real-time **Martin et al. (1998)** power using a `15-second` barometric grade window (with FR965 DEM jump guard), local barometric air density $\rho$, and staleness-gated `Toybox.Weather` sheltered wind projected onto GPS travel direction (`Activity.Info.track`).
  - **Automatic Hardware Upgrade:** Pairing a real ANT+/BLE crank/pedal power meter switches seamlessly to solid `PWR` watts everywhere; pairing a cadence sensor instantly clamps zero-cadence coasting to `0 W`.
- **Unified 2-Layer Video-Game Stamina Bar (`Page 4`):**
  - **Layer 1 (Live Tank):** Real-time `120s` unboxed `Float32` Peng / Rogers–Gronwald **DFA α1** + `15s` Firstbeat **Respiration Rate (`BR / MIN`)**.
  - **Layer 2 (Durability Max-Tank Ceiling):** Strictly gated on **Gravity Fraction ≥ 65%** (`>= 4%` grade sustained `>= 5s`, or real hardware power meter) so flat-road headwinds and drafting **never** corrupt fatigue math. Compares later-ride climbing efficiency (`W/BPM` + `W/BR`) against your opening climb baseline; real efficiency fade pulls a crimson hatched **Max-Tank Cap** inward from the right end of the single Stamina bar.
- **Zero-Hijack HRM 600 & Battery Discipline:**
  - Uses your watch's native **Biking HR zones (`HR_ZONE_SPORT_BIKING`)**, suppresses onboard wrist OHR while the chest strap is locked (with `3.5s` safety watchdog + teardown restore), zero automatic `.FIT` laps (silent smartphone), optional safe `48s` `SCRN: 48S` glance hold (`ENG-022`), and `0 Hz` hardware shutdown upon Save.

---

## Screen Galleries (`fr965` Simulator Renders)

### 1. Pre-Start Lobby (HRM 600 + SatIQ GPS Gate & 3-Mode Carousel)
<p align="center">
  <img src="docs/images/01-lobby.png" alt="Cycling HRM Pre-Start Lobby" width="380">
</p>

### 2. Streamlined 5-Page Active Cycling Cockpit
1. **HR & Trend:** Giant BPM + Biking HR Zone badge + whole-ride `AVG HR` + full-ride true-range HR curve.
2. **Speed, Power, Distance & Time:** Giant white speedometer hero (`MPH`/`KPH`), equator Current Power bar (`PWR` / `CLIMB ~W` / `EST ~W` / `COAST 0 W`), and balanced `DIST` | `TIME` split.
3. **Biking Zone Minutes:** Cumulative `Z5..Z1` bars + tabular durations + `IN ZONES` footer.
4. **Unified 2-Layer Stamina Bar:** Explicit `STAMINA` hero, state + `CAP XX%` cause line, continuous exact-proportion RPG Stamina + right-end crimson Durability Cap bar, and `DFA A1` | `BR / MIN` split.
5. **Climb, Power & Strain:** Muted slate-blue terrain elevation backdrop + glowing `0..100%` foreground Strain curve (`ELEV +grade%` | `STRAIN XX%`) over `ASCENT` | `CLIMB · W` (or `CLIMB AVG`).

<p align="center">
  <img src="docs/images/02-activity-pages.png" alt="Cycling HRM 5 Active Screens" width="900">
</p>

### 3. Native 3-Page After-Action Report (`0 Hz` Radio Shutdown)
<p align="center">
  <img src="docs/images/03-post-activity.png" alt="Cycling HRM 3 Post-Activity Screens" width="900">
</p>

---

## Building, Testing & Auditing

```powershell
# 1. Release build (-r -O 2p -w, 0 warnings)
monkeyc -f .\monkey.jungle -d fr965 -y C:\Users\daves\developer_key -r -O 2p -w -o .\bin\Garmin_HRM_Cycling.prg
Copy-Item .\bin\Garmin_HRM_Cycling.prg .\source\Garmin_HRM_Cycling.prg -Force

# 2. Static & binary invariant audit (ENG-001..ENG-029 + Bible v1.05)
node .\tools\check_cycling.js
```

Copy `bin\Garmin_HRM_Cycling.prg` to `GARMIN\APPS\` on your Forerunner 965 over USB.
See the canonical monorepo Bibles in [`../docs/`](../docs/) for full design and engineering invariants.
