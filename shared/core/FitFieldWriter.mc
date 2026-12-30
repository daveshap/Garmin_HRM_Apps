import Toybox.ActivityRecording;
import Toybox.FitContributor;
import Toybox.Lang;

// Lightweight Smart-Recording FitContributor Deduplicator & Safe Session Finalizer (ENG-018).
// Prevents redundant every-second `Field.setData()` calls when values haven't changed and guarantees
// `Session.save()` failures cleanly `discard()` the recording handle so future sessions never lock.
module FitFieldWriter {
    // Writes an integer FitContributor value ONLY if it changed from `lastWritten`.
    // Returns the updated `lastWritten` sentinel.
    function writeIntIfChanged(
        field as FitContributor.Field?,
        val as Number?,
        lastWritten as Number
    ) as Number {
        if (field == null || val == null) {
            return lastWritten;
        }
        var v = val as Number;
        if (v == lastWritten) {
            return lastWritten;
        }
        try {
            (field as FitContributor.Field).setData(v);
            return v;
        } catch (e) {
        }
        return lastWritten;
    }

    // Writes a float FitContributor value ONLY if it moved >= `eps` from `lastWritten`.
    function writeFloatIfChanged(
        field as FitContributor.Field?,
        val as Float?,
        lastWritten as Float?,
        eps as Float
    ) as Float? {
        if (field == null || val == null) {
            return lastWritten;
        }
        var v = val as Float;
        if (lastWritten != null && (v - (lastWritten as Float)).abs() < eps) {
            return lastWritten;
        }
        try {
            (field as FitContributor.Field).setData(v);
            return v;
        } catch (e) {
        }
        return lastWritten;
    }

    // Safe `Session.save()` with automatic `discard()` fallback on `false` or exception.
    function safeSaveOrDiscard(session as ActivityRecording.Session?) as Boolean {
        if (session == null) {
            return true;
        }
        var s = session as ActivityRecording.Session;
        try {
            var ok = s.save();
            if (ok == false) {
                try { s.discard(); } catch (eD1) {}
                return false;
            }
            return true;
        } catch (eSave) {
            try { s.discard(); } catch (eD2) {}
            return false;
        }
    }

    // Safe `Session.stop()` + `Session.discard()`.
    function safeDiscard(session as ActivityRecording.Session?) as Void {
        if (session == null) {
            return;
        }
        var s = session as ActivityRecording.Session;
        try {
            if (s.isRecording()) {
                s.stop();
            }
            s.discard();
        } catch (e) {
        }
    }
}
