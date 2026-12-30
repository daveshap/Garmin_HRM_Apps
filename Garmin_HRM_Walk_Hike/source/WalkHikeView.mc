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
    private var mSummaryRenderer as WalkHikeSummaryRenderer;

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
        mSummaryRenderer = new WalkHikeSummaryRenderer(session);
    }

    public function onLayout(dc as Graphics.Dc) as Void {
        fB134 = HudPrimitives.loadBoldFont(134, Graphics.FONT_NUMBER_THAI_HOT);
        fB112 = HudPrimitives.loadBoldFont(112, Graphics.FONT_NUMBER_THAI_HOT);
        fB96  = HudPrimitives.loadBoldFont(96,  Graphics.FONT_NUMBER_HOT);
        fB76  = HudPrimitives.loadBoldFont(76,  Graphics.FONT_NUMBER_MEDIUM);
        fB56  = HudPrimitives.loadBoldFont(56,  Graphics.FONT_NUMBER_MILD);
        fB44  = HudPrimitives.loadBoldFont(44,  Graphics.FONT_LARGE);
        fB38  = HudPrimitives.loadBoldFont(38,  Graphics.FONT_LARGE);
        fB28  = HudPrimitives.loadBoldFont(28,  Graphics.FONT_MEDIUM);
        fB24  = HudPrimitives.loadBoldFont(24,  Graphics.FONT_SMALL);
        fR23  = HudPrimitives.loadRegFont(23,   Graphics.FONT_SMALL);
        fIcons = WatchUi.loadResource(Rez.Fonts.F_icons24) as WatchUi.FontResource;
        mSummaryRenderer.bindFonts(fB112, fB96, fB76, fB56, fB44, fB38, fB28, fB24, fR23, fIcons);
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
        var ox = HudPrimitives.aodMinuteOrbitX(mins);
        var oy = HudPrimitives.aodMinuteOrbitY(mins);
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
        HudPrimitives.drawIcon(dc, fIcons, x, yCenter, glyph, color);
    }

    private function drawPill(
        dc as Graphics.Dc,
        x as Number, y as Number, w as Number, h as Number, r as Number,
        fillCol as Number, borderCol as Number, borderW as Number
    ) as Void {
        HudPrimitives.drawPill(dc, x, y, w, h, r, fillCol, borderCol, borderW);
    }

    private function drawHDivider(dc as Graphics.Dc, y as Number, halfSpan as Number) as Void {
        HudPrimitives.drawHDivider(dc, CX, y, halfSpan, Pal.TRACK);
    }

    private function localClockMins() as Number {
        var ct = System.getClockTime();
        return ct.hour * 60 + ct.min;
    }

    // Picks largest bold font from [fB76, fB56, fB44] that fits strictly within maxPx.
    private function fitSplitFont(dc as Graphics.Dc, text as String, maxPx as Number) as Graphics.FontType {
        return HudPrimitives.fitFont3(dc, text, maxPx, fB76, fB56, fB44);
    }

    // Picks largest bold font from [fB56, fB44, fB38, fB28] that fits strictly within maxPx.
    private function fitCompactFont(dc as Graphics.Dc, text as String, maxPx as Number) as Graphics.FontType {
        return HudPrimitives.fitFont4(dc, text, maxPx, fB56, fB44, fB38, fB28);
    }

    // Picks largest bold font from [fB44, fB38, fB28] for 3-column horizontal telemetry decks.
    private function fitDeckFont(dc as Graphics.Dc, text as String, maxPx as Number) as Graphics.FontType {
        return HudPrimitives.fitFont3(dc, text, maxPx, fB44, fB38, fB28);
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
        var dotStep = (pageTotal > 6) ? 12 : 15;
        HudPrimitives.drawPageDots(dc, CX, 17, pageTotal, mSession.page(), dotStep, 3, Pal.INK, 0x3E4656);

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
            HudPrimitives.drawDashedHLine(dc, x0 + padLeft, x0 + padLeft + plotW, ay, 5, 10, 0x3B4D66);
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

        var rightEdgeX = x0 + w - 10;
        HudPrimitives.drawRightText(dc, rightEdgeX, yMaxLbl, fB24, maxV.format("%d"), Pal.INK);
        HudPrimitives.drawRightText(dc, rightEdgeX, yMinLbl, fB24, minV.format("%d"), Pal.DIM);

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
            HudPrimitives.drawLiveDot(dc, lastX, lastY, lastCol, Pal.INK);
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
        return HudPrimitives.fitFont3(dc, txt, maxPx, fB38, fB28, fB24);
    }

    private function staminaAccentForPct(stamPct as Number) as Number {
        return StaminaWidgets.staminaColor(stamPct, Pal.HRM_OK, Pal.HRM_SEARCH, Pal.HRM_DROP);
    }

    private function strainAccentForPct(strPct as Number) as Number {
        return StaminaWidgets.strainColor(strPct, Pal.HRM_OK, Pal.HRM_SEARCH, Pal.HRM_DROP);
    }

    private function drawPageStamina(dc as Graphics.Dc) as Void {
        var ce = mSession.cardio;
        var strapOk = mSession.hrm.isConnected();
        var stam = strapOk ? ce.staminaPct() : null;
        var a1 = strapOk ? ce.dfaAlpha1() : null;
        var br = strapOk ? ce.breathingRateBrpm() : null;
        var stState = ce.staminaState();
        var warmupBeats = strapOk ? ce.dfaWindowBeats() : 0;

        // 1. 4-State Cardiopulmonary Wall Detector Banner (y = 104)
        var surgeLbl = (mSession.mode() == WorkoutSession.MODE_HIKE) ? "CLIMB SURGE" : "PACE SURGE";
        var bannerTxt = StaminaWidgets.staminaBannerText(strapOk, stState, stam, warmupBeats, surgeLbl);
        var bannerCol = StaminaWidgets.staminaBannerColor(
            strapOk, stState, stam, Pal.HRM_OK, Pal.HRM_SEARCH, 0xFF9422, Pal.HRM_DROP, Pal.SKY
        );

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
        var numFont = hasStam ? HudPrimitives.fitFont2(dc, numStr, 230, fB112, fB96) : fB96;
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

        // 3. 12-Segment Video-Game Stamina / RPM Armor Bar (x = 60..393, y = 224..246)
        StaminaWidgets.drawSegmentedStaminaBar(
            dc, 60, 224, stam, warmupBeats,
            Pal.HRM_OK, Pal.HRM_SEARCH, Pal.HRM_DROP, 0x131B26, 0x253244, Pal.INK
        );

        // 4. Lower 2-Column Physiological Engine Split: DFA A1 (Autonomic) | BR / MIN (Central Command)
        HudPrimitives.drawVDivider(dc, CX, 266, 384, Pal.TRACK);

        var a1Str = "--";
        var a1Col = Pal.SUBTLE;
        if (a1 != null) {
            var av = a1 as Float;
            a1Str = av.format("%.2f");
            a1Col = StaminaWidgets.dfaColor(av, Pal.HRM_OK, Pal.HRM_SEARCH, Pal.HRM_DROP);
        }

        var brStr = "--";
        var brCol = Pal.SUBTLE;
        if (br != null && (br as Number) > 0) {
            var bv = br as Number;
            brStr = bv.format("%d");
            brCol = StaminaWidgets.brColor(bv, Pal.HRM_OK, Pal.HRM_SEARCH, Pal.HRM_DROP);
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
        var strainCol = (liveStrain != null) ? strainAccentForPct(liveStrain as Number) : Pal.SUBTLE;
        HudPrimitives.drawRightText(dc, x0 + w - 14, y0 + 18, fB24, strainHdr, strainCol);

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
        HudPrimitives.drawDashedHLine(dc, plotX, plotX + plotW, yVt1, 5, 12, 0x274038);
        HudPrimitives.drawDashedHLine(dc, plotX, plotX + plotW, yWall, 5, 12, 0x4A1D26);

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
                HudPrimitives.drawLiveDot(dc, lastSx, lastSy, lastSCol, Pal.INK);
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
        mSummaryRenderer.draw(dc, isMetricDist, isMetricElev);
    }
}
