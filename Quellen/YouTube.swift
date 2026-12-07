// YouTube: Link prüfen, Infos und Untertitel per yt-dlp holen, sonst Audio für Whisper laden.
// Unterprozesse nur mit Argument-Array, keine Shell.

import Foundation

enum EinstellungVideo {
    static let sprache = "videoSprache"             // "auto" = Sprache des Videos
    static let autoUntertitel = "autoUntertitel"    // automatische YouTube-Untertitel erlauben
    static let anbieter = "chatAnbieter"
    static let ollamaAdresse = "ollamaAdresse"
    static let browserCookies = "browserCookies"    // aus | chrome | firefox | brave | edge | safari
    /// Optional: yt-dlp nutzt die YouTube-Anmeldung des gewählten Browsers (Standard aus).
    static var cookieArgumente: [String] {
        let b = UserDefaults.standard.string(forKey: browserCookies) ?? "aus"
        return ["chrome", "firefox", "brave", "edge", "safari"].contains(b) ? ["--cookies-from-browser", b] : []
    }
    static func modell(_ anbieter: String) -> String { "chatModell.\(anbieter)" }
}

// MARK: - Prozess

/// Erlaubt, einen laufenden Unterprozess von außen zu beenden.
final class Abbruch: @unchecked Sendable {
    private let sperre = NSLock()
    private var prozess: Process?
    private var abgebrochen = false

    var istAbgebrochen: Bool { sperre.lock(); defer { sperre.unlock() }; return abgebrochen }

    func setze(_ neu: Process?) {
        sperre.lock()
        prozess = neu
        let beenden = abgebrochen
        sperre.unlock()
        if beenden { neu?.terminate() }
    }

    func abbrechen() {
        sperre.lock()
        abgebrochen = true
        let p = prozess
        sperre.unlock()
        p?.terminate()
    }
}

enum Prozess {
    private final class Puffer: @unchecked Sendable { var daten = Data() }

    /// Blockiert bis zum Ende. Standardausgabe und Fehlerausgabe getrennt.
    static func lauf(_ programm: String, _ argumente: [String], abbruch: Abbruch? = nil)
        throws -> (status: Int32, aus: Data, fehler: String)
    {
        if abbruch?.istAbgebrochen == true { throw CancellationError() }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: programm)
        p.arguments = argumente
        p.standardInput = FileHandle.nullDevice
        var umgebung = ProcessInfo.processInfo.environment
        let bekannt = umgebung["PATH"] ?? ""
        umgebung["PATH"] = (Werkzeuge.suchordner + (bekannt.isEmpty ? [] : [bekannt])).joined(separator: ":")
        p.environment = umgebung
        let aus = Pipe(), fehler = Pipe()
        p.standardOutput = aus
        p.standardError = fehler
        try p.run()
        abbruch?.setze(p)

        let fehlerPuffer = Puffer()
        let gruppe = DispatchGroup()
        gruppe.enter()
        DispatchQueue.global().async {
            fehlerPuffer.daten = fehler.fileHandleForReading.readDataToEndOfFile()
            gruppe.leave()
        }
        let daten = aus.fileHandleForReading.readDataToEndOfFile()
        gruppe.wait()
        p.waitUntilExit()
        abbruch?.setze(nil)
        if abbruch?.istAbgebrochen == true { throw CancellationError() }
        return (p.terminationStatus, daten, String(decoding: fehlerPuffer.daten, as: UTF8.self))
    }
}

// MARK: - Fehler

enum YouTubeFehler: LocalizedError {
    case ytdlpFehlt
    case ungueltig
    case meldung(String)

    var errorDescription: String? {
        switch self {
        case .ytdlpFehlt: return "yt-dlp fehlt. Installieren mit: brew install yt-dlp"
        case .ungueltig: return "Das ist kein YouTube-Link."
        case let .meldung(text): return text
        }
    }

