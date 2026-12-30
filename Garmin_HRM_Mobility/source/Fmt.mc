import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;

// High-contrast AMOLED Mobility Avionics palette for Forerunner 965 (454x454).
module Pal {
    const BG        = 0x000000;
    const CARD      = 0x0C131B;
    const CARD_HI   = 0x142130;
    const GRID_DARK = 0x182636;
    const HAIRLINE  = 0x293A4D;

    const INK       = 0xF1EBDF; // Primary warm white
    const SUB       = 0xE2DDD4; // Secondary bright off-white
    const LABEL     = 0xACA69D; // Field headers (high contrast on AMOLED)
    const MUTED     = 0x707B88; // Subtle grid & inactive dots

    // Mobility kinematic & neuro-mechanical accents
    const ROM_LO    = 0x125E6E; // Freshly unlocked ROM zone
    const ROM_MID   = 0x1BA6B8; // Moderate dwell ROM zone
    const ROM_HI    = 0x1EE39A; // Deeply owned ROM zone / Released stretch
    const FLOW      = 0x2EC4FF; // Controlled articular glide / Elevation plane
    const TWIST     = 0x1EE39A; // Axial internal/external twist / Parasympathetic release
    const TRANS     = 0xFFB627; // Transverse horizontal sweep / Sympathetic guarding
    const CURSOR    = 0xFFFFFF; // Live 15 Hz 3D limb orientation reticle

    // HRM 600 & Cardiorespiratory accents
    const HRM_OK    = 0x19F08C; // Verified external HRM 600 lock
    const HRM_WARN  = 0xFFB627; // Searching / Reconnecting / Guarding
    const HRM_DROP  = 0xFF3B3B; // Disconnected / High tremor alert
    const HR_WAVE   = 0xFF5468; // Coral-crimson ECG heart rate

    // Dedicated ~60% luminance stationary Always-On Display (AOD) burn-in-safe palette
    const AOD_INK   = 0x9E9A92;
    const AOD_SUB   = 0x6E7680;
    const AOD_GREEN = 0x149E6B;
    const AOD_CYAN  = 0x1E82AA;
    const AOD_AMBER = 0xB37E1B;
}

module Fmt {
    function elapsedMs(nowMs as Number, startMs as Number?) as Number {
        return CoreFmt.elapsedMs(nowMs, startMs);
    }

    function round(x as Float or Double) as Number {
        return CoreFmt.round(x);
    }

    function clampFloat(x as Float, lo as Float, hi as Float) as Float {
        return CoreFmt.clampFloat(x, lo, hi);
    }

    function clampInt(x as Number, lo as Number, hi as Number) as Number {
        return CoreFmt.clampInt(x, lo, hi);
    }

    function timerMS(totalSec as Number) as String {
        return CoreFmt.timerMS(totalSec);
    }

    function signedIntStr(val as Number?) as String {
        return CoreFmt.signedIntStr(val);
    }
}
