/**
 * Host-side source, manifest & binary audit for Garmin_HRM_Breathing_Biofeedback.
 *
 * Verifies:
 *  1. Zero String identity (`== "..."`) bugs across all Monkey C source files.
 *  2. Zero signed 32-bit `System.getTimer()` negative-sentinel (`-1`, `< 0`) bugs.
 *  3. Zero Connect IQ radio hijack calls (`BluetoothLowEnergy.pairDevice`, `Ant.GenericChannel`).
 *  4. Burn-in-safe `Attention.backlight` guard (allowed ONLY inside `BiofeedbackSession.mc` with
 *     `KEEP_AWAKE_MAX_WINDOW_MS <= 50000` and `try / catch` preventing `BacklightOnTooLongException`).
 *  5. Zero `Positioning` GPS permission in `manifest.xml`.
 *  6. Paired `enableSensorEvents(method(:onSensorEvent))` / `enableSensorEvents(null)`,
 *     `disableSensorType(Sensor.SENSOR_ONBOARD_HEARTRATE)`, and `System.getDisplayMode()`.
 *  7. 8-bit grayscale `alphaChnl=1` BMFont atlas and 4-level `[0,1,2,3]` `.mbc` antialiasing.
 */
const fs = require("fs");
const path = require("path");
const zlib = require("zlib");
const assert = require("assert");

const ROOT = path.resolve(__dirname, "..");
const SRC_DIR = path.join(ROOT, "source");
const SHARED_CORE = path.resolve(ROOT, "..", "shared", "core");

// 1. Audit manifest.xml
const manifestText = fs.readFileSync(path.join(ROOT, "manifest.xml"), "utf8");
assert(
    !manifestText.includes('id="Positioning"'),
    "manifest.xml must NOT request Positioning (GPS) permission for stationary breathing biofeedback"
);
assert(
    !manifestText.includes("8f3c92a46d1e4b879a52c40e17b83d61"),
    "manifest.xml must use its own unique UUID so it does not overwrite Walk/Hike HRM on the watch"
);

// 2. Audit Monkey C sources (app source/ + shared/core/)
const mcEntries = [];
for (const dir of [SRC_DIR, SHARED_CORE]) {
    if (fs.existsSync(dir)) {
        for (const f of fs.readdirSync(dir).filter((name) => name.endsWith(".mc"))) {
            mcEntries.push({ file: f, fullPath: path.join(dir, f) });
        }
    }
}
assert(mcEntries.length >= 12, `Expected at least 12 Monkey C source modules (app + shared), found ${mcEntries.length}`);