    /// Übersetzt die Fehlerausgabe von yt-dlp in einen kurzen deutschen Satz.
    static func uebersetze(_ ausgabe: String) -> YouTubeFehler {
        let zeile = ausgabe.split(separator: "\n").map(String.init)
            .last { $0.contains("ERROR") } ?? ausgabe.split(separator: "\n").last.map(String.init) ?? ""
        let klein = zeile.lowercased()
        let update = " Vielleicht ist yt-dlp veraltet: brew upgrade yt-dlp"
        if klein.contains("private video") { return .meldung("Das Video ist privat.") }
        if klein.contains("confirm your age") || klein.contains("age-restricted") || klein.contains("inappropriate for some users") {
            return .meldung("Das Video ist altersbeschränkt und lässt sich ohne Anmeldung nicht laden.")
        }
        if klein.contains("not a bot") { return .meldung("YouTube verlangt eine Anmeldung („kein Bot“). Später nochmal versuchen." + update) }
        if klein.contains("video unavailable") || klein.contains("is unavailable") || klein.contains("been removed") || klein.contains("no longer available") {
            return .meldung("Das Video ist nicht verfügbar.")
        }
        if klein.contains("members-only") || klein.contains("members only") { return .meldung("Das Video ist nur für Kanalmitglieder.") }
        if klein.contains("live event") || klein.contains("premiere") { return .meldung("Das Video hat noch nicht begonnen.") }
        if klein.contains("name or service not known") || klein.contains("nodename nor servname")
            || klein.contains("network is unreachable") || klein.contains("offline")
            || klein.contains("unable to download webpage") || klein.contains("timed out") {
            return .meldung("Keine Internetverbindung zu YouTube.")
        }
        if klein.contains("http error 403") {
            return .meldung("YouTube verweigert den Download dieses Videos (HTTP 403). Das passiert bei manchen Videos ohne Anmeldung. Hilfe: Einstellungen → YouTube → „Anmeldung aus Browser nutzen“. Oder ein Video mit Untertiteln wählen.")
        }
        if klein.contains("could not copy") || klein.contains("cookies") || klein.contains("operation not permitted") {
            return .meldung("Die Browser-Cookies ließen sich nicht lesen. Anderen Browser wählen oder die Option ausschalten. (\(String(zeile.prefix(150))))")
        }
        if klein.contains("nsig") || klein.contains("unable to extract")
            || klein.contains("report this issue") {
            return .meldung("YouTube hat sich geändert oder die Anfrage wurde abgelehnt." + update + "\nOriginal: " + String(zeile.prefix(200)))
        }
        let kurz = zeile.replacingOccurrences(of: "ERROR: ", with: "").prefix(200)
        return .meldung(kurz.isEmpty ? "yt-dlp ist gescheitert." : "yt-dlp: \(kurz)")
    }
}

// MARK: - Daten

struct Metadaten: Sendable {
    let youtubeID: String
    let titel: String
    let kanal: String
    let dauer: Int
    let thumbnail: String?
    let sprache: String?
    let manuell: [String]       // Sprachen mit von Menschen erstellten Untertiteln
    let automatisch: [String]   // Sprachen mit automatischen Untertiteln
}

enum YouTube {
    private static let hosts: Set<String> = ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be"]

    static func kanonisch(_ id: String) -> String { "https://www.youtube.com/watch?v=\(id)" }

