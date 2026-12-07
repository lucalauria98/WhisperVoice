// Datenbank: SQLite (System-Bibliothek) in ~/Library/Application Support/WhisperVoice/app.db.
// Nur auf dem Main-Thread benutzen.

import Foundation
import SQLite3

struct DatenbankFehler: LocalizedError {
    let meldung: String
    var errorDescription: String? { "Datenbank: \(meldung)" }
}

enum SQLWert {
    case text(String)
    case ganz(Int64)
    case kommazahl(Double)
    case leer
}

enum VideoStatus: String {
    case wartet, laeuft, fertig, fehler
}

struct Video: Identifiable, Equatable {
    let id: Int64
    let youtubeID: String
    let url: String
    var titel: String
    var kanal: String
    var dauer: Int
    var thumbnail: String?
    var quelle: String?     // untertitel | untertitel_auto | whisper
    var sprache: String?
    var status: VideoStatus
    var fehler: String?
    let erstellt: Date
}

struct GespeicherteNachricht {
    let rolle: String       // user | assistant
    let text: String
}

@MainActor
final class Datenbank {
    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    nonisolated static var standardPfad: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/WhisperVoice/app.db")
    }

    init(pfad: URL = Datenbank.standardPfad) throws {
        try FileManager.default.createDirectory(at: pfad.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(pfad.path, &db) == SQLITE_OK else { throw fehler() }
        try ausfuehren("PRAGMA foreign_keys = ON")
        try migrieren()
    }

    // MARK: Grundfunktionen

    struct Zeile {
        fileprivate let stmt: OpaquePointer?
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        func textOderNil(_ i: Int32) -> String? { sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : text(i) }
        func ganz(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
        func kommazahl(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
    }

    private func fehler() -> DatenbankFehler {
        DatenbankFehler(meldung: db.map { String(cString: sqlite3_errmsg($0)) } ?? "unbekannt")
    }

    private func vorbereiten(_ sql: String, _ werte: [SQLWert]) throws -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw fehler() }
        for (i, wert) in werte.enumerated() {
            let n = Int32(i + 1)
            switch wert {
            case let .text(t): sqlite3_bind_text(stmt, n, t, -1, Self.transient)
            case let .ganz(g): sqlite3_bind_int64(stmt, n, g)
            case let .kommazahl(k): sqlite3_bind_double(stmt, n, k)
            case .leer: sqlite3_bind_null(stmt, n)
            }
        }
        return stmt
    }

    func ausfuehren(_ sql: String, _ werte: [SQLWert] = []) throws {
        let stmt = try vorbereiten(sql, werte)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw fehler() }
    }

    func abfrage<T>(_ sql: String, _ werte: [SQLWert] = [], _ lesen: (Zeile) -> T) throws -> [T] {
        let stmt = try vorbereiten(sql, werte)
        defer { sqlite3_finalize(stmt) }
        var ergebnis: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW { ergebnis.append(lesen(Zeile(stmt: stmt))) }
            else if rc == SQLITE_DONE { break }
            else { throw fehler() }
        }
        return ergebnis
    }

    var letzteID: Int64 { sqlite3_last_insert_rowid(db) }

    func transaktion(_ block: () throws -> Void) throws {
        try ausfuehren("BEGIN")
        do {
            try block()
            try ausfuehren("COMMIT")
        } catch {
            try? ausfuehren("ROLLBACK")
            throw error
        }
    }

    // MARK: Schema

    private func migrieren() throws {
        let version = try abfrage("PRAGMA user_version") { Int($0.ganz(0)) }.first ?? 0
        if version < 1 {
            try transaktion {
                try ausfuehren("""
                    CREATE TABLE videos (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        youtube_id TEXT NOT NULL,
                        url TEXT NOT NULL,
                        titel TEXT NOT NULL,
                        kanal TEXT NOT NULL DEFAULT '',
                        dauer INTEGER NOT NULL DEFAULT 0,
                        thumbnail TEXT,
                        quelle TEXT,
                        sprache TEXT,
                        status TEXT NOT NULL,
                        fehler TEXT,
                        erstellt REAL NOT NULL
                    )
                    """)
                try ausfuehren("""
                    CREATE TABLE segmente (
                        video_id INTEGER NOT NULL REFERENCES videos(id) ON DELETE CASCADE,
                        start_ms INTEGER NOT NULL,
                        ende_ms INTEGER NOT NULL,
                        text TEXT NOT NULL
                    )
                    """)
                try ausfuehren("CREATE INDEX segmente_video ON segmente(video_id, start_ms)")
                try ausfuehren("""
                    CREATE TABLE chats (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        video_id INTEGER NOT NULL REFERENCES videos(id) ON DELETE CASCADE,
                        anbieter TEXT NOT NULL,
                        modell TEXT NOT NULL,
                        erstellt REAL NOT NULL
                    )
                    """)
                try ausfuehren("""
                    CREATE TABLE nachrichten (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        chat_id INTEGER NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
                        rolle TEXT NOT NULL,
                        text TEXT NOT NULL,
                        erstellt REAL NOT NULL
                    )
                    """)
                try ausfuehren("PRAGMA user_version = 1")
            }
        }
    }

    // MARK: Videos

    private static let videoSpalten =
        "id, youtube_id, url, titel, kanal, dauer, thumbnail, quelle, sprache, status, fehler, erstellt"

    private static func video(_ z: Zeile) -> Video {
        Video(
            id: z.ganz(0), youtubeID: z.text(1), url: z.text(2), titel: z.text(3), kanal: z.text(4),
            dauer: Int(z.ganz(5)), thumbnail: z.textOderNil(6), quelle: z.textOderNil(7), sprache: z.textOderNil(8),
            status: VideoStatus(rawValue: z.text(9)) ?? .fehler, fehler: z.textOderNil(10),
            erstellt: Date(timeIntervalSince1970: z.kommazahl(11))
        )
    }

    /// Neueste zuerst.
    func alleVideos() throws -> [Video] {
        try abfrage("SELECT \(Self.videoSpalten) FROM videos ORDER BY erstellt DESC, id DESC", [], Self.video)
    }

    func neuesVideo(youtubeID: String, url: String) throws -> Int64 {
        try ausfuehren(
            "INSERT INTO videos (youtube_id, url, titel, status, erstellt) VALUES (?, ?, ?, 'wartet', ?)",
            [.text(youtubeID), .text(url), .text(url), .kommazahl(Date().timeIntervalSince1970)])
        return letzteID
    }

    func setzeMeta(_ id: Int64, _ m: Metadaten) throws {
        try ausfuehren(
            "UPDATE videos SET titel = ?, kanal = ?, dauer = ?, thumbnail = ? WHERE id = ?",
            [.text(m.titel), .text(m.kanal), .ganz(Int64(m.dauer)), m.thumbnail.map { .text($0) } ?? .leer, .ganz(id)])
    }

    func setzeStatus(_ id: Int64, _ status: VideoStatus, fehler: String? = nil) throws {
        try ausfuehren("UPDATE videos SET status = ?, fehler = ? WHERE id = ?",
                       [.text(status.rawValue), fehler.map { .text($0) } ?? .leer, .ganz(id)])
    }

    func speichereErgebnis(_ id: Int64, _ e: JobErgebnis) throws {
        try transaktion {
            try ausfuehren("DELETE FROM segmente WHERE video_id = ?", [.ganz(id)])
            for s in e.segmente {
                try ausfuehren("INSERT INTO segmente (video_id, start_ms, ende_ms, text) VALUES (?, ?, ?, ?)",
                               [.ganz(id), .ganz(Int64(s.startMs)), .ganz(Int64(s.endMs)), .text(s.text)])
            }
            try ausfuehren("UPDATE videos SET status = 'fertig', fehler = NULL, quelle = ?, sprache = ? WHERE id = ?",
                           [.text(e.quelle), e.sprache.map { .text($0) } ?? .leer, .ganz(id)])
        }
    }

    func segmente(_ id: Int64) throws -> [Segment] {
        try abfrage("SELECT start_ms, ende_ms, text FROM segmente WHERE video_id = ? ORDER BY start_ms, rowid",
                    [.ganz(id)]) { Segment(startMs: Int($0.ganz(0)), endMs: Int($0.ganz(1)), text: $0.text(2)) }
    }

    func loescheSegmente(_ id: Int64) throws {
        try ausfuehren("DELETE FROM segmente WHERE video_id = ?", [.ganz(id)])
    }

    func loescheVideo(_ id: Int64) throws {
        try ausfuehren("DELETE FROM videos WHERE id = ?", [.ganz(id)])
    }

    // MARK: Chat

    /// Pro Video gibt es einen Chat; er wird beim ersten Senden angelegt.
    func chatID(video: Int64, anbieter: String, modell: String) throws -> Int64 {
        if let vorhanden = try abfrage("SELECT id FROM chats WHERE video_id = ? ORDER BY id LIMIT 1", [.ganz(video)],
                                       { $0.ganz(0) }).first {
            try ausfuehren("UPDATE chats SET anbieter = ?, modell = ? WHERE id = ?",
                           [.text(anbieter), .text(modell), .ganz(vorhanden)])
            return vorhanden
        }
        try ausfuehren("INSERT INTO chats (video_id, anbieter, modell, erstellt) VALUES (?, ?, ?, ?)",
                       [.ganz(video), .text(anbieter), .text(modell), .kommazahl(Date().timeIntervalSince1970)])
        return letzteID
    }

    func vorhandenerChat(video: Int64) throws -> Int64? {
        try abfrage("SELECT id FROM chats WHERE video_id = ? ORDER BY id LIMIT 1", [.ganz(video)], { $0.ganz(0) }).first
    }

    func nachrichten(chat: Int64) throws -> [GespeicherteNachricht] {
        try abfrage("SELECT rolle, text FROM nachrichten WHERE chat_id = ? ORDER BY id", [.ganz(chat)]) {
            GespeicherteNachricht(rolle: $0.text(0), text: $0.text(1))
        }
    }

    func neueNachricht(chat: Int64, rolle: String, text: String) throws {
        try ausfuehren("INSERT INTO nachrichten (chat_id, rolle, text, erstellt) VALUES (?, ?, ?, ?)",
                       [.ganz(chat), .text(rolle), .text(text), .kommazahl(Date().timeIntervalSince1970)])
    }

    func loescheNachrichten(chat: Int64) throws {
        try ausfuehren("DELETE FROM nachrichten WHERE chat_id = ?", [.ganz(chat)])
    }
}
