// Untertitel: VTT lesen, bereinigen, zu Absätzen mit Zeitstempel zusammenfassen.
// Gemeinsame Datentypen für Untertitel und Whisper-Ergebnisse.

import Foundation

struct Segment: Equatable, Sendable {
    let startMs: Int
    let endMs: Int
    let text: String
}

struct Absatz: Identifiable, Equatable, Sendable {
    let startMs: Int
    let text: String
    var id: Int { startMs }
}

enum Untertitel {
    /// Absatzwechsel nach Pause am Satzende (wie in `Transkription.zusammensetzen`).
    static let absatzPauseMs = Transkription.absatzPauseMs
    /// Ein Absatz wird spätestens nach dieser Länge am nächsten Satzende beendet,
    /// damit die Zeitstempel für den Chat fein genug bleiben.
    static let maxAbsatzMs = 30_000

    // MARK: VTT lesen

    static func lies(vtt roh: String) -> [Segment] {
        let text = roh.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var segmente: [Segment] = []
        var vorherigeZeilen: [String] = []

        for block in text.components(separatedBy: "\n\n") {
            let zeilen = block.components(separatedBy: "\n")
            guard let zeitIndex = zeilen.firstIndex(where: { $0.contains("-->") }),
                  let (von, bis) = zeiten(zeilen[zeitIndex]) else { continue }

            let inhalt = zeilen[(zeitIndex + 1)...]
                .map(saeubere)
                .filter { !$0.isEmpty }

            // Rolling Captions: Zeilen, die schon im vorigen Cue standen, nicht doppelt nehmen.
            let neu = inhalt.filter { !vorherigeZeilen.contains($0) }
            vorherigeZeilen = inhalt
            let gesamt = Transkription.bereinige(neu.joined(separator: " "))
            guard !gesamt.isEmpty else { continue }
            if let letztes = segmente.last, letztes.text == gesamt { continue }
            segmente.append(Segment(startMs: von, endMs: max(bis, von), text: gesamt))
        }
        return segmente
    }

    private static let zeitMuster = try! NSRegularExpression(
        pattern: #"(?:(\d+):)?(\d{1,2}):(\d{2})[.,](\d{3})\s*-->\s*(?:(\d+):)?(\d{1,2}):(\d{2})[.,](\d{3})"#)
    private static let tagMuster = try! NSRegularExpression(pattern: #"<[^>]*>"#)

    private static func zeiten(_ zeile: String) -> (Int, Int)? {
        let ns = zeile as NSString
        guard let m = zeitMuster.firstMatch(in: zeile, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func zahl(_ i: Int) -> Int { m.range(at: i).location == NSNotFound ? 0 : Int(ns.substring(with: m.range(at: i))) ?? 0 }
        let von = ((zahl(1) * 60 + zahl(2)) * 60 + zahl(3)) * 1000 + zahl(4)
        let bis = ((zahl(5) * 60 + zahl(6)) * 60 + zahl(7)) * 1000 + zahl(8)
        return (von, bis)
    }

    private static func saeubere(_ zeile: String) -> String {
        var t = tagMuster.stringByReplacingMatches(
            in: zeile, range: NSRange(location: 0, length: (zeile as NSString).length), withTemplate: "")
        for (a, b) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Absätze

    static func absaetze(_ segmente: [Segment]) -> [Absatz] {
        var ergebnis: [Absatz] = []
        var start: Int?
        var teile: [String] = []
        var letztesEnde = 0

        func abschliessen() {
            if let s = start, !teile.isEmpty { ergebnis.append(Absatz(startMs: s, text: teile.joined(separator: " "))) }
            start = nil
            teile = []
        }

        for segment in segmente {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            if let s = start, let vorher = teile.last, let zeichen = vorher.last {
                let satzende = ".!?…".contains(zeichen)
                // Ohne Satzzeichen (z. B. Liedtexte) nach der doppelten Länge hart trennen.
                if satzende && (segment.startMs - letztesEnde >= absatzPauseMs || segment.startMs - s >= maxAbsatzMs)
                    || segment.startMs - s >= 2 * maxAbsatzMs {
                    abschliessen()
                }
            }
            if start == nil { start = segment.startMs }
            teile.append(text)
            letztesEnde = segment.endMs
        }
        abschliessen()
        return ergebnis
    }

    // MARK: Ausgabe

    /// `[mm:ss]`, bei Videos ab einer Stunde `[h:mm:ss]`.
    static func zeit(_ ms: Int, mitStunden: Bool) -> String {
        let s = max(0, ms) / 1000
        if mitStunden { return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) }
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    static func text(_ absaetze: [Absatz], mitZeit: Bool, mitStunden: Bool) -> String {
        absaetze
            .map { mitZeit ? "[\(zeit($0.startMs, mitStunden: mitStunden))] \($0.text)" : $0.text }
            .joined(separator: "\n\n")
    }
}