    /// Video-ID, wenn der Text genau ein YouTube-Link ist. Sonst `nil`.
    static func videoID(aus eingabe: String) -> String? {
        let text = eingabe.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace),
              let komp = URLComponents(string: text),
              let schema = komp.scheme?.lowercased(), schema == "https" || schema == "http",
              let host = komp.host?.lowercased(), hosts.contains(host) else { return nil }
        let teile = komp.path.split(separator: "/").map(String.init)
        var kandidat: String?
        if host == "youtu.be" {
            kandidat = teile.first
        } else if teile.first == "watch" {
            kandidat = komp.queryItems?.first(where: { $0.name == "v" })?.value
        } else if let erster = teile.first, ["shorts", "live", "embed", "v"].contains(erster), teile.count >= 2 {
            kandidat = teile[1]
        }
        guard let id = kandidat, id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil else { return nil }
        return id
    }

    /// Findet einen YouTube-Link irgendwo in einem Text (für die Zwischenablage).
    static func link(inText text: String) -> String? {
        text.split(whereSeparator: \.isWhitespace).map(String.init).first { videoID(aus: $0) != nil }
    }

    // MARK: Infos

    static func metadaten(url: String, abbruch: Abbruch) throws -> Metadaten {
        guard let ytdlp = Werkzeuge.ytdlp else { throw YouTubeFehler.ytdlpFehlt }
        guard let id = videoID(aus: url) else { throw YouTubeFehler.ungueltig }
        let lauf = try Prozess.lauf(ytdlp, [
            "--dump-single-json", "--no-playlist", "--no-warnings", "--skip-download",
        ] + EinstellungVideo.cookieArgumente + [
            "--", kanonisch(id),
        ], abbruch: abbruch)
        guard lauf.status == 0 else { throw YouTubeFehler.uebersetze(lauf.fehler) }
        guard let json = try? JSONSerialization.jsonObject(with: lauf.aus) as? [String: Any] else {
            throw YouTubeFehler.meldung("Antwort von yt-dlp nicht lesbar.")
        }
        func sprachen(_ schluessel: String) -> [String] {
            ((json[schluessel] as? [String: Any]) ?? [:]).keys
                .filter { $0 != "live_chat" }
                .sorted()
        }
        return Metadaten(
            youtubeID: id,
            titel: (json["title"] as? String) ?? id,
            kanal: (json["channel"] as? String) ?? (json["uploader"] as? String) ?? "",
            dauer: Int((json["duration"] as? Double) ?? Double((json["duration"] as? Int) ?? 0)),
            thumbnail: json["thumbnail"] as? String,
            sprache: json["language"] as? String,
            manuell: sprachen("subtitles"),
            automatisch: sprachen("automatic_captions")
        )
    }

    // MARK: Untertitel

    private static func grundsprache(_ code: String) -> String {
        code.lowercased().split(separator: "-").first.map(String.init) ?? code.lowercased()
    }

    /// Gewählte Sprache, sonst Videosprache, sonst (nur bei manuellen) die erste vorhandene.
    static func waehleSprache(_ verfuegbar: [String], gewuenscht: String, video: String?, erstebeste: Bool) -> String? {
        func passt(_ schluessel: String, _ code: String) -> Bool {
            let k = schluessel.lowercased()
            return k == code || k.hasPrefix(code + "-")
        }
        var codes: [String] = []
        if gewuenscht != "auto" { codes.append(gewuenscht.lowercased()) }
        if let video { codes.append(grundsprache(video)) }
        for code in codes {
            // Automatische Untertitel: die Originalspur („de-orig“) vor Übersetzungen.
            if let treffer = verfuegbar.first(where: { $0.lowercased() == code + "-orig" })
                ?? verfuegbar.first(where: { passt($0, code) }) { return treffer }
        }
        return erstebeste ? verfuegbar.first : nil
    }

    /// Lädt Untertitel. `nil`, wenn es keine passenden gibt.
    static func untertitel(meta: Metadaten, gewuenscht: String, automatischErlaubt: Bool, abbruch: Abbruch)
        throws -> (segmente: [Segment], sprache: String, automatisch: Bool)?
    {
        guard let ytdlp = Werkzeuge.ytdlp else { throw YouTubeFehler.ytdlpFehlt }
        var automatisch = false
        var wahl = waehleSprache(meta.manuell, gewuenscht: gewuenscht, video: meta.sprache, erstebeste: true)
        if wahl == nil, automatischErlaubt {
            wahl = waehleSprache(meta.automatisch, gewuenscht: gewuenscht, video: meta.sprache, erstebeste: false)
            automatisch = wahl != nil
        }
        guard let sprache = wahl else { return nil }

        let ordner = FileManager.default.temporaryDirectory.appendingPathComponent("whispervoice-yt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: ordner) }

        var argumente = EinstellungVideo.cookieArgumente + [
            "--skip-download", "--no-playlist", "--no-warnings",
            automatisch ? "--write-auto-subs" : "--write-subs",
            "--sub-langs", sprache,
            "--sub-format", "vtt/best", "--convert-subs", "vtt",
        ]
        if let ffmpeg = Werkzeuge.ffmpeg { argumente += ["--ffmpeg-location", ffmpeg] }
        argumente += ["-o", ordner.appendingPathComponent("%(id)s.%(ext)s").path, "--", kanonisch(meta.youtubeID)]

        let lauf = try Prozess.lauf(ytdlp, argumente, abbruch: abbruch)
        guard lauf.status == 0 else { throw YouTubeFehler.uebersetze(lauf.fehler) }
        let dateien = (try? FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: nil)) ?? []
        guard let vtt = dateien.first(where: { $0.pathExtension == "vtt" }),
              let roh = try? String(contentsOf: vtt, encoding: .utf8) else { return nil }
        let segmente = Untertitel.lies(vtt: roh)
        return segmente.isEmpty ? nil : (segmente, sprache, automatisch)
    }

    // MARK: Audio

    static func audioLaden(id: String, nach ordner: URL, abbruch: Abbruch) throws -> URL {
        guard let ytdlp = Werkzeuge.ytdlp else { throw YouTubeFehler.ytdlpFehlt }
        let lauf = try Prozess.lauf(ytdlp, [
            "-f", "bestaudio/best", "--no-playlist", "--no-warnings", "--no-part",
        ] + EinstellungVideo.cookieArgumente + [
            "-o", ordner.appendingPathComponent("audio.%(ext)s").path,
            "--", kanonisch(id),
        ], abbruch: abbruch)
        guard lauf.status == 0 else { throw YouTubeFehler.uebersetze(lauf.fehler) }
        let dateien = (try? FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: nil)) ?? []
        guard let audio = dateien.first(where: { $0.lastPathComponent.hasPrefix("audio.") }) else {
            throw YouTubeFehler.meldung("Der Ton ließ sich nicht laden.")
        }
        return audio
    }
}

