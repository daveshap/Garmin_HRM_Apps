import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Position;
import Toybox.System;
import Toybox.WatchUi;

// 454x454 AMOLED high-legibility avionics renderer for Cycling HRM (Forerunner 965).
// Strictly adheres to Garmin AMOLED Design, UI & UX Bible v1.04:
//   - Pure #000000 canvas, >= 24px Bold moving-activity typography floor (zero FONT_XTINY)
//   - All rounded-rect corner arcs mathematically verified <= 213px from (227, 227) (zero bezel clipping)
//   - Explicit right-alignment via getTextWidthInPixels() for VectorFont handles
//   - Pre-allocated chart scratch buffers (zero per-frame allocations in onUpdate)
//   - 5 streamlined cycling pages:
//       1. HR & Trend (Giant BPM, Biking Zone badge, Whole-Ride Avg HR, True-Range HR Curve)
//       2. Speed & Power (Giant Speed hero, Equator Current Power W pill, Distance | Time)
//       3. Cumulative Zone Minutes (Z5..Z1 full-span bars + tabular colon-pinned durations)
//       4. Unified 2-Layer Video-Game Stamina Bar (DFA a1 + BR/min + Right-End Durability Cap)
//       5. Climb, Power & Strain (Elevation + Rising 0..100% Strain Chart + Ascent | Climb Power)
class CyclingView extends WatchUi.View {
    private const CX = 227;
    private const PLOT_CAP = 184;

    private var mSession as CyclingSession;

    // Pre-allocated plot scratch arrays (zero heap churn inside onUpdate!)
    private var mPlotX as Array<Number>;
    private var mPlotY as Array<Number>;
    private var mPlotSmooth as Array<Float>;

    // Oversized FR965 RobotoCondensedBold vector font table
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

    public function initialize(session as CyclingSession) {
        View.initialize();
        mSession = session;
        mPlotX = new Array<Number>[PLOT_CAP];
        mPlotY = new Array<Number>[PLOT_CAP];
        mPlotSmooth = new Array<Float>[PLOT_CAP];
    }

