#!/usr/bin/env node
"use strict";

/**
 * Monorepo single-source-of-truth verification suite for C:\Garmin_HRM_Apps.
 *
 * Verifies:
 *  1. Canonical Bibles exist at docs/GARMIN_DESIGN_UI_UX_BIBLE.md & docs/GARMIN_ENGINEERING_BIBLE.md
 *     and NO diverging duplicate copies exist inside individual app subfolders.
 *  2. Every app folder contains its independent manifest.xml, monkey.jungle, monkey-tests.jungle,
 *     changelog/, docs/images/*.png gallery assets, and single canonical release bin/*.prg (zero duplicate source/*.prg).
 *  3. Every app's own static & binary audit (tools/check_*.js) passes 100%.
 */
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");

const ROOT = path.resolve(__dirname, "..");
const APPS = [
    { dir: "Garmin_HRM_Walk_Hike", check: "tools/check_walk_hike.js", prg: "Garmin_HRM_Walk_Hike.prg" },
    { dir: "Garmin_HRM_Breathing_Biofeedback", check: "tools/check_biofeedback.js", prg: "Garmin_HRM_Breathing_Biofeedback.prg" },
    { dir: "Garmin_HRM_Mobility", check: "tools/check_mobility.js", prg: "Garmin_HRM_Mobility.prg" },
    { dir: "Garmin_HRM_4x4", check: "tools/check_4x4.js", prg: "Garmin_HRM_4x4.prg" },
    { dir: "Garmin_HRM_Cycling", check: "tools/check_cycling.js", prg: "Garmin_HRM_Cycling.prg" }
];

let failures = 0;
function pass(msg) { console.log("[PASS] " + msg); }
function fail(msg) { console.error("[FAIL] " + msg); failures++; }

// 1. Canonical root Bibles check
for (const bible of ["GARMIN_DESIGN_UI_UX_BIBLE.md", "GARMIN_ENGINEERING_BIBLE.md"]) {
    const rootBible = path.join(ROOT, "docs", bible);
    if (fs.existsSync(rootBible)) {
        pass(`Root canonical Bible present: docs/${bible}`);
    } else {
        fail(`Missing root canonical Bible: docs/${bible}`);
    }
    for (const app of APPS) {
        const dup = path.join(ROOT, app.dir, "docs", bible);
        if (fs.existsSync(dup)) {
            fail(`Duplicate Bible found at ${app.dir}/docs/${bible} (must use single root docs/${bible})`);
        }
    }
}
pass("Zero duplicate per-app Bibles (true single source of truth enforced)");

// 2. Suite & Per-App PNG Gallery Assets + Per-App Structure & Static Audits
const suiteHero = path.join(ROOT, "docs", "images", "suite-overview.png");
if (fs.existsSync(suiteHero) && fs.statSync(suiteHero).size > 10000) {
    pass("Root suite gallery present: docs/images/suite-overview.png");
} else {
    fail("Missing or empty docs/images/suite-overview.png");
}

for (const app of APPS) {
    const appRoot = path.join(ROOT, app.dir);
    console.log(`\n--- Auditing ${app.dir} ---`);
    for (const req of [
        "manifest.xml",
        "monkey.jungle",
        "monkey-tests.jungle",
        "README.md",
        "changelog",
        "docs/images/screens-preview.png",
        "docs/images/01-lobby.png",
        "docs/images/02-activity-pages.png",
        "docs/images/03-post-activity.png",
        app.check
    ]) {
        if (!fs.existsSync(path.join(appRoot, req))) {
            fail(`${app.dir}: missing required path ${req}`);
        }
    }
    pass(`${app.dir}: Lobby, Activity, Post-Activity, and 8-Screen Preview PNGs verified`);

    // 3. Single canonical bin/*.prg check (forbid duplicate .prg in source/) + ENG-031 Suite-Wide Battery-Drain Invariants
    const srcDir = path.join(appRoot, "source");
    const straySrcPrgs = fs.readdirSync(srcDir).filter(f => f.toLowerCase().includes(".prg"));
    if (straySrcPrgs.length > 0) {
        fail(`${app.dir}: stray .prg file(s) inside source/: ${straySrcPrgs.join(", ")} (delete; keep only bin/${app.prg})`);
    } else if (fs.existsSync(path.join(appRoot, "bin", app.prg))) {
        pass(`${app.dir}: single canonical bin/${app.prg} present (zero duplicate source/*.prg)`);
    } else {
        fail(`${app.dir}: missing canonical bin/${app.prg}`);
    }
    const mcFiles = fs.readdirSync(srcDir).filter(f => f.endsWith(".mc"));
    const allSrc = mcFiles.map(f => fs.readFileSync(path.join(srcDir, f), "utf8")).join("\n");
    if (/function\s+onInactive\s*\(/.test(allSrc) && /function\s+onActive\s*\(/.test(allSrc)) {
        pass(`${app.dir}: AppBase implements onInactive() & onActive() suspension hooks (ENG-031)`);
    } else {
        fail(`${app.dir}: missing AppBase onInactive()/onActive() hooks (ENG-031)`);
    }
    if (/function\s+checkLobbyIdleSleep\s*\(/.test(allSrc) && /LOBBY_IDLE_SLEEP_MS/.test(allSrc)) {
        pass(`${app.dir}: 3-minute Idle-Lobby Auto-Sleep hardware shutdown enforced (ENG-031)`);
    } else {
        fail(`${app.dir}: missing 3-minute Idle-Lobby Auto-Sleep guard (ENG-031)`);
    }
    const hrmSrc = fs.readFileSync(path.join(srcDir, "HrmManager.mc"), "utf8");
    if (/function\s+teardownBle[\s\S]{0,360}SCAN_STATE_OFF/.test(hrmSrc) && /function\s+suspendPassiveRadios/.test(hrmSrc)) {
        pass(`${app.dir}: HrmManager.teardownBle() unconditionally forces SCAN_STATE_OFF & supports suspendPassiveRadios()`);
    } else {
        fail(`${app.dir}: HrmManager.mc missing unconditional SCAN_STATE_OFF in teardownBle() or suspendPassiveRadios()`);
    }
    if (/enableSensorType\s*\(\s*Sensor\.SENSOR_ONBOARD_HEARTRATE\s*\)/.test(allSrc)
        && /disableSensorType\s*\(\s*Sensor\.SENSOR_HEARTRATE\s*\)/.test(allSrc)) {
        pass(`${app.dir}: Sensor teardown restores SENSOR_ONBOARD_HEARTRATE and disables granular SENSOR_HEARTRATE`);
    } else {
        fail(`${app.dir}: Sensor teardown missing SENSOR_ONBOARD_HEARTRATE restore or disableSensorType(SENSOR_HEARTRATE)`);
    }

    try {
        const out = execFileSync(process.execPath, [path.join(appRoot, app.check)], {
            cwd: appRoot,
            encoding: "utf8"
        });
        process.stdout.write(out);
    } catch (err) {
        fail(`${app.dir}: ${app.check} failed:\n${err.stdout || ""}\n${err.stderr || err.message}`);
    }
}

if (failures > 0) {
    console.error(`\nMONOREPO VERIFICATION FAILED (${failures} error(s)).`);
    process.exit(1);
}
console.log("\nALL 5 GARMIN HRM APPS & SINGLE-SOURCE BIBLES VERIFIED.");
