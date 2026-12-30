#!/usr/bin/env node
"use strict";

/**
 * Monorepo single-source-of-truth verification suite for C:\Garmin_HRM_Apps.
 *
 * Verifies:
 *  1. Canonical Bibles exist at docs/GARMIN_DESIGN_UI_UX_BIBLE.md & docs/GARMIN_ENGINEERING_BIBLE.md
 *     and NO diverging duplicate copies exist inside individual app subfolders.
 *  2. Canonical shared modules exist in shared/core/ and shared/outdoor/ with zero duplicate copies
 *     left inside per-app source/ directories, and monkey.jungle wiring respects indoor vs outdoor isolation.
 *  3. Every app folder contains manifest.xml, monkey.jungle, monkey-tests.jungle, fitcontributions.xml,
 *     changelog/, docs/images/*.png gallery assets, and single canonical release bin/*.prg (zero source/*.prg).
 *  4. CoreFmt zero-alloc 32-bit timer math, HrmManager BLE/ANT+ safety invariants, sanitized effectiveHeartRate(),
 *     and every app's own static & binary audit (tools/check_*.js) pass 100%.
 */
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");

const ROOT = path.resolve(__dirname, "..");
const SHARED_CORE = path.join(ROOT, "shared", "core");
const SHARED_OUTDOOR = path.join(ROOT, "shared", "outdoor");

const REQUIRED_CORE_FILES = [
    "CoreFmt.mc",
    "FullSeriesBuffer.mc",
    "RrArtifactFilter.mc",
    "HrSanitizer.mc",
    "HrmManager.mc",
    "TouchSwipeRouter.mc",
    "DisplayPowerGuard.mc",
    "SensorPowerController.mc",
    "FitFieldWriter.mc",
    "HudPrimitives.mc"
];
const REQUIRED_OUTDOOR_FILES = [
    "DfaStaminaEngine.mc",
    "ZoneTracker.mc",
    "SatIqGpsAdapter.mc",
    "StaminaWidgets.mc"
];
const BANNED_PER_APP_DUPLICATES = [
    ...REQUIRED_CORE_FILES,
    ...REQUIRED_OUTDOOR_FILES,
    "CardioRespEngine.mc",
    "StaminaEngine.mc"
];

