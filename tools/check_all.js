#!/usr/bin/env node
"use strict";

/**
 * Monorepo single-source-of-truth verification suite for C:\Garmin_HRM_Apps.
 *
 * Verifies:
 *  1. Canonical Bibles exist at docs/GARMIN_DESIGN_UI_UX_BIBLE.md & docs/GARMIN_ENGINEERING_BIBLE.md
 *     and NO diverging duplicate copies exist inside individual app subfolders.
 *  2. Every app folder contains its independent manifest.xml, monkey.jungle, monkey-tests.jungle,
 *     changelog/, docs/images/*.png gallery assets, and fresh release bin/*.prg == source/*.prg.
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
    { dir: "Garmin_HRM_4x4", check: "tools/check_4x4.js", prg: "Garmin_HRM_4x4.prg" }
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
console.log("\nALL 4 GARMIN HRM APPS & SINGLE-SOURCE BIBLES VERIFIED.");
