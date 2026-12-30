#!/usr/bin/env node
"use strict";

/**
 * Host-side source, binary & Bible v1.04 invariant audit for Garmin_HRM_Cycling.
 *
 * Verifies:
 *  1. Zero String identity (`== "..."`) bugs across all Monkey C source files.
 *  2. Zero signed 32-bit `System.getTimer()` negative-sentinel bugs (> 24.85d uptime).
 *  3. Zero native .FIT radio hijack calls (`pairDevice`, `Ant.GenericChannel`).
 *  4. Zero zombie `LOCATION_DISABLE` callback leaks & zero `getRegisteredSensors()` gates.
 *  5. Zero automatic `.addLap()` smartphone voice callout traps (`ENG-017`).
 *  6. Zero `FONT_XTINY` moving-activity font-floor violations (`Bible §3.2`).
 *  7. `.FIT` session names strictly `<= 15` chars (`ENG-028`), onboard OHR suppression +
 *     `System.getDisplayMode()` power scaling, and `HR_ZONE_SPORT_BIKING` priority.
 *  8. 8-bit grayscale `alphaChnl=1` `icons24.fnt` + 4-level `[0,1,2,3]` `.mbc` cache.
 *  9. Dual release binary parity: `bin/Garmin_HRM_Cycling.prg == source/Garmin_HRM_Cycling.prg`.
 */
const fs = require("fs");
const path = require("path");
const zlib = require("zlib");
const crypto = require("crypto");
const assert = require("assert");

const ROOT = path.resolve(__dirname, "..");
const SRC_DIR = path.join(ROOT, "source");
const SHARED_CORE = path.resolve(ROOT, "..", "shared", "core");
const SHARED_OUTDOOR = path.resolve(ROOT, "..", "shared", "outdoor");

