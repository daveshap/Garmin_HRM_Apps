import Toybox.Graphics;
import Toybox.Lang;

// Canonical shared 454x454 AMOLED UI drawing primitives (Garmin AMOLED Design Bible v1.04+).
// Zero Positioning, zero UserProfile, zero Rez, zero per-frame heap allocations.
module HudPrimitives {
    // Load FR965 RobotoCondensedBold VectorFont with safe fallback on older/bitmap devices.
    function loadBoldFont(px as Number, fallback as Graphics.FontDefinition) as Graphics.FontType {
        if (Graphics has :getVectorFont) {
            try {
                var opts = {
                    :face => ["RobotoCondensedBold", "RobotoBold", "BionicBold", "RobotoCondensedRegular", "RobotoRegular"],
                    :size => px
                } as Dictionary;
                var vf = Graphics.getVectorFont(opts);
                if (vf != null) {
                    return vf as Graphics.FontType;
                }
            } catch (e) {
            }
        }
        return fallback;
    }

    // Load FR965 RobotoCondensedRegular VectorFont with safe fallback on older/bitmap devices.
    function loadRegFont(px as Number, fallback as Graphics.FontDefinition) as Graphics.FontType {
        if (Graphics has :getVectorFont) {
            try {
                var opts = {
                    :face => ["RobotoCondensedRegular", "RobotoRegular"],
                    :size => px
                } as Dictionary;
                var vf = Graphics.getVectorFont(opts);
                if (vf != null) {
                    return vf as Graphics.FontType;
                }
            } catch (e) {
            }
        }
        return fallback;
    }

    // Linear 24-bit RGB color blend (f in 0.0..1.0).
    function lerpColor(c1 as Number, c2 as Number, f as Float) as Number {
        var t = CoreFmt.clampFloat(f, 0.0f, 1.0f);
        var r1 = (c1 >> 16) & 0xFF;
        var g1 = (c1 >> 8) & 0xFF;
        var b1 = c1 & 0xFF;
        var r = (r1 + (((c2 >> 16) & 0xFF) - r1) * t + 0.5f).toNumber();
        var g = (g1 + (((c2 >> 8) & 0xFF) - g1) * t + 0.5f).toNumber();
        var b = (b1 + ((c2 & 0xFF) - b1) * t + 0.5f).toNumber();
        return (r << 16) | (g << 8) | b;
    }

