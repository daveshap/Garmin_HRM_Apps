import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Position;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

// 454x454 AMOLED high-legibility avionics-style renderer for Forerunner 965:
//   - Lobby: Pre-start HRM 600 lock gate (tappable reconnect), WALK/HIKE toggle, GPS fix, START
//   - Shared Active Header (Pages 1-6): 6 page dots + independent [ STRAP ] and [ GPS ] status tiles
//     (solid red master-warning STRAP tile on drop so it is unmistakable at a 0.2s glance)
//   - Page 1 (HR & Trend): Massive BPM + bold Z1-Z5 badge (explicit crimson WRIST degraded state on drop)
//     + live whole-activity AVG HR readout + true-range full-activity HR curve
//   - Page 2 (Progress): Massive Total Distance + big Active Timer & Activity Steps
//   - Page 3 (Zone Minutes): Full-span thick Z5..Z1 progress bars + bold cumulative MM:SS / XhYYm times
//   - Page 4 (Altitude): Shaded full-activity terrain profile with large integrated live altitude bug
//     + giant Ascent & Descent readouts (strict single-source deduplication)
//   - Page 5 (Vector — Heading & Pace): Open HUD sliding compass tape + big Cardinal/Degrees + massive Pace
//   - Page 6 (Clock & Sunset): Bold Day/Date + optically centered massive Clock + giant Sunset/Sunrise countdown
//   - Page 7 (Respiration, HRV & Calories): Native Firstbeat Breathing Rate + Steps/Breath + Beat-to-Beat HRV & Calories
//   - Page 8 (Hill & Effort Impact — Walk & Hike): Kinematic Grade % & Vertical Speed + Measured-Flat HR / BR / HRV deltas
class WalkHikeView extends WatchUi.View {
    private const CX = 227;

    private var mSession as WorkoutSession;

    // Oversized FR965 RobotoCondensedBold / Regular vector font table (0.815x cell-height ratio)
    private var fB134 as Graphics.FontType = Graphics.FONT_NUMBER_THAI_HOT;
    private var fB112 as Graphics.FontType = Graphics.FONT_NUMBER_THAI_HOT;
    private var fB96  as Graphics.FontType = Graphics.FONT_NUMBER_HOT;
    private var fB76  as Graphics.FontType = Graphics.FONT_NUMBER_MEDIUM;
    private var fB56  as Graphics.FontType = Graphics.FONT_NUMBER_MILD;
    private var fB44  as Graphics.FontType = Graphics.FONT_LARGE;
    private var fB38  as Graphics.FontType = Graphics.FONT_LARGE;
    private var fB28  as Graphics.FontType = Graphics.FONT_MEDIUM;
    private var fB24  as Graphics.FontType = Graphics.FONT_SMALL;
    private var fR23  as Graphics.FontType = Graphics.FONT_SMALL;
    private var fIcons as WatchUi.FontResource?;

    public function initialize(session as WorkoutSession) {
        View.initialize();
        mSession = session;
    }

    private function loadBoldFont(size as Number, fallback as Graphics.FontDefinition) as Graphics.FontType {
        if (Graphics has :getVectorFont) {
            var vf = Graphics.getVectorFont({
                :face => ["RobotoCondensedBold", "RobotoCondensedRegular", "RobotoRegular"],
                :size => size
            });
            if (vf != null) {
                return vf;
            }
        }
        return fallback;
    }

    private function loadRegFont(size as Number, fallback as Graphics.FontDefinition) as Graphics.FontType {
        if (Graphics has :getVectorFont) {
            var vf = Graphics.getVectorFont({
                :face => ["RobotoCondensedRegular", "RobotoRegular"],
                :size => size
            });
            if (vf != null) {
                return vf;
            }
        }
        return fallback;
    }

    public function onLayout(dc as Graphics.Dc) as Void {
        fB134 = loadBoldFont(134, Graphics.FONT_NUMBER_THAI_HOT);
        fB112 = loadBoldFont(112, Graphics.FONT_NUMBER_THAI_HOT);
        fB96  = loadBoldFont(96,  Graphics.FONT_NUMBER_HOT);
        fB76  = loadBoldFont(76,  Graphics.FONT_NUMBER_MEDIUM);
        fB56  = loadBoldFont(56,  Graphics.FONT_NUMBER_MILD);
        fB44  = loadBoldFont(44,  Graphics.FONT_LARGE);
        fB38  = loadBoldFont(38,  Graphics.FONT_LARGE);
        fB28  = loadBoldFont(28,  Graphics.FONT_MEDIUM);
        fB24  = loadBoldFont(24,  Graphics.FONT_SMALL);
        fR23  = loadRegFont(23,   Graphics.FONT_SMALL);
        fIcons = WatchUi.loadResource(Rez.Fonts.F_icons24) as WatchUi.FontResource;
    }

    public function onUpdate(dc as Graphics.Dc) as Void {
        var dispMode = mSession.displayMode();

        if (dispMode == WorkoutSession.DISPLAY_OFF) {
            if (dc has :setAntiAlias) {
                dc.setAntiAlias(false);
            }
            dc.setColor(Pal.BG, Pal.BG);
            dc.clear();
            return;
        }

        var settings = System.getDeviceSettings();
        var isMetricDist = (settings.distanceUnits == System.UNIT_METRIC);
        var isMetricElev = (settings.elevationUnits == System.UNIT_METRIC);
        var is24Hour = settings.is24Hour;
        var phase = mSession.phase();

        if (dispMode == WorkoutSession.DISPLAY_LOW_POWER) {
            if (dc has :setAntiAlias) {
                dc.setAntiAlias(false);
            }
            dc.setColor(Pal.BG, Pal.BG);
            dc.clear();
            drawLowPowerAod(dc, phase, isMetricDist, is24Hour);
            return;
        }

        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
        dc.setColor(Pal.BG, Pal.BG);
        dc.clear();

        var nowMs = System.getTimer();
        if (phase == WorkoutSession.PHASE_LOBBY) {
            drawLobby(dc, nowMs, is24Hour);
            return;
        }
        if (phase == WorkoutSession.PHASE_SAVED) {
            drawSavedSummary(dc, isMetricDist, isMetricElev);
            return;
        }

        // Active or Paused 6-page big-readout workout views
        drawPersistentStatusHeader(dc, nowMs);

        var page = mSession.page();
        if (page == WorkoutSession.PAGE_HR_TREND) {
            drawPageHrAndTrend(dc);
        } else if (page == WorkoutSession.PAGE_PROGRESS) {
            drawPageProgress(dc, isMetricDist);
        } else if (page == WorkoutSession.PAGE_ZONES) {
            drawPageZones(dc);
        } else if (page == WorkoutSession.PAGE_STAMINA) {
            drawPageStamina(dc);
        } else if (page == WorkoutSession.PAGE_CLIMB_STRAIN) {
            drawPageClimbAndStrain(dc, isMetricElev);
        } else if (page == WorkoutSession.PAGE_VECTOR) {
            drawPageVector(dc, isMetricDist);
        } else {
            drawPageClockAndSunset(dc, is24Hour);
        }

        if (mSession.isLapBannerActive()) {
            drawLapOverlayPill(dc);
        } else if (phase == WorkoutSession.PHASE_PAUSED) {
            drawPausedFooterPill(dc);
        }
    }