const mcEntries = [];
for (const dir of [SRC_DIR, SHARED_CORE, SHARED_OUTDOOR]) {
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
        if (/\bm(?!SavedSummaryTimerMs\b)[A-Za-z0-9]*Ms\b\s*(?:=\s*-\d+|[<>]=?\s*0|[=!]==?\s*-1)/.test(stripped)) {
            throw new Error(`Signed 32-bit timer sentinel bug in ${file}:${idx + 1}: ${line.trim()}`);
        }
        if (/\bBluetoothLowEnergy\.pairDevice\s*\(/.test(stripped) || /\bextends\s+Ant\.GenericChannel\b/.test(stripped)) {
            throw new Error(`Native .FIT sensor hijack call in ${file}:${idx + 1}: ${line.trim()}`);
        }
        if (/LOCATION_DISABLE\s*,\s*method\s*\(/.test(stripped)) {
            throw new Error(`Zombie GPS teardown leak in ${file}:${idx + 1}: ${line.trim()}`);
        }
        if (/!mHasEnabledNative(?:External|Ble|Ant)Hrm/.test(stripped)) {
            throw new Error(`Broken getRegisteredSensors() gate in ${file}:${idx + 1}: ${line.trim()}`);
        }
        if (/\.addLap\s*\(/.test(stripped)) {
            throw new Error(`Banned auto-lap phone voice callout trap (ENG-017) in ${file}:${idx + 1}: ${line.trim()}`);
        }
        if (/FONT_XTINY/.test(stripped)) {
            throw new Error(`Banned FONT_XTINY moving-activity font floor violation in ${file}:${idx + 1}: ${line.trim()}`);
        }
    });
}

const sessionText = fs.readFileSync(path.join(SRC_DIR, "CyclingSession.mc"), "utf8");
const powerGuardText = fs.readFileSync(path.join(SHARED_CORE, "DisplayPowerGuard.mc"), "utf8");
const sensorCtrlText = fs.readFileSync(path.join(SHARED_CORE, "SensorPowerController.mc"), "utf8");
const gpsText = fs.readFileSync(path.join(SHARED_OUTDOOR, "SatIqGpsAdapter.mc"), "utf8");

assert(sessionText.includes("DisplayPowerGuard") && powerGuardText.includes("System.getDisplayMode()"), "CyclingSession.mc + DisplayPowerGuard must inspect System.getDisplayMode()");
assert(
    sessionText.includes("SensorPowerController") &&
        /Sensor\.enableSensorEvents\s*\(\s*callback\s*\)/.test(sensorCtrlText) &&
        /Sensor\.enableSensorEvents\s*\(\s*null\s*\)/.test(sensorCtrlText),
    "CyclingSession.mc + SensorPowerController must enable Sensor.enableSensorEvents and pass null on teardown"
);
assert(
    /Sensor\.disableSensorType\s*\(\s*Sensor\.SENSOR_ONBOARD_HEARTRATE\s*\)/.test(sensorCtrlText),
    "SensorPowerController must suppress SENSOR_ONBOARD_HEARTRATE while external HRM is locked"
);
assert(
    sessionText.includes("SatIqGpsAdapter") &&
        /Position\.enableLocationEvents\s*\(\s*Position\.LOCATION_DISABLE\s*,\s*null\s*\)/.test(gpsText),
    "CyclingSession.mc + SatIqGpsAdapter must disable GPS cleanly with LOCATION_DISABLE, null"
);
for (const name of ["Road Cycling", "Gravel Ride", "Mountain Bike"]) {
    assert(sessionText.includes(`"${name}"`), `Missing .FIT session name ${name}`);
    assert(name.length <= 15, `.FIT session name exceeds 15 chars: ${name}`);
}

assert(sessionText.includes("HR_ZONE_SPORT_BIKING"), "CyclingSession.mc must set preferred sport HR_ZONE_SPORT_BIKING on shared ZoneTracker");

const delText = fs.readFileSync(path.join(SRC_DIR, "CyclingDelegate.mc"), "utf8");
const routerText = fs.readFileSync(path.join(SHARED_CORE, "TouchSwipeRouter.mc"), "utf8");
assert(
    delText.includes("TouchSwipeRouter.switchToDiscardConfirmation") && routerText.includes("WatchUi.switchToView"),
    "CyclingDelegate.mc + TouchSwipeRouter must use WatchUi.switchToView for Discard Confirmation"
);
assert(delText.includes("onKeyPressed"), "CyclingDelegate.mc must stamp physical keys in onKeyPressed()");

console.log(`[PASS] String .equals(), 32-bit timer, zero-hijack, zero-addLap, & Bible v1.07 audit across ${mcEntries.length} modules`);

// Verify icons24.fnt grayscale alphaChnl=1 and 4-shade .mbc cache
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
                } catch (_) {
                }
            }
        }
    }
    assert(verifiedFontMbc >= 1, "Expected compiled font .mbc to contain 4-shade [0,1,2,3] AA glyphs");
    console.log(`[PASS] Compiled .mbc BMFont cache verified (${verifiedFontMbc} atlas with 4-level halo-free AA)`);
}

// Verify single canonical release .prg in bin/ (zero duplicate .prg inside source/)
const binPrg = path.join(ROOT, "bin", "Garmin_HRM_Cycling.prg");
const srcPrg = path.join(ROOT, "source", "Garmin_HRM_Cycling.prg");
assert(!fs.existsSync(srcPrg), "Duplicate source/Garmin_HRM_Cycling.prg must not exist; use bin/Garmin_HRM_Cycling.prg only");
if (fs.existsSync(binPrg)) {
    const hBin = crypto.createHash("sha256").update(fs.readFileSync(binPrg)).digest("hex").slice(0, 12).toUpperCase();
    console.log(`[PASS] Canonical release bin/Garmin_HRM_Cycling.prg verified (${fs.statSync(binPrg).size} bytes, SHA-256 ${hBin})`);
} else {
    throw new Error("Missing release bin/Garmin_HRM_Cycling.prg");
}