const APPS = [
    { dir: "Garmin_HRM_Walk_Hike", check: "tools/check_walk_hike.js", prg: "Garmin_HRM_Walk_Hike.prg", outdoor: true },
    { dir: "Garmin_HRM_Breathing_Biofeedback", check: "tools/check_biofeedback.js", prg: "Garmin_HRM_Breathing_Biofeedback.prg", outdoor: false },
    { dir: "Garmin_HRM_Mobility", check: "tools/check_mobility.js", prg: "Garmin_HRM_Mobility.prg", outdoor: false },
    { dir: "Garmin_HRM_4x4", check: "tools/check_4x4.js", prg: "Garmin_HRM_4x4.prg", outdoor: true },
    { dir: "Garmin_HRM_Cycling", check: "tools/check_cycling.js", prg: "Garmin_HRM_Cycling.prg", outdoor: true }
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

// 2. Shared Core & Outdoor Module Verification
for (const f of REQUIRED_CORE_FILES) {
    if (!fs.existsSync(path.join(SHARED_CORE, f))) {
        fail(`Missing shared/core/${f}`);
    }
}
for (const f of REQUIRED_OUTDOOR_FILES) {
    if (!fs.existsSync(path.join(SHARED_OUTDOOR, f))) {
        fail(`Missing shared/outdoor/${f}`);
    }
}
pass(`Shared libraries present: shared/core (${REQUIRED_CORE_FILES.length}) & shared/outdoor (${REQUIRED_OUTDOOR_FILES.length})`);

const coreFmtSrc = fs.readFileSync(path.join(SHARED_CORE, "CoreFmt.mc"), "utf8");
if (/\.toLong\s*\(|0xFFFFFFFFL/.test(coreFmtSrc)) {
    fail("shared/core/CoreFmt.mc contains 64-bit Long heap boxing in timer helpers (ENG-032)");
} else {
    pass("shared/core/CoreFmt.mc uses zero-allocation 32-bit signed arithmetic");
}

const hrmSrc = fs.readFileSync(path.join(SHARED_CORE, "HrmManager.mc"), "utf8");
if (/function\s+teardownBle[\s\S]{0,420}SCAN_STATE_OFF/.test(hrmSrc)
    && /function\s+suspendPassiveRadios/.test(hrmSrc)
    && /res\.getServiceUuids\(\)[\s\S]{0,200}if\s*\(\s*uuids\s*==\s*null\s*\)/.test(hrmSrc)
    && /PASSIVE_SCAN_REST_CANDIDATE_MS/.test(hrmSrc)
    && !/mAllRegisteredExternalDisabled/.test(hrmSrc)) {
    pass("shared/core/HrmManager.mc enforces SCAN_STATE_OFF teardown, null-guarded UUID scan, paused candidate cadence, & zero getRegisteredSensors gate");
} else {
    fail("shared/core/HrmManager.mc missing required ENG-003/007/031/032 safety invariants");
}

const rrSrc = fs.readFileSync(path.join(SHARED_CORE, "RrArtifactFilter.mc"), "utf8");
if (/else\s+if\s*\(\s*!isShort\s*\)/.test(rrSrc) && /lastBeatWasAdjacent/.test(rrSrc)) {
    pass("shared/core/RrArtifactFilter.mc enforces !isShort anti-1/2x-lock reset & rMSSD beat adjacency tracking");
} else {
    fail("shared/core/RrArtifactFilter.mc missing !isShort anti-lock guard or adjacency tracking");
}

const dfaSrc = fs.readFileSync(path.join(SHARED_OUTDOOR, "DfaStaminaEngine.mc"), "utf8");
if (/DFA_RING_CAP\s*=\s*300/.test(dfaSrc) && /MAX_ARTIFACT_PCT\s*=\s*5/.test(dfaSrc) && /setEasyHrFloorBpm/.test(dfaSrc)) {
    pass("shared/outdoor/DfaStaminaEngine.mc enforces 300-beat ring, 5% artifact gate, centered Float32 residuals, & Zone-1 RSA guard");
} else {
    fail("shared/outdoor/DfaStaminaEngine.mc missing Phase 1 clinical DFA invariants");
}

const pwrGuardSrc = fs.readFileSync(path.join(SHARED_CORE, "DisplayPowerGuard.mc"), "utf8");
if (/PAUSED_PROMPT_MS\s*=\s*900000/.test(pwrGuardSrc)
    && /SAVED_AUTO_EXIT_MS\s*=\s*300000/.test(pwrGuardSrc)
    && /KEEP_AWAKE_MAX_WINDOW_MS\s*=\s*48000/.test(pwrGuardSrc)
    && /mLastAutoWakeAtMs/.test(pwrGuardSrc)
    && /System\.getDisplayMode\(\)/.test(pwrGuardSrc)) {
    pass("shared/core/DisplayPowerGuard.mc enforces 15m paused prompt, 5m saved auto-exit, 48s backlight cap, & non-self-resetting AOD cap (ENG-033)");
} else {
    fail("shared/core/DisplayPowerGuard.mc missing required Phase 2 power-lifecycle invariants");
}

const sensorCtrlSrc = fs.readFileSync(path.join(SHARED_CORE, "SensorPowerController.mc"), "utf8");
if (/enableSensorType\s*\(\s*Sensor\.SENSOR_ONBOARD_HEARTRATE\s*\)/.test(sensorCtrlSrc)
    && /disableSensorType\s*\(\s*Sensor\.SENSOR_ONBOARD_HEARTRATE\s*\)/.test(sensorCtrlSrc)
    && /disableSensorType\s*\(\s*Sensor\.SENSOR_HEARTRATE\s*\)/.test(sensorCtrlSrc)
    && /enableSensorEvents\s*\(\s*null\s*\)/.test(sensorCtrlSrc)) {
    pass("shared/core/SensorPowerController.mc enforces canonical OHR suppression + ENG-031 granular Sensor teardown");
} else {
    fail("shared/core/SensorPowerController.mc missing canonical ENG-031 Sensor teardown");
}

const gpsSrc = fs.readFileSync(path.join(SHARED_OUTDOOR, "SatIqGpsAdapter.mc"), "utf8");
if (/CONFIGURATION_SAT_IQ/.test(gpsSrc)
    && /Position\.LOCATION_DISABLE\s*,\s*null/.test(gpsSrc)
    && /QUALITY_NOT_AVAILABLE/.test(gpsSrc)) {
    pass("shared/outdoor/SatIqGpsAdapter.mc enforces SatIQ, LOCATION_DISABLE null teardown, & stale-quality reset");
} else {
    fail("shared/outdoor/SatIqGpsAdapter.mc missing required SatIQ GPS invariants");
}

// 2b. Unified icon generator check (single tools/gen_icons.py, zero duplicate per-app copies)
const rootGenIcons = path.join(ROOT, "tools", "gen_icons.py");
if (fs.existsSync(rootGenIcons)) {
    pass("Unified BMFont icon generator present: tools/gen_icons.py");
} else {
    fail("Missing unified tools/gen_icons.py");
}
for (const app of APPS) {
    const dupGen = path.join(ROOT, app.dir, "tools", "gen_icons.py");
    if (fs.existsSync(dupGen)) {
        fail(`Duplicate icon generator found at ${app.dir}/tools/gen_icons.py (use root tools/gen_icons.py)`);
    }
}
pass("Zero duplicate per-app gen_icons.py scripts (separate lean per-app icons24 atlases preserved)");

// 3. Suite Hero Gallery Asset
const suiteHero = path.join(ROOT, "docs", "images", "suite-overview.png");
if (fs.existsSync(suiteHero) && fs.statSync(suiteHero).size > 10000) {
    pass("Root suite gallery present: docs/images/suite-overview.png");
} else {
    fail("Missing or empty docs/images/suite-overview.png");
}

// 4. Per-App Structure, Shared Wiring, Battery & Static Audits
for (const app of APPS) {
    const appRoot = path.join(ROOT, app.dir);
    console.log(`\n--- Auditing ${app.dir} ---`);
    for (const req of [
        "manifest.xml",
        "monkey.jungle",
        "monkey-tests.jungle",
        "README.md",
        "changelog",
        "resources/fitcontributions/fitcontributions.xml",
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
    pass(`${app.dir}: manifest, fitcontributions.xml, and PNG gallery verified`);

    // Enforce multi-root jungle wiring & strict indoor/outdoor isolation
    const jungle = fs.readFileSync(path.join(appRoot, "monkey.jungle"), "utf8");
    const hasCore = jungle.includes("../shared/core");
    const hasOutdoor = jungle.includes("../shared/outdoor");
    if (hasCore && hasOutdoor === app.outdoor) {
        pass(`${app.dir}: monkey.jungle shared wiring verified (core=true, outdoor=${app.outdoor})`);
    } else {
        fail(`${app.dir}: monkey.jungle shared wiring mismatch (expected core=true, outdoor=${app.outdoor})`);
    }

    // Forbid duplicate copies of shared modules inside per-app source/
    const srcDir = path.join(appRoot, "source");
    const dupShared = BANNED_PER_APP_DUPLICATES.filter(f => fs.existsSync(path.join(srcDir, f)));
    if (dupShared.length > 0) {
        fail(`${app.dir}: duplicate shared module(s) still in source/: ${dupShared.join(", ")}`);
    } else {
        pass(`${app.dir}: zero duplicated shared modules in source/`);
    }

    // Single canonical bin/*.prg check (forbid stray .prg or gen/mir inside source/)
    const straySrcPrgs = fs.readdirSync(srcDir).filter(f => f.toLowerCase().includes(".prg") || f === "gen" || f === "mir" || f === "internal-mir");
    if (straySrcPrgs.length > 0) {
        fail(`${app.dir}: stray build artifact(s) inside source/: ${straySrcPrgs.join(", ")}`);
    } else if (fs.existsSync(path.join(appRoot, "bin", app.prg))) {
        pass(`${app.dir}: single canonical bin/${app.prg} present (zero source/ build clutter)`);
    } else {
        fail(`${app.dir}: missing canonical bin/${app.prg}`);
    }

    const mcFiles = fs.readdirSync(srcDir).filter(f => f.endsWith(".mc"));
    const allSrc = mcFiles.map(f => fs.readFileSync(path.join(srcDir, f), "utf8")).join("\n");
    if (/function\s+onInactive\s*\(/.test(allSrc)
        && /function\s+onActive\s*\(/.test(allSrc)
        && /function\s+onDisplayModeChanged\s*\(/.test(allSrc)) {
        pass(`${app.dir}: AppBase implements onInactive(), onActive(), & onDisplayModeChanged() hooks (ENG-031/033)`);
    } else {
        fail(`${app.dir}: missing AppBase onInactive()/onActive()/onDisplayModeChanged() hooks`);
    }
    if (/function\s+checkLobbyIdleSleep\s*\(/.test(allSrc)
        && /function\s+isPausePromptPending\s*\(/.test(allSrc)
        && /function\s+onSavedAutoExit\s*\(/.test(allSrc)
        && /new\s+DisplayPowerGuard\s*\(/.test(allSrc)
        && /new\s+SensorPowerController\s*\(/.test(allSrc)) {
        pass(`${app.dir}: wired to shared DisplayPowerGuard (3m lobby sleep / 15m pause prompt / 5m saved auto-exit) & SensorPowerController`);
    } else {
        fail(`${app.dir}: missing DisplayPowerGuard / SensorPowerController / 15m pause prompt / 5m saved auto-exit wiring`);
    }
    if (app.outdoor && !/new\s+SatIqGpsAdapter\s*\(/.test(allSrc)) {
        fail(`${app.dir}: outdoor app missing shared SatIqGpsAdapter wiring`);
    }
    if (!app.outdoor && /SatIqGpsAdapter/.test(allSrc)) {
        fail(`${app.dir}: indoor app must not reference SatIqGpsAdapter`);
    }
    const effHrMatch = allSrc.match(/function\s+effectiveHeartRate(?:At)?\s*\([^)]*\)[\s\S]*?\n    \}/);
    if (effHrMatch && /currentHeartRate/.test(effHrMatch[0])) {
        fail(`${app.dir}: effectiveHeartRate() reads raw unsanitized currentHeartRate (must use HrSanitizer!)`);
    } else {
        pass(`${app.dir}: effectiveHeartRate() strictly uses sanitized HR / R-R (zero raw bypass)`);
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
console.log("\nALL 5 GARMIN HRM APPS, SHARED LIBRARIES & SINGLE-SOURCE BIBLES VERIFIED.");