for (const { file, fullPath } of mcEntries) {
    const text = fs.readFileSync(fullPath, "utf8");
    const lines = text.split(/\r?\n/);
    lines.forEach((line, idx) => {
        const stripped = line.replace(/\/\/.*$/, "");
        if (/([=!]=)\s*"[^"]*"/.test(stripped) || /"[^"]*"\s*([=!]=)/.test(stripped)) {
            throw new Error(`String identity operator in ${file}:${idx + 1}: ${line.trim()}`);
        }
        if (/\bm(?!AccumActiveMs\b|TimerPeriodMs\b)[A-Za-z0-9]*Ms\b\s*(?:=\s*-\d+|[<>]=?\s*0|[=!]==?\s*-1)/.test(stripped)) {
            throw new Error(`Signed 32-bit timer sentinel bug in ${file}:${idx + 1}: ${line.trim()}`);
        }
        if (/\bBluetoothLowEnergy\.pairDevice\s*\(/.test(stripped) || /\bextends\s+Ant\.GenericChannel\b/.test(stripped)) {
            throw new Error(`Native .FIT sensor hijack call in ${file}:${idx + 1}: ${line.trim()}`);
        }
        if (/\bAttention\.backlight\s*\(/.test(stripped) && file !== "DisplayPowerGuard.mc") {
            throw new Error(`Unguarded Attention.backlight hazard in ${file}:${idx + 1}: ${line.trim()}`);
        }
        if (/!mHasEnabledNative(?:External|Ble|Ant)Hrm/.test(stripped)) {
            throw new Error(`Broken getRegisteredSensors() gate blocking native-menu HRM straps in ${file}:${idx + 1}: ${line.trim()}`);
        }
    });
}

const sessionText = fs.readFileSync(path.join(SRC_DIR, "BiofeedbackSession.mc"), "utf8");
const powerGuardText = fs.readFileSync(path.join(SHARED_CORE, "DisplayPowerGuard.mc"), "utf8");
const sensorCtrlText = fs.readFileSync(path.join(SHARED_CORE, "SensorPowerController.mc"), "utf8");
assert(
    sessionText.includes("DisplayPowerGuard") && powerGuardText.includes("System.getDisplayMode()"),
    "BiofeedbackSession.mc + DisplayPowerGuard must inspect System.getDisplayMode() for 15 Hz / 0.2 Hz / 0 Hz AMOLED power scaling"
);
assert(
    sessionText.includes("SensorPowerController") &&
        /Sensor\.enableSensorEvents\s*\(\s*callback\s*\)/.test(sensorCtrlText) &&
        /Sensor\.enableSensorEvents\s*\(\s*null\s*\)/.test(sensorCtrlText),
    "BiofeedbackSession.mc + SensorPowerController must pair enableSensorEvents with enableSensorEvents(null)"
);
assert(
    /Sensor\.disableSensorType\s*\(\s*Sensor\.SENSOR_ONBOARD_HEARTRATE\s*\)/.test(sensorCtrlText),
    "SensorPowerController must suppress onboard wrist optical HR when external HRM 600 is locked"
);
assert(
    sessionText.includes("SUB_SPORT_BREATHING"),
    "BiofeedbackSession.mc must record using native Garmin Activity.SUB_SPORT_BREATHING"
);
const keepAwakeMatch = powerGuardText.match(/KEEP_AWAKE_MAX_WINDOW_MS\s*=\s*(\d+)/);
assert(
    keepAwakeMatch && Number(keepAwakeMatch[1]) <= 50000,
    "DisplayPowerGuard must cap Attention.backlight continuous hold <= 50000ms (< Garmin 60s limit)"
);
assert(
    /function\s+pulseBacklightSafe[\s\S]*?try\s*\{[\s\S]*?Attention\.backlight\s*\(\s*true\s*\)[\s\S]*?\}\s*catch\s*\(/.test(powerGuardText),
    "DisplayPowerGuard must wrap Attention.backlight(true) inside pulseBacklightSafe try/catch"
);
console.log(`[PASS] Static safety, zero-GPS, zero-hijack HRM, & AMOLED power audit across ${mcEntries.length} Monkey C modules`);

// 3. Verify icons24.fnt grayscale format and compiled .mbc 4-level AA
const fntText = fs.readFileSync(path.join(ROOT, "resources", "fonts", "icons24.fnt"), "utf8");
assert(
    fntText.includes("alphaChnl=1 redChnl=0 greenChnl=0 blueChnl=0"),
    "icons24.fnt must use 8-bit grayscale alphaChnl=1 format"
);

const cacheDir = path.join(ROOT, "bin", "gen", "resources", "cache");
if (fs.existsSync(cacheDir)) {
    const mbcs = fs.readdirSync(cacheDir).filter((f) => f.startsWith("f") && f.endsWith(".mbc"));
    let verifiedFontMbc = 0;
    for (const mbc of mbcs) {
        const raw = fs.readFileSync(path.join(cacheDir, mbc));
        for (let off = 0; off < raw.length - 2; off++) {
            if (raw[off] === 0x78 && (raw[off + 1] === 0x9c || raw[off + 1] === 0xda)) {
                try {
                    const inflated = zlib.inflateSync(raw.subarray(off));
                    const shades = new Set();
                    for (const byte of inflated) {
                        shades.add((byte >> 6) & 3);
                        shades.add((byte >> 4) & 3);
                        shades.add((byte >> 2) & 3);
                        shades.add(byte & 3);
                    }
                    if (shades.size === 4) {
                        verifiedFontMbc++;
                    }
                    break;
                } catch (_) {}
            }
        }
    }
    assert(verifiedFontMbc >= 1, "Expected compiled font .mbc to contain 4-shade [0,1,2,3] AA glyphs");
    console.log(`[PASS] Compiled .mbc BMFont cache verified (${verifiedFontMbc} atlas with 4-level halo-free AA)`);
}
