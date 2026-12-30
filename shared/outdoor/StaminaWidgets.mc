import Toybox.Graphics;
import Toybox.Lang;

// Canonical shared outdoor physiological widgets & color semantics (Walk/Hike, 4x4, Cycling).
// Keeps 12-segment shift-light stamina bars, 2-layer RPG durability bars, 4-state wall-detector
// banners, and personal 5-zone HR accents synchronized across all outdoor HRM WatchApps.
module StaminaWidgets {
    // High-contrast personal 5-Zone HR palette for FR965 AMOLED black
    const Z0 = 0x8A94A6;   // Below Zone 1
    const Z1 = 0xA6B4CC;   // Zone 1: Warm Up
    const Z2 = 0x2D96FF;   // Zone 2: Easy / Endurance
    const Z3 = 0x19E68C;   // Zone 3: Aerobic / Tempo
    const Z4 = 0xFF9422;   // Zone 4: Threshold
    const Z5 = 0xFF384C;   // Zone 5: Maximum

    function zoneColor(zone as Number) as Number {
        if (zone <= 0) { return Z0; }
        if (zone == 1) { return Z1; }
        if (zone == 2) { return Z2; }
        if (zone == 3) { return Z3; }
        if (zone == 4) { return Z4; }
        return Z5;
    }

    function staminaColor(stamPct as Number, okCol as Number, warnCol as Number, redCol as Number) as Number {
        if (stamPct >= 55) { return okCol; }
        if (stamPct >= 22) { return warnCol; }
        return redCol;
    }

    function strainColor(strPct as Number, okCol as Number, warnCol as Number, redCol as Number) as Number {
        if (strPct < 45) { return okCol; }
        if (strPct < 82) { return warnCol; }
        return redCol;
    }

    function dfaColor(a1 as Float, okCol as Number, warnCol as Number, redCol as Number) as Number {
        if (a1 >= 0.75f) { return okCol; }
        if (a1 >= 0.50f) { return warnCol; }
        return redCol;
    }

    function brColor(br as Number, okCol as Number, warnCol as Number, redCol as Number) as Number {
        if (br <= 28) { return okCol; }
        if (br <= 39) { return warnCol; }
        return redCol;
    }

    // Unified 4-State Cardiopulmonary Wall Detector banner copy.
    function staminaBannerText(
        strapOk as Boolean,
        stState as Number,
        stamPct as Number?,
        warmupBeats as Number,
        surgeLabel as String
    ) as String {
        if (!strapOk) {
            return "STRAP REQUIRED";
        }
        if (stState == DfaStaminaEngine.STAM_WALL) {
            return "REDLINE · WALL";
        }
        if (stState == DfaStaminaEngine.STAM_DRIFT) {
            return "TEMPO · HEAVY";
        }
        if (stState == DfaStaminaEngine.STAM_SURGE) {
            return surgeLabel;
        }
        if (stState == DfaStaminaEngine.STAM_CRUISE && stamPct != null) {
            return "ALL-DAY CRUISE";
        }
        if (stState == DfaStaminaEngine.STAM_NOISY) {
            return "SIGNAL NOISY";
        }
        var synced = CoreFmt.clampInt(warmupBeats, 0, DfaStaminaEngine.DFA_MIN_BEATS);
        return "SYNC R-R · " + synced.format("%d") + "/" + DfaStaminaEngine.DFA_MIN_BEATS.format("%d");
    }

    function staminaBannerColor(
        strapOk as Boolean,
        stState as Number,
        stamPct as Number?,
        okCol as Number,
        warnCol as Number,
        driftCol as Number,
        redCol as Number,
        syncCol as Number
    ) as Number {
        if (!strapOk) {
            return redCol;
        }
        if (stState == DfaStaminaEngine.STAM_WALL) {
            return redCol;
        }
        if (stState == DfaStaminaEngine.STAM_DRIFT) {
            return driftCol;
        }
        if (stState == DfaStaminaEngine.STAM_SURGE || stState == DfaStaminaEngine.STAM_NOISY) {
            return warnCol;
        }
        if (stState == DfaStaminaEngine.STAM_CRUISE && stamPct != null) {
            return okCol;
        }
        return syncCol;
    }