// MARK: - Ablauf eines Jobs

enum VideoMeldung: Sendable {
    case phase(String)
    case meta(Metadaten)
}

struct JobErgebnis: Sendable {
    let segmente: [Segment]
    let quelle: String      // untertitel | untertitel_auto | whisper
    let sprache: String?
}

enum VideoJob {
    /// Blockiert. Nicht auf dem Main-Thread aufrufen.
    static func ausfuehren(url: String, abbruch: Abbruch, melde: @Sendable (VideoMeldung) -> Void) throws -> JobErgebnis {
        let standard = UserDefaults.standard
        let gewuenscht = standard.string(forKey: EinstellungVideo.sprache) ?? "auto"
        let autoErlaubt = standard.bool(forKey: EinstellungVideo.autoUntertitel)

        melde(.phase("Video-Infos laden …"))
        let meta = try YouTube.metadaten(url: url, abbruch: abbruch)
        melde(.meta(meta))

        melde(.phase("Untertitel suchen …"))
        if let u = try YouTube.untertitel(meta: meta, gewuenscht: gewuenscht, automatischErlaubt: autoErlaubt, abbruch: abbruch) {
            return JobErgebnis(segmente: u.segmente, quelle: u.automatisch ? "untertitel_auto" : "untertitel", sprache: u.sprache)
        }

        // Kein passender Untertitel: Ton laden und lokal mit Whisper transkribieren.
        let ordner = FileManager.default.temporaryDirectory.appendingPathComponent("whispervoice-yt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: ordner) }

        melde(.phase("Ton laden …"))
        let audio = try YouTube.audioLaden(id: meta.youtubeID, nach: ordner, abbruch: abbruch)

        var whisperSprache = "auto"
        if gewuenscht != "auto" {
            whisperSprache = gewuenscht
        } else if let video = meta.sprache {
            let code = video.lowercased().split(separator: "-").first.map(String.init) ?? ""
            if sprachen.contains(where: { $0.code == code }) { whisperSprache = code }
        }

        melde(.phase("Whisper transkribiert …"))
        let ergebnis = try Rechenplatz.belegt { try Transkription.ausfuehren(datei: audio, sprache: whisperSprache) }
        if abbruch.istAbgebrochen { throw CancellationError() }
        let segmente = ergebnis.segmente.compactMap { s -> Segment? in
            let text = Transkription.bereinige(s.text)
            return text.isEmpty ? nil : Segment(startMs: s.offsets.from, endMs: s.offsets.to, text: text)
        }
        guard !segmente.isEmpty else { throw YouTubeFehler.meldung("Kein gesprochener Text erkannt.") }
        return JobErgebnis(segmente: segmente, quelle: "whisper", sprache: ergebnis.sprache ?? (whisperSprache == "auto" ? nil : whisperSprache))
    }
}
