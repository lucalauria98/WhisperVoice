// Warteschlange für YouTube-Videos: genau ein Job gleichzeitig, Status in der Datenbank.
// Die Datei-Warteschlange (`Verlauf`) bleibt unverändert; beide teilen sich nur Whisper,
// darum sperrt `GpuSperre` die gleichzeitige Nutzung.

import Foundation

/// Whisper belegt die GPU: Dateien und Videos laufen nie gleichzeitig.
enum Rechenplatz {
    private static let sperre = NSLock()
    static func belegt<T>(_ block: () throws -> T) rethrows -> T {
        sperre.lock()
        defer { sperre.unlock() }
        return try block()
    }
}

@MainActor
final class Videothek: ObservableObject {
    @Published private(set) var videos: [Video] = []
    /// Laufende Teilschritte, nur im Speicher („Ton laden …“).
    @Published private(set) var phasen: [Int64: String] = [:]
    @Published var auswahl: Int64?
    /// Kurze Rückmeldung zur Eingabe („Das ist kein YouTube-Link.“).
    @Published var meldung: String?
    @Published private(set) var datenbankFehler: String?

    let datenbank: Datenbank?
    private var arbeitet = false
    private var aktuelleID: Int64?
    private var abbruch: Abbruch?

    init() {
        var db: Datenbank?
        do {
            db = try Datenbank()
            // Beim Start unterbrochene Jobs wieder einreihen.
            try db?.ausfuehren("UPDATE videos SET status = 'wartet' WHERE status = 'laeuft'")
        } catch {
            datenbankFehler = error.localizedDescription
            db = nil
        }
        datenbank = db
        neuLaden()
        auswahl = videos.first?.id
        abarbeiten()
    }

    private func neuLaden() {
        videos = (try? datenbank?.alleVideos()) ?? []
    }

    private func aendere(_ id: Int64, _ block: (inout Video) -> Void) {
        if let i = videos.firstIndex(where: { $0.id == id }) { block(&videos[i]) }
    }

    func video(_ id: Int64?) -> Video? {
        guard let id else { return nil }
        return videos.first { $0.id == id }
    }

    // MARK: Eingabe

    /// Nimmt einen YouTube-Link an. `true`, wenn er gültig war.
    @discardableResult
    func hinzufuegen(_ eingabe: String) -> Bool {
        guard let id = YouTube.videoID(aus: eingabe) else {
            meldung = "Das ist kein YouTube-Link."
            return false
        }
        guard let db = datenbank else {
            meldung = datenbankFehler
            return false
        }
        meldung = nil
        if let vorhanden = videos.first(where: { $0.youtubeID == id }) {
            auswahl = vorhanden.id
            if vorhanden.status == .fehler { neuTranskribieren(vorhanden.id) }
            return true
        }
        do {
            let neu = try db.neuesVideo(youtubeID: id, url: YouTube.kanonisch(id))
            neuLaden()
            auswahl = neu
            abarbeiten()
        } catch {
            meldung = error.localizedDescription
            return false
        }
        return true
    }

    // MARK: Aktionen

    func neuTranskribieren(_ id: Int64) {
        guard let db = datenbank, video(id)?.status != .laeuft else { return }
        try? db.loescheSegmente(id)
        setzeStatus(id, .wartet)
        abarbeiten()
    }

    func abbrechen(_ id: Int64) {
        if aktuelleID == id { abbruch?.abbrechen() }
        setzeStatus(id, .fehler, "Abgebrochen.")
    }

    func loeschen(_ id: Int64) {
        if aktuelleID == id { abbruch?.abbrechen() }
        try? datenbank?.loescheVideo(id)
        phasen[id] = nil
        videos.removeAll { $0.id == id }
        if auswahl == id { auswahl = videos.first?.id }
    }

    func segmente(_ id: Int64) -> [Segment] {
        (try? datenbank?.segmente(id)) ?? []
    }

    private func setzeStatus(_ id: Int64, _ status: VideoStatus, _ fehler: String? = nil) {
        try? datenbank?.setzeStatus(id, status, fehler: fehler)
        aendere(id) { $0.status = status; $0.fehler = fehler }
        if status != .laeuft { phasen[id] = nil }
    }

    // MARK: Abarbeiten

    private func empfange(_ m: VideoMeldung, _ id: Int64) {
        switch m {
        case let .phase(text):
            if video(id)?.status == .laeuft { phasen[id] = text }
        case let .meta(meta):
            try? datenbank?.setzeMeta(id, meta)
            aendere(id) {
                $0.titel = meta.titel; $0.kanal = meta.kanal; $0.dauer = meta.dauer; $0.thumbnail = meta.thumbnail
            }
        }
    }

    /// Älteste wartende zuerst, immer nur ein Job.
    private func abarbeiten() {
        guard !arbeitet, datenbank != nil else { return }
        arbeitet = true
        Task {
            while let job = videos.last(where: { $0.status == .wartet }) {
                let id = job.id
                let url = job.url
                let box = Abbruch()
                abbruch = box
                aktuelleID = id
                setzeStatus(id, .laeuft)
                phasen[id] = "Startet …"

                let ergebnis = await Task.detached(priority: .userInitiated) {
                    Result {
                        try VideoJob.ausfuehren(url: url, abbruch: box) { m in
                            Task { @MainActor in self.empfange(m, id) }
                        }
                    }
                }.value

                aktuelleID = nil
                abbruch = nil
                // Abgebrochen, gelöscht oder neu eingereiht: Ergebnis verwerfen.
                guard !box.istAbgebrochen, video(id)?.status == .laeuft else { continue }
                switch ergebnis {
                case let .success(e):
                    do {
                        try datenbank?.speichereErgebnis(id, e)
                        aendere(id) { $0.status = .fertig; $0.fehler = nil; $0.quelle = e.quelle; $0.sprache = e.sprache }
                        phasen[id] = nil
                    } catch {
                        setzeStatus(id, .fehler, error.localizedDescription)
                    }
                case let .failure(fehler):
                    setzeStatus(id, .fehler, fehler.localizedDescription)
                }
            }
            arbeitet = false
        }
    }
}
