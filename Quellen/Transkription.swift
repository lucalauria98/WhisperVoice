// Transkription: Audiodatei → ffmpeg (16 kHz Mono-WAV) → whisper.cpp → Text.
// Keine Oberfläche hier, damit sich die Kette auch ohne Fenster testen lässt.

import Foundation

struct Ergebnis {
    let text: String
    let sprache: String?        // nur bei „Automatisch“: von Whisper erkannt, z. B. "it"
    let audioSekunden: Double
    let rechenSekunden: Double
    /// Whisper-Segmente mit Zeitstempeln (für Videos und Chat). Ergänzt, ändert nichts am Rest.
    var segmente: [WhisperAntwort.Segment] = []
}

enum TranskriptionsFehler: LocalizedError {
    case programmFehlt(name: String, hinweis: String)
    case modellFehlt(gesucht: [String])
    case unlesbar(String)
    case keinTon
    case whisper(String)

    var errorDescription: String? {
        switch self {
        case let .programmFehlt(name, hinweis):
            return "\(name) nicht gefunden. \(hinweis)"
        case let .modellFehlt(gesucht):
            let liste = gesucht.isEmpty ? "" : "\nGesucht in: " + gesucht.joined(separator: ", ")
            return "Whisper-Modell nicht gefunden. Im Projektordner `bash einrichten.sh` ausführen.\(liste)"
        case let .unlesbar(detail):
            return "Die Datei ließ sich nicht als Audio lesen. \(detail)"
        case .keinTon:
            return "Die Datei enthält keinen Ton."
        case let .whisper(detail):
            return "Whisper ist gescheitert: \(detail)"
        }
    }
}

enum Werkzeuge {
    /// Aus dem Finder gestartete Apps kennen /opt/homebrew/bin nicht im PATH.
    static let suchordner = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]

    static func finde(_ namen: [String]) -> String? {
        for ordner in suchordner {
            for name in namen {
                let pfad = (ordner as NSString).appendingPathComponent(name)
                if FileManager.default.isExecutableFile(atPath: pfad) { return pfad }
            }
        }
        return nil
    }

    static var ffmpeg: String? { finde(["ffmpeg"]) }
    static var whisper: String? { finde(["whisper-cli", "whisper-cpp"]) }
    static var ytdlp: String? { finde(["yt-dlp"]) }

    /// Reihenfolge: Umgebungsvariable, Pfad aus der Info.plist (setzt einrichten.sh),
    /// Application Support.
    static var modellKandidaten: [String] {
        var liste: [String] = []
        if let env = ProcessInfo.processInfo.environment["WHISPERVOICE_MODELL"], !env.isEmpty {
            liste.append(env)
        }
        if let plist = Bundle.main.object(forInfoDictionaryKey: "WVModell") as? String, !plist.isEmpty {
            liste.append(plist)
        }
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/WhisperVoice/ggml-large-v3-turbo.bin").path
        liste.append(support)
        return liste.map { ($0 as NSString).expandingTildeInPath }
    }

    static var modell: String? {
        modellKandidaten.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Was zum Transkribieren fehlt, als Satz für die Oberfläche. `nil`, wenn alles da ist.
    static var einrichtungsProblem: String? {
        if ffmpeg == nil { return "ffmpeg fehlt. Installieren mit: brew install ffmpeg" }
        if whisper == nil { return "whisper.cpp fehlt. Installieren mit: brew install whisper-cpp" }
        if ytdlp == nil { return "yt-dlp fehlt. Installieren mit: brew install yt-dlp" }
        if modell == nil { return "Whisper-Modell fehlt. Im Projektordner `bash einrichten.sh` ausführen." }
        return nil
    }
}

enum Transkription {
    /// Pause zwischen zwei Segmenten, ab der ein neuer Absatz beginnt.
    static let absatzPauseMs = 1500