    // 12-Segment Video-Game Stamina / Shift-Light Armor Bar (333px wide: 12 x 25px + 11 x 3px gap)
    // with crisp VT2 (~25% left redline gate) and VT1 (~58% aerobic gate) calibration ticks.
    function drawSegmentedStaminaBar(
        dc as Graphics.Dc,
        x0 as Number,
        y0 as Number,
        stamPct as Number?,
        warmupBeats as Number,
        okCol as Number,
        warnCol as Number,
        redCol as Number,
        trackBgCol as Number,
        trackBorderCol as Number,
        inkCol as Number
    ) as Void {
        var segCount = 12;
        var segW = 25;
        var segH = 22;
        var gap = 3;

        var litCount = 0;
        var fillCol = 0x1A5E82;
        if (stamPct != null) {
            var sv = stamPct as Number;
            fillCol = staminaColor(sv, okCol, warnCol, redCol);
            if (sv <= 0) {
                litCount = 0;
            } else {
                litCount = CoreFmt.clampInt(((sv * segCount + 50) / 100).toNumber(), 1, segCount);
            }
        } else if (warmupBeats > 0) {
            litCount = CoreFmt.clampInt(((warmupBeats * segCount) / DfaStaminaEngine.DFA_MIN_BEATS).toNumber(), 0, segCount);
        }

        for (var i = 0; i < segCount; i++) {
            var bx = x0 + i * (segW + gap);
            if (i < litCount) {
                dc.setColor(fillCol, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(bx, y0, segW, segH, 5);
            } else {
                dc.setColor(trackBgCol, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(bx, y0, segW, segH, 5);
                dc.setPenWidth(1);
                dc.setColor(trackBorderCol, Graphics.COLOR_TRANSPARENT);
                dc.drawRoundedRectangle(bx, y0, segW, segH, 5);
            }
        }

        var vt2X = x0 + 3 * (segW + gap) - 2;
        var vt1X = x0 + 7 * (segW + gap) - 2;
        dc.setPenWidth(2);
        dc.setColor(redCol, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(vt2X, y0 - 4, vt2X, y0 + segH + 4);
        dc.setColor(inkCol, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(vt1X, y0 - 4, vt1X, y0 + segH + 4);
        dc.setPenWidth(1);
    }

    // Continuous 2-Layer RPG Stamina Tank (Current Stamina + Right-End Hatched Durability Ceiling Cap).
    function drawTwoLayerStaminaBar(
        dc as Graphics.Dc,
        x0 as Number,
        y0 as Number,
        barW as Number,
        barH as Number,
        stamPct as Number?,
        capPct as Number,
        warmupBeats as Number,
        okCol as Number,
        warnCol as Number,
        redCol as Number,
        hatchCol as Number
    ) as Void {
        HudPrimitives.drawPill(dc, x0, y0, barW, barH, 8, 0x0E1622, 0x2B3B52, 2);

        var innerX = x0 + 3;
        var innerY = y0 + 3;
        var innerW = barW - 6;
        var innerH = barH - 6;

        // Subtle interior 25% / 50% / 75% quarter reference notches
        dc.setColor(0x223044, Graphics.COLOR_TRANSPARENT);
        for (var q = 1; q <= 3; q++) {
            var qx = innerX + ((innerW * q) / 4).toNumber();
            dc.drawLine(qx, innerY + 2, qx, innerY + innerH - 2);
        }

        // Exact proportional Durability-Locked right cap zone (capPct%..100%)
        var capPx = innerW;
        if (capPct < 100) {
            capPx = CoreFmt.round((capPct.toFloat() / 100.0f) * innerW.toFloat());
            if (capPx < 16) { capPx = 16; }
            if (capPx > innerW - 14) { capPx = innerW - 14; }
            var lockX = innerX + capPx + 2;
            var lockW = (innerX + innerW) - lockX;
            if (lockW > 4) {
                dc.setColor(0x4A121C, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(lockX, innerY, lockW, innerH, 5);
                dc.setPenWidth(2);
                dc.setColor(hatchCol, Graphics.COLOR_TRANSPARENT);
                for (var hx = lockX + 4; hx < lockX + lockW - 2; hx += 10) {
                    var xEnd = hx + 7;
                    if (xEnd > lockX + lockW - 2) { xEnd = lockX + lockW - 2; }
                    dc.drawLine(hx, innerY + innerH - 2, xEnd, innerY + 2);
                }
                dc.setPenWidth(3);
                dc.drawLine(innerX + capPx, y0 - 3, innerX + capPx, y0 + barH + 3);
                dc.setPenWidth(1);
            }
        }

        // Exact proportional current Stamina fill (or dim warmup charge)
        var fillW = 0;
        var fillCol = 0x1D334A;
        if (stamPct != null) {
            var sv = stamPct as Number;
            fillCol = staminaColor(sv, okCol, warnCol, redCol);
            if (sv > 0) {
                fillW = CoreFmt.round((sv.toFloat() / 100.0f) * innerW.toFloat());
                if (fillW < 8) { fillW = 8; }
                if (fillW > capPx - 2) { fillW = capPx - 2; }
            }
        } else if (warmupBeats > 0) {
            var wb = (warmupBeats >= DfaStaminaEngine.DFA_MIN_BEATS) ? (DfaStaminaEngine.DFA_MIN_BEATS - 1) : warmupBeats;
            fillW = CoreFmt.round((wb.toFloat() / DfaStaminaEngine.DFA_MIN_BEATS.toFloat()) * innerW.toFloat());
            if (fillW > capPx - 2) { fillW = capPx - 2; }
        }
        if (fillW > 0) {
            dc.setColor(fillCol, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(innerX, innerY, fillW, innerH, 5);
        }
    }
}
