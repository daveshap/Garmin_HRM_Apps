import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.WatchUi;

// Circular-Chord-Safe 454x454 AMOLED Biofeedback Instrument Renderer for Forerunner 965.
//
// Renders:
//   - Pre-Start Lobby: Strict HRM 600 Lock Gate + 5-Protocol Carousel + Duration/Haptics Pills + Start Gate
//   - Active Page 1 (15 Hz): Concentric Diaphragm & Phase-Progress Ring + Beat-by-Beat HR / ΔHR / rMSSD
//   - Active Page 2 (15 Hz): 29s Dual-Wave Oscilloscope (Target Breath Curve + Live ECG Heart Rate Wave)
//   - Active Page 3 (1 Hz):  Full-Session rMSSD Curve (or Live 5-Stage Resonance Bar Comparison)
//   - Low-Power AOD (1 Hz):  <3% lit-pixel non-antialiased 4-point orbiting stationary HUD
//   - Post-Session Saved:    3-Page Swipable Biofeedback & Personal Resonance Report
class BiofeedbackView extends WatchUi.View {
    private const CX = 227;

    private var mSession as BiofeedbackSession;

    private var fHero as Graphics.FontType;
    private var fBig as Graphics.FontType;
    private var fMed as Graphics.FontType;
    private var fVal as Graphics.FontType;
    private var fTitle as Graphics.FontType;
    private var fSub as Graphics.FontType;
    private var fLbl as Graphics.FontType;
    private var fMicro as Graphics.FontType;
    private var fIcons as Graphics.FontType;

    public function initialize(session as BiofeedbackSession) {
        View.initialize();
        mSession = session;

        fHero = loadBoldFont(86, Graphics.FONT_NUMBER_HOT);
        fBig = loadBoldFont(68, Graphics.FONT_NUMBER_MEDIUM);
        fMed = loadBoldFont(52, Graphics.FONT_LARGE);
        fVal = loadBoldFont(42, Graphics.FONT_MEDIUM);
        fTitle = loadBoldFont(34, Graphics.FONT_SMALL);
        fSub = loadBoldFont(26, Graphics.FONT_XTINY);
        fLbl = loadBoldFont(22, Graphics.FONT_XTINY);
        fMicro = loadRegularFont(20, Graphics.FONT_XTINY);
        fIcons = WatchUi.loadResource(Rez.Fonts.F_icons24) as Graphics.FontType;
    }

    private function loadBoldFont(px as Number, fallback as Graphics.FontDefinition) as Graphics.FontType {
        if (Graphics has :getVectorFont) {
            var vf = Graphics.getVectorFont({
                :face => ["RobotoCondensedBold", "RobotoBold", "BionicBold"],
                :size => px
            });
            if (vf != null) {
                return vf as Graphics.FontType;
            }
        }
        return fallback;
    }

    private function loadRegularFont(px as Number, fallback as Graphics.FontDefinition) as Graphics.FontType {
        if (Graphics has :getVectorFont) {
            var vf = Graphics.getVectorFont({
                :face => ["RobotoCondensedRegular", "RobotoRegular"],
                :size => px
            });
            if (vf != null) {
                return vf as Graphics.FontType;
            }
        }
        return fallback;
    }

    public function onUpdate(dc as Dc) as Void {
        var dispMode = mSession.displayMode();
        if (dispMode == BiofeedbackSession.DISPLAY_OFF) {
            return;
        }
        if (dispMode == BiofeedbackSession.DISPLAY_LOW_POWER) {
            drawLowPowerAod(dc);
            return;
        }

        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
        dc.setColor(Pal.BG, Pal.BG);
        dc.clear();

        var ph = mSession.phase();
        var nowMs = System.getTimer();
        if (ph == BiofeedbackSession.PHASE_LOBBY) {
            drawLobby(dc, nowMs);
        } else if (ph == BiofeedbackSession.PHASE_SAVED) {
            drawSavedSummary(dc);
        } else {
            var snap = mSession.currentPacerSnap(nowMs);
            var pg = mSession.page();
            if (pg == BiofeedbackSession.PAGE_PACER_RING) {
                drawPacerRingPage(dc, snap, nowMs);
            } else if (pg == BiofeedbackSession.PAGE_DUAL_WAVE) {
                drawDualWavePage(dc, snap, nowMs);
            } else {
                drawTrendOrStagesPage(dc, snap, nowMs);
            }
            if (ph == BiofeedbackSession.PHASE_PAUSED) {
                drawPausedPill(dc);
            }
        }
    }

    // --- Ultra-Sparse Burn-In-Safe Stationary AOD (<3% lit pixels, 4-point subpixel orbit) ---

    public function drawLowPowerAod(dc as Dc) as Void {
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(false);
        }
        dc.setColor(Pal.BG, Pal.BG);
        dc.clear();

        var nowMs = System.getTimer();
        var orbitStep = ((nowMs & 0x7FFFFFFF) / 15000) % 4;
        var ox = (orbitStep == 0 || orbitStep == 3) ? -3 : 3;
        var oy = (orbitStep < 2) ? -3 : 3;

