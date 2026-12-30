import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Dedicated 3-Page Native Garmin After-Action Report renderer for Walk/Hike HRM.
// Holds shared references to WalkHikeView's already-loaded VectorFonts (zero extra font RAM, zero per-frame alloc).
class WalkHikeSummaryRenderer {
    private const CX = 227;

    private var mSession as WorkoutSession;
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
        mSession = session;
    }

    public function bindFonts(
        b112 as Graphics.FontType,
        b96  as Graphics.FontType,
        b76  as Graphics.FontType,
        b56  as Graphics.FontType,
        b44  as Graphics.FontType,
        b38  as Graphics.FontType,
        b28  as Graphics.FontType,
        b24  as Graphics.FontType,
        r23  as Graphics.FontType,
        icons as WatchUi.FontResource?
    ) as Void {
        fB112 = b112;
        fB96 = b96;
        fB76 = b76;
        fB56 = b56;
        fB44 = b44;
        fB38 = b38;
        fB28 = b28;
        fB24 = b24;
        fR23 = r23;
        fIcons = icons;
    }

    public function draw(dc as Graphics.Dc, isMetricDist as Boolean, isMetricElev as Boolean) as Void {
        var sum = mSession.savedSummary();
        var sp = mSession.summaryPage();
        var isHike = (mSession.mode() == WorkoutSession.MODE_HIKE);

        var titleTxt = mSession.modeName() + " SAVED";
        var pageAccent = isHike ? Pal.SKY : Pal.MINT;
        if (sp == WorkoutSession.SUMMARY_EFFORT) {
            titleTxt = "TRAINING EFFECT";
            pageAccent = Pal.SKY;
        } else if (sp == WorkoutSession.SUMMARY_CARDIO_ELEV) {
            titleTxt = "HEART & CLIMB";
            pageAccent = Pal.CORAL;
        }

        // 1. Top 3-Page Carousel Indicator
        HudPrimitives.drawCarouselPills(dc, CX, 18, WorkoutSession.SUMMARY_PAGE_COUNT, sp, pageAccent, 0x4A5568);

        // 2. Clean Un-Boxed Avionics Page Header (y = 44, subtle rule at y = 65)
        dc.setColor(pageAccent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 44, fB28, titleTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        HudPrimitives.drawHDivider(dc, CX, 65, 136, Pal.TRACK);

        // 3. Three Visually Distinctive Native Garmin Debrief Views (y = 74..362)
        if (sp == WorkoutSession.SUMMARY_TOTALS) {
            drawPageTotals(dc, sum, isMetricDist, pageAccent);
        } else if (sp == WorkoutSession.SUMMARY_EFFORT) {
            drawPageEffortAndRecovery(dc, sum);
        } else {
            drawPageCardioAndClimb(dc, sum, isMetricElev);
        }

        // 4. Sole Bordered Interactive Control: Bottom [ DONE ] Pill (y = 380..422)
        HudPrimitives.drawPill(dc, CX - 78, 380, 156, 42, 21, 0x102A45, Pal.SKY, 2);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 401, fB28, "DONE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 1/3: Hero Monument Distance + 3-Bay Horizontal Mission Deck (TIME | PACE | STEPS)
    private function drawPageTotals(
        dc as Graphics.Dc,
        sum as Dictionary,
        isMetricDist as Boolean,
        modeAccent as Number
    ) as Void {
        var rawDist = sum[:distM];
        var hasDist = (rawDist != null && (rawDist as Float) >= 0.0f);
        var distStr = hasDist ? Fmt.distance(rawDist as Float, isMetricDist) : "--";
        var distUnit = isMetricDist ? "KM" : "MI";
        var heroFont = HudPrimitives.fitFont2(dc, distStr, 250, fB112, fB96);
        var dW = dc.getTextWidthInPixels(distStr, heroFont);
        var uW = dc.getTextWidthInPixels(distUnit, fB38);
        var gap = 12;
        var startX = CX - ((dW + gap + uW) / 2).toNumber();

        dc.setColor(hasDist ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX, 146, heroFont, distStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(modeAccent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + dW + gap, 166, fB38, distUnit, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        HudPrimitives.drawHDivider(dc, CX, 226, 176, Pal.TRACK);
        HudPrimitives.drawVDivider(dc, 163, 242, 348, Pal.TRACK);
        HudPrimitives.drawVDivider(dc, 291, 242, 348, Pal.TRACK);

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
        dc.drawText(100, 312, HudPrimitives.fitFont3(dc, timeStr, 110, fB44, fB38, fB28), timeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(paceStr.equals("--:--") ? Pal.SUBTLE : Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(227, 312, HudPrimitives.fitFont3(dc, paceStr, 110, fB44, fB38, fB28), paceStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(hasSteps ? Pal.DIM : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(354, 312, HudPrimitives.fitFont3(dc, stepsStr, 110, fB44, fB38, fB28), stepsStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 2/3: Native Garmin Firstbeat Aerobic Training Effect (0..5 Ruler) + Spacious 2-Column (RECOVERY | CALORIES)
    private function drawPageEffortAndRecovery(dc as Graphics.Dc, sum as Dictionary) as Void {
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

        var segCols = [Pal.Z0, Pal.SKY, Pal.MINT, Pal.GOLD, Pal.CORAL] as Array<Number>;
        var barStartX = 67;
        var segW = 60;
        var segGap = 5;
        var barY = 164;
        var barH = 14;
        var clampedTe = 0.0f;
        if (hasTe) {
            clampedTe = CoreFmt.clampFloat(te, 0.0f, 5.0f);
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

        HudPrimitives.drawHDivider(dc, CX, 224, 176, Pal.TRACK);
        HudPrimitives.drawVDivider(dc, CX, 240, 348, Pal.TRACK);

        var recStr = (recHrs >= 0) ? (recHrs.format("%d") + "h") : "--";
        var kcalStr = (kcal >= 0) ? Fmt.thousands(kcal) : "--";

        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 256, fB24, "RECOVERY", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(320, 256, fB24, "CALORIES", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor((recHrs >= 0) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 312, HudPrimitives.fitFont4(dc, recStr, 138, fB56, fB44, fB38, fB28), recStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((kcal >= 0) ? Pal.DIM : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 312, HudPrimitives.fitFont4(dc, kcalStr, 138, fB56, fB44, fB38, fB28), kcalStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // AAR Page 3/3: Borderless Crimson-Shaded Heart Rate Module + Dedicated Climb Strip
    private function drawPageCardioAndClimb(dc as Graphics.Dc, sum as Dictionary, isMetricElev as Boolean) as Void {
        var avgHr = sum[:avgHr] as Number;
        var maxHr = sum[:maxHr] as Number;
        var ascM = sum[:ascentM] as Number;
        var descM = sum[:descentM] as Number;
        var uElev = isMetricElev ? "M" : "FT";

        drawBorderlessHrPlot(dc, 74, 78, 306, 102, avgHr, maxHr);

        var avgTxt = (avgHr > 0) ? avgHr.format("%d") : "--";
        var maxTxt = (maxHr > 0) ? maxHr.format("%d") : "--";

        HudPrimitives.drawRightText(dc, 104, 214, fB24, "AVG", Pal.SUBTLE);
        dc.setColor((avgHr > 0) ? Pal.INK : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(112, 212, fB44, avgTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        HudPrimitives.drawRightText(dc, 256, 214, fB24, "MAX", Pal.SUBTLE);
        dc.setColor((maxHr > 0) ? Pal.CORAL : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(264, 212, fB44, maxTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(342, 216, fR23, "BPM", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        HudPrimitives.drawHDivider(dc, CX, 246, 172, Pal.TRACK);
        HudPrimitives.drawVDivider(dc, CX, 260, 350, Pal.TRACK);

        var ascStr = Fmt.ascentValue(ascM, isMetricElev);
        var descStr = Fmt.ascentValue(descM, isMetricElev);

        HudPrimitives.drawIcon(dc, fIcons, 74, 272, "U", Pal.MINT);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(146, 272, fB24, "ASCENT · " + uElev, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((ascM >= 0) ? Pal.MINT : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(134, 322, HudPrimitives.fitFont4(dc, ascStr, 138, fB56, fB44, fB38, fB28), ascStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        HudPrimitives.drawIcon(dc, fIcons, 256, 272, "V", Pal.SKY);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(334, 272, fB24, "DESCENT · " + uElev, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((descM >= 0) ? Pal.SKY : Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(320, 322, HudPrimitives.fitFont4(dc, descStr, 138, fB56, fB44, fB38, fB28), descStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawBorderlessHrPlot(
        dc as Graphics.Dc,
        x0 as Number, y0 as Number, w as Number, h as Number,
        avgHr as Number, maxHr as Number
    ) as Void {
        var series = mSession.hrSeries;
        var n = series.count();
        var plotW = w - 38;
        var yTop = y0 + 8;
        var yBot = y0 + h - 6;
        var plotH = yBot - yTop;

        dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0, y0 + 4, fB24, "HR", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        if (!series.hasValidData() || n < 2) {
            dc.setColor(Pal.TRACK, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(x0, y0 + (h / 2).toNumber(), w, 8, 4);
            if (avgHr > 0) {
                var frac = (maxHr > 0) ? (avgHr.toFloat() / maxHr.toFloat()) : 0.65f;
                frac = CoreFmt.clampFloat(frac, 0.25f, 1.0f);
                dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(x0, y0 + (h / 2).toNumber(), Fmt.round(w.toFloat() * frac), 8, 4);
            }
            return;
        }

        var minV = series.minValue() as Number;
        var maxV = series.maxValue() as Number;
        var lo = minV - 2;
        var hi = maxV + 2;
        if (hi - lo < 12) {
            var mid = ((hi + lo) / 2).toNumber();
            lo = mid - 6;
            hi = mid + 6;
        }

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

        var yMaxLbl = yBot - Fmt.round(((maxV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
        var yMinLbl = yBot - Fmt.round(((minV - lo).toFloat() / (hi - lo).toFloat()) * plotH.toFloat());
        if (yMinLbl - yMaxLbl < 26) {
            yMaxLbl = yTop + 4;
            yMinLbl = yBot - 4;
        }
        var scaleLeftX = x0 + plotW + 8;
        dc.setColor(Pal.CORAL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(scaleLeftX, yMaxLbl, fR23, maxV.format("%d"), Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.SUBTLE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(scaleLeftX, yMinLbl, fR23, minV.format("%d"), Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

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