    private function loadBoldFont(size as Number, fallback as Graphics.FontDefinition) as Graphics.FontType {
        if (Graphics has :getVectorFont) {
            var vf = Graphics.getVectorFont({
                :face => ["RobotoCondensedBold", "RobotoBold", "BionicBold", "RobotoRegular"],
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

        if (dispMode == CyclingSession.DISPLAY_OFF) {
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
        var isMetricWeight = (settings.weightUnits == System.UNIT_METRIC);
        var phase = mSession.phase();

        if (dispMode == CyclingSession.DISPLAY_LOW_POWER) {
            if (dc has :setAntiAlias) {
                dc.setAntiAlias(false);
            }
            dc.setColor(Pal.BG, Pal.BG);
            dc.clear();
            drawLowPowerAod(dc, phase, isMetricDist);
            return;
        }

        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
        dc.setColor(Pal.BG, Pal.BG);
        dc.clear();

        var nowMs = System.getTimer();
        if (phase == CyclingSession.PHASE_LOBBY) {
            drawLobby(dc, nowMs, isMetricWeight);
        } else if (phase == CyclingSession.PHASE_SAVED) {
            drawSavedSummary(dc, isMetricDist, isMetricElev);
        } else {
            drawActiveWorkout(dc, nowMs, isMetricDist, isMetricElev);
        }
    }

    // ------------------------------------------------------------------ Shared Primitives

    private function drawIcon(dc as Graphics.Dc, x as Number, y as Number, ch as String, col as Number) as Void {
        if (fIcons != null) {
            dc.setColor(col, Graphics.COLOR_TRANSPARENT);
            dc.drawText(x, y, fIcons as WatchUi.FontResource, ch, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    private function drawPill(
        dc as Graphics.Dc,
        x as Number,
        y as Number,
        w as Number,
        h as Number,
        r as Number,
        fillCol as Number,
        borderCol as Number,
        borderW as Number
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

    // Picks one balanced font size so side-by-side 2-column split numbers match optical cap height
    // and never collide with the center divider or lower circular bezel (even at 1:42:18 or 104.25).
    private function fitMatchedSplitFont(
        dc as Graphics.Dc,
        leftTxt as String,
        rightTxt as String,
        maxPx as Number
    ) as Graphics.FontType {
        if (dc.getTextWidthInPixels(leftTxt, fB76) <= maxPx && dc.getTextWidthInPixels(rightTxt, fB76) <= maxPx) {
            return fB76;
        }
        if (dc.getTextWidthInPixels(leftTxt, fB56) <= maxPx && dc.getTextWidthInPixels(rightTxt, fB56) <= maxPx) {
            return fB56;
        }
        if (dc.getTextWidthInPixels(leftTxt, fB44) <= maxPx && dc.getTextWidthInPixels(rightTxt, fB44) <= maxPx) {
            return fB44;
        }
        return fB38;
    }

    private function fitMatchedSplitFontCap56(
        dc as Graphics.Dc,
        leftTxt as String,
        rightTxt as String,
        maxPx as Number
    ) as Graphics.FontType {
        if (dc.getTextWidthInPixels(leftTxt, fB56) <= maxPx && dc.getTextWidthInPixels(rightTxt, fB56) <= maxPx) {
            return fB56;
        }
        if (dc.getTextWidthInPixels(leftTxt, fB44) <= maxPx && dc.getTextWidthInPixels(rightTxt, fB44) <= maxPx) {
            return fB44;
        }
        return fB38;
    }

    private function fitBannerFont(dc as Graphics.Dc, txt as String, maxPx as Number) as Graphics.FontType {
        if (dc.getTextWidthInPixels(txt, fB38) <= maxPx) {
            return fB38;
        }
        if (dc.getTextWidthInPixels(txt, fB28) <= maxPx) {
            return fB28;
        }
        return fB24;
    }

    private function staminaAccentForPct(stamPct as Number) as Number {
        if (stamPct >= 55) { return Pal.HRM_OK; }
        if (stamPct >= 22) { return Pal.HRM_SEARCH; }
        return Pal.HRM_DROP;
    }

    private function strainAccentForPct(strPct as Number) as Number {
        if (strPct < 45) { return Pal.HRM_OK; }
        if (strPct < 82) { return Pal.HRM_SEARCH; }
        return Pal.HRM_DROP;
    }

    // ------------------------------------------------------------------ Dimmed Low-Power AOD (< 8% lit, 15s orbit)

    private function drawLowPowerAod(dc as Graphics.Dc, phase as Number, isMetricDist as Boolean) as Void {
        var slot = ((System.getTimer() & 0x7FFFFFFF) / 15000) % 4;
        var ox = (slot == 1) ? 3 : ((slot == 3) ? -3 : 0);
        var oy = (slot == 2) ? 3 : ((slot == 0) ? -3 : 0);
        var cx = CX + ox;

        if (phase == CyclingSession.PHASE_LOBBY) {
            if (mSession.isLobbySleeping()) {
                dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, 150 + oy, fB38, "SLEEPING", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                dc.setColor(Pal.AOD_CYAN, Graphics.COLOR_TRANSPARENT);
                dc.drawText(cx, 224 + oy, fB44, "TAP TO WAKE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                return;
            }
            dc.setColor(Pal.AOD_CYAN, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, 150 + oy, fB38, mSession.modeName() + " READY", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            var hrmOk = mSession.hrm.isConnected();
            dc.setColor(hrmOk ? Pal.AOD_GREEN : Pal.AOD_AMBER, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, 224 + oy, fB44, hrmOk ? "HRM LOCKED" : "WAIT HRM", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        if (phase == CyclingSession.PHASE_SAVED) {
            dc.setColor(Pal.AOD_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, 162 + oy, fB38, mSession.modeName() + " SAVED", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            var distStr = (mSession.savedDistM() != null)
                ? (Fmt.distance(mSession.savedDistM(), isMetricDist) + (isMetricDist ? " KM" : " MI"))
                : "--";
            dc.setColor(Pal.AOD_INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, 232 + oy, fB56, distStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        var strapOk = mSession.hrm.isConnected();
        var topTxt = (phase == CyclingSession.PHASE_PAUSED)
            ? (mSession.isPausePromptPending() ? "STILL GOING?" : "PAUSED")
            : (strapOk ? "HRM OK" : "NO HRM");
        var topCol = (phase == CyclingSession.PHASE_PAUSED)
            ? Pal.AOD_AMBER
            : (strapOk ? Pal.AOD_GREEN : Pal.AOD_RED);
        dc.setColor(topCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 114 + oy, fB38, topTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var hr = mSession.effectiveHeartRate();
        var hrStr = (hr != null && (hr as Number) > 0) ? (hr as Number).format("%d") : "--";
        dc.setColor(strapOk ? Pal.AOD_INK : Pal.AOD_RED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 212 + oy, fB112, hrStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var spdStr = Fmt.speedValue(mSession.liveSpeedMps(), isMetricDist) + (isMetricDist ? " KPH" : " MPH");
        var stam = strapOk ? mSession.effectiveStaminaPct() : null;
        var botStr = (stam != null) ? (spdStr + " · " + (stam as Number).format("%d") + "%") : spdStr;
        dc.setColor(Pal.AOD_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 316 + oy, fB38, botStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Pre-Start Lobby (18px+ Bezel Clearance)

    private function drawLobby(dc as Graphics.Dc, nowMs as Number, isMetricWeight as Boolean) as Void {
        var hrmState = mSession.hrm.state();
        var hrmOk = (hrmState == HrmManager.STATE_CONNECTED);
        var hrmRec = (hrmState == HrmManager.STATE_RECONNECTING);
        var gpsOk = mSession.isGpsLocked();

        // 1. Dual Top Sensor Gate Tiles (y = 56..134, x = 96..222 & 232..358, r = 16 -> 18px bezel clearance!)
        var hrmCol = hrmOk ? Pal.HRM_OK : (hrmRec ? Pal.HRM_SEARCH : Pal.HRM_DROP);
        var hrmFill = hrmOk ? Pal.HRM_OK_BG : (hrmRec ? Pal.HRM_SEARCH_BG : Pal.HRM_DROP_BG);
        drawPill(dc, 96, 56, 126, 78, 16, hrmFill, hrmCol, 2);
        drawIcon(dc, 128, 80, "C", hrmCol);
        dc.setColor(hrmCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(176, 80, fB24, "HRM", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var hr = mSession.effectiveHeartRate();
        var hrmSub = hrmOk
            ? ((hr != null && (hr as Number) > 0) ? ((hr as Number).format("%d") + " BPM") : "LOCKED")
            : (hrmRec ? "RETRY" : "FIND");
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(159, 112, fB28, hrmSub, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var gpsCol = gpsOk ? Pal.HRM_OK : Pal.HRM_SEARCH;
        var gpsFill = gpsOk ? Pal.HRM_OK_BG : Pal.HRM_SEARCH_BG;
        drawPill(dc, 232, 56, 126, 78, 16, gpsFill, gpsCol, 2);
        drawIcon(dc, 264, 80, "G", gpsCol);
        dc.setColor(gpsCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(312, 80, fB24, "GPS", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(gpsOk ? Pal.INK : gpsCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(295, 112, fB28, gpsOk ? "LOCKED" : "WAIT", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 2. Center 3-Mode Carousel Card: < ROAD / GRAVEL / MTB > (y = 144..242, zero duplicate mode text!)
        var mode = mSession.mode();
        var modeAccent = (mode == CyclingSession.MODE_ROAD)
            ? Pal.CYAN
            : ((mode == CyclingSession.MODE_GRAVEL) ? Pal.GOLD : Pal.MINT);
        drawPill(dc, 48, 144, 358, 98, 22, Pal.CARD_BG, modeAccent, 2);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(70, 180, fB38, "<", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(384, 180, fB38, ">", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(modeAccent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 180, fB44, mSession.modeName(), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var subDesc = (mode == CyclingSession.MODE_ROAD)
            ? "TARMAC · Crr 0.0045"
            : ((mode == CyclingSession.MODE_GRAVEL) ? "MIXED DIRT · Crr 0.0068" : "TRAIL · Crr 0.0200");
        dc.setColor(Pal.DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 220, fB24, subDesc, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. Quick-Tap Option Pills (y = 254..304): crisp interactive borders & self-explanatory labels
        var bikeLbl = "BIKE " + Fmt.weightCompact(mSession.effectiveBikeKg(), isMetricWeight);
        drawPill(dc, 56, 254, 166, 50, 16, Pal.CARD_HI, 0x455874, 2);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(139, 279, fB24, bikeLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var awakeOn = mSession.maxAwakeEnabled();
        drawPill(dc, 232, 254, 166, 50, 16, awakeOn ? 0x08222C : Pal.CARD_HI, awakeOn ? Pal.CYAN : 0x455874, 2);
        dc.setColor(awakeOn ? Pal.CYAN : Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(315, 279, fB24, awakeOn ? "SCRN: 48S" : "SCRN: STD", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 4. Bottom Start CTA Pill (y = 316..392, w = 276, h = 76, r = 38 -> 29px clean bezel clearance!)
        var sleeping = mSession.isLobbySleeping();
        var armed = mSession.isWristOverrideArmed();
        var ctaFill = sleeping ? Pal.CARD_BG : (hrmOk ? (gpsOk ? Pal.HRM_OK : Pal.CARD_BG) : (armed ? Pal.HRM_DROP : Pal.CARD_BG));
        var ctaBorder = sleeping ? Pal.DIM : (hrmOk ? (gpsOk ? Pal.HRM_OK : Pal.HRM_SEARCH) : Pal.HRM_DROP);
        var ctaInk = sleeping ? Pal.DIM : (hrmOk ? (gpsOk ? 0x05080D : Pal.HRM_SEARCH) : (armed ? 0x05080D : 0xFF7B88));
        var ctaTxt = sleeping
            ? "TAP TO WAKE"
            : (hrmOk ? ("START " + mSession.modeName()) : (armed ? "CONFIRM WRIST" : "WAIT FOR HRM"));

        if (!sleeping && !hrmOk && !armed && Fmt.pulseSecondOn(nowMs)) {
            ctaBorder = 0xFF7B88;
        }
        drawPill(dc, 89, 316, 276, 76, 38, ctaFill, ctaBorder, 3);
        dc.setColor(ctaInk, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 354, fitBannerFont(dc, ctaTxt, 244), ctaTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Active Workout Header + Page Router

    private function drawActiveWorkout(
        dc as Graphics.Dc,
        nowMs as Number,
        isMetricDist as Boolean,
        isMetricElev as Boolean
    ) as Void {
        drawActiveHeader(dc, nowMs);

        var page = mSession.page();
        if (page == CyclingSession.PAGE_HR_TREND) {
            drawPageHrTrend(dc);
        } else if (page == CyclingSession.PAGE_SPEED_POWER) {
            drawPageSpeedPower(dc, isMetricDist);
        } else if (page == CyclingSession.PAGE_ZONES) {
            drawPageZones(dc);
        } else if (page == CyclingSession.PAGE_STAMINA) {
            drawPageStamina(dc);
        } else {
            drawPageClimbPower(dc, isMetricElev);
        }

        if (mSession.phase() == CyclingSession.PHASE_PAUSED) {
            var pBanner = mSession.isPausePromptPending() ? "STILL EXERCISING?" : "START · RESUME";
            var pW = mSession.isPausePromptPending() ? 228 : 198;
            drawPill(dc, CX - (pW / 2), 392, pW, 36, 18, Pal.HRM_SEARCH, Pal.HRM_SEARCH, 0);
            dc.setColor(0x05080D, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 410, fB24, pBanner, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    private function drawActiveHeader(dc as Graphics.Dc, nowMs as Number) as Void {
        var count = CyclingSession.PAGE_COUNT;
        var activePage = mSession.page();
        var dotStep = 18;
        var startX = CX - (((count - 1) * dotStep) / 2).toNumber();
        for (var i = 0; i < count; i++) {
            var dx = startX + i * dotStep;
            dc.setColor((i == activePage) ? Pal.INK : 0x48566B, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(dx, 24, (i == activePage) ? 4 : 3);
        }

        // Twin Status Capsules (y = 44..78): Left [ STRAP ] | Right [ GPS (reticle "G") / PAUSED ]
        var hrmState = mSession.hrm.state();
        var strapOk = (hrmState == HrmManager.STATE_CONNECTED);
        var strapRec = (hrmState == HrmManager.STATE_RECONNECTING);

        if (strapOk) {
            drawPill(dc, 108, 44, 114, 34, 12, Pal.HRM_OK_BG, Pal.HRM_OK, 2);
            drawIcon(dc, 130, 61, "C", Pal.HRM_OK);
            dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(178, 61, fB24, "STRAP", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else if (strapRec) {
            drawPill(dc, 108, 44, 114, 34, 12, Pal.HRM_SEARCH, Pal.HRM_SEARCH, 0);
            dc.setColor(0x05080D, Graphics.COLOR_TRANSPARENT);
            dc.drawText(165, 61, fB24, "SYNC", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var flash = Fmt.pulseSecondOn(nowMs);
            drawPill(dc, 108, 44, 114, 34, 12, Pal.HRM_DROP, flash ? Pal.INK : Pal.HRM_DROP, 2);
            dc.setColor(0x05080D, Graphics.COLOR_TRANSPARENT);
            dc.drawText(165, 61, fB24, "NO HRM", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        if (mSession.phase() == CyclingSession.PHASE_PAUSED) {
            var pTxt = mSession.isPausePromptPending() ? "STILL?" : "PAUSED";
            drawPill(dc, 232, 44, 114, 34, 12, Pal.HRM_SEARCH, Pal.HRM_SEARCH, 0);
            dc.setColor(0x05080D, Graphics.COLOR_TRANSPARENT);
            dc.drawText(289, 61, fB24, pTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var gpsOk = mSession.isGpsLocked();
            var gpsCol = gpsOk ? Pal.HRM_OK : Pal.HRM_SEARCH;
            var gpsFill = gpsOk ? Pal.HRM_OK_BG : Pal.HRM_SEARCH_BG;
            drawPill(dc, 232, 44, 114, 34, 12, gpsFill, gpsCol, 2);
            drawIcon(dc, 256, 61, "G", gpsCol);
            dc.setColor(gpsCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(302, 61, fB24, gpsOk ? "GPS" : "WAIT", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    // ------------------------------------------------------------------ Page 1: HR, Biking Zone, Avg HR & Full HR Trend

    private function drawPageHrTrend(dc as Graphics.Dc) as Void {
        var strapOk = mSession.hrm.isConnected();
        var hr = mSession.effectiveHeartRate();
        var hasHr = (hr != null && (hr as Number) > 0);
        var zone = hasHr ? mSession.zones.zoneForBpm(hr) : -1;

        var hrStr = hasHr ? (hr as Number).format("%d") : "--";
        var hrCol = Pal.SUBTLE;
        if (hasHr) {
            hrCol = strapOk ? Pal.INK : Pal.HRM_DROP;
        }

        var hrW = dc.getTextWidthInPixels(hrStr, fB134);
        var badgeW = strapOk ? 66 : 92;
        var gap = 12;
        var startX = CX - ((hrW + gap + badgeW) / 2).toNumber();

        dc.setColor(hrCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX, 144, fB134, hrStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var bx = startX + hrW + gap;
        if (strapOk) {
            var zCol = (zone >= 1) ? Pal.zoneColor(zone) : Pal.Z0;
            var zTxt = (zone >= 1) ? ("Z" + zone.format("%d")) : ((zone == 0) ? "<Z1" : "BPM");
            drawPill(dc, bx, 114, badgeW, 44, 12, zCol, zCol, 0);
            dc.setColor(0x05080D, Graphics.COLOR_TRANSPARENT);
            dc.drawText(bx + (badgeW / 2), 136, fB28, zTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(bx + (badgeW / 2), 174, fB24, "BPM", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            drawPill(dc, bx, 124, badgeW, 40, 12, Pal.HRM_DROP, Pal.HRM_DROP, 0);
            dc.setColor(0x05080D, Graphics.COLOR_TRANSPARENT);
            dc.drawText(bx + (badgeW / 2), 144, fB24, "WRIST", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        var avgHr = mSession.liveAverageHeartRate();
        var avgStr = (avgHr != null && (avgHr as Number) > 0) ? ("AVG " + (avgHr as Number).format("%d") + " BPM") : "AVG -- BPM";
        dc.setColor(Pal.DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 206, fB24, avgStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Full-Ride HR Curve Card (x = 66..388, y = 228..370, r = 18 -> 19px safe bezel clearance!)
        drawHrTrendCard(dc, 66, 228, 322, 142, hasHr ? hr : null);
    }

    private function drawHrTrendCard(
        dc as Graphics.Dc,
        x0 as Number,
        y0 as Number,
        w as Number,
        h as Number,
        liveHr as Number?
    ) as Void {
        drawPill(dc, x0, y0, w, h, 18, 0x081018, Pal.CARD_BORDER, 2);

        var series = mSession.hrSeries;
        var n = series.count();
        var hasLive = (liveHr != null && (liveHr as Number) > 0);
        if (n <= 0 && !hasLive) {
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(x0 + (w / 2), y0 + (h / 2), fB24, "COLLECTING HR...", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        var minV = 9999;
        var maxV = -9999;
        var vals = series.values();
        for (var i = 0; i < n; i++) {
            var v = vals[i];
            if (v != FullSeriesBuffer.MISSING && v > 0) {
                if (v < minV) { minV = v; }
                if (v > maxV) { maxV = v; }
            }
        }
        if (hasLive) {
            var lv = liveHr as Number;
            if (lv < minV) { minV = lv; }
            if (lv > maxV) { maxV = lv; }
        }
        if (minV > maxV) {
            minV = 60;
            maxV = 160;
        }

        var span = maxV - minV;
        var pad = (span < 12) ? ((16 - span) / 2).toNumber() : 4;
        var lo = minV - pad;
        var hi = maxV + pad;
        if (hi <= lo) { hi = lo + 10; }

        var padLeft = 18;
        var gutterRight = 64;
        var plotW = w - padLeft - gutterRight;
        var yTop = y0 + 16;
        var yBot = y0 + h - 16;
        var plotH = yBot - yTop;

        dc.setColor(0x1D2838, Graphics.COLOR_TRANSPARENT);
        var midYLine = yTop + (plotH / 2);
        for (var dx = x0 + padLeft; dx < x0 + padLeft + plotW; dx += 12) {
            dc.drawLine(dx, midYLine, dx + 6, midYLine);
        }

        var yMaxLbl = yBot - Fmt.round(((maxV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
        var yMinLbl = yBot - Fmt.round(((minV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
        if (yMaxLbl < y0 + 20) { yMaxLbl = y0 + 20; }
        if (yMinLbl > y0 + h - 20) { yMinLbl = y0 + h - 20; }
        if (yMinLbl - yMaxLbl < 34) {
            yMaxLbl = y0 + 20;
            yMinLbl = y0 + h - 20;
        }

        var maxTxt = maxV.format("%d");
        var minTxt = minV.format("%d");
        var rightEdgeX = x0 + w - 12;
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rightEdgeX - dc.getTextWidthInPixels(maxTxt, fB24), yMaxLbl, fB24, maxTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rightEdgeX - dc.getTextWidthInPixels(minTxt, fB24), yMinLbl, fB24, minTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var totalPts = hasLive ? (n + 1) : n;
        var denom = (totalPts > 1) ? (totalPts - 1).toFloat() : 1.0f;
        var prevX = -1;
        var prevY = -1;
        var prevCol = Pal.HRM_OK;
        var lastX = -1;
        var lastY = -1;
        var lastCol = Pal.HRM_OK;

        dc.setPenWidth(4);
        for (var k = 0; k < totalPts; k++) {
            var v2 = (k < n) ? vals[k] : (liveHr as Number);
            if (v2 == FullSeriesBuffer.MISSING || v2 <= 0) {
                prevX = -1;
                continue;
            }
            var px = x0 + padLeft + Fmt.round((k.toFloat() / denom) * plotW.toFloat());
            var py = yBot - Fmt.round(((v2 - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
            var col = Pal.zoneColor(mSession.zones.zoneForBpm(v2));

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
            dc.setColor(lastCol, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(lastX, lastY, 6);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(lastX, lastY, 2);
        }
    }

    // ------------------------------------------------------------------ Page 2: Speed Hero + Equator Power Pill + Distance & Time

    private function drawPageSpeedPower(dc as Graphics.Dc, isMetricDist as Boolean) as Void {
        // 1. Massive Crisp White Speedometer Hero
        var spdMps = mSession.liveSpeedMps();
        var spdStr = Fmt.speedValue(spdMps, isMetricDist);
        var hasSpd = (spdMps != null && (spdMps as Float) >= 0.25f);
        var spdLbl = isMetricDist ? "SPEED · KPH" : "SPEED · MPH";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 102, fB24, spdLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var spdFont = (dc.getTextWidthInPixels(spdStr, fB112) <= 320) ? fB112 : fB96;
        dc.setColor(hasSpd ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 158, spdFont, spdStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 2. Tight Equator Current Power Readout Pill (x = 95..359, y = 210..256, unified semantic power color!)
        var pe = mSession.power;
        var pSrc = pe.powerSource();
        var watts = pe.displayWatts();
        var isEst = pe.isPowerEstimate();

        var pTag = "POWER";
        var pCol = Pal.SUBTLE;
        var pFill = Pal.CARD_BG;
        var pBorder = Pal.CARD_BORDER;

        if (pSrc == CyclingPowerEngine.POWER_SRC_METER) {
            pTag = "PWR";
            pCol = Pal.CYAN;
            pFill = 0x06202A;
            pBorder = Pal.CYAN;
        } else if (pSrc == CyclingPowerEngine.POWER_SRC_CLIMB_VP) {
            pTag = "CLIMB";
            pCol = Pal.HRM_OK;
            pFill = Pal.HRM_OK_BG;
            pBorder = Pal.HRM_OK;
        } else if (pSrc == CyclingPowerEngine.POWER_SRC_FLAT_VP) {
            pTag = "EST";
            pCol = Pal.SKY;
            pFill = 0x0B1522;
            pBorder = 0x2F4868;
        } else if (pSrc == CyclingPowerEngine.POWER_SRC_COAST) {
            pTag = "COAST";
            pCol = Pal.SUBTLE;
        }

        drawPill(dc, 95, 210, 264, 46, 14, pFill, pBorder, 2);
        dc.setColor(pCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(114, 233, fB24, pTag, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var wStr = Fmt.wattsDisplay(watts, isEst);
        var wFont = (dc.getTextWidthInPixels(wStr, fB44) <= 156) ? fB44 : fB38;
        var wValCol = (pSrc == CyclingPowerEngine.POWER_SRC_COAST || pSrc == CyclingPowerEngine.POWER_SRC_NONE) ? Pal.SUBTLE : pCol;
        dc.setColor(wValCol, Graphics.COLOR_TRANSPARENT);
        var wTw = dc.getTextWidthInPixels(wStr, wFont);
        dc.drawText(342 - wTw, 233, wFont, wStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. Lower 2-Column Split: Distance | Active Time (large balanced typography, trimmed divider!)
        drawHDivider(dc, 268, 170);
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 276, CX, 366);
        dc.setPenWidth(1);

        var rawDistM = mSession.liveDistanceMeters();
        var hasDist = (rawDistM != null && (rawDistM as Float) >= 0.0f);
        var distStr = hasDist ? Fmt.distance(rawDistM, isMetricDist) : "--";
        var distLbl = isMetricDist ? "DIST · KM" : "DIST · MI";

        var ai = mSession.activityInfo();
        var timerMs = (ai != null && ai.timerTime != null && (ai.timerTime as Number) > 0)
            ? (ai.timerTime as Number)
            : (mSession.activeSeconds() * 1000);
        var timerStr = Fmt.timerHMS(timerMs);

        var botFont = fitMatchedSplitFontCap56(dc, distStr, timerStr, 152);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 286, fB24, distLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(hasDist ? Pal.CYAN : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 338, botFont, distStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 286, fB24, "TIME", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.GOLD, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 338, botFont, timerStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Page 3: Cumulative Biking Zone Minutes

    private function drawPageZones(dc as Graphics.Dc) as Void {
        var hasZones = mSession.zones.hasValidZones();
        var curHr = mSession.effectiveHeartRate();
        var activeZone = mSession.zones.zoneForBpm(curHr);
        var maxSec = mSession.zones.maxZoneSeconds();
        if (maxSec < 1) { maxSec = 1; }

        // Generous 16px pill-to-bar gap + 26px bar-to-time gap so active Z4 pill and 1h05m NEVER crowd!
        var badgeCenterX = 72;
        var barX = 112;
        var barW = 168; // x = 112..280
        var colonX = 356;
        var timeRightX = 394;

        for (var idx = 0; idx < 5; idx++) {
            var z = 5 - idx;
            var ry = 112 + idx * 56; // 112, 168, 224, 280, 336
            var zCol = Pal.zoneColor(z);
            var zSec = hasZones ? mSession.zones.zoneSeconds(z) : 0;
            var isCur = (hasZones && z == activeZone);

            var zTxt = "Z" + z.format("%d");
            if (isCur) {
                drawPill(dc, badgeCenterX - 24, ry - 19, 48, 38, 10, zCol, zCol, 0);
                dc.setColor(0x05070A, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeCenterX, ry, fB28, zTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                dc.setColor(hasZones ? zCol : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(badgeCenterX, ry, fB38, zTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }

            dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(barX, ry - 11, barW, 22, 7);
            if (hasZones && zSec > 0) {
                var fillW = Fmt.round((zSec.toFloat() / maxSec.toFloat()) * barW.toFloat());
                if (fillW < 10) { fillW = 10; }
                if (fillW > barW) { fillW = barW; }
                dc.setColor(zCol, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(barX, ry - 11, fillW, 22, 7);
            }

            if (!hasZones) {
                dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
                var naW = dc.getTextWidthInPixels("--:--", fB38);
                dc.drawText(timeRightX - naW, ry, fB38, "--:--", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                dc.setColor((zSec > 0 || isCur) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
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

        // Clean total in-zone footer balancing lower circular space (y = 386)
        var totStr = "IN ZONES · " + Fmt.zoneTimeCompact(mSession.zones.totalInZonesSeconds());
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 386, fB24, totStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ------------------------------------------------------------------ Page 4: Unified 2-Layer Video-Game Stamina Bar

    private function drawPageStamina(dc as Graphics.Dc) as Void {
        var ce = mSession.cardio;
        var pe = mSession.power;
        var strapOk = mSession.hrm.isConnected();
        var stam = strapOk ? mSession.effectiveStaminaPct() : null;
        var capPct = pe.durabilityCeilingPct();
        var hasCapDrop = (capPct < 100);
        var a1 = strapOk ? ce.dfaAlpha1() : null;
        var br = strapOk ? ce.breathingRateBrpm() : null;
        var stState = ce.staminaState();

        // 1. Explicit Metric Title ("STAMINA", y = 98) so 36% is NEVER misread as "Heat Drift = 36%"!
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 98, fB24, "STAMINA", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 2. Dead-Center Optical Stamina Hero ("36%" centered at CX = 227, y = 148)
        var hasStam = (stam != null);
        var stamVal = hasStam ? (stam as Number) : 0;
        var heroCol = hasStam ? staminaAccentForPct(stamVal) : Pal.SUBTLE;
        var numStr = hasStam ? stamVal.format("%d") : "--";
        var numFont = hasStam
            ? ((dc.getTextWidthInPixels(numStr, fB112) <= 230) ? fB112 : fB96)
            : fB96;
        var numW = dc.getTextWidthInPixels(numStr, numFont);
        var pctW = dc.getTextWidthInPixels("%", fB44);
        var gap = 6;
        var startX = CX - ((numW + gap + pctW) / 2).toNumber();

        dc.setColor(heroCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX, 148, numFont, numStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(hasStam ? heroCol : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + numW + gap, 136, fB44, "%", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3. Cause / State + Max-Tank Ceiling Line (y = 200) directly above the continuous RPG bar
        var stateTxt = "STRAP REQUIRED";
        var stateCol = Pal.HRM_DROP;
        if (strapOk) {
            if (stState == DfaStaminaEngine.STAM_WALL) {
                stateTxt = hasCapDrop ? ("REDLINE · CAP " + capPct.format("%d") + "%") : "REDLINE · WALL";
                stateCol = Pal.HRM_DROP;
            } else if (stState == DfaStaminaEngine.STAM_DRIFT) {
                stateTxt = hasCapDrop ? ("TEMPO · CAP " + capPct.format("%d") + "%") : "TEMPO · HEAVY";
                stateCol = Pal.AMBER;
            } else if (stState == DfaStaminaEngine.STAM_SURGE) {
                var sBase = (pe.powerSource() == CyclingPowerEngine.POWER_SRC_CLIMB_VP) ? "CLIMB SURGE" : "PACE SURGE";
                stateTxt = hasCapDrop ? (sBase + " · CAP " + capPct.format("%d") + "%") : sBase;
                stateCol = Pal.HRM_SEARCH;
            } else if (stState == DfaStaminaEngine.STAM_CRUISE && stam != null) {
                if (capPct <= 90) {
                    stateTxt = "FUEL DRIFT · CAP " + capPct.format("%d") + "%";
                    stateCol = Pal.AMBER;
                } else if (hasCapDrop) {
                    stateTxt = "CRUISE · CAP " + capPct.format("%d") + "%";
                    stateCol = Pal.HRM_OK;
                } else {
                    stateTxt = "ALL-DAY CRUISE";
                    stateCol = Pal.HRM_OK;
                }
            } else if (stState == DfaStaminaEngine.STAM_NOISY) {
                stateTxt = "SIGNAL NOISY";
                stateCol = Pal.HRM_SEARCH;
            } else {
                var synced = ce.dfaWindowBeats();
                if (synced >= DfaStaminaEngine.DFA_MIN_BEATS) {
                    synced = DfaStaminaEngine.DFA_MIN_BEATS - 1;
                }
                stateTxt = "SYNC R-R · " + synced.format("%d") + "/" + DfaStaminaEngine.DFA_MIN_BEATS.format("%d");
                stateCol = Pal.SKY;
            }
        }
        dc.setColor(stateCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 200, fitBannerFont(dc, stateTxt, 336), stateTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 4. Precision Continuous 2-Layer RPG Stamina + Exact-Proportion Durability Cap Bar (x = 59..395, y = 224..248)
        drawTwoLayerStaminaBar(dc, 59, 224, 336, 24, stam, capPct, strapOk ? ce.dfaWindowBeats() : 0);

        // 5. Lower 2-Column Physiological Engine Split: DFA A1 | BR / MIN
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 268, CX, 372);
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

        var botFont = fitMatchedSplitFont(dc, a1Str, brStr, 144);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(138, 282, fB24, "DFA A1", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(a1Col, Graphics.COLOR_TRANSPARENT);
        dc.drawText(138, 336, botFont, a1Str, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(316, 282, fB24, "BR / MIN", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(brCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(316, 336, botFont, brStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Continuous 2-Layer Elden-Ring-Style Stamina Tank:
    //   - Left fill: exact proportional Current Stamina (0..stamPct%)
    //   - Middle dark track: open recoverable tank (stamPct%..capPct%) with subtle interior quarter marks
    //   - Right hatched crimson zone: exact proportional Durability Max-Tank Cap (capPct%..100%)
    private function drawTwoLayerStaminaBar(
        dc as Graphics.Dc,
        x0 as Number,
        y0 as Number,
        barW as Number,
        barH as Number,
        stamPct as Number?,
        capPct as Number,
        warmupBeats as Number
    ) as Void {
        // Base open tank container
        drawPill(dc, x0, y0, barW, barH, 8, 0x0E1622, 0x2B3B52, 2);

        var innerX = x0 + 3;
        var innerY = y0 + 3;
        var innerW = barW - 6;
        var innerH = barH - 6;

        // Subtle interior 25% / 50% / 75% reference notches inside dark track
        dc.setColor(0x223044, Graphics.COLOR_TRANSPARENT);
        for (var q = 1; q <= 3; q++) {
            var qx = innerX + ((innerW * q) / 4).toNumber();
            dc.drawLine(qx, innerY + 2, qx, innerY + innerH - 2);
        }

        // Exact proportional Durability-Locked right cap zone (capPct%..100%)
        var capPx = innerW;
        if (capPct < 100) {
            capPx = Fmt.round((capPct.toFloat() / 100.0f) * innerW.toFloat());
            if (capPx < 16) { capPx = 16; }
            if (capPx > innerW - 14) { capPx = innerW - 14; }
            var lockX = innerX + capPx + 2;
            var lockW = (innerX + innerW) - lockX;
            if (lockW > 4) {
                dc.setColor(0x4A121C, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(lockX, innerY, lockW, innerH, 5);
                // Crisp diagonal crimson hatch lines inside locked zone
                dc.setPenWidth(2);
                dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
                for (var hx = lockX + 4; hx < lockX + lockW - 2; hx += 10) {
                    var xEnd = hx + 7;
                    if (xEnd > lockX + lockW - 2) { xEnd = lockX + lockW - 2; }
                    dc.drawLine(hx, innerY + innerH - 2, xEnd, innerY + 2);
                }
                // Crisp crimson ceiling wall separated cleanly by 2px from open track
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
            fillCol = staminaAccentForPct(sv);
            if (sv > 0) {
                fillW = Fmt.round((sv.toFloat() / 100.0f) * innerW.toFloat());
                if (fillW < 8) { fillW = 8; }
                if (fillW > capPx - 2) { fillW = capPx - 2; }
            }
        } else if (warmupBeats > 0) {
            var wb = (warmupBeats >= DfaStaminaEngine.DFA_MIN_BEATS) ? (DfaStaminaEngine.DFA_MIN_BEATS - 1) : warmupBeats;
            fillW = Fmt.round((wb.toFloat() / DfaStaminaEngine.DFA_MIN_BEATS.toFloat()) * innerW.toFloat());
            if (fillW > capPx - 2) { fillW = capPx - 2; }
        }
        if (fillW > 0) {
            dc.setColor(fillCol, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(innerX, innerY, fillW, innerH, 5);
        }
    }

    // ------------------------------------------------------------------ Page 5: Climb, Power & Strain Correlation

    private function drawPageClimbPower(dc as Graphics.Dc, isMetricElev as Boolean) as Void {
        var pe = mSession.power;
        var uShort = isMetricElev ? "M" : "FT";

        // 1. Dual-Trace Shaded Elevation + Rising 0..100% Strain Card (x = 58..396, y = 88..244)
        drawElevAndStrainCard(dc, 58, 88, 338, 156);

        drawHDivider(dc, 254, 170);
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 264, CX, 376);
        dc.setPenWidth(1);

        // 2. Lower 2-Column Split: Ascent (Sky/White) vs Climb Power (Emerald/Cyan/Gold) for crisp scan contrast
        var ascVal = Fmt.ascentValue(mSession.liveAscentMeters(), isMetricElev);
        var pSrc = pe.powerSource();
        var isLiveClimb = (pSrc == CyclingPowerEngine.POWER_SRC_CLIMB_VP || pSrc == CyclingPowerEngine.POWER_SRC_METER);
        var climbW = isLiveClimb ? pe.displayWatts() : pe.climbAvgWatts();
        var isEst = (pSrc != CyclingPowerEngine.POWER_SRC_METER);
        var rightLbl = isLiveClimb
            ? ((pSrc == CyclingPowerEngine.POWER_SRC_METER) ? "POWER · W" : "CLIMB · W")
            : ((climbW != null) ? "CLIMB AVG" : "CLIMB · W");
        var rightCol = isLiveClimb
            ? ((pSrc == CyclingPowerEngine.POWER_SRC_METER) ? Pal.CYAN : Pal.HRM_OK)
            : ((climbW != null) ? Pal.GOLD : Pal.SUBTLE);
        var rightVal = Fmt.wattsShort(climbW, isEst);

        var botFont = fitMatchedSplitFont(dc, ascVal, rightVal, 134);

        drawIcon(dc, 72, 278, "U", Pal.SKY);
        dc.setColor(Pal.SKY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(148, 278, fB24, "ASCENT · " + uShort, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(138, 332, botFont, ascVal, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(rightCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(316, 278, fB24, rightLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(316, 332, botFont, rightVal, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawElevAndStrainCard(
        dc as Graphics.Dc,
        x0 as Number,
        y0 as Number,
        w as Number,
        h as Number
    ) as Void {
        drawPill(dc, x0, y0, w, h, 16, 0x081018, Pal.CARD_BORDER, 2);

        // Two color-keyed legend headers: Left Slate-Blue = Terrain Backdrop | Right = 0..100% Strain Foreground
        var gRound = mSession.power.gradePercentRounded();
        var elevHdr = "ELEV";
        if (gRound != null) {
            var gv = gRound as Number;
            elevHdr = "ELEV " + ((gv > 0) ? ("+" + gv.format("%d") + "%") : (gv.format("%d") + "%"));
        }
        dc.setColor(0x88A2C0, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0 + 14, y0 + 18, fB24, elevHdr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var strapOk = mSession.hrm.isConnected();
        var liveStrain = strapOk ? mSession.cardio.strainPct() : null;
        var strHdr = (liveStrain != null) ? ("STRAIN " + (liveStrain as Number).format("%d") + "%") : "STRAIN --";
        var strHdrCol = (liveStrain != null) ? strainAccentForPct(liveStrain as Number) : Pal.SUBTLE;
        dc.setColor(strHdrCol, Graphics.COLOR_TRANSPARENT);
        var shW = dc.getTextWidthInPixels(strHdr, fB24);
        dc.drawText(x0 + w - 12 - shW, y0 + 18, fB24, strHdr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // Explicit right-side Strain Y-axis gutter (100% / 0%) with generous clearance below header
        var padL = 16;
        var gutterR = 62;
        var plotW = w - padL - gutterR;
        var yTop = y0 + 40;
        var yBot = y0 + h - 14;
        var plotH = yBot - yTop;

        var yVt1 = yBot - Fmt.round(0.45f * plotH.toFloat());
        var yVt2 = yBot - Fmt.round(0.82f * plotH.toFloat());
        dc.setColor(0x28364A, Graphics.COLOR_TRANSPARENT);
        for (var gx = x0 + padL; gx < x0 + padL + plotW; gx += 12) {
            dc.drawLine(gx, yVt1, gx + 5, yVt1);
        }
        dc.setColor(0x471B24, Graphics.COLOR_TRANSPARENT);
        for (var rx = x0 + padL; rx < x0 + padL + plotW; rx += 12) {
            dc.drawLine(rx, yVt2, rx + 5, yVt2);
        }

        // Right Y-axis strain scale bounds (consistent "%" formatting on both 100% and 0%!)
        var axRightX = x0 + w - 10;
        dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
        var t100 = "100%";
        dc.drawText(axRightX - dc.getTextWidthInPixels(t100, fR23), yTop + 10, fR23, t100, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        var t0 = "0%";
        dc.drawText(axRightX - dc.getTextWidthInPixels(t0, fR23), yBot - 6, fR23, t0, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // Layer 1: Subtle Slate-Charcoal Terrain Backdrop (capped to bottom 65% of plotH so it never
        // competes with the bright foreground Strain line or touches the 100% Strain ceiling!)
        var elevSeries = mSession.elevSeries;
        var en = elevSeries.count();
        if (en >= 2) {
            var eVals = elevSeries.values();
            var eMin = 999999;
            var eMax = -999999;
            for (var i = 0; i < en; i++) {
                var ev = eVals[i];
                if (ev != FullSeriesBuffer.MISSING) {
                    if (ev < eMin) { eMin = ev; }
                    if (ev > eMax) { eMax = ev; }
                }
            }
            if (eMin <= eMax) {
                var eSpan = eMax - eMin;
                var ePad = (eSpan < 10) ? 5 : ((eSpan * 12) / 100).toNumber();
                var eLo = eMin - ePad;
                var eHi = eMax + ePad;
                if (eHi <= eLo) { eHi = eLo + 10; }
                var capN = (en < PLOT_CAP) ? en : PLOT_CAP;

                for (var s = 0; s < capN; s++) {
                    var cVal = eVals[s];
                    if (cVal == FullSeriesBuffer.MISSING) {
                        mPlotSmooth[s] = -999999.0f;
                    } else {
                        var acc = cVal.toFloat() * 6.0f;
                        var wSum = 6.0f;
                        if (s >= 1 && eVals[s - 1] != FullSeriesBuffer.MISSING) { acc += eVals[s - 1].toFloat() * 4.0f; wSum += 4.0f; }
                        if (s + 1 < capN && eVals[s + 1] != FullSeriesBuffer.MISSING) { acc += eVals[s + 1].toFloat() * 4.0f; wSum += 4.0f; }
                        if (s >= 2 && eVals[s - 2] != FullSeriesBuffer.MISSING) { acc += eVals[s - 2].toFloat(); wSum += 1.0f; }
                        if (s + 2 < capN && eVals[s + 2] != FullSeriesBuffer.MISSING) { acc += eVals[s + 2].toFloat(); wSum += 1.0f; }
                        mPlotSmooth[s] = acc / wSum;
                    }
                }

                var elevPlotH = (plotH.toFloat() * 0.64f);
                var eDen = (capN > 1) ? (capN - 1).toFloat() : 1.0f;
                for (var j = 0; j < capN; j++) {
                    mPlotX[j] = x0 + padL + Fmt.round((j.toFloat() / eDen) * plotW.toFloat());
                    if (mPlotSmooth[j] < -999000.0f) {
                        mPlotY[j] = -1;
                    } else {
                        var py = yBot - Fmt.round(((mPlotSmooth[j] - eLo.toFloat()) / (eHi - eLo).toFloat()) * elevPlotH);
                        if (py < yTop) { py = yTop; }
                        if (py > yBot) { py = yBot; }
                        mPlotY[j] = py;
                    }
                }

                if (dc has :setAntiAlias) { dc.setAntiAlias(false); }
                dc.setColor(0x162231, Graphics.COLOR_TRANSPARENT);
                for (var f = 1; f < capN; f++) {
                    if (mPlotY[f - 1] >= 0 && mPlotY[f] >= 0) {
                        var x1 = mPlotX[f - 1];
                        var x2 = mPlotX[f];
                        var y1 = mPlotY[f - 1];
                        var y2 = mPlotY[f];
                        var dxSpan = x2 - x1;
                        if (dxSpan <= 0) { dxSpan = 1; }
                        for (var cxFill = x1; cxFill <= x2; cxFill += 2) {
                            var frac = (cxFill - x1).toFloat() / dxSpan.toFloat();
                            var yf = y1 + Fmt.round((y2 - y1).toFloat() * frac);
                            if (yf < yBot) {
                                dc.fillRectangle(cxFill, yf, 2, yBot - yf);
                            }
                        }
                    }
                }
                if (dc has :setAntiAlias) { dc.setAntiAlias(true); }

                dc.setPenWidth(1);
                dc.setColor(0x4E6884, Graphics.COLOR_TRANSPARENT);
                for (var e = 1; e < capN; e++) {
                    if (mPlotY[e - 1] >= 0 && mPlotY[e] >= 0) {
                        dc.drawLine(mPlotX[e - 1], mPlotY[e - 1], mPlotX[e], mPlotY[e]);
                    }
                }
            }
        }

        // Layer 2: Bold 4px Rising Cardiopulmonary Strain Curve (fixed 0..100% Y-axis)
        var sSeries = mSession.strainSeries;
        var sn = sSeries.count();
        var sVals = sSeries.values();
        var totalS = (liveStrain != null) ? (sn + 1) : sn;
        if (totalS >= 2) {
            var sDen = (totalS - 1).toFloat();
            var prevSx = -1;
            var prevSy = -1;
            var prevSc = Pal.HRM_OK;
            var lastSx = -1;
            var lastSy = -1;
            var lastSc = Pal.HRM_OK;

            dc.setPenWidth(4);
            for (var k = 0; k < totalS; k++) {
                var sv = (k < sn) ? sVals[k] : (liveStrain as Number);
                if (sv == FullSeriesBuffer.MISSING || sv < 0) {
                    prevSx = -1;
                    continue;
                }
                if (sv > 100) { sv = 100; }
                var sx = x0 + padL + Fmt.round((k.toFloat() / sDen) * plotW.toFloat());
                var sy = yBot - Fmt.round((sv.toFloat() / 100.0f) * plotH.toFloat());
                var sc = strainAccentForPct(sv);
                if (prevSx >= 0) {
                    var mx = Fmt.round((prevSx + sx).toFloat() / 2.0f);
                    var my = Fmt.round((prevSy + sy).toFloat() / 2.0f);
                    dc.setColor(prevSc, Graphics.COLOR_TRANSPARENT);
                    dc.drawLine(prevSx, prevSy, mx, my);
                    dc.setColor(sc, Graphics.COLOR_TRANSPARENT);
                    dc.drawLine(mx, my, sx, sy);
                }
                prevSx = sx;
                prevSy = sy;
                prevSc = sc;
                lastSx = sx;
                lastSy = sy;
                lastSc = sc;
            }
            dc.setPenWidth(1);

            if (lastSx >= 0) {
                dc.setColor(lastSc, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(lastSx, lastSy, 6);
                dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(lastSx, lastSy, 2);
            }
        } else if (en < 2) {
            dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(x0 + (w / 2), y0 + (h / 2) + 8, fB24, "COLLECTING TERRAIN...", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    // ------------------------------------------------------------------ 3-Page Visually Distinct After-Action Report (0 Hz)

    private function drawSavedSummary(dc as Graphics.Dc, isMetricDist as Boolean, isMetricElev as Boolean) as Void {
        var sp = mSession.summaryPage();
        var count = CyclingSession.SUMMARY_PAGE_COUNT;
        var dotStep = 18;
        var startX = CX - (((count - 1) * dotStep) / 2).toNumber();
        for (var i = 0; i < count; i++) {
            dc.setColor((i == sp) ? Pal.HRM_OK : 0x48566B, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(startX + i * dotStep, 24, (i == sp) ? 4 : 3);
        }

        if (sp == CyclingSession.SUMMARY_TOTALS) {
            drawAarTotals(dc, isMetricDist);
        } else if (sp == CyclingSession.SUMMARY_EFFORT) {
            drawAarEffort(dc);
        } else {
            drawAarCardio(dc, isMetricElev);
        }

        drawPill(dc, 122, 370, 210, 48, 24, Pal.CARD_HI, Pal.HRM_OK, 2);
        dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 394, fB28, "DONE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawAarTotals(dc as Graphics.Dc, isMetricDist as Boolean) as Void {
        dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 64, fB28, mSession.modeName() + " SAVED", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var distM = mSession.savedDistM();
        var distStr = (distM != null) ? Fmt.distance(distM, isMetricDist) : "--";
        var distUnit = isMetricDist ? "DISTANCE · KM" : "DISTANCE · MI";
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 108, fB24, distUnit, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((distM != null) ? Pal.CYAN : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 174, (dc.getTextWidthInPixels(distStr, fB112) <= 340) ? fB112 : fB96, distStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        drawHDivider(dc, 240, 170);
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 250, CX, 354);
        dc.setPenWidth(1);

        var timeStr = Fmt.timerHMS(mSession.savedTimerMs());
        var avgSpd = mSession.savedAvgSpd();
        var spdStr = (avgSpd > 0.05f) ? Fmt.speedValue(avgSpd, isMetricDist) : "--";
        var spdLbl = isMetricDist ? "AVG KPH" : "AVG MPH";
        var botFont = fitMatchedSplitFont(dc, timeStr, spdStr, 134);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(138, 266, fB24, "TIME", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.GOLD, Graphics.COLOR_TRANSPARENT);
        dc.drawText(138, 320, botFont, timeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(316, 266, fB24, spdLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((avgSpd > 0.05f) ? Pal.MINT : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(316, 320, botFont, spdStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawAarEffort(dc as Graphics.Dc) as Void {
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 62, fB28, "TRAINING EFFECT", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var te = mSession.savedTe();
        var hasTe = (te >= 0.0f);
        var teCol = !hasTe
            ? Pal.SUBTLE
            : ((te < 2.0f) ? Pal.SKY : ((te < 3.0f) ? Pal.HRM_OK : ((te < 4.0f) ? Pal.GOLD : ((te < 4.95f) ? Pal.AMBER : Pal.HRM_DROP))));
        var teValStr = hasTe ? te.format("%.1f") : "--";
        var teLbl = CyclingSession.teBenefitLabel(te);

        // Dominant 76px Hero Training Effect (clearly larger than secondary 56px bottom row!)
        dc.setColor(teCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 118, fB76, teValStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(CX, 166, fB24, teLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var rx0 = 59;
        var segW = 64;
        var gap = 4;
        var segCols = [Pal.SKY, Pal.Z2, Pal.HRM_OK, Pal.AMBER, Pal.HRM_DROP] as Array<Number>;
        for (var s = 0; s < 5; s++) {
            var sx = rx0 + s * (segW + gap);
            dc.setColor(segCols[s], Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(sx, 190, segW, 14, 4);
            dc.setColor(Pal.DIM, Graphics.COLOR_TRANSPARENT);
            dc.drawText(sx, 218, fB24, s.format("%d"), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        dc.setColor(Pal.DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rx0 + 5 * (segW + gap) - gap, 218, fB24, "5", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        if (hasTe) {
            var teClamped = (te > 5.0f) ? 5.0f : te;
            var totalRulerW = 5 * segW + 4 * gap;
            var ptrX = rx0 + Fmt.round((teClamped / 5.0f) * totalRulerW.toFloat());
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(ptrX, 197, 9);
            dc.setColor(teCol, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(ptrX, 197, 5);
        }

        drawHDivider(dc, 242, 170);
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 252, CX, 354);
        dc.setPenWidth(1);

        var recHrs = mSession.savedRecHrs();
        var recStr = (recHrs >= 0) ? (recHrs.format("%d") + "h") : "--";
        var cal = mSession.savedCalories();
        var calStr = (cal >= 0) ? Fmt.thousands(cal) : "--";
        var botFont = fitMatchedSplitFontCap56(dc, recStr, calStr, 134);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(138, 268, fB24, "RECOVERY", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((recHrs >= 0) ? Pal.CYAN : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(138, 320, botFont, recStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(316, 268, fB24, "CALORIES", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((cal >= 0) ? Pal.GOLD : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(316, 320, botFont, calStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawAarCardio(dc as Graphics.Dc, isMetricElev as Boolean) as Void {
        // Semantically color-coded centered header inside y=68 safe chord: Emerald CLIMB + Amber CAP %!
        var climbW = mSession.savedClimbAvgW();
        var durPct = mSession.savedDurabilityPct();
        if (climbW != null && mSession.savedHasDurability()) {
            var leftPart = "CLIMB ~" + (climbW as Number).format("%d") + "W";
            var rightPart = " · CAP " + durPct.format("%d") + "%";
            var lw = dc.getTextWidthInPixels(leftPart, fB24);
            var rw = dc.getTextWidthInPixels(rightPart, fB24);
            var sx = CX - ((lw + rw) / 2).toNumber();
            dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(sx, 68, fB24, leftPart, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor((durPct <= 90) ? Pal.AMBER : Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(sx + lw, 68, fB24, rightPart, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else if (climbW != null) {
            dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 68, fB24, "CLIMB AVG ~" + (climbW as Number).format("%d") + "W", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 68, fB28, "HR & CLIMB", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // Full-Ride Recorded HR Curve Card (x = 64..390, y = 94..234)
        drawHrTrendCard(dc, 64, 94, 326, 140, null);

        drawHDivider(dc, 246, 170);
        dc.setPenWidth(2);
        dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(CX, 256, CX, 354);
        dc.setPenWidth(1);

        var avgHr = mSession.savedAvgHr();
        var maxHr = mSession.savedMaxHr();
        var hrPair = (avgHr > 0 || maxHr > 0)
            ? ((avgHr > 0 ? avgHr.format("%d") : "--") + "/" + (maxHr > 0 ? maxHr.format("%d") : "--"))
            : "--";
        var ascStr = Fmt.ascentValue((mSession.savedAscentM() >= 0) ? mSession.savedAscentM() : null, isMetricElev);
        var uShort = isMetricElev ? "M" : "FT";
        var botFont = fitMatchedSplitFontCap56(dc, hrPair, ascStr, 146);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(136, 268, fB24, "AVG / MAX HR", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((avgHr > 0) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(136, 320, botFont, hrPair, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(318, 268, fB24, "ASCENT · " + uShort, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((mSession.savedAscentM() >= 0) ? Pal.MINT : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(318, 320, botFont, ascStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}