        var ph = mSession.phase();
        if (ph == BiofeedbackSession.PHASE_SAVED) {
            var sum = mSession.savedSummary();
            dc.setColor(Pal.EXHALE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX + ox, 152 + oy, fSub, "BREATHWORK SAVED", Graphics.TEXT_JUSTIFY_CENTER);
            var hrv = sum[:finalRmssd] as Number?;
            dc.setColor(Pal.SUB, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX + ox, 214 + oy, fBig, (hrv != null) ? ((hrv as Number).toString() + " ms") : "-- ms", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        var connected = mSession.hrm.isConnected();
        var snap = mSession.currentPacerSnap(nowMs);
        var phaseLbl = (ph == BiofeedbackSession.PHASE_LOBBY)
            ? (mSession.isLobbySleeping() ? "SLEEPING" : (connected ? "HRM 600 READY" : "NEED HRM 600"))
            : ((ph == BiofeedbackSession.PHASE_PAUSED)
                ? (mSession.isPausePromptPending() ? "STILL GOING?" : "PAUSED")
                : (snap[:phaseLabel] as String));
        var phaseCol = (ph == BiofeedbackSession.PHASE_LOBBY && mSession.isLobbySleeping())
            ? Pal.SUB
            : (!connected ? Pal.HRM_DROP : phaseAccentColor(snap[:phase] as Number));

        dc.setColor(phaseCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX + ox, 134 + oy, fTitle, phaseLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var centerMain = "--";
        if (ph == BiofeedbackSession.PHASE_LOBBY && mSession.isLobbySleeping()) {
            centerMain = "TAP";
        } else if (ph == BiofeedbackSession.PHASE_ACTIVE) {
            centerMain = Fmt.phaseCountdown(snap[:phaseRemMs] as Number, false) + "s";
        } else {
            var lobbyHr = mSession.effectiveHeartRate();
            centerMain = (lobbyHr != null) ? (lobbyHr as Number).toString() : "--";
        }
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX + ox, 214 + oy, fHero, centerMain, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var liveHr = mSession.effectiveHeartRate();
        var hrvMs = mSession.engine.hrvRmssd();
        var foot = ((liveHr != null) ? ((liveHr as Number).toString() + " BPM") : "-- BPM")
            + " · "
            + ((hrvMs != null) ? ("HRV " + (hrvMs as Number).toString()) : "HRV --");
        dc.setColor(Pal.LABEL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX + ox, 304 + oy, fSub, foot, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // --- Pre-Start Lobby (Strict HRM 600 Lock Gate + 5-Protocol Carousel) ---

    private function drawLobby(dc as Dc, nowMs as Number) as Void {
        var hrm = mSession.hrm;
        var connected = hrm.isConnected();
        var hrmState = hrm.state();
        var gateWarn = mSession.isStrapGateWarningActive();

        // 1. Top HRM 600 Gate Card: x=99..355 (w=256), y=42..134 (h=92), r=22 -> outer corner 213.4 px < 227 px
        var cardX = 99;
        var cardY = 42;
        var cardW = 256;
        var cardH = 92;
        var borderCol = connected ? Pal.HRM_OK : (gateWarn ? Pal.HRM_DROP : Pal.HRM_WARN);

        dc.setColor(Pal.CARD, Pal.CARD);
        dc.fillRoundedRectangle(cardX, cardY, cardW, cardH, 22);
        dc.setPenWidth(connected ? 3 : 2);
        dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(cardX, cardY, cardW, cardH, 22);

        var titleTxt = connected
            ? hrm.displayStrapTitle()
            : (gateWarn ? "HRM 600 REQUIRED" : ((hrmState == HrmManager.STATE_RECONNECTING)
                ? ("CONNECTING " + hrm.reconnectSecondsLeft(nowMs).toString() + "S")
                : "HRM 600 · TAP SYNC"));

        // Optically center Row 1 ([icon] + 8px + titleTxt) dead-on CX = 227
        var iconW = 24;
        var titleW = dc.getTextWidthInPixels(titleTxt, fLbl);
        var row1StartX = CX - ((iconW + 8 + titleW) / 2);
        dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(row1StartX + iconW / 2, cardY + 28, fIcons, "C", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(row1StartX + iconW + 8, cardY + 28, fLbl, titleTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // Optically center Row 2 ([BPM number] + 8px + "BPM · LOCKED") with matched baselines on CX = 227
        var hrVal = connected ? mSession.effectiveHeartRate() : null;
        if (connected && hrVal != null) {
            var numStr = (hrVal as Number).toString();
            var unitStr = "BPM · LOCKED";
            var numW = dc.getTextWidthInPixels(numStr, fVal);
            var unitW = dc.getTextWidthInPixels(unitStr, fLbl);
            var row2StartX = CX - ((numW + 8 + unitW) / 2);
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(row2StartX, cardY + 64, fVal, numStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(row2StartX + numW + 8, cardY + 68, fLbl, unitStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var subHint = gateWarn ? "STRAP MUST LOCK FIRST" : "WEAR STRAP · OPEN MODE";
            dc.setColor(gateWarn ? Pal.HRM_DROP : Pal.SUB, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, cardY + 66, fLbl, subHint, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // 2. Center 5-Protocol Carousel Card: x=59..395 (w=336), y=145..253 (h=108), r=20 -> outer corner 195.8 px
        var pX = 59;
        var pY = 145;
        var pW = 336;
        var pH = 108;
        var proto = mSession.protocol();
        var protoCol = protocolThemeColor(proto);

        dc.setColor(Pal.CARD_HI, Pal.CARD_HI);
        dc.fillRoundedRectangle(pX, pY, pW, pH, 20);
        dc.setPenWidth(2);
        dc.setColor(protoCol, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(pX, pY, pW, pH, 20);

        // Left / right carousel chevrons
        dc.setColor(Pal.LABEL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(pX + 18, pY + 46, fTitle, "<", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(pX + pW - 18, pY + 46, fTitle, ">", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, pY + 32, fVal, BreathProtocol.protocolTitle(proto), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var subStr = BreathProtocol.protocolSubtitle(
            proto,
            mSession.resRateX10(),
            mSession.hasPersonalResonance(),
            mSession.boxSeconds(),
            mSession.downshiftVariant(),
            mSession.imstVariant()
        );
        dc.setColor(protoCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, pY + 67, fLbl, subStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 5 carousel dots balanced 16px above bottom border
        for (var i = 0; i < BreathProtocol.PROTO_COUNT; i++) {
            var dx = CX + (i - 2) * 16;
            var dy = pY + pH - 16;
            if (i == proto) {
                dc.setColor(protoCol, protoCol);
                dc.fillCircle(dx, dy, 4);
            } else {
                dc.setColor(Pal.MUTED, Pal.MUTED);
                dc.fillCircle(dx, dy, 2);
            }
        }

        // 3. Duration / Structure Pill + Haptics Pill: y=264..314 (h=50), x=77..221 & 233..377 (w=144 each)
        drawOptionPill(dc, 77, 264, 144, 50, mSession.lobbyLeftPillLabel(), Pal.INHALE);
        drawOptionPill(
            dc,
            233,
            264,
            144,
            50,
            mSession.hapticsEnabled() ? "VIBE ON" : "VIBE OFF",
            mSession.hapticsEnabled() ? Pal.EXHALE : Pal.MUTED
        );

        // 4. Bottom Strict Start Gate Button: x=115..339 (w=224), y=328..392 (h=64), r=26 -> outer corner 205.5 px
        var bX = 115;
        var bY = 328;
        var bW = 224;
        var bH = 64;
        var sleeping = mSession.isLobbySleeping();
        if (!sleeping && connected) {
            dc.setColor(Pal.HRM_OK, Pal.HRM_OK);
            dc.fillRoundedRectangle(bX, bY, bW, bH, 26);
            dc.setColor(Pal.BG, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, bY + 32, fTitle, "START", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            dc.setColor(Pal.CARD, Pal.CARD);
            dc.fillRoundedRectangle(bX, bY, bW, bH, 26);
            dc.setPenWidth(2);
            dc.setColor(sleeping ? Pal.SUB : (gateWarn ? Pal.HRM_DROP : Pal.HAIRLINE), Graphics.COLOR_TRANSPARENT);
            dc.drawRoundedRectangle(bX, bY, bW, bH, 26);
            dc.setColor(sleeping ? Pal.SUB : (gateWarn ? Pal.HRM_DROP : Pal.LABEL), Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, bY + 32, fSub, sleeping ? "TAP TO WAKE" : "NEED HRM 600", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        dc.setColor(Pal.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 414, fMicro, "HOLD UP · TUNE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawOptionPill(
        dc as Dc,
        x as Number,
        y as Number,
        w as Number,
        h as Number,
        text as String,
        accent as Number
    ) as Void {
        dc.setColor(Pal.CARD, Pal.CARD);
        dc.fillRoundedRectangle(x, y, w, h, 16);
        dc.setPenWidth(2);
        dc.setColor(Pal.HAIRLINE, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x, y, w, h, 16);
        dc.setColor(accent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + w / 2, y + h / 2, fLbl, text, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // --- Shared Top Status Strip Across Active Pages 1..3 ---

    private function drawActiveHeader(dc as Dc, snap as Dictionary, nowMs as Number, rightBadge as String, rightCol as Number) as Void {
        // 3 page dots at y = 18
        var curPg = mSession.page();
        for (var i = 0; i < BiofeedbackSession.PAGE_COUNT; i++) {
            var dx = CX + (i - 1) * 16;
            if (i == curPg) {
                dc.setColor(Pal.INK, Pal.INK);
                dc.fillCircle(dx, 18, 4);
            } else {
                dc.setColor(Pal.MUTED, Pal.MUTED);
                dc.fillCircle(dx, 18, 2);
            }
        }

        // Symmetric 122 + 10 + 122 = 254 px status pills at y = 34..70 (outer corner 218.5 px < 227 px)
        var connected = mSession.hrm.isConnected();
        var sCol = connected ? Pal.HRM_OK : Pal.HRM_DROP;
        var sTxt = connected ? "STRAP" : "NO HRM";

        dc.setColor(Pal.CARD, Pal.CARD);
        dc.fillRoundedRectangle(100, 34, 122, 36, 17);
        dc.setPenWidth(2);
        dc.setColor(sCol, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(100, 34, 122, 36, 17);
        dc.fillCircle(118, 52, 5);
        dc.setColor(connected ? Pal.INK : Pal.HRM_DROP, Graphics.COLOR_TRANSPARENT);
        dc.drawText(170, 52, fLbl, sTxt, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.CARD, Pal.CARD);
        dc.fillRoundedRectangle(232, 34, 122, 36, 17);
        dc.setPenWidth(2);
        dc.setColor(Pal.HAIRLINE, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(232, 34, 122, 36, 17);
        dc.setColor(rightCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(293, 52, fLbl, rightBadge, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function headerTimerString() as String {
        var target = mSession.effectiveTargetDurationSec();
        var el = mSession.activeSeconds();
        if (target > 0) {
            var rem = target - el;
            if (rem < 0) { rem = 0; }
            return Fmt.timerMS(rem);
        }
        return Fmt.timerMS(el);
    }

    // --- Active Page 1: 15 Hz Smooth Concentric Biofeedback Pacer Ring ---

    private function drawPacerRingPage(dc as Dc, snap as Dictionary, nowMs as Number) as Void {
        var proto = mSession.protocol();
        var rightTag = headerTimerString();
        if (proto == BreathProtocol.PROTO_RES_FINDER) {
            var stg = (snap[:stageIndex] as Number) + 1;
            rightTag = "S" + stg.toString() + " · " + Fmt.rateX10Str(snap[:rateX10] as Number);
        } else if (proto == BreathProtocol.PROTO_IMST) {
            var sIdx = (snap[:stageIndex] as Number) + 1;
            var totSets = snap[:totalSets] as Number;
            rightTag = (totSets > 1)
                ? ("SET " + sIdx.toString() + "/" + totSets.toString())
                : headerTimerString();
        }
        drawActiveHeader(dc, snap, nowMs, rightTag, Pal.SUB);

        var ringCx = CX;
        var ringCy = 204;
        var rOuter = 112;
        var ph = snap[:phase] as Number;
        var isFinalExhale = (snap.hasKey(:isFinalExhale) && (snap[:isFinalExhale] as Boolean));
        var phCol = isFinalExhale ? Pal.COH_HI : phaseAccentColor(ph);
        var prog = snap[:phaseProgress] as Float;
        var lung = snap[:lungLevel] as Float;

        // 1. Precision outer track circle
        dc.setPenWidth(14);
        dc.setColor(Pal.CARD_HI, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(ringCx, ringCy, rOuter);

        // 2. Smooth 15 Hz clockwise phase-progress arc from 12 o'clock (90 deg)
        var sweepDeg = Fmt.round(Fmt.clampFloat(prog, 0.0f, 1.0f) * 360.0f);
        if (sweepDeg >= 360) {
            dc.setColor(phCol, Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(ringCx, ringCy, rOuter);
        } else if (sweepDeg >= 2) {
            var endDeg = 90 - sweepDeg;
            while (endDeg < 0) { endDeg += 360; }
            dc.setColor(phCol, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(ringCx, ringCy, rOuter, Graphics.ARC_CLOCKWISE, 90, endDeg);
        }

        // 3. Organic 15 Hz expanding/contracting diaphragm ring (R = 76 .. 96 px -> generous clearance around 3-line stack)
        var rLung = 76 + Fmt.round(Fmt.clampFloat(lung, 0.0f, 1.0f) * 20.0f);
        dc.setPenWidth(3);
        dc.setColor(phCol, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(ringCx, ringCy, rLung);

        // 4. Dead-center Phase Command + Smooth Countdown + IMST Breaths-Left Countdown
        var hasSubRow = (proto == BreathProtocol.PROTO_RES_FINDER || proto == BreathProtocol.PROTO_IMST);
        var lblY = hasSubRow ? (ringCy - 32) : (ringCy - 24);
        var numY = hasSubRow ? (ringCy + 8) : (ringCy + 20);

        dc.setColor(phCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(ringCx, lblY, fSub, snap[:phaseLabel] as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var cdStr = Fmt.phaseCountdown(snap[:phaseRemMs] as Number, true);
        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(ringCx, numY, fBig, cdStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        if (proto == BreathProtocol.PROTO_IMST) {
            var imstSub = "";
            var imstCol = Pal.INHALE;
            if (snap[:isImstRest] as Boolean) {
                var nextSet = (snap[:stageIndex] as Number) + 2;
                imstSub = "NEXT #" + nextSet.toString();
                imstCol = Pal.SUB;
            } else {
                var bLeft = (snap.hasKey(:breathsLeft)) ? (snap[:breathsLeft] as Number) : 0;
                if (ph == BreathProtocol.PHASE_INHALE && bLeft == 1) {
                    imstSub = "LAST!";
                    imstCol = Pal.HOLD;
                } else if (bLeft <= 0) {
                    imstSub = "0 LEFT";
                    imstCol = Pal.COH_HI;
                } else {
                    imstSub = bLeft.toString() + " LEFT";
                    imstCol = (bLeft == 1) ? Pal.HOLD : Pal.INHALE;
                }
            }
            dc.setColor(imstCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(ringCx, ringCy + 46, fLbl, imstSub, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else if (proto == BreathProtocol.PROTO_RES_FINDER) {
            dc.setColor(Pal.LABEL, Graphics.COLOR_TRANSPARENT);
            dc.drawText(ringCx, ringCy + 48, fMicro, headerTimerString(), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // 5. Bottom 3-Column Biofeedback Deck (y = 334..408, strictly inside chord x = 92..362)
        var hr = mSession.effectiveHeartRate();
        var hrStr = (hr != null) ? (hr as Number).toString() : "--";

        var midLbl = "ΔHR";
        var midStr = "--";
        var midCol = Pal.EXHALE;
        if (proto == BreathProtocol.PROTO_IMST) {
            midLbl = "HR DROP";
            var drop = mSession.engine.lastImstRecoveryDropBpm();
            midStr = (drop != null) ? ("-" + (drop as Number).toString()) : "--";
            midCol = Pal.INHALE;
        } else {
            var rsa = mSession.engine.currentRsaSwingBpm();
            if (rsa != null) {
                midStr = (rsa as Float).format("%.0f");
            }
        }

        var hrv = mSession.engine.hrvRmssd();
        var hrvStr = (hrv != null) ? (hrv as Number).toString() : "--";

        drawMiniMetric(dc, 134, 348, "HR", hrStr, Pal.HR_WAVE);
        drawMiniMetric(dc, CX, 348, midLbl, midStr, midCol);
        drawMiniMetric(dc, 320, 348, "HRV MS", hrvStr, Pal.COH_HI);
    }

    private function drawMiniMetric(
        dc as Dc,
        cx as Number,
        topY as Number,
        label as String,
        val as String,
        valCol as Number
    ) as Void {
        dc.setColor(Pal.LABEL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, topY, fMicro, label, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(valCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, topY + 34, fVal, val, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // --- Active Page 2: Live Breath–Heart Dual-Wave Oscilloscope ---

    private function drawDualWavePage(dc as Dc, snap as Dictionary, nowMs as Number) as Void {
        var coh = mSession.engine.coherencePct();
        var cohBadge = (coh != null) ? ("COH " + (coh as Number).toString() + "%") : "COH --";
        var cohCol = coherenceColor(coh);
        drawActiveHeader(dc, snap, nowMs, cohBadge, cohCol);

        // Dual-Wave Card: x=63..391 (w=328), y=82..288 (h=206), r=16 -> outer corner 203.0 px < 227 px
        var cX = 63;
        var cY = 82;
        var cW = 328;
        var cH = 206;
        dc.setColor(Pal.CARD, Pal.CARD);
        dc.fillRoundedRectangle(cX, cY, cW, cH, 16);
        dc.setPenWidth(1);
        dc.setColor(Pal.HAIRLINE, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(cX, cY, cW, cH, 16);

        // Legend strip inside top of card
        dc.setColor(Pal.INHALE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cX + 14, cY + 18, fMicro, "BREATH GUIDE", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.HR_WAVE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cX + cW - 14, cY + 18, fMicro, "ECG HR", Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);

        var plotX = cX + 16;
        var plotY = cY + 42;
        var plotW = cW - 64; // Clean plot width with right-aligned axis labels at cX + cW - 14
        var plotH = cH - 64; // 22 px bottom cushion below 0% sine troughs!

        var n = mSession.engine.waveCount();
        if (n >= 2) {
            var minHrX10 = 99999;
            var maxHrX10 = -99999;
            for (var i = 0; i < n; i++) {
                var hx = mSession.engine.waveHrX10At(i);
                if (hx != BiofeedbackEngine.WAVE_MISSING) {
                    if (hx < minHrX10) { minHrX10 = hx; }
                    if (hx > maxHrX10) { maxHrX10 = hx; }
                }
            }
            var hasHrWave = (minHrX10 <= maxHrX10);
            if (hasHrWave && (maxHrX10 - minHrX10) < 60) {
                var mid = (maxHrX10 + minHrX10) / 2;
                minHrX10 = mid - 30;
                maxHrX10 = mid + 30;
            }

            // 1. Target Breath Wave (Cyan, 3px)
            dc.setPenWidth(3);
            dc.setColor(Pal.INHALE, Graphics.COLOR_TRANSPARENT);
            var prevBx = 0;
            var prevBy = 0;
            for (var b = 0; b < n; b++) {
                var lPct = mSession.engine.waveLungAt(b);
                var bx = plotX + Fmt.round((b.toFloat() / (BiofeedbackEngine.WAVE_CAPACITY - 1).toFloat()) * plotW.toFloat());
                var by = plotY + plotH - Fmt.round((lPct.toFloat() / 100.0f) * plotH.toFloat());
                if (b > 0) {
                    dc.drawLine(prevBx, prevBy, bx, by);
                }
                prevBx = bx;
                prevBy = by;
            }

            // 2. Live Instantaneous Beat-by-Beat ECG Heart Rate Wave (Coral-Crimson, 4px)
            if (hasHrWave) {
                var spanX10 = (maxHrX10 - minHrX10).toFloat();
                dc.setPenWidth(4);
                dc.setColor(Pal.HR_WAVE, Graphics.COLOR_TRANSPARENT);
                var prevHx = -1;
                var prevHy = -1;
                var lastValidX = -1;
                var lastValidY = -1;
                for (var h = 0; h < n; h++) {
                    var v = mSession.engine.waveHrX10At(h);
                    var hx2 = plotX + Fmt.round((h.toFloat() / (BiofeedbackEngine.WAVE_CAPACITY - 1).toFloat()) * plotW.toFloat());
                    if (v != BiofeedbackEngine.WAVE_MISSING) {
                        var norm = (v - minHrX10).toFloat() / spanX10;
                        var hy2 = plotY + plotH - Fmt.round(Fmt.clampFloat(norm, 0.0f, 1.0f) * plotH.toFloat());
                        if (prevHx >= 0) {
                            dc.drawLine(prevHx, prevHy, hx2, hy2);
                        }
                        prevHx = hx2;
                        prevHy = hy2;
                        lastValidX = hx2;
                        lastValidY = hy2;
                    } else {
                        prevHx = -1;
                    }
                }
                if (lastValidX >= 0) {
                    dc.setColor(Pal.INK, Pal.INK);
                    dc.fillCircle(lastValidX, lastValidY, 5);
                }

                // Right-aligned scale ticks flush to inner right margin (cX + cW - 14) using exact pixel width
                var hiStr = Fmt.round(maxHrX10.toFloat() / 10.0f).toString();
                var loStr = Fmt.round(minHrX10.toFloat() / 10.0f).toString();
                var rightEdgeX = cX + cW - 14;
                var hiW = dc.getTextWidthInPixels(hiStr, fMicro);
                var loW = dc.getTextWidthInPixels(loStr, fMicro);
                dc.setColor(Pal.SUB, Graphics.COLOR_TRANSPARENT);
                dc.drawText(rightEdgeX - hiW, plotY + 6, fMicro, hiStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
                dc.drawText(rightEdgeX - loW, plotY + plotH - 6, fMicro, loStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            }
        } else {
            dc.setColor(Pal.LABEL, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, cY + cH / 2 + 10, fSub, "COLLECTING R-R WAVE...", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // Bottom 2-Column Biofeedback Readouts (y = 304..398)
        var rsa = mSession.engine.currentRsaSwingBpm();
        var rsaStr = (rsa != null) ? (rsa as Float).format("%.1f") : "--";
        var hrv = mSession.engine.hrvRmssd();
        var hrvStr = (hrv != null) ? (hrv as Number).toString() : "--";

        dc.setColor(Pal.HAIRLINE, Pal.HAIRLINE);
        dc.fillRectangle(CX - 1, 304, 2, 86);

        drawTwoColStat(dc, 148, 316, "RSA ΔHR", rsaStr, "BPM", Pal.EXHALE);
        drawTwoColStat(dc, 306, 316, "HRV rMSSD", hrvStr, "MS", Pal.COH_HI);
    }

    private function drawTwoColStat(
        dc as Dc,
        cx as Number,
        topY as Number,
        title as String,
        val as String,
        unit as String,
        col as Number
    ) as Void {
        dc.setColor(Pal.LABEL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, topY, fMicro, title, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, topY + 38, fMed, val, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, topY + 72, fMicro, unit, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // --- Active Page 3: Full-Session rMSSD Curve OR 5-Stage Resonance Sweep Bars ---

    private function drawTrendOrStagesPage(dc as Dc, snap as Dictionary, nowMs as Number) as Void {
        drawActiveHeader(dc, snap, nowMs, headerTimerString(), Pal.SUB);

        var proto = mSession.protocol();
        if (proto == BreathProtocol.PROTO_RES_FINDER) {
            drawResonanceStagesCard(dc, snap[:stageIndex] as Number, null, 82, 212);
        } else {
            drawSeriesCard(dc, mSession.hrvSeries, "HRV rMSSD TREND (MS)", Pal.COH_HI, 67, 84, 320, 196);
        }

        // Bottom 3-Column Session Progress Deck (strictly deduplicated per protocol!)
        var gainStr = Fmt.signedIntStr(mSession.engine.rmssdGainMs());
        var pkRsa = mSession.engine.peakRsaSwingBpm();
        var pkStr = (pkRsa != null) ? (pkRsa as Float).format("%.0f") : "--";
        var brCnt = mSession.engine.completedBreaths().toString();

        if (proto == BreathProtocol.PROTO_RES_FINDER) {
            var stgNum = ((snap[:stageIndex] as Number) + 1).toString() + "/5";
            var coh = mSession.engine.coherencePct();
            var cohTxt = (coh != null) ? ((coh as Number).toString() + "%") : "--";
            var hrvNow = mSession.engine.hrvRmssd();
            var hrvTxt = (hrvNow != null) ? (hrvNow as Number).toString() : "--";
            drawMiniMetric(dc, 134, 344, "STAGE", stgNum, Pal.INHALE);
            drawMiniMetric(dc, CX, 344, "COH", cohTxt, coherenceColor(coh));
            drawMiniMetric(dc, 320, 344, "HRV MS", hrvTxt, Pal.COH_HI);
        } else if (proto == BreathProtocol.PROTO_IMST) {
            var setNum = ((snap[:stageIndex] as Number) + 1).toString() + "/" + (snap[:totalSets] as Number).toString();
            var bestDrop = mSession.engine.bestImstRecoveryDropBpm();
            var dropStr = (bestDrop != null) ? ("-" + (bestDrop as Number).toString()) : "--";
            drawMiniMetric(dc, 134, 344, "SET", setNum, Pal.INHALE);
            drawMiniMetric(dc, CX, 344, "BEST DROP", dropStr, Pal.EXHALE);
            drawMiniMetric(dc, 320, 344, "GAIN MS", gainStr, Pal.COH_HI);
        } else {
            drawMiniMetric(dc, 134, 344, "GAIN MS", gainStr, Pal.COH_HI);
            drawMiniMetric(dc, CX, 344, "PEAK ΔHR", pkStr, Pal.EXHALE);
            drawMiniMetric(dc, 320, 344, "BREATHS", brCnt, Pal.INK);
        }
    }

    private function drawResonanceStagesCard(
        dc as Dc,
        activeStage as Number,
        winnerStage as Number?,
        y as Number,
        h as Number
    ) as Void {
        var x = 67;
        var w = 320;
        dc.setColor(Pal.CARD, Pal.CARD);
        dc.fillRoundedRectangle(x, y, w, h, 16);
        dc.setPenWidth(1);
        dc.setColor(Pal.HAIRLINE, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x, y, w, h, 16);

        dc.setColor(Pal.LABEL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, y + 18, fMicro, "RSA SWING (ΔBPM) BY RATE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var maxRsa = 12.0f;
        for (var i = 0; i < 5; i++) {
            var v = mSession.engine.stageMeanRsa(i);
            if (v != null && (v as Float) > maxRsa) {
                maxRsa = v as Float;
            }
        }

        // Generous 30px gap below header above tallest value label, and 20px footer margin for rate ticks!
        var barMaxH = h - 108;
        var baseY = y + h - 40;
        for (var s = 0; s < 5; s++) {
            var bx = x + 22 + s * 58;
            var bw = 44;
            var val = mSession.engine.stageMeanRsa(s);
            var isWin = (winnerStage != null && s == (winnerStage as Number));
            var isCur = (winnerStage == null && s == activeStage);
            var col = isWin ? Pal.HRM_OK : (isCur ? Pal.INHALE : Pal.HAIRLINE);

            if (val != null) {
                var bh = Fmt.round(Fmt.clampFloat((val as Float) / maxRsa, 0.12f, 1.0f) * barMaxH.toFloat());
                dc.setColor(col, col);
                dc.fillRoundedRectangle(bx, baseY - bh, bw, bh, 6);
                dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
                dc.drawText(bx + bw / 2, baseY - bh - 13, fMicro, (val as Float).format("%.0f"), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                dc.setColor(isCur ? Pal.INHALE : Pal.CARD_HI, isCur ? Pal.INHALE : Pal.CARD_HI);
                dc.fillRoundedRectangle(bx, baseY - 6, bw, 6, 3);
            }

            var rateLbl = Fmt.rateX10Str(BreathProtocol.finderRateX10ForStage(s));
            dc.setColor((isWin || isCur) ? Pal.INK : Pal.LABEL, Graphics.COLOR_TRANSPARENT);
            dc.drawText(bx + bw / 2, baseY + 18, fMicro, rateLbl, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    private function drawSeriesCard(
        dc as Dc,
        series as FullSeriesBuffer,
        title as String,
        lineCol as Number,
        x as Number,
        y as Number,
        w as Number,
        h as Number
    ) as Void {
        dc.setColor(Pal.CARD, Pal.CARD);
        dc.fillRoundedRectangle(x, y, w, h, 16);
        dc.setPenWidth(1);
        dc.setColor(Pal.HAIRLINE, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x, y, w, h, 16);

        dc.setColor(Pal.LABEL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + 14, y + 18, fMicro, title, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        var cnt = series.count();
        if (!series.hasValidData() || cnt < 2) {
            dc.setColor(Pal.MUTED, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, y + h / 2 + 8, fSub, "MEASURING BASELINE...", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        var lo = series.minValue() as Number;
        var hi = series.maxValue() as Number;
        if (hi - lo < 8) {
            var mid = (hi + lo) / 2;
            lo = mid - 4;
            hi = mid + 4;
        }
        var span = (hi - lo).toFloat();

        var plotX = x + 14;
        var plotY = y + 36;
        var plotW = w - 66;
        var plotH = h - 50;
        var vals = series.values();

        dc.setPenWidth(3);
        dc.setColor(lineCol, Graphics.COLOR_TRANSPARENT);
        var prevX = -1;
        var prevY = -1;
        var lastX = -1;
        var lastY = -1;
        for (var i = 0; i < cnt; i++) {
            var v = vals[i];
            var px = plotX + Fmt.round((i.toFloat() / (cnt - 1).toFloat()) * plotW.toFloat());
            if (v != FullSeriesBuffer.MISSING) {
                var norm = (v - lo).toFloat() / span;
                var py = plotY + plotH - Fmt.round(Fmt.clampFloat(norm, 0.0f, 1.0f) * plotH.toFloat());
                if (prevX >= 0) {
                    dc.drawLine(prevX, prevY, px, py);
                }
                prevX = px;
                prevY = py;
                lastX = px;
                lastY = py;
            } else {
                prevX = -1;
            }
        }
        if (lastX >= 0) {
            dc.setColor(Pal.INK, Pal.INK);
            dc.fillCircle(lastX, lastY, 4);
        }

        dc.setColor(Pal.SUB, Graphics.COLOR_TRANSPARENT);
        dc.drawText(plotX + plotW + 8, plotY + 8, fMicro, hi.toString(), Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(plotX + plotW + 8, plotY + plotH - 8, fMicro, lo.toString(), Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawPausedPill(dc as Dc) as Void {
        var prompt = mSession.isPausePromptPending();
        var w = prompt ? 256 : 180;
        var x = CX - (w / 2);
        dc.setColor(Pal.BG, Pal.BG);
        dc.fillRoundedRectangle(x, 194, w, 56, 22);
        dc.setPenWidth(3);
        dc.setColor(Pal.HOLD, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x, 194, w, 56, 22);
        dc.drawText(CX, 222, prompt ? fSub : fTitle, prompt ? "STILL EXERCISING?" : "PAUSED", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // --- Post-Session Swipable 3-Page Saved Summary ---

    private function drawSavedSummary(dc as Dc) as Void {
        var sum = mSession.savedSummary();
        var sp = mSession.summaryPage();

        // 3 summary dots at y = 22
        for (var i = 0; i < BiofeedbackSession.SUMMARY_PAGE_COUNT; i++) {
            var dx = CX + (i - 1) * 16;
            if (i == sp) {
                dc.setColor(Pal.HRM_OK, Pal.HRM_OK);
                dc.fillCircle(dx, 22, 4);
            } else {
                dc.setColor(Pal.MUTED, Pal.MUTED);
                dc.fillCircle(dx, 22, 2);
            }
        }

        var proto = (sum.hasKey(:protocol)) ? (sum[:protocol] as Number) : BreathProtocol.PROTO_RESONANCE;

        if (sp == BiofeedbackSession.SUMMARY_HERO) {
            var winRate = sum[:winnerRateX10] as Number?;
            if (proto == BreathProtocol.PROTO_RES_FINDER && winRate != null) {
                dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
                dc.drawText(CX, 52, fLbl, "PERSONAL RESONANCE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

                // Tightly coupled, optically centered, baseline-aligned "5.5 BR/M" hero lockup
                var rateTxt = Fmt.rateX10Str(winRate as Number);
                var unitTxt = "BR/M";
                var rW = dc.getTextWidthInPixels(rateTxt, fBig);
                var uW = dc.getTextWidthInPixels(unitTxt, fSub);
                var lockStartX = CX - ((rW + 10 + uW) / 2);
                dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
                dc.drawText(lockStartX, 106, fBig, rateTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
                dc.setColor(Pal.INHALE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(lockStartX + rW + 10, 117, fSub, unitTxt, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

                drawResonanceStagesCard(dc, -1, sum[:winnerStage] as Number?, 154, 202);

                dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
                dc.drawText(CX, 386, fMicro, "SAVED TO RESONANCE PRESET", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                return;
            }

            dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 56, fLbl, BreathProtocol.protocolTitle(proto) + " SAVED", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            if (proto == BreathProtocol.PROTO_IMST) {
                var breathsDone = (sum.hasKey(:breaths) && sum[:breaths] != null) ? (sum[:breaths] as Number) : 0;
                var bDrop = sum[:bestImstDrop] as Number?;
                var restHrv = sum[:finalRmssd] as Number?;
                dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
                dc.drawText(CX, 134, fHero, breathsDone.toString(), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                dc.setColor(Pal.POWER_IN, Graphics.COLOR_TRANSPARENT);
                dc.drawText(CX, 196, fLbl, "LOADED IMST BREATHS", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

                dc.setColor(Pal.HAIRLINE, Pal.HAIRLINE);
                dc.fillRectangle(84, 224, 286, 1);
                dc.fillRectangle(CX - 1, 240, 2, 108);

                var dStr = (bDrop != null) ? ("-" + (bDrop as Number).toString()) : "--";
                var rHrvStr = (restHrv != null) ? (restHrv as Number).toString() : "--";
                drawTwoColStat(dc, 148, 252, "BEST DROP", dStr, "BPM", Pal.EXHALE);
                drawTwoColStat(dc, 306, 252, "REST HRV", rHrvStr, "MS", Pal.COH_HI);

                dc.setColor(Pal.MUTED, Graphics.COLOR_TRANSPARENT);
                dc.drawText(CX, 404, fMicro, "SWIPE FOR HR RESPONSE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                return;
            }

            var finalHrv = sum[:finalRmssd] as Number?;
            var gain = sum[:rmssdGain] as Number?;
            dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 134, fHero, (finalHrv != null) ? (finalHrv as Number).toString() : "--", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            var subHrv = "FINAL rMSSD (MS)";
            if (gain != null) {
                subHrv = "rMSSD MS  (" + Fmt.signedIntStr(gain) + " GAIN)";
            }
            dc.setColor(Pal.COH_HI, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 196, fLbl, subHrv, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            dc.setColor(Pal.HAIRLINE, Pal.HAIRLINE);
            dc.fillRectangle(84, 224, 286, 1);
            dc.fillRectangle(CX - 1, 240, 2, 108);

            var avgCoh = sum[:avgCoherence] as Number?;
            var cohStr = (avgCoh != null) ? ((avgCoh as Number).toString() + "%") : "--";
            var pkRsa = sum[:peakRsa] as Float?;
            var pkStr = (pkRsa != null) ? (pkRsa as Float).format("%.1f") : "--";
            drawTwoColStat(dc, 148, 252, "AVG COH", cohStr, "LOCK", coherenceColor(avgCoh));
            drawTwoColStat(dc, 306, 252, "PEAK ΔHR", pkStr, "BPM", Pal.EXHALE);

            dc.setColor(Pal.MUTED, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 404, fMicro, "SWIPE FOR HRV CURVE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        if (sp == BiofeedbackSession.SUMMARY_CURVE) {
            dc.setColor(Pal.INHALE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 54, fLbl, "VAGAL & HEART RESPONSE", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            var useHrv = mSession.hrvSeries.hasValidData();
            drawSeriesCard(
                dc,
                useHrv ? mSession.hrvSeries : mSession.hrSeries,
                useHrv ? "RECORDED rMSSD (MS)" : "RECORDED HR (BPM)",
                useHrv ? Pal.COH_HI : Pal.HR_WAVE,
                67,
                80,
                320,
                182
            );

            var avgHr = sum[:avgHr] as Number?;
            var minHr = sum[:minHr] as Number?;
            var meanRsa = sum[:meanRsa] as Float?;
            var breaths = sum[:breaths] as Number?;

            drawMiniMetric(dc, 134, 294, "MIN HR", (minHr != null) ? (minHr as Number).toString() : "--", Pal.EXHALE);
            drawMiniMetric(dc, CX, 294, "AVG HR", (avgHr != null) ? (avgHr as Number).toString() : "--", Pal.HR_WAVE);
            drawMiniMetric(dc, 320, 294, "AVG ΔHR", (meanRsa != null) ? (meanRsa as Float).format("%.0f") : "--", Pal.INHALE);

            var durS = (sum.hasKey(:durationSec)) ? (sum[:durationSec] as Number) : 0;
            var bCnt = (breaths != null) ? (breaths as Number) : 0;
            dc.setColor(Pal.LABEL, Graphics.COLOR_TRANSPARENT);
            dc.drawText(CX, 396, fMicro, Fmt.timerMS(durS) + " · " + bCnt.toString() + " BREATHS", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        // SUMMARY_DONE (Page 3/3)
        dc.setColor(Pal.HRM_OK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 64, fLbl, "LOGGED TO GARMIN CONNECT", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.CARD, Pal.CARD);
        dc.fillRoundedRectangle(77, 96, 300, 176, 20);
        dc.setPenWidth(1);
        dc.setColor(Pal.HAIRLINE, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(77, 96, 300, 176, 20);

        dc.setColor(Pal.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 132, fTitle, BreathProtocol.protocolTitle(proto), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var durSec = (sum.hasKey(:durationSec)) ? (sum[:durationSec] as Number) : 0;
        var pkHrv = sum[:peakRmssd] as Number?;
        dc.setColor(Pal.SUB, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 178, fSub, "TIME  " + Fmt.timerMS(durSec), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Pal.COH_HI, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 222, fSub, "PEAK HRV  " + ((pkHrv != null) ? ((pkHrv as Number).toString() + " MS") : "--"), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Tappable [ NEW SESSION ] action pill
        dc.setColor(Pal.HRM_OK, Pal.HRM_OK);
        dc.fillRoundedRectangle(115, 308, 224, 62, 26);
        dc.setColor(Pal.BG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 339, fTitle, "NEW SESSION", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Pal.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(CX, 404, fMicro, "BACK BUTTON TO EXIT", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function phaseAccentColor(phase as Number) as Number {
        if (phase == BreathProtocol.PHASE_INHALE) { return Pal.INHALE; }
        if (phase == BreathProtocol.PHASE_HOLD_FULL || phase == BreathProtocol.PHASE_HOLD_EMPTY) { return Pal.HOLD; }
        if (phase == BreathProtocol.PHASE_IMST_REST) { return Pal.REST; }
        return Pal.EXHALE;
    }

    private function protocolThemeColor(proto as Number) as Number {
        if (proto == BreathProtocol.PROTO_RESONANCE) { return Pal.EXHALE; }
        if (proto == BreathProtocol.PROTO_BOX) { return Pal.HOLD; }
        if (proto == BreathProtocol.PROTO_DOWNSHIFT) { return Pal.INHALE; }
        if (proto == BreathProtocol.PROTO_RES_FINDER) { return Pal.COH_HI; }
        return Pal.POWER_IN;
    }

    private function coherenceColor(coh as Number?) as Number {
        if (coh == null) { return Pal.LABEL; }
        var c = coh as Number;
        if (c >= 70) { return Pal.COH_HI; }
        if (c >= 40) { return Pal.COH_MID; }
        return Pal.COH_LOW;
    }
}