    // Null-safe centered 8-bit grayscale BMFont icon draw.
    function drawIcon(
        dc as Graphics.Dc,
        fIcons as Graphics.FontType?,
        x as Number,
        yCenter as Number,
        glyph as String,
        col as Number
    ) as Void {
        if (fIcons == null) {
            return;
        }
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            x, yCenter, fIcons as Graphics.FontType, glyph,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    // Rounded pill/card container with optional border (always restores penWidth to 1).
    function drawPill(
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

    // Centered horizontal 2px divider hairline.
    function drawHDivider(dc as Graphics.Dc, cx as Number, y as Number, halfSpan as Number, col as Number) as Void {
        dc.setPenWidth(2);
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(cx - halfSpan, y, cx + halfSpan, y);
        dc.setPenWidth(1);
    }

    // Vertical 2px divider hairline.
    function drawVDivider(dc as Graphics.Dc, x as Number, y1 as Number, y2 as Number, col as Number) as Void {
        dc.setPenWidth(2);
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y1, x, y2);
        dc.setPenWidth(1);
    }

    // Bible §3.5: Explicit right-aligned text workaround for FR965 VectorFont
    // (avoids TEXT_JUSTIFY_RIGHT | TEXT_JUSTIFY_VCENTER center-fallback drift).
    function drawRightText(
        dc as Graphics.Dc,
        rightX as Number,
        y as Number,
        font as Graphics.FontType,
        txt as String,
        col as Number
    ) as Void {
        var tw = dc.getTextWidthInPixels(txt, font);
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.drawText(
            rightX - tw, y, font, txt,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER
        );
    }

    // Centered circular page-indicator dots (active = 4px radius, inactive = inactiveR px radius).
    function drawPageDots(
        dc as Graphics.Dc,
        cx as Number,
        y as Number,
        count as Number,
        activeIdx as Number,
        stepPx as Number,
        inactiveR as Number,
        activeCol as Number,
        inactiveCol as Number
    ) as Void {
        if (count <= 0) {
            return;
        }
        var mid = (count - 1).toFloat() * 0.5f;
        for (var i = 0; i < count; i++) {
            var dx = cx + CoreFmt.round((i.toFloat() - mid) * stepPx.toFloat());
            if (i == activeIdx) {
                dc.setColor(activeCol, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(dx, y, 4);
            } else {
                dc.setColor(inactiveCol, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(dx, y, inactiveR);
            }
        }
    }

    // Centered elongated-pill carousel indicator (16x6 active pill, 6px inactive dots, 10px gap).
    function drawCarouselPills(
        dc as Graphics.Dc,
        cx as Number,
        yCenter as Number,
        count as Number,
        activeIdx as Number,
        activeCol as Number,
        inactiveCol as Number
    ) as Void {
        if (count <= 0) {
            return;
        }
        var totalW = 16 + (count - 1) * 16;
        var curX = cx - (totalW / 2).toNumber();
        for (var i = 0; i < count; i++) {
            if (i == activeIdx) {
                dc.setColor(activeCol, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(curX, yCenter - 3, 16, 6, 3);
                curX += 26;
            } else {
                dc.setColor(inactiveCol, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(curX + 3, yCenter, 3);
                curX += 16;
            }
        }
    }

    // Horizontal dashed reference hairline (AVG HR, VT1 45%, VT2 82%, etc.).
    function drawDashedHLine(
        dc as Graphics.Dc,
        x0 as Number,
        x1 as Number,
        y as Number,
        dashLen as Number,
        stepLen as Number,
        col as Number
    ) as Void {
        dc.setPenWidth(1);
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        var limit = x1 - dashLen;
        for (var x = x0; x < limit; x += stepLen) {
            dc.drawLine(x, y, x + dashLen, y);
        }
    }

    // Live curve endpoint beacon (6px colored disc + 2px bright core, no dark erase halo).
    function drawLiveDot(dc as Graphics.Dc, x as Number, y as Number, outerCol as Number, innerCol as Number) as Void {
        dc.setColor(outerCol, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y, 6);
        dc.setColor(innerCol, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y, 2);
    }

    // Zero-allocation 4-point subpixel burn-in orbit offsets (15-second cadence).
    function aodOrbitX(nowMs as Number) as Number {
        var step = ((nowMs & 0x7FFFFFFF) / 15000) % 4;
        return (step == 0 || step == 3) ? -3 : 3;
    }

    function aodOrbitY(nowMs as Number) as Number {
        var step = ((nowMs & 0x7FFFFFFF) / 15000) % 4;
        return (step < 2) ? -3 : 3;
    }

    // Zero-allocation 4-point subpixel burn-in orbit offsets (1-minute clock cadence).
    function aodMinuteOrbitX(mins as Number) as Number {
        var step = mins % 4;
        return (step == 0 || step == 3) ? -3 : 3;
    }

    function aodMinuteOrbitY(mins as Number) as Number {
        var step = mins % 4;
        return (step < 2) ? -3 : 3;
    }

    // Fit helpers: select largest font from ordered candidate chain whose pixel width <= maxPx.
    function fitFont2(
        dc as Graphics.Dc,
        txt as String,
        maxPx as Number,
        f1 as Graphics.FontType,
        f2 as Graphics.FontType
    ) as Graphics.FontType {
        if (dc.getTextWidthInPixels(txt, f1) <= maxPx) { return f1; }
        return f2;
    }

    function fitFont3(
        dc as Graphics.Dc,
        txt as String,
        maxPx as Number,
        f1 as Graphics.FontType,
        f2 as Graphics.FontType,
        f3 as Graphics.FontType
    ) as Graphics.FontType {
        if (dc.getTextWidthInPixels(txt, f1) <= maxPx) { return f1; }
        if (dc.getTextWidthInPixels(txt, f2) <= maxPx) { return f2; }
        return f3;
    }

    function fitFont4(
        dc as Graphics.Dc,
        txt as String,
        maxPx as Number,
        f1 as Graphics.FontType,
        f2 as Graphics.FontType,
        f3 as Graphics.FontType,
        f4 as Graphics.FontType
    ) as Graphics.FontType {
        if (dc.getTextWidthInPixels(txt, f1) <= maxPx) { return f1; }
        if (dc.getTextWidthInPixels(txt, f2) <= maxPx) { return f2; }
        if (dc.getTextWidthInPixels(txt, f3) <= maxPx) { return f3; }
        return f4;
    }

    function fitMatchedFont3(
        dc as Graphics.Dc,
        leftTxt as String,
        rightTxt as String,
        maxPx as Number,
        f1 as Graphics.FontType,
        f2 as Graphics.FontType,
        f3 as Graphics.FontType
    ) as Graphics.FontType {
        if (dc.getTextWidthInPixels(leftTxt, f1) <= maxPx && dc.getTextWidthInPixels(rightTxt, f1) <= maxPx) { return f1; }
        if (dc.getTextWidthInPixels(leftTxt, f2) <= maxPx && dc.getTextWidthInPixels(rightTxt, f2) <= maxPx) { return f2; }
        return f3;
    }

    function fitMatchedFont4(
        dc as Graphics.Dc,
        leftTxt as String,
        rightTxt as String,
        maxPx as Number,
        f1 as Graphics.FontType,
        f2 as Graphics.FontType,
        f3 as Graphics.FontType,
        f4 as Graphics.FontType
    ) as Graphics.FontType {
        if (dc.getTextWidthInPixels(leftTxt, f1) <= maxPx && dc.getTextWidthInPixels(rightTxt, f1) <= maxPx) { return f1; }
        if (dc.getTextWidthInPixels(leftTxt, f2) <= maxPx && dc.getTextWidthInPixels(rightTxt, f2) <= maxPx) { return f2; }
        if (dc.getTextWidthInPixels(leftTxt, f3) <= maxPx && dc.getTextWidthInPixels(rightTxt, f3) <= maxPx) { return f3; }
        return f4;
    }

    // 3-point binomial [1, 2, 1] smoother over FullSeriesBuffer values (gap-aware).
    function smoothedSample3(vals as Array<Number>, n as Number, idx as Number) as Float {
        var c = vals[idx].toFloat();
        var sum = c * 2.0f;
        var w = 2.0f;
        if (idx > 0 && vals[idx - 1] != FullSeriesBuffer.MISSING) {
            sum += vals[idx - 1].toFloat();
            w += 1.0f;
        }
        if (idx + 1 < n && vals[idx + 1] != FullSeriesBuffer.MISSING) {
            sum += vals[idx + 1].toFloat();
            w += 1.0f;
        }
        return sum / w;
    }

    // 5-point binomial [1, 4, 6, 4, 1] smoother over FullSeriesBuffer values (preserves endpoints, gap-aware).
    function smoothedSample5(vals as Array<Number>, n as Number, idx as Number) as Float {
        if (idx <= 0 || idx >= n - 1) {
            return vals[idx].toFloat();
        }
        var sum = vals[idx].toFloat() * 6.0f;
        var w = 6.0f;
        if (vals[idx - 1] != FullSeriesBuffer.MISSING) {
            sum += vals[idx - 1].toFloat() * 4.0f;
            w += 4.0f;
        }
        if (vals[idx + 1] != FullSeriesBuffer.MISSING) {
            sum += vals[idx + 1].toFloat() * 4.0f;
            w += 4.0f;
        }
        if (idx >= 2 && vals[idx - 2] != FullSeriesBuffer.MISSING) {
            sum += vals[idx - 2].toFloat();
            w += 1.0f;
        }
        if (idx + 2 < n && vals[idx + 2] != FullSeriesBuffer.MISSING) {
            sum += vals[idx + 2].toFloat();
            w += 1.0f;
        }
        return sum / w;
    }
}