    /// Blockiert, bis die Transkription fertig ist. Nicht auf dem Main-Thread aufrufen.
    static func ausfuehren(datei: URL, sprache: String) throws -> Ergebnis {
        guard let ffmpeg = Werkzeuge.ffmpeg else {
            throw TranskriptionsFehler.programmFehlt(name: "ffmpeg", hinweis: "Installieren mit: brew install ffmpeg")
        }
        guard let whisper = Werkzeuge.whisper else {
            throw TranskriptionsFehler.programmFehlt(name: "whisper-cli", hinweis: "Installieren mit: brew install whisper-cpp")
        }
        guard let modell = Werkzeuge.modell else {
            throw TranskriptionsFehler.modellFehlt(gesucht: Werkzeuge.modellKandidaten)
        }

        let arbeit = FileManager.default.temporaryDirectory
            .appendingPathComponent("whispervoice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: arbeit, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: arbeit) }

        // 1. In das Format bringen, das whisper.cpp erwartet.
        let wav = arbeit.appendingPathComponent("ton.wav")
        let umwandlung = try starte(ffmpeg, [
            "-nostdin", "-loglevel", "error", "-y",
            "-i", datei.path,
            "-vn", "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le",
            wav.path,
        ])
        guard umwandlung.status == 0, FileManager.default.fileExists(atPath: wav.path) else {
            throw TranskriptionsFehler.unlesbar(kuerze(umwandlung.ausgabe))
        }
        let wavBytes = (try? FileManager.default.attributesOfItem(atPath: wav.path)[.size] as? Int) ?? 0
        let audioSekunden = Double(max(0, wavBytes - 44)) / 32_000   // 16 kHz × 16 bit × mono
        guard audioSekunden >= 0.1 else { throw TranskriptionsFehler.keinTon }

        // 2. Whisper laufen lassen.
        let praefix = arbeit.appendingPathComponent("ergebnis")
        let threads = min(8, max(2, ProcessInfo.processInfo.activeProcessorCount - 2))
        let beginn = Date()
        let lauf = try starte(whisper, [
            "-m", modell,
            "-f", wav.path,
            "-l", sprache,
            "-t", String(threads),
            "-oj", "-of", praefix.path,
            "-np",
        ])
        let rechenSekunden = Date().timeIntervalSince(beginn)

        let jsonDatei = praefix.appendingPathExtension("json")
        guard let roh = try? Data(contentsOf: jsonDatei) else {
            throw TranskriptionsFehler.whisper(kuerze(lauf.ausgabe))
        }
        // whisper.cpp kann an Token-Grenzen kaputtes UTF-8 schreiben; vor dem Parsen reparieren.
        let sauber = Data(String(decoding: roh, as: UTF8.self).utf8)
        let antwort: WhisperAntwort
        do {
            antwort = try JSONDecoder().decode(WhisperAntwort.self, from: sauber)
        } catch {
            throw TranskriptionsFehler.whisper("Antwort nicht lesbar (\(error.localizedDescription))")
        }

        return Ergebnis(
            text: zusammensetzen(antwort.transcription),
            // Bei fest vorgegebener Sprache meldet Whisper nur diese zurück; anzeigen
            // lohnt sich nur die tatsächlich erkannte.
            sprache: sprache == "auto" ? antwort.result?.language : nil,
            audioSekunden: audioSekunden,
            rechenSekunden: rechenSekunden,
            segmente: antwort.transcription
        )
    }

    // MARK: Text

    /// Fügt Segmente zu Fließtext zusammen. Nach einer längeren Pause am Satzende
    /// beginnt ein neuer Absatz.
    static func zusammensetzen(_ segmente: [WhisperAntwort.Segment]) -> String {
        var absaetze: [[String]] = [[]]
        var letztesEnde: Int?

        for segment in segmente {
            let text = bereinige(segment.text)
            if text.isEmpty { continue }
            if let ende = letztesEnde,
               segment.offsets.from - ende >= absatzPauseMs,
               let vorher = absaetze.last?.last,
               let letztes = vorher.last, ".!?…".contains(letztes) {
                absaetze.append([])
            }
            absaetze[absaetze.count - 1].append(text)
            letztesEnde = segment.offsets.to
        }
        return absaetze
            .filter { !$0.isEmpty }
            .map { $0.joined(separator: " ") }
            .joined(separator: "\n\n")
    }

    /// Entfernt Geräusch-Markierungen wie [Musik] oder (Lachen) und die bekannten
    /// Whisper-Halluzinationen bei Stille („Untertitel im Auftrag des ZDF …“).
    static func bereinige(_ segment: String) -> String {
        var text = ersetze(segment, #"\[[^\]]*\]"#, mit: " ")
        text = text.replacingOccurrences(of: "♪", with: " ")
        text = ersetze(text, #"\s+"#, mit: " ").trimmingCharacters(in: .whitespacesAndNewlines)

        if passt(text, #"^\(.*\)$"#) || passt(text, #"^\*.*\*$"#) { return "" }
        let klein = text.lowercased()
        if klein.contains("untertitel"), passt(klein, #"zdf|ard|funk|amara|wdr|ndr|swr"#) { return "" }
        if klein.contains("amara.org") { return "" }
        if passt(klein, #"^(vielen dank|danke) (fürs|für's|für das|für ihr) zuschauen[.!]?$"#) { return "" }
        if passt(klein, #"^thanks? (you )?for watching[.!]?$"#) { return "" }
        return text
    }

    // MARK: Hilfen

    private static func ersetze(_ text: String, _ muster: String, mit ersatz: String) -> String {
        text.replacingOccurrences(of: muster, with: ersatz, options: .regularExpression)
    }

    private static func passt(_ text: String, _ muster: String) -> Bool {
        text.range(of: muster, options: .regularExpression) != nil
    }

    /// Letzte aussagekräftige Zeile einer Programmausgabe, ohne die Metal-Startmeldungen.
    private static func kuerze(_ ausgabe: String) -> String {
        let zeile = ausgabe
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty && !$0.hasPrefix("ggml_") && !$0.hasPrefix("load_backend") }
        guard let zeile else { return "" }
        return "(" + String(zeile.prefix(200)) + ")"
    }

    private static func starte(_ programm: String, _ argumente: [String]) throws -> (status: Int32, ausgabe: String) {
        let prozess = Process()
        prozess.executableURL = URL(fileURLWithPath: programm)
        prozess.arguments = argumente
        prozess.standardInput = FileHandle.nullDevice
        let rohr = Pipe()
        prozess.standardOutput = rohr
        prozess.standardError = rohr
        try prozess.run()
        let daten = rohr.fileHandleForReading.readDataToEndOfFile()
        prozess.waitUntilExit()
        return (prozess.terminationStatus, String(decoding: daten, as: UTF8.self))
    }
}

/// Ausschnitt aus dem JSON, das `whisper-cli -oj` schreibt.
struct WhisperAntwort: Decodable {
    struct Ergebnis: Decodable { let language: String? }
    struct Segment: Decodable {
        struct Versatz: Decodable { let from: Int; let to: Int }
        let offsets: Versatz
        let text: String
    }
    let result: Ergebnis?
    let transcription: [Segment]
}