    // Ultra-sparse (<3% lit pixels, zero filled pills, zero 180-point charts, zero anti-aliasing)
    // AMOLED Always-On Display renderer with 1-minute 4-point subpixel burn-in orbit.
    private function drawLowPowerAod(
        dc as Graphics.Dc,
        phase as Number,
        isMetricDist as Boolean,
        is24Hour as Boolean
    ) as Void {
        var mins = localClockMins();
        var orbit = mins % 4;
        var ox = (orbit == 0 || orbit == 3) ? -3 : 3;
        var oy = (orbit < 2) ? -3 : 3;
        var cx = CX + ox;
        var clkStr = Fmt.clock(mins, is24Hour);

        if (phase == WorkoutSession.PHASE_LOBBY) {
            var sleeping = mSession.isLobbySleeping();
            var locked = mSession.hrm.isConnected();
            dc.setColor(sleeping ? 0x5B8CC4 : (locked ? 0x12A862 : 0xB88220), Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 134 + oy, fB24,
                sleeping ? "SLEEPING" : (locked ? "STRAP READY" : "HRM SEARCH"),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            dc.setColor(0x9E9A92, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 224 + oy, fB76,
                Fmt.clockMain(mins, is24Hour),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            dc.setColor(0x6E7685, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 314 + oy, fB24,
                sleeping ? "TAP TO WAKE" : (mSession.modeName() + " · READY"),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            return;
        }

        if (phase == WorkoutSession.PHASE_SAVED) {
            var sum = mSession.savedSummary();
            var rawDist = sum[:distM] as Float?;
            var distTxt = (rawDist != null && (rawDist as Float) >= 0.0f)
                ? (Fmt.distance(rawDist, isMetricDist) + (isMetricDist ? " KM" : " MI"))
                : "--";
            var timerMs = sum[:timerMs] as Number;

            dc.setColor(0x12A862, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 138 + oy, fB24,
                mSession.modeName() + " SAVED",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            dc.setColor(0x9E9A92, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, 224 + oy, fB76, distTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(0x6E7685, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 312 + oy, fB28,
                Fmt.timerHMS(timerMs),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            return;
        }

        // Active or Paused Workout Low-Power Wrist-Down HUD
        var strapOk = mSession.hrm.isConnected();
        if (phase == WorkoutSession.PHASE_PAUSED) {
            dc.setColor(0xC88E24, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 122 + oy, fB28,
                "PAUSED  ·  " + clkStr,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
        } else if (strapOk) {
            dc.setColor(0x12A862, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 124 + oy, fB24,
                "STRAP  ·  " + clkStr,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
        } else {
            var hasFallbackHr = (mSession.effectiveHeartRate() != null && (mSession.effectiveHeartRate() as Number) > 0);
            dc.setColor(0xE03246, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                cx, 122 + oy, fB28,
                hasFallbackHr ? "NO HRM  ·  WRIST" : "NO HRM STRAP",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
        }

        var effHr = mSession.effectiveHeartRate();
        var hrTxt = (effHr != null && (effHr as Number) > 0) ? (effHr as Number).format("%d") : "--";
        var hrCol = 0x9E9A92;
        if (effHr != null && (effHr as Number) > 0 && strapOk) {
            var zIdx = mSession.zones.zoneForBpm(effHr);
            var baseCol = (zIdx >= 0) ? Pal.zoneColor(zIdx) : Pal.INK;
            hrCol = Pal.lerp(0x000000, baseCol, 0.68f);
        }
        dc.setColor(hrCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 218 + oy, fB112, hrTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var ai = mSession.activityInfo();
        var curTimerMs = (ai != null && ai.timerTime != null && (ai.timerTime as Number) > 0)
            ? (ai.timerTime as Number)
            : (mSession.activeSeconds() * 1000);
        var curDistM = mSession.liveDistanceMeters();
        var hasDist = (curDistM != null && (curDistM as Float) >= 0.0f);
        var progStr = Fmt.timerHMS(curTimerMs);
        if (hasDist) {
            progStr = progStr + "  ·  " + Fmt.distance(curDistM, isMetricDist) + (isMetricDist ? " KM" : " MI");
        }
        dc.setColor(0x7C8494, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 318 + oy, fB28, progStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Helpers

    private function drawIcon(dc as Graphics.Dc, x as Number, yCenter as Number, glyph as String, color as Number) as Void {
        if (fIcons == null) {
            return;
        }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            x, yCenter, fIcons as WatchUi.FontResource, glyph,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    private function drawPill(
        dc as Graphics.Dc,
        x as Number, y as Number, w as Number, h as Number, r as Number,
        fillCol as Number, borderCol as Number, borderW as Number
    ) as Void {
        dc.setColor(fillCol, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x, y, w, h, r);
        if (borderW > 0) {
            dc.setPenWidth(borderW);
            dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
            dc.drawRoundedRectangle(x, y, w, h, r);
            dc.setPenWidth(1);
        }
    }

    private function drawHDivider(dc as Graphics.Dc, y as Number, halfSpan as Number) as Void {
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX - halfSpan, y, CX + halfSpan, y);
        dc.setPenWidth(1);
    }

    private function localClockMins() as Number {
        var ct = System.getClockTime();
        return ct.hour * 60 + ct.min;
    }

    // Picks largest bold font from [fB76, fB56, fB44] that fits strictly within maxPx.
    private function fitSplitFont(dc as Graphics.Dc, text as String, maxPx as Number) as Graphics.FontType {
        if (dc.getTextWidthInPixels(text, fB76) <= maxPx) {
            return fB76;
        }
        if (dc.getTextWidthInPixels(text, fB56) <= maxPx) {
            return fB56;
        }
        return fB44;
    }

    // Picks largest bold font from [fB56, fB44, fB38, fB28] that fits strictly within maxPx.
    private function fitCompactFont(dc as Graphics.Dc, text as String, maxPx as Number) as Graphics.FontType {
        if (dc.getTextWidthInPixels(text, fB56) <= maxPx) {
            return fB56;
        }
        if (dc.getTextWidthInPixels(text, fB44) <= maxPx) {
            return fB44;
        }
        if (dc.getTextWidthInPixels(text, fB38) <= maxPx) {
            return fB38;
        }
        return fB28;
    }

    // Picks largest bold font from [fB44, fB38, fB28] for 3-column horizontal telemetry decks.
    private function fitDeckFont(dc as Graphics.Dc, text as String, maxPx as Number) as Graphics.FontType {
        if (dc.getTextWidthInPixels(text, fB44) <= maxPx) {
            return fB44;
        }
        if (dc.getTextWidthInPixels(text, fB38) <= maxPx) {
            return fB38;
        }
        return fB28;
    }

    // ------------------------------------------------------------------ View 0: Pre-Start Lobby

    private function drawLobby(dc as Graphics.Dc, nowMs as Number, is24Hour as Boolean) as Void {
        var hrm = mSession.hrm;
        var st = hrm.state();
        var pulseOn = Fmt.pulseSecondOn(nowMs);

        // 1. Top Tappable HRM 600 Lock Gate Card (y = 44..154, w = 256, r = 24 -> 14px bezel clearance)
        var cardW = 256;
        var cardH = 110;
        var cardX = CX - (cardW / 2).toNumber();
        var cardY = 44;

        var borderCol = Pal.HRM_SEARCH;
        var bgCol = Pal.HRM_SEARCH_BG;
        var iconGlyph = "C";
        var titleStr = "HRM SEARCHING";
        var subStr = "TAP TO RECONNECT";
        var connectedBpm = null as Number?;

        if (mSession.isLobbySleeping()) {
            borderCol = Pal.SKY;
            bgCol = 0x0A1A2E;
            iconGlyph = "C";
            titleStr = "SLEEPING";
            subStr = "TAP TO WAKE";
        } else if (st == HrmManager.STATE_CONNECTED) {
            borderCol = Pal.HRM_OK;
            bgCol = Pal.HRM_OK_BG;
            titleStr = hrm.displayStrapTitle();
            connectedBpm = hrm.strapBpm();
        } else if (st == HrmManager.STATE_RECONNECTING) {
            borderCol = Pal.HRM_SEARCH;
            bgCol = Pal.HRM_SEARCH_BG;
            iconGlyph = "R";
            var leftS = hrm.reconnectSecondsLeft(nowMs);
            titleStr = "RETRYING " + leftS.format("%d") + "s";
            subStr = "BLE + ANT+ + OS HR";
        } else if (st == HrmManager.STATE_DROPPED) {
            borderCol = pulseOn ? Pal.HRM_DROP : 0xAA1F2E;
            bgCol = Pal.HRM_DROP_BG;
            iconGlyph = "R";
            titleStr = "NO HRM STRAP";
            subStr = "TAP TO RECONNECT";
        }

        drawPill(dc, cardX, cardY, cardW, cardH, 24, bgCol, borderCol, 2);

        if (!mSession.isLobbySleeping() && st == HrmManager.STATE_CONNECTED && connectedBpm != null) {
            var tW = dc.getTextWidthInPixels(titleStr, fB24);
            var headX = CX - ((28 + tW) / 2).toNumber();
            drawIcon(dc, headX + 10, cardY + 26, "C", borderCol);
            dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(headX + 28, cardY + 26, fB24, titleStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

            var bpmTxt = connectedBpm.format("%d");
            var bpmW = dc.getTextWidthInPixels(bpmTxt, fB76);
            var unitW = dc.getTextWidthInPixels("BPM", fB28);
            var lockW = bpmW + 8 + unitW;
            var startX = CX - (lockW / 2).toNumber();
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(startX, cardY + 74, fB76, bpmTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(startX + bpmW + 8, cardY + 80, fB28, "BPM", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            drawIcon(dc, CX, cardY + 24, iconGlyph, borderCol);
            dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, cardY + 57, fB28, titleStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, cardY + 87, fR23, subStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // 2. WALK | HIKE Segmented Mode Toggle (y = 168..228, w = 320)
        var togW = 320;
        var togH = 60;
        var togX = CX - (togW / 2).toNumber();
        var togY = 168;
        drawPill(dc, togX, togY, togW, togH, 18, Pal.CARD_BG, Pal.CARD_BORDER, 2);

        var isHike = (mSession.mode() == WorkoutSession.MODE_HIKE);
        var activeHalfX = isHike ? (CX + 2) : (togX + 4);
        var halfW = (togW / 2).toNumber() - 6;
        var modeAccent = isHike ? Pal.SKY : Pal.MINT;
        var modeFill = isHike ? 0x102A45 : 0x0B2D20;
        drawPill(dc, activeHalfX, togY + 4, halfW, togH - 8, 14, modeFill, modeAccent, 2);

        dc.setColor(!isHike ? Pal.MINT : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX - 78, togY + 30, fB38, "WALK", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(isHike ? Pal.SKY : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX + 78, togY + 30, fB38, "HIKE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. GPS Lock + Fallback Wrist Info + Clock/Battery (y = 246..306)
        var gpsQ = mSession.gpsQuality();
        var gpsCol = Pal.CORAL;
        var gpsTxt = "GPS WAIT";
        if (gpsQ >= Position.QUALITY_USABLE) {
            gpsCol = Pal.HRM_OK;
            gpsTxt = "GPS READY";
        } else if (gpsQ == Position.QUALITY_POOR || gpsQ == Position.QUALITY_LAST_KNOWN) {
            gpsCol = Pal.HRM_SEARCH;
            gpsTxt = "GPS 2D";
        }

        if (hrm.isConnected()) {
            var gTxtW = dc.getTextWidthInPixels(gpsTxt, fB28);
            var gx0 = CX - ((28 + gTxtW) / 2).toNumber();
            drawIcon(dc, gx0 + 10, 259, "G", gpsCol);
            dc.setColor(gpsCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(gx0 + 28, 259, fB28, gpsTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            drawIcon(dc, 108, 259, "G", gpsCol);
            dc.setColor(gpsCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(125, 259, fR23, gpsTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

            var sysHr = mSession.systemHeartRate();
            var ohrTxt = (sysHr != null) ? ("WRIST " + sysHr.format("%d")) : "WRIST --";
            drawIcon(dc, 252, 259, "W", Pal.SUBTLE);
            dc.setColor(Pal.DIM, Graphics.COLOR_TRANSPARENT);
            dc.drawText(269, 259, fR23, ohrTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        var batt = Fmt.round(System.getSystemStats().battery);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            CX, 293, fR23,
            Fmt.clock(localClockMins(), is24Hour) + "  ·  WATCH " + batt.format("%d") + "%",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        // 4. Bottom START Action Pill (or Armed Missing-Strap Confirmation Gate, y = 318..390)
        var btnW = 246;
        var btnH = 72;
        var btnX = CX - (btnW / 2).toNumber();
        var btnY = 318;

        if (mSession.isWristOverrideArmed()) {
            drawPill(dc, btnX, btnY, btnW, btnH, 28, 0x361B05, Pal.HRM_SEARCH, 3);
            dc.setColor(Pal.HRM_SEARCH, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, btnY + 23, fB24, "NO HRM STRAP", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, btnY + 49, fB24, "START = WRIST HR", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var ready = hrm.isConnected();
            var sBorder = ready ? modeAccent : Pal.HRM_SEARCH;
            var sFill = ready ? modeFill : 0x261B06;
            drawPill(dc, btnX, btnY, btnW, btnH, 28, sFill, sBorder, 3);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                CX, btnY + 36, fB38,
                "START " + mSession.modeName(),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
        }
    }

    // ------------------------------------------------------------------ Shared Top [ STRAP ] [ GPS ] Tiles

    // Two independent avionics annunciator pills across Pages 1-6 (y = 35..73):
    //   - Left pill (HRM Strap): calm dark-green when locked; SOLID vivid red master-warning tile
    //     on drop (`NO HRM`) or solid amber tile during active retry (`RETRY 14s`).
    //   - Right pill (GPS): independent status (`GPS`, `2D`, or `WAIT`) so signals never mix.
    private function drawPersistentStatusHeader(dc as Graphics.Dc, nowMs as Number) as Void {
        var hrm = mSession.hrm;
        var st = hrm.state();
        var pulseOn = Fmt.pulseSecondOn(nowMs);

        // Dynamic streamlined page indicator dots (4 in Walk, 5 in Hike, 7 if Nav & Sunset enabled)
        var pageTotal = mSession.activePageCount();
        var curPage = mSession.page();
        var midDot = (pageTotal - 1).toFloat() * 0.5f;
        var dotStep = (pageTotal > 6) ? 12.0f : 15.0f;
        for (var p = 0; p < pageTotal; p++) {
            var dx = CX + Fmt.round((p.toFloat() - midDot) * dotStep);
            dc.setColor((p == curPage) ? Pal.INK : 0x3E4656, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(dx, 17, (p == curPage) ? 4 : 3);
        }

        // Symmetrically centered equal-width [ STRAP ] and [ GPS ] tiles around CX = 227:
        // Both pills are 122px wide with a 10px center gap right on CX = 227 (aligning directly
        // with the 12 o'clock bezel tick and vertical page crosshairs, with zero state shift).
        var pillY = 38;
        var pillH = 38;
        var pillR = 19;

        var isNominal = hrm.isConnected();
        var hrmW = 122;
        var gpsW = 122;
        var tileGap = 10;
        var pairW = hrmW + tileGap + gpsW;
        var hrmX = CX - (pairW / 2).toNumber();
        var hrmMidX = hrmX + (hrmW / 2).toNumber();

        if (isNominal) {
            drawPill(dc, hrmX, pillY, hrmW, pillH, pillR, Pal.HRM_OK_BG, Pal.HRM_OK, 2);
            var lblW = dc.getTextWidthInPixels("STRAP", fB24);
            var sx = hrmMidX - ((24 + lblW) / 2).toNumber();
            drawIcon(dc, sx + 9, pillY + 19, "C", Pal.HRM_OK);
            dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(sx + 24, pillY + 19, fB24, "STRAP", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else if (st == HrmManager.STATE_RECONNECTING) {
            var rem = hrm.reconnectSecondsLeft(nowMs);
            var rTxt = "RETRY " + rem.format("%d") + "s";
            drawPill(dc, hrmX, pillY, hrmW, pillH, pillR, Pal.HRM_SEARCH, Pal.HRM_SEARCH, 0);
            dc.setColor(0x05070A, Graphics.COLOR_TRANSPARENT);
            dc.drawText(hrmMidX, pillY + 19, fB24, rTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var warnFill = pulseOn ? 0xFF2A40 : 0xC81629;
            drawPill(dc, hrmX, pillY, hrmW, pillH, pillR, warnFill, 0xFF6B7A, 2);
            var nW = dc.getTextWidthInPixels("NO HRM", fB24);
            var nx = hrmMidX - ((22 + nW) / 2).toNumber();
            drawIcon(dc, nx + 8, pillY + 19, "R", Pal.INK);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(nx + 22, pillY + 19, fB24, "NO HRM", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // Right Equal-Width Independent GPS Annunciator Tile
        var gpsX = hrmX + hrmW + tileGap;
        var gpsMidX = gpsX + (gpsW / 2).toNumber();

        var gpsQ = mSession.gpsQuality();
        var gpsCol = Pal.CORAL;
        var gpsBg = 0x2C100C;
        var gpsTxt = "NO GPS";
        if (gpsQ >= Position.QUALITY_USABLE) {
            gpsCol = Pal.HRM_OK;
            gpsBg = Pal.HRM_OK_BG;
            gpsTxt = "GPS";
        } else if (gpsQ == Position.QUALITY_POOR || gpsQ == Position.QUALITY_LAST_KNOWN) {
            gpsCol = Pal.HRM_SEARCH;
            gpsBg = Pal.HRM_SEARCH_BG;
            gpsTxt = "GPS 2D";
        }

        drawPill(dc, gpsX, pillY, gpsW, pillH, pillR, gpsBg, gpsCol, 2);
        var gW = dc.getTextWidthInPixels(gpsTxt, fB24);
        var gx = gpsMidX - ((22 + gW) / 2).toNumber();
        drawIcon(dc, gx + 8, pillY + 19, "G", gpsCol);
        dc.setColor(gpsCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(gx + 22, pillY + 19, fB24, gpsTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Page 1: Giant HR/Zone + Full Trend

    private function drawPageHrAndTrend(dc as Graphics.Dc) as Void {
        var hr = mSession.effectiveHeartRate();
        var maxHr = mSession.maxHeartRateValue();
        var avgHr = mSession.averageHeartRateValue();
        var strapConnected = mSession.hrm.isConnected();
        var zone = mSession.zones.zoneForBpm(hr);
        var hasHr = (hr != null && hr > 0);
        var zCol = hasHr ? Pal.zoneColor(zone) : Pal.SUBTLE;

        // 1. Massive Dead-Centered [ BPM + Zone Pill ] Hero Lockup (y = 86..190)
        //    STRICT AVIONICS COLOR DISCIPLINE: Zone colors (Z1..Z5) ONLY encode HR Zones.
        //    When strap drops, BPM shifts to neutral off-white (never Z4 orange!), Zone badge
        //    keeps its true hollow Zone color (matching the chart dot below), and a vivid crimson
        //    [ WRIST ] degraded-source pill alerts the wearer alongside [ NO STRAP ].
        var hrStr = hasHr ? (hr as Number).format("%d") : "--";
        var hrW = dc.getTextWidthInPixels(hrStr, fB134);
        var badgeW = 88;
        var gap = 18;
        var totalW = hrW + gap + badgeW;
        var leftX = CX - (totalW / 2).toNumber();

        var heroCol = strapConnected ? zCol : Pal.INK;
        dc.setColor(heroCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(leftX, 138, fB134, hrStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var badgeX = leftX + hrW + gap;
        var badgeMidX = badgeX + (badgeW / 2).toNumber();
        var zLabel = (zone >= 1) ? ("Z" + zone.format("%d")) : ((zone == 0) ? "<Z1" : "Z-");

        if (strapConnected) {
            // Nominal Strap Lock (including <Z1 warmup below Zone 1, Z1..Z5, or awaiting first sample):
            // NEVER render the red WRIST fallback pill while the external strap is connected.
            var zLabelFont = (zLabel.length() > 2) ? fB28 : fB38;
            if (hasHr) {
                drawPill(dc, badgeX, 94, badgeW, 50, 14, zCol, zCol, 0);
                dc.setColor(0x05070A, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeMidX, 119, zLabelFont, zLabel, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                drawPill(dc, badgeX, 94, badgeW, 50, 14, 0x0A1018, Pal.SUBTLE, 2);
                dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeMidX, 119, zLabelFont, zLabel, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }

            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(badgeMidX, 168, fB28, "BPM", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            // Degraded Wrist Fallback: hollow true-Zone pill + explicit crimson [ WRIST ] caution pill
            var zBorder = hasHr ? zCol : Pal.SUBTLE;
            var zLabelFont = (zLabel.length() > 2) ? fB28 : fB38;
            drawPill(dc, badgeX, 92, badgeW, 48, 14, 0x0A1018, zBorder, 2);
            dc.setColor(zBorder, Graphics.COLOR_TRANSPARENT);
            dc.drawText(badgeMidX, 116, zLabelFont, zLabel, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            drawPill(dc, badgeX - 3, 148, badgeW + 6, 32, 10, Pal.HRM_DROP_BG, Pal.HRM_DROP, 2);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(badgeMidX, 164, fB24, "WRIST", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // 2. Whole-Activity Live Average Heart Rate Readout (y = 207, centered, zero duplication)
        var avgLbl = "AVG HR";
        var avgStr = (avgHr > 0) ? avgHr.format("%d") : "--";
        var avgLblW = dc.getTextWidthInPixels(avgLbl, fB24);
        var avgValW = dc.getTextWidthInPixels(avgStr, fB38);
        var avgGap = 12;
        var avgStartX = CX - ((avgLblW + avgGap + avgValW) / 2).toNumber();
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(avgStartX, 208, fB24, avgLbl, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((avgHr > 0) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(avgStartX + avgLblW + avgGap, 206, fB38, avgStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. Tall Full-Activity (0:00 -> now) True-Range HR Trend Box (y = 234..384, w = 312, r = 18)
        drawFullHrChart(dc, CX - 156, 234, 312, 150, hr, maxHr);
    }

    private function drawFullHrChart(
        dc as Graphics.Dc,
        x0 as Number, y0 as Number, w as Number, h as Number,
        liveHr as Number?, peakHr as Number
    ) as Void {
        drawPill(dc, x0, y0, w, h, 18, 0x0A0E14, Pal.CARD_BORDER, 2);

        var series = mSession.hrSeries;
        var n = series.count();
        var hasLive = (liveHr != null && liveHr > 0);
        if ((!series.hasValidData() || n < 1) && !hasLive) {
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                x0 + (w / 2).toNumber(), y0 + (h / 2).toNumber(), fB28,
                "WAITING FOR HR...",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            return;
        }

        var minV = series.hasValidData() ? (series.minValue() as Number) : (liveHr as Number);
        var maxV = series.hasValidData() ? (series.maxValue() as Number) : (liveHr as Number);
        if (hasLive) {
            var lv = liveHr as Number;
            if (lv < minV) { minV = lv; }
            if (lv > maxV) { maxV = lv; }
        }
        if (peakHr > maxV) {
            maxV = peakHr;
        }

        // Scale Y-axis strictly to the actual observed [minV..maxV] data range (with symmetric
        // breathing margin) so peak and trough labels align truthfully with the plotted curve!
        var lo = minV - 4;
        var hi = maxV + 4;
        if (hi - lo < 18) {
            var mid = ((hi + lo) / 2).toNumber();
            lo = mid - 9;
            hi = mid + 9;
        }

        var padLeft = 16;
        var padY = 14;
        var plotW = w - padLeft - 56; // 56px right scale column so live endpoint halo clears 3-digit max/min bounds
        var plotH = h - padY * 2;
        var yBot = y0 + h - padY;

        // Subtle horizontal HR zone threshold guide lines that fall inside the active data range
        var thresh = mSession.zones.thresholds();
        dc.setPenWidth(1);
        for (var z = 1; z <= 4; z++) {
            var tz = thresh[z];
            if (tz > lo && tz < hi) {
                var gy = yBot - Fmt.round(((tz - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
                dc.setColor(0x1B2332, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(x0 + padLeft, gy, x0 + padLeft + plotW, gy);
            }
        }

        // Dashed whole-activity AVG HR reference line across the trend window
        var chartAvgHr = mSession.averageHeartRateValue();
        if (chartAvgHr > lo && chartAvgHr < hi) {
            var ay = yBot - Fmt.round(((chartAvgHr - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            dc.setColor(0x3B4D66, Graphics.COLOR_TRANSPARENT);
            for (var dx = x0 + padLeft; dx < x0 + padLeft + plotW - 5; dx += 10) {
                dc.drawLine(dx, ay, dx + 5, ay);
            }
        }

        // Position maxV and minV labels at their exact plotted Y coordinates (+3px optical digit cap-center)
        var yMaxLbl = yBot - Fmt.round(((maxV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat()) + 3;
        var yMinLbl = yBot - Fmt.round(((minV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat()) + 3;
        if (yMaxLbl < y0 + 18) { yMaxLbl = y0 + 18; }
        if (yMinLbl > y0 + h - 16) { yMinLbl = y0 + h - 16; }
        if (yMinLbl - yMaxLbl < 34) {
            yMaxLbl = y0 + 20;
            yMinLbl = y0 + h - 18;
        }

        var maxTxt = maxV.format("%d");
        var minTxt = minV.format("%d");
        var rightEdgeX = x0 + w - 10;
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rightEdgeX - dc.getTextWidthInPixels(maxTxt, fB24), yMaxLbl, fB24, maxTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rightEdgeX - dc.getTextWidthInPixels(minTxt, fB24), yMinLbl, fB24, minTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var totalPts = hasLive ? (n + 1) : n;
        var denom = (totalPts > 1) ? (totalPts - 1).toFloat() : 1.0f;
        var vals = series.values();
        var prevX = -1;
        var prevY = -1;
        var prevCol = Pal.HRM_OK;
        var lastX = -1;
        var lastY = -1;
        var lastCol = Pal.HRM_OK;

        dc.setPenWidth(4);
        for (var i = 0; i < totalPts; i++) {
            var v = (i < n) ? vals[i] : (liveHr as Number);
            if (v == FullSeriesBuffer.MISSING || v <= 0) {
                prevX = -1;
                continue;
            }
            var px = x0 + padLeft + Fmt.round((i.toFloat() / denom) * plotW.toFloat());
            var py = yBot - Fmt.round(((v - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            var col = Pal.zoneColor(mSession.zones.zoneForBpm(v));

            if (prevX >= 0) {
                var midX = Fmt.round((prevX + px).toFloat() / 2.0f);
                var midY = Fmt.round((prevY + py).toFloat() / 2.0f);
                dc.setColor(prevCol, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(prevX, prevY, midX, midY);
                dc.setColor(col, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(midX, midY, px, py);
            }
            prevX = px;
            prevY = py;
            prevCol = col;
            lastX = px;
            lastY = py;
            lastCol = col;
        }
        dc.setPenWidth(1);

        if (lastX >= 0) {
            // Draw live beacon dot directly onto the continuous curve tip (no black hole erasing the line!)
            dc.setColor(lastCol, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(lastX, lastY, 6);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(lastX, lastY, 2);
        }
    }

    // ------------------------------------------------------------------ Page 2: Distance, Steps & Time

    private function drawPageProgress(dc as Graphics.Dc, isMetricDist as Boolean) as Void {
        // 1. Massive Upper/Equator Hero: Total Distance (y = 84..238)
        var rawDistM = mSession.liveDistanceMeters();
        var hasDist = (rawDistM != null && (rawDistM as Float) >= 0.0f);
        var distStr = hasDist ? Fmt.distance(rawDistM, isMetricDist) : "--";
        var distLbl = isMetricDist ? "DISTANCE · KM" : "DISTANCE · MI";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 96, fB28, distLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var distFont = (dc.getTextWidthInPixels(distStr, fB134) > 350) ? fB96 : fB134;
        dc.setColor(hasDist ? Pal.MINT : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 172, distFont, distStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 244, 182);

        // Center vertical divider for lower 2-up split
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 254, CX, 382);
        dc.setPenWidth(1);

        // 2. Lower Left: Active Time (x = 132, dynamic pixel-width fit for multi-hour "1:42:18")
        var ai = mSession.activityInfo();
        var timerMs = (ai != null && ai.timerTime != null && (ai.timerTime as Number) > 0)
            ? (ai.timerTime as Number)
            : (mSession.activeSeconds() * 1000);
        var timerStr = Fmt.timerHMS(timerMs);
        var timerFont = fitSplitFont(dc, timerStr, 152);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 272, fB28, "TIME", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.GOLD, Graphics.COLOR_TRANSPARENT);
        dc.drawText(132, 332, timerFont, timerStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. Lower Right: Activity Steps (x = 322, "--" when step telemetry is unavailable)
        var hasSteps = mSession.stepTracker.hasSteps();
        var stepsStr = hasSteps ? Fmt.thousands(mSession.stepTracker.totalSteps()) : "--";
        var stepsFont = fitSplitFont(dc, stepsStr, 152);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 272, fB28, "STEPS", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(hasSteps ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(322, 332, stepsFont, stepsStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Page 3: Cumulative Zone Minutes

    private function drawPageZones(dc as Graphics.Dc) as Void {
        var hasZones = mSession.zones.hasValidZones();
        var curHr = mSession.effectiveHeartRate();
        var activeZone = mSession.zones.zoneForBpm(curHr);
        var maxSec = mSession.zones.maxZoneSeconds();
        if (maxSec < 1) { maxSec = 1; }

        // 5 spacious rows (Z5..Z1) with full-span 186px progress bars and colon-pinned tabular durations
        var badgeCenterX = 76;
        var barX = 110;
        var barW = 186; // x = 110..296
        var colonX = 352;
        var timeRightX = 388;

        for (var idx = 0; idx < 5; idx++) {
            var z = 5 - idx;
            var ry = 110 + idx * 57; // 110, 167, 224, 281, 338
            var zCol = Pal.zoneColor(z);
            var zSec = hasZones ? mSession.zones.zoneSeconds(z) : 0;
            var isCur = (hasZones && z == activeZone);

            // Left: Bold Zone Pill (inverted solid badge for currently active HR zone)
            var zTxt = "Z" + z.format("%d");
            if (isCur) {
                drawPill(dc, badgeCenterX - 27, ry - 20, 54, 40, 11, zCol, zCol, 0);
                dc.setColor(0x05070A, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeCenterX, ry, fB28, zTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                dc.setColor(hasZones ? zCol : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeCenterX, ry, fB38, zTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }

            // Middle: Full-Span Thick 22px Rounded Progress Bar
            dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(barX, ry - 11, barW, 22, 7);
            if (hasZones && zSec > 0) {
                var fillW = Fmt.round((zSec.toFloat() / maxSec.toFloat()) * barW.toFloat());
                if (fillW < 10) { fillW = 10; }
                if (fillW > barW) { fillW = barW; }
                dc.setColor(zCol, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(barX, ry - 11, fillW, 22, 7);
            }

            // Right: Tabular colon-pinned Cumulative Zone Time ("19:40", "1h12m", or "--:--" if no profile zones)
            if (!hasZones) {
                dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
                var naW = dc.getTextWidthInPixels("--:--", fB38);
                dc.drawText(timeRightX - naW, ry, fB38, "--:--", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                var timeCol = (zSec > 0 || isCur) ? Pal.INK : Pal.SUBTLE;
                dc.setColor(timeCol, Graphics.COLOR_TRANSPARENT);
                if (zSec < 3600) {
                    var mmStr = ((zSec > 0) ? (zSec / 60).toNumber() : 0).format("%d");
                    var ssStr = ((zSec > 0) ? (zSec % 60) : 0).format("%02d");
                    var mmW = dc.getTextWidthInPixels(mmStr, fB38);
                    dc.drawText(colonX - 4 - mmW, ry, fB38, mmStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
                    dc.drawText(colonX, ry - 2, fB38, ":", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                    dc.drawText(colonX + 5, ry, fB38, ssStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
                } else {
                    var timeTxt = Fmt.zoneTimeCompact(zSec);
                    var tW = dc.getTextWidthInPixels(timeTxt, fB38);
                    dc.drawText(timeRightX - tW, ry, fB38, timeTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
                }
            }
        }
    }

    // ------------------------------------------------------------------ Page 4: Video-Game Stamina / RPM Overexertion Gauge

    private function fitStaminaBannerFont(dc as Graphics.Dc, txt as String, maxPx as Number) as Graphics.FontType {
        if (dc.getTextWidthInPixels(txt, fB38) <= maxPx) {
            return fB38;
        }
        if (dc.getTextWidthInPixels(txt, fB28) <= maxPx) {
            return fB28;
        }
        return fB24;
    }

    private function staminaAccentForPct(stamPct as Number) as Number {
        if (stamPct >= 55) {
            return Pal.HRM_OK;
        }
        if (stamPct >= 22) {
            return Pal.HRM_SEARCH;
        }
        return Pal.HRM_DROP;
    }

    private function strainAccentForPct(strPct as Number) as Number {
        if (strPct < 45) {
            return Pal.HRM_OK;
        }
        if (strPct < 82) {
            return Pal.HRM_SEARCH;
        }
        return Pal.HRM_DROP;
    }

    private function drawPageStamina(dc as Graphics.Dc) as Void {
        var ce = mSession.cardio;
        var strapOk = mSession.hrm.isConnected();
        var stam = strapOk ? ce.staminaPct() : null;
        var a1 = strapOk ? ce.dfaAlpha1() : null;
        var br = strapOk ? ce.breathingRateBrpm() : null;
        var stState = ce.staminaState();

        // 1. 4-State Cardiopulmonary Wall Detector Banner (y = 104)
        var bannerTxt = "STRAP REQUIRED";
        var bannerCol = Pal.HRM_DROP;
        if (strapOk) {
            if (stState == DfaStaminaEngine.STAM_WALL) {
                bannerTxt = "REDLINE · WALL";
                bannerCol = Pal.HRM_DROP;
            } else if (stState == DfaStaminaEngine.STAM_DRIFT) {
                bannerTxt = "TEMPO · HEAVY";
                bannerCol = 0xFF9422;
            } else if (stState == DfaStaminaEngine.STAM_SURGE) {
                bannerTxt = (mSession.mode() == WorkoutSession.MODE_HIKE) ? "CLIMB SURGE" : "PACE SURGE";
                bannerCol = Pal.HRM_SEARCH;
            } else if (stState == DfaStaminaEngine.STAM_CRUISE && stam != null) {
                bannerTxt = "ALL-DAY CRUISE";
                bannerCol = Pal.HRM_OK;
            } else if (stState == DfaStaminaEngine.STAM_NOISY) {
                bannerTxt = "SIGNAL NOISY";
                bannerCol = Pal.HRM_SEARCH;
            } else {
                var synced = ce.dfaWindowBeats();
                if (synced > DfaStaminaEngine.DFA_MIN_BEATS) {
                    synced = DfaStaminaEngine.DFA_MIN_BEATS;
                }
                bannerTxt = "SYNC R-R · " + synced.format("%d") + "/" + DfaStaminaEngine.DFA_MIN_BEATS.format("%d");
                bannerCol = Pal.SKY;
            }
        }

        dc.setColor(bannerCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            CX, 104, fitStaminaBannerFont(dc, bannerTxt, 332), bannerTxt,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );

        // 2. Massive Video-Game Stamina Tank Hero ("84 % / STAM", y = 166)
        var hasStam = (stam != null);
        var stamVal = hasStam ? (stam as Number) : 0;
        var heroCol = hasStam ? staminaAccentForPct(stamVal) : Pal.SUBTLE;
        var numStr = hasStam ? stamVal.format("%d") : "--";
        var numFont = hasStam
            ? ((dc.getTextWidthInPixels(numStr, fB112) <= 230) ? fB112 : fB96)
            : fB96;
        var numW = dc.getTextWidthInPixels(numStr, numFont);
        var pctW = dc.getTextWidthInPixels("%", fB38);
        var tagW = dc.getTextWidthInPixels("STAM", fB24);
        var rightW = (pctW > tagW) ? pctW : tagW;
        var lockGap = 12;
        var startX = CX - ((numW + lockGap + rightW) / 2).toNumber();

        dc.setColor(heroCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX, 166, numFont, numStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(hasStam ? bannerCol : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + numW + lockGap, 150, fB38, "%", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + numW + lockGap, 184, fB24, "STAM", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. 12-Segment Video-Game Stamina / RPM Armor Bar (x = 60..393, y = 224..246, 12 x 25px + 11 x 3px = 333px)
        drawSegmentedStaminaBar(dc, 60, 224, stam, strapOk ? ce.dfaWindowBeats() : 0);

        // 4. Lower 2-Column Physiological Engine Split: DFA A1 (Autonomic) | BR / MIN (Central Command)
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 266, CX, 384);
        dc.setPenWidth(1);

        var a1Str = "--";
        var a1Col = Pal.SUBTLE;
        if (a1 != null) {
            var av = a1 as Float;
            a1Str = av.format("%.2f");
            a1Col = (av >= 0.75f) ? Pal.HRM_OK : ((av >= 0.50f) ? Pal.HRM_SEARCH : Pal.HRM_DROP);
        }

        var brStr = "--";
        var brCol = Pal.SUBTLE;
        if (br != null && (br as Number) > 0) {
            var bv = br as Number;
            brStr = bv.format("%d");
            brCol = (bv <= 28) ? Pal.HRM_OK : ((bv <= 39) ? Pal.HRM_SEARCH : Pal.HRM_DROP);
        }

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 280, fB24, "DFA A1", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(a1Col, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 338, fitSplitFont(dc, a1Str, 150), a1Str, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 280, fB24, "BR / MIN", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(brCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 338, fitSplitFont(dc, brStr, 150), brStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawSegmentedStaminaBar(
        dc as Graphics.Dc,
        x0 as Number,
        y0 as Number,
        stamPct as Number?,
        warmupBeats as Number
    ) as Void {
        var segCount = 12;
        var segW = 25;
        var segH = 22;
        var gap = 3;

        var litCount = 0;
        var fillCol = 0x1A5E82;
        if (stamPct != null) {
            var sv = stamPct as Number;
            fillCol = staminaAccentForPct(sv);
            if (sv <= 0) {
                litCount = 0;
            } else {
                litCount = ((sv * segCount + 50) / 100).toNumber();
                if (litCount < 1) { litCount = 1; }
                if (litCount > segCount) { litCount = segCount; }
            }
        } else if (warmupBeats > 0) {
            litCount = ((warmupBeats * segCount) / DfaStaminaEngine.DFA_MIN_BEATS).toNumber();
            if (litCount > segCount) { litCount = segCount; }
        }

        for (var i = 0; i < segCount; i++) {
            var bx = x0 + i * (segW + gap);
            if (i < litCount) {
                dc.setColor(fillCol, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(bx, y0, segW, segH, 5);
            } else {
                dc.setColor(0x131B26, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(bx, y0, segW, segH, 5);
                dc.setPenWidth(1);
                dc.setColor(0x253244, Graphics.COLOR_TRANSPARENT);
                dc.drawRoundedRectangle(bx, y0, segW, segH, 5);
            }
        }

        // Crisp VT2 (~25% left redline gate after seg 3) and VT1 (~58% aerobic gate after seg 7) ticks
        var vt2X = x0 + 3 * (segW + gap) - 2;
        var vt1X = x0 + 7 * (segW + gap) - 2;
        dc.setPenWidth(2);
        dc.setColor(Pal.HRM_DROP, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(vt2X, y0 - 4, vt2X, y0 + segH + 4);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(vt1X, y0 - 4, vt1X, y0 + segH + 4);
        dc.setPenWidth(1);
    }

    // ------------------------------------------------------------------ Page 5: Climb & Strain Correlation (Hike Core)

    private function drawPageClimbAndStrain(dc as Graphics.Dc, isMetricElev as Boolean) as Void {
        var ai = mSession.activityInfo();
        var uShort = isMetricElev ? "M" : "FT";

        // 1. Dual-Trace Elevation Silhouette + Rising Cardiopulmonary Strain (0..100%) Card (x=54..398, y=88..246)
        drawElevAndStrainCard(dc, 54, 88, 346, 158, isMetricElev);

        drawHDivider(dc, 256, 174);

        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 266, CX, 384);
        dc.setPenWidth(1);

        // 2. Lower Left: Giant Total Ascent
        var ascVal = Fmt.ascentValue((ai != null) ? ai.totalAscent : null, isMetricElev);
        var ascFont = fitSplitFont(dc, ascVal, 150);
        drawIcon(dc, 66, 280, "U", Pal.MINT);
        dc.setColor(Pal.MINT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(142, 280, fB24, "ASCENT · " + uShort, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(134, 340, ascFont, ascVal, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. Lower Right: Giant Total Descent
        var descVal = Fmt.ascentValue((ai != null) ? ai.totalDescent : null, isMetricElev);
        var descFont = fitSplitFont(dc, descVal, 150);
        drawIcon(dc, 254, 280, "V", Pal.SKY);
        dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(334, 280, fB24, "DESCENT · " + uShort, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(320, 340, descFont, descVal, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawElevAndStrainCard(
        dc as Graphics.Dc,
        x0 as Number,
        y0 as Number,
        w as Number,
        h as Number,
        isMetricElev as Boolean
    ) as Void {
        drawPill(dc, x0, y0, w, h, 16, 0x081018, Pal.CARD_BORDER, 2);

        // Top Card Header Row (y0 + 18): Left "ELEV (+grade%)" in Sky | Right "STRAIN XX%" in Semantic Color
        var gRound = mSession.stepTracker.gradePercentRounded();
        var elevHdr = "ELEV";
        if (gRound != null) {
            var gv = gRound as Number;
            elevHdr = "ELEV " + ((gv > 0) ? ("+" + gv.format("%d") + "%") : (gv.format("%d") + "%"));
        }
        dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0 + 14, y0 + 18, fB24, elevHdr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var strapOk = mSession.hrm.isConnected();
        var liveStrain = strapOk ? mSession.cardio.strainPct() : null;
        var strainHdr = (liveStrain != null) ? ("STRAIN " + (liveStrain as Number).format("%d") + "%") : "STRAIN --";
        var strainCol = (liveStrain != null) ? strainAccentForPct(liveStrain as Number) : Pal.CORAL;
        var shW = dc.getTextWidthInPixels(strainHdr, fB24);
        dc.setColor((liveStrain != null) ? strainCol : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0 + w - 14 - shW, y0 + 18, fB24, strainHdr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var plotX = x0 + 14;
        var plotTop = y0 + 36;
        var yBot = y0 + h - 12;
        var plotW = w - 28;
        var plotH = yBot - plotTop;

        var eSeries = mSession.elevSeries;
        var sSeries = mSession.strainSeries;
        var hasElev = (eSeries.hasValidData() && eSeries.count() >= 2);
        var hasStrain = (sSeries.hasValidData() && sSeries.count() >= 2);

        if (!hasElev && !hasStrain) {
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(
                CX, plotTop + (plotH / 2).toNumber(), fB24,
                "TRACKING CLIMB & STRAIN...",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
            );
            return;
        }

        // Layer 1: Shaded Sky-Blue Terrain Elevation Silhouette Backdrop
        if (hasElev) {
            var nE = eSeries.count();
            var minE = eSeries.minValue() as Number;
            var maxE = eSeries.maxValue() as Number;
            var loE = minE - 3;
            var hiE = maxE + 4;
            if (hiE - loE < 14) {
                var midE = ((hiE + loE) / 2).toNumber();
                loE = midE - 7;
                hiE = midE + 7;
            }
            var valsE = eSeries.values();
            var denomE = (nE - 1).toFloat();
            var prevEx = -1;
            var prevEy = -1;

            for (var i = 0; i < nE; i++) {
                var ve = valsE[i];
                if (ve == FullSeriesBuffer.MISSING) {
                    prevEx = -1;
                    continue;
                }
                var ex = plotX + Fmt.round((i.toFloat() / denomE) * plotW.toFloat());
                var ey = yBot - Fmt.round(((ve - loE).toFloat() / (hiE - loE).toFloat()) * plotH.toFloat());
                if (ey < plotTop) { ey = plotTop; }
                if (ey > yBot) { ey = yBot; }

                dc.setPenWidth(2);
                dc.setColor(0x102942, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(ex, ey, ex, yBot);

                if (prevEx >= 0) {
                    dc.setPenWidth(2);
                    dc.setColor(0x3D80C4, Graphics.COLOR_TRANSPARENT);
                    dc.drawLine(prevEx, prevEy, ex, ey);
                }
                prevEx = ex;
                prevEy = ey;
            }
            dc.setPenWidth(1);
        }

        // Layer 2: Fixed [0..100%] VT1 (45% strain) & Redline Wall (82% strain) Dashed Reference Guides
        var yVt1 = yBot - Fmt.round(0.45f * plotH.toFloat());
        var yWall = yBot - Fmt.round(0.82f * plotH.toFloat());
        dc.setPenWidth(1);
        for (var dx = plotX; dx < plotX + plotW - 6; dx += 12) {
            dc.setColor(0x274038, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(dx, yVt1, dx + 5, yVt1);
            dc.setColor(0x4A1D26, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(dx, yWall, dx + 5, yWall);
        }

        // Layer 3: Foreground Color-Graded Rising Strain Time-Series (0..100% absolute scale)
        if (hasStrain) {
            var nS = sSeries.count();
            var valsS = sSeries.values();
            var denomS = (nS - 1).toFloat();
            var prevSx = -1;
            var prevSy = -1;
            var lastSx = -1;
            var lastSy = -1;
            var lastSCol = Pal.HRM_OK;

            dc.setPenWidth(4);
            for (var s = 0; s < nS; s++) {
                var vs = valsS[s];
                if (vs == FullSeriesBuffer.MISSING || vs < 0) {
                    prevSx = -1;
                    continue;
                }
                var clampedS = (vs > 100) ? 100 : vs;
                var sx = plotX + Fmt.round((s.toFloat() / denomS) * plotW.toFloat());
                var sy = yBot - Fmt.round((clampedS.toFloat() / 100.0f) * plotH.toFloat());
                if (sy < plotTop) { sy = plotTop; }
                if (sy > yBot) { sy = yBot; }
                var sCol = strainAccentForPct(clampedS);

                if (prevSx >= 0) {
                    dc.setColor(sCol, Graphics.COLOR_TRANSPARENT);
                    dc.drawLine(prevSx, prevSy, sx, sy);
                }
                prevSx = sx;
                prevSy = sy;
                lastSx = sx;
                lastSy = sy;
                lastSCol = sCol;
            }
            dc.setPenWidth(1);

            if (lastSx >= 0) {
                dc.setColor(lastSCol, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(lastSx, lastSy, 6);
                dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(lastSx, lastSy, 2);
            }
        }
    }

    // ------------------------------------------------------------------ Page 5: Vector (Heading & Pace)

    private function drawPageVector(dc as Graphics.Dc, isMetricDist as Boolean) as Void {
        var ai = mSession.activityInfo();
        var hdgRad = (ai != null && ai.currentHeading != null)
            ? ai.currentHeading
            : ((ai != null) ? ai.track : null);
        var deg = Fmt.headingDeg(hdgRad);
        var cardStr = Fmt.headingCardinal(deg);
        var degStr = (deg != null) ? (deg.format("%d") + "°") : "--°";

        // 1. Open Avionics HUD Sliding Heading Tape (y = 86..154, h = 68, w = 312)
        drawHeadingTape(dc, CX - 156, 86, 312, 68, deg);

        // 2. Giant Centered [ Cardinal + Degrees ] Readout (y = 202)
        var cardW = dc.getTextWidthInPixels(cardStr, fB76);
        var degW = dc.getTextWidthInPixels(degStr, fB56);
        var hdgLockW = cardW + 16 + degW;
        var hdgStartX = CX - (hdgLockW / 2).toNumber();

        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(hdgStartX, 202, fB76, cardStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(hdgStartX + cardW + 16, 206, fB56, degStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 252, 184);

        // 3. Massive Current Pace (strictly Direction + Pace — zero bottom clutter!)
        var speedMps = (ai != null) ? ai.currentSpeed : null;
        var paceStr = Fmt.pace(speedMps, isMetricDist);
        var paceLbl = isMetricDist ? "PACE / KM" : "PACE / MI";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 276, fB28, paceLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 344, fB112, paceStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawHeadingTape(
        dc as Graphics.Dc,
        x0 as Number, y0 as Number, w as Number, h as Number,
        headingDeg as Number?
    ) as Void {
        drawPill(dc, x0, y0, w, h, 16, 0x0A0F17, Pal.CARD_BORDER, 2);

        if (headingDeg == null) {
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, y0 + (h / 2).toNumber(), fB24, "WAITING FOR HEADING", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        // +/- 65 degrees visible across inner 268px:
        //   - Top gold pointer: y0+2 .. y0+13 (11px)
        //   - Pure black gap:   y0+13 .. y0+21 (8px separation — zero text collision!)
        //   - Bold labels:      centered at y0+32 (fB24)
        //   - Bottom ticks:     y0+50 .. y0+64
        var innerMargin = 22;
        var halfDegSpan = 65;
        var pxPerDeg = ((w - innerMargin * 2).toFloat() / (halfDegSpan * 2).toFloat());

        for (var offset = -halfDegSpan; offset <= halfDegSpan; offset++) {
            var markDeg = ((headingDeg + offset) % 360 + 360) % 360;
            if ((markDeg % 15) != 0) {
                continue;
            }
            var tx = CX + Fmt.round(offset.toFloat() * pxPerDeg);
            var isCard45 = ((markDeg % 45) == 0);
            var isNorth = (markDeg == 0);

            dc.setPenWidth(isCard45 ? 3 : 1);
            dc.setColor(isNorth ? Pal.CORAL : (isCard45 ? Pal.INK : Pal.SUBTLE), Graphics.COLOR_TRANSPARENT);
            dc.drawLine(tx, y0 + h - (isCard45 ? 16 : 10), tx, y0 + h - 3);

            if (isCard45 && offset.abs() <= 55) {
                var lbl = "N";
                if (markDeg == 45) { lbl = "NE"; }
                else if (markDeg == 90) { lbl = "E"; }
                else if (markDeg == 135) { lbl = "SE"; }
                else if (markDeg == 180) { lbl = "S"; }
                else if (markDeg == 225) { lbl = "SW"; }
                else if (markDeg == 270) { lbl = "W"; }
                else if (markDeg == 315) { lbl = "NW"; }
                dc.setColor(isNorth ? Pal.CORAL : Pal.INK, Graphics.COLOR_TRANSPARENT);
                dc.drawText(tx, y0 + 32, fB24, lbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }
        }
        dc.setPenWidth(1);

        // Fixed bright Gold lubber-line pointer triangle at top center (CX), cleanly clear of text
        dc.setColor(Pal.GOLD, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([
            [CX - 8, y0 + 2],
            [CX + 8, y0 + 2],
            [CX, y0 + 13]
        ]);
    }

    // ------------------------------------------------------------------ Page 6: Clock, Date & Sunset

    private function drawPageClockAndSunset(dc as Graphics.Dc, is24Hour as Boolean) as Void {
        // 1. Bold Day & Date ("TUE · DEC 15", y = 104)
        var gInfo = Time.Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var dateStr = Fmt.shortDateUpper(
            gInfo.day_of_week as Number,
            gInfo.month as Number,
            gInfo.day as Number
        );
        dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 102, fB38, dateStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 2. Massive Optically Centered Time of Day ("5:21" centered near CX, compact "PM" tag to its right)
        var mins = localClockMins();
        var mainStr = Fmt.clockMain(mins, is24Hour);
        var ampmStr = Fmt.clockAmPm(mins, is24Hour);

        if (ampmStr.length() > 0) {
            var mW = dc.getTextWidthInPixels(mainStr, fB134);
            var aW = dc.getTextWidthInPixels(ampmStr, fB28);
            // Shift main digits by only 1/4 of AM/PM width so giant digits stay optically centered under Date
            var mainCenterX = CX - (aW / 4).toNumber();
            var mainRightX = mainCenterX + (mW / 2).toNumber();

            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(mainCenterX, 182, fB134, mainStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(mainRightX + 10, 206, fB28, ampmStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 182, fB134, mainStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        drawHDivider(dc, 254, 182);

        // 3. Daylight Budget: Giant Sunset / Sunrise Countdown (strictly deduplicated — no redundant clock or download icon!)
        var solar = mSession.solarInfo();
        var sunTitle = "TO SUNSET";
        var sunVal = "--";

        if (solar != null) {
            var polar = solar.hasKey(:polarState) ? (solar[:polarState] as Number) : 0;
            if (polar == 1) {
                sunTitle = "MIDNIGHT SUN";
                sunVal = "24H DAY";
            } else if (polar == -1) {
                sunTitle = "POLAR NIGHT";
                sunVal = "NO SUN";
            } else {
                var sunUp = solar[:sunUp] as Boolean;
                sunTitle = sunUp ? "TO SUNSET" : "TO SUNRISE";
                sunVal = Fmt.durationMins(solar[:nextMin] as Number);
            }
        }

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 280, fB28, sunTitle, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.GOLD, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 344, fB96, sunVal, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Overlays & Saved Summary

    private function drawPausedFooterPill(dc as Graphics.Dc) as Void {
        var prompt = mSession.isPausePromptPending();
        var w = prompt ? 260 : 216;
        drawPill(dc, CX - (w / 2).toNumber(), 390, w, 44, 18, prompt ? 0x3D1308 : 0x331A06, prompt ? Pal.CORAL : Pal.HRM_SEARCH, 2);
        dc.setColor(prompt ? Pal.INK : Pal.HRM_SEARCH, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            CX, 412, fB24,
            prompt ? "STILL EXERCISING?" : "PAUSED · PRESS START",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    private function drawLapOverlayPill(dc as Graphics.Dc) as Void {
        drawPill(dc, CX - 104, 388, 208, 46, 18, 0x092E38, Pal.SKY, 2);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            CX, 411, fB38,
            "LAP " + mSession.lapCount().format("%d"),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    private function drawSavedSummary(dc as Graphics.Dc, isMetricDist as Boolean, isMetricElev as Boolean) as Void {
        var sum = mSession.savedSummary();
        var sp = mSession.summaryPage();
        var isHike = (mSession.mode() == WorkoutSession.MODE_HIKE);

        // 3 Bespoke Zero-Guesswork Native Garmin Debrief Pages (100% real .FIT & Firstbeat fields only)
        var titleTxt = mSession.modeName() + " SAVED";
        var pageAccent = isHike ? Pal.SKY : Pal.MINT;
        if (sp == WorkoutSession.SUMMARY_EFFORT) {
            titleTxt = "TRAINING EFFECT";
            pageAccent = Pal.SKY;
        } else if (sp == WorkoutSession.SUMMARY_CARDIO_ELEV) {
            titleTxt = "HEART & CLIMB";
            pageAccent = Pal.CORAL;
        }

        // 1. Top 3-Page Carousel Indicator (elongated signature pill on active page, muted dots on inactive)
        var totalIndW = 16 + 2 * 6 + 2 * 10; // 48 px total centered around CX = 227
        var curX = CX - (totalIndW / 2).toNumber();
        for (var i = 0; i < WorkoutSession.SUMMARY_PAGE_COUNT; i++) {
            if (i == sp) {
                dc.setColor(pageAccent, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(curX, 15, 16, 6, 3);
                curX += 16 + 10;
            } else {
                dc.setColor(0x4A5568, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(curX + 3, 18, 3);
                curX += 6 + 10;
            }
        }

        // 2. Clean Un-Boxed Avionics Page Header (y = 44, subtle rule at y = 65 — never a capsule competing with DONE)
        dc.setColor(pageAccent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 44, fB28, titleTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        drawHDivider(dc, 65, 136);

        // 3. Three Visually Distinctive Native Garmin Debrief Views (y = 74..362)
        if (sp == WorkoutSession.SUMMARY_TOTALS) {
            drawSavedPageTotals(dc, sum, isMetricDist, pageAccent);
        } else if (sp == WorkoutSession.SUMMARY_EFFORT) {
            drawSavedPageEffortAndRecovery(dc, sum);
        } else {
            drawSavedPageCardioAndClimb(dc, sum, isMetricElev);
        }

        // 4. Sole Bordered Interactive Control: Bottom [ DONE ] Pill (y = 380..422)
        drawPill(dc, CX - 78, 380, 156, 42, 21, 0x102A45, Pal.SKY, 2);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 401, fB28, "DONE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 1/3: Hero Monument Distance + 3-Bay Horizontal Mission Deck (TIME | PACE | STEPS)
    private function drawSavedPageTotals(
        dc as Graphics.Dc,
        sum as Dictionary,
        isMetricDist as Boolean,
        modeAccent as Number
    ) as Void {
        var rawDist = sum[:distM];
        var hasDist = (rawDist != null && (rawDist as Float) >= 0.0f);
        var distStr = hasDist ? Fmt.distance(rawDist as Float, isMetricDist) : "--";
        var distUnit = isMetricDist ? "KM" : "MI";
        var heroFont = (dc.getTextWidthInPixels(distStr, fB112) <= 250) ? fB112 : fB96;
        var dW = dc.getTextWidthInPixels(distStr, heroFont);
        var uW = dc.getTextWidthInPixels(distUnit, fB38);
        var gap = 12;
        var startX = CX - ((dW + gap + uW) / 2).toNumber();

        dc.setColor(hasDist ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX, 146, heroFont, distStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(modeAccent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + dW + gap, 166, fB38, distUnit, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 226, 176);

        // 3-Bay Horizontal Instrument Deck (x = 100 | x = 227 | x = 354, dividers at x = 163 & x = 291)
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(163, 242, 163, 348);
        dc.drawLine(291, 242, 291, 348);
        dc.setPenWidth(1);

        var timeStr = Fmt.timerHMS(sum[:timerMs] as Number);
        var paceStr = Fmt.pace(sum[:avgSpd] as Float, isMetricDist);
        var rawSteps = sum[:steps];
        var hasSteps = (rawSteps != null && (rawSteps as Number) >= 0);
        var stepsStr = hasSteps ? Fmt.thousands(rawSteps as Number) : "--";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(100, 256, fB24, "TIME", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(227, 256, fB24, "PACE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(354, 256, fB24, "STEPS", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(100, 312, fitDeckFont(dc, timeStr, 110), timeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(paceStr.equals("--:--") ? Pal.SUBTLE : Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(227, 312, fitDeckFont(dc, paceStr, 110), paceStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(hasSteps ? Pal.DIM : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(354, 312, fitDeckFont(dc, stepsStr, 110), stepsStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 2/3: Native Garmin Firstbeat Aerobic Training Effect (0..5 Ruler) + Spacious 2-Column (RECOVERY | CALORIES)
    private function drawSavedPageEffortAndRecovery(dc as Graphics.Dc, sum as Dictionary) as Void {
        var te = sum[:te] as Float;
        var recHrs = sum[:recHrs] as Number;
        var kcal = sum[:calories] as Number;

        var hasTe = (te >= 0.0f);
        var teCol = Pal.SUBTLE;
        if (hasTe) {
            if (te < 1.0f) {
                teCol = Pal.Z0;
            } else if (te < 2.0f) {
                teCol = Pal.SKY;
            } else if (te < 3.0f) {
                teCol = Pal.MINT;
            } else if (te < 4.0f) {
                teCol = Pal.GOLD;
            } else {
                teCol = Pal.CORAL;
            }
        }

        // 1. Upper Hero: Native Garmin Firstbeat Aerobic Training Effect ("1.6 AEROBIC / MINOR")
        var teStr = hasTe ? te.format("%.1f") : "--";
        var verdictStr = WorkoutSession.teBenefitLabel(te);
        var numW = dc.getTextWidthInPixels(teStr, fB76);
        var tagW1 = dc.getTextWidthInPixels("AEROBIC", fB24);
        var tagW2 = dc.getTextWidthInPixels(verdictStr, fB28);
        var rightColW = (tagW1 > tagW2) ? tagW1 : tagW2;
        var gap = 18;
        var startX = CX - ((numW + gap + rightColW) / 2).toNumber();

        dc.setColor(teCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX, 112, fB76, teStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + numW + gap, 98, fB24, "AEROBIC", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(teCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + numW + gap, 126, fB28, verdictStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // 5-Segment Continuous 0..5 Aerobic Ruler with exact boundary edge ticks ("0  1  2  3  4  5")
        var segCols = [Pal.Z0, Pal.SKY, Pal.MINT, Pal.GOLD, Pal.CORAL] as Array<Number>;
        var barStartX = 67;
        var segW = 60;
        var segGap = 5;
        var barY = 164;
        var barH = 14;
        var clampedTe = 0.0f;
        if (hasTe) {
            clampedTe = te;
            if (clampedTe < 0.0f) { clampedTe = 0.0f; }
            if (clampedTe > 5.0f) { clampedTe = 5.0f; }
        }

        var bugX = barStartX;
        for (var s = 0; s < 5; s++) {
            var sx = barStartX + s * (segW + segGap);
            dc.setColor(0x1A2230, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(sx, barY, segW, barH, 5);

            if (hasTe && clampedTe > s.toFloat()) {
                var segFrac = clampedTe - s.toFloat();
                if (segFrac > 1.0f) { segFrac = 1.0f; }
                var fillW = Fmt.round(segFrac * segW.toFloat());
                if (fillW >= 6) {
                    dc.setColor(segCols[s], Graphics.COLOR_TRANSPARENT);
                    dc.fillRoundedRectangle(sx, barY, fillW, barH, 5);
                } else if (fillW > 0) {
                    dc.setColor(segCols[s], Graphics.COLOR_TRANSPARENT);
                    dc.fillRectangle(sx, barY + 2, fillW, barH - 4);
                }
                if (clampedTe <= (s + 1).toFloat()) {
                    bugX = sx + fillW;
                }
            }
        }
        if (hasTe && clampedTe >= 5.0f) {
            bugX = barStartX + 4 * (segW + segGap) + segW;
        }

        for (var b = 0; b <= 5; b++) {
            var tickX = (b == 0)
                ? barStartX
                : ((b == 5)
                    ? (barStartX + 4 * (segW + segGap) + segW)
                    : (barStartX + b * (segW + segGap) - 3));
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(tickX, 196, fR23, b.format("%d"), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        if (hasTe) {
            dc.setColor(Pal.BG, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(bugX, barY + 7, 9);
            dc.setColor(teCol, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(bugX, barY + 7, 7);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(bugX, barY + 7, 3);
        }

        drawHDivider(dc, 224, 176);

        // 2. Spacious 2-Column Native Garmin Deck: RECOVERY (ActivityMonitor.timeToRecovery) | CALORIES (Activity.Info.calories)
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 240, CX, 348);
        dc.setPenWidth(1);

        var recStr = (recHrs >= 0) ? (recHrs.format("%d") + "h") : "--";
        var kcalStr = (kcal >= 0) ? Fmt.thousands(kcal) : "--";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 256, fB24, "RECOVERY", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(320, 256, fB24, "CALORIES", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor((recHrs >= 0) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 312, fitCompactFont(dc, recStr, 138), recStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((kcal >= 0) ? Pal.DIM : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 312, fitCompactFont(dc, kcalStr, 138), kcalStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 4/4: Borderless Crimson-Shaded Heart Rate Module (Curve + Inline AVG / MAX BPM) + Dedicated Climb Strip
    private function drawSavedPageCardioAndClimb(dc as Graphics.Dc, sum as Dictionary, isMetricElev as Boolean) as Void {
        var avgHr = sum[:avgHr] as Number;
        var maxHr = sum[:maxHr] as Number;
        var ascM = sum[:ascentM] as Number;
        var descM = sum[:descentM] as Number;
        var uElev = isMetricElev ? "M" : "FT";

        // 1. Unified Upper Heart Rate Module: Borderless Crimson-Shaded HR Plot (y = 78..182) + Inline AVG / MAX Strip (y = 212)
        drawSavedBorderlessHrPlot(dc, 74, 78, 306, 102, avgHr, maxHr);

        var avgTxt = (avgHr > 0) ? avgHr.format("%d") : "--";
        var maxTxt = (maxHr > 0) ? maxHr.format("%d") : "--";

        // Coupled single-line Heart Rate summary caption directly under the crimson HR trace
        var avgLblW = dc.getTextWidthInPixels("AVG", fB24);
        var maxLblW = dc.getTextWidthInPixels("MAX", fB24);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(104 - avgLblW, 214, fB24, "AVG", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((avgHr > 0) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(112, 212, fB44, avgTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(256 - maxLblW, 214, fB24, "MAX", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((maxHr > 0) ? Pal.CORAL : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(264, 212, fB44, maxTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(342, 216, fR23, "BPM", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 246, 172);

        // 2. Dedicated Lower Climb Strip: ↑ ASCENT | ↓ DESCENT (y = 262..354)
        var ascStr = Fmt.ascentValue(ascM, isMetricElev);
        var descStr = Fmt.ascentValue(descM, isMetricElev);

        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 260, CX, 350);
        dc.setPenWidth(1);

        drawIcon(dc, 74, 272, "U", Pal.MINT);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(146, 272, fB24, "ASCENT · " + uElev, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((ascM >= 0) ? Pal.MINT : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 322, fitCompactFont(dc, ascStr, 138), ascStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        drawIcon(dc, 256, 272, "V", Pal.SKY);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(334, 272, fB24, "DESCENT · " + uElev, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((descM >= 0) ? Pal.SKY : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 322, fitCompactFont(dc, descStr, 138), descStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawSavedBorderlessHrPlot(
        dc as Graphics.Dc,
        x0 as Number, y0 as Number, w as Number, h as Number,
        avgHr as Number, maxHr as Number
    ) as Void {
        var series = mSession.hrSeries;
        var n = series.count();
        var plotW = w - 38; // Compact 38px right scale gutter tightly coupled (8px gap) to curve endpoint
        var yTop = y0 + 8;
        var yBot = y0 + h - 6;
        var plotH = yBot - yTop;

        // Top-left unmistakable chart-identity micro-badge ("HR · BPM")
        dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0, y0 + 4, fB24, "HR", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        if (!series.hasValidData() || n < 2) {
            dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(x0, y0 + (h / 2).toNumber(), w, 8, 4);
            if (avgHr > 0) {
                var frac = (maxHr > 0) ? (avgHr.toFloat() / maxHr.toFloat()) : 0.65f;
                if (frac < 0.25f) { frac = 0.25f; }
                if (frac > 1.0f) { frac = 1.0f; }
                dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(x0, y0 + (h / 2).toNumber(), Fmt.round(w.toFloat() * frac), 8, 4);
            }
            return;
        }

        // Normalize Y-axis STRICTLY to the plotted series' own [minV..maxV] so the peak ALWAYS
        // reaches the top of the plot and never leaves dead empty upper space!
        var minV = series.minValue() as Number;
        var maxV = series.maxValue() as Number;
        var lo = minV - 2;
        var hi = maxV + 2;
        if (hi - lo < 12) {
            var mid = ((hi + lo) / 2).toNumber();
            lo = mid - 6;
            hi = mid + 6;
        }

        // Subtle baseline & average-HR dashed/solid reference hairlines
        dc.setPenWidth(1);
        dc.setColor(0x19212E, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x0 + 34, yTop, x0 + plotW, yTop);
        dc.drawLine(x0, yBot, x0 + plotW, yBot);
        if (avgHr > lo && avgHr < hi) {
            var ay = yBot - Fmt.round(((avgHr - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            dc.setColor(0x283448, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x0, ay, x0 + plotW, ay);
        }

        var vals = series.values();
        var denom = (n - 1).toFloat();
        var prevX = -1;
        var prevY = -1;
        var peakX = -1;
        var peakY = -1;
        var bestVal = -999999;

        // 1. Subtle dark-crimson vertical shaded curtain beneath the Heart Rate curve
        dc.setPenWidth(2);
        dc.setColor(0x2B0E14, Graphics.COLOR_TRANSPARENT);
        for (var s = 0; s < n; s += 2) {
            var sv = vals[s];
            if (sv == FullSeriesBuffer.MISSING || sv <= 0) {
                continue;
            }
            var sx = x0 + Fmt.round((s.toFloat() / denom) * plotW.toFloat());
            var sy = yBot - Fmt.round(((sv - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            if (sy < yBot) {
                dc.drawLine(sx, sy + 2, sx, yBot - 1);
            }
        }

        // 2. Crisp 3px Heart-Rate Crimson/Coral curve (never sky-blue so it never mimics DESCENT!)
        dc.setPenWidth(3);
        dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < n; i++) {
            var v = vals[i];
            if (v == FullSeriesBuffer.MISSING || v <= 0) {
                prevX = -1;
                continue;
            }
            var px = x0 + Fmt.round((i.toFloat() / denom) * plotW.toFloat());
            var py = yBot - Fmt.round(((v - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            if (prevX >= 0) {
                dc.drawLine(prevX, prevY, px, py);
            }
            if (v >= bestVal) {
                bestVal = v;
                peakX = px;
                peakY = py;
            }
            prevX = px;
            prevY = py;
        }
        dc.setPenWidth(1);

        // 3. Exact plotted-Y right-hand peak & trough scale ticks (explicit TEXT_JUSTIFY_LEFT width offset
        //    to avoid Garmin VectorFont TEXT_JUSTIFY_RIGHT (0) | TEXT_JUSTIFY_VCENTER (4) center-fallback drift!)
        var yMaxLbl = yBot - Fmt.round(((maxV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
        var yMinLbl = yBot - Fmt.round(((minV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
        if (yMinLbl - yMaxLbl < 26) {
            yMaxLbl = yTop + 4;
            yMinLbl = yBot - 4;
        }
        var maxScaleTxt = maxV.format("%d");
        var minScaleTxt = minV.format("%d");
        var scaleLeftX = x0 + plotW + 8;
        dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(scaleLeftX, yMaxLbl, fR23, maxScaleTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(scaleLeftX, yMinLbl, fR23, minScaleTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        if (peakX >= 0) {
            dc.setColor(Pal.BG, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(peakX, peakY, 6);
            dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(peakX, peakY, 5);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(peakX, peakY, 2);
        }
    }
}
