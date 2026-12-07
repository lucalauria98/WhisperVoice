// Anbieter: Sprachmodelle über Ollama (lokal) oder OpenAI-kompatible APIs (OpenAI, OpenRouter, Venice).
// Nur URLSession, keine Pakete. Schlüssel liegen im macOS-Schlüsselbund.

import Foundation
import Security

// MARK: - Schlüsselbund

enum Schluesselbund {
    private static let dienst = "local.whispervoice"

    private static func abfrage(_ konto: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: dienst, kSecAttrAccount as String: konto]
    }

    static func lesen(_ konto: String) -> String? {
        var q = abfrage(konto)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var ergebnis: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &ergebnis) == errSecSuccess, let daten = ergebnis as? Data else { return nil }
        return String(data: daten, encoding: .utf8)
    }

    static func vorhanden(_ konto: String) -> Bool { lesen(konto) != nil }

    @discardableResult
    static func speichern(_ konto: String, _ wert: String) -> Bool {
        entfernen(konto)
        var q = abfrage(konto)
        q[kSecValueData as String] = Data(wert.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func entfernen(_ konto: String) {
        SecItemDelete(abfrage(konto) as CFDictionary)
    }
}

// MARK: - Beschreibung der Anbieter

struct AnbieterInfo: Identifiable, Hashable {
    enum Art { case ollama, openai }
    let id: String
    let name: String
    let basis: String
    let art: Art
    /// Der Text verlässt den Mac.
    var extern: Bool { art != .ollama }
}

let alleAnbieter: [AnbieterInfo] = [
    AnbieterInfo(id: "ollama", name: "Ollama", basis: "http://127.0.0.1:11434", art: .ollama),
    AnbieterInfo(id: "openai", name: "OpenAI", basis: "https://api.openai.com/v1", art: .openai),
    AnbieterInfo(id: "openrouter", name: "OpenRouter", basis: "https://openrouter.ai/api/v1", art: .openai),
    AnbieterInfo(id: "venice", name: "Venice", basis: "https://api.venice.ai/api/v1", art: .openai),
]

struct ChatNachricht: Sendable {
    let rolle: String   // system | user | assistant
    let text: String
}

enum AnbieterFehler: LocalizedError {
    case meldung(String)
    var errorDescription: String? { if case let .meldung(t) = self { return t }; return nil }
}

// MARK: - Protokoll

protocol Anbieter: Sendable {
    var info: AnbieterInfo { get }
    /// Streamt die Antwort Stück für Stück. `<think>`-Blöcke sind bereits entfernt.
    func antworten(modell: String, nachrichten: [ChatNachricht], kontext: Int) -> AsyncThrowingStream<String, Error>
    func modelle() async throws -> [String]
    func test(modell: String) async throws -> String
}

extension Anbieter {
    func test(modell: String) async throws -> String {
        var antwort = ""
        let strom = antworten(modell: modell, nachrichten: [ChatNachricht(rolle: "user", text: "Antworte nur mit: ok")], kontext: 2048)
        for try await teil in strom { antwort += teil; if antwort.count > 80 { break } }
        return antwort.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum AnbieterFabrik {
    static func info(_ id: String) -> AnbieterInfo { alleAnbieter.first { $0.id == id } ?? alleAnbieter[0] }

    static func erstelle(_ id: String) -> Anbieter {
        let i = info(id)
        switch i.art {
        case .ollama:
            let adresse = UserDefaults.standard.string(forKey: EinstellungVideo.ollamaAdresse) ?? ""
            return OllamaAnbieter(info: i, basis: adresse.isEmpty ? i.basis : adresse)
        case .openai:
            return OpenAIAnbieter(info: i, schluessel: Schluesselbund.lesen(i.id))
        }
    }
}

// MARK: - Hilfen

/// Entfernt `<think>…</think>` auch dann, wenn die Tags über Stücke verteilt ankommen.
struct DenkFilter {
    private var puffer = ""
    private var innen = false
    private var anfangKappen = false

    mutating func filtere(_ neu: String, ende: Bool = false) -> String {
        puffer += neu
        var aus = ""
        loop: while true {
            if innen {
                if let r = puffer.range(of: "</think>") {
                    puffer = String(puffer[r.upperBound...])
                    innen = false
                    anfangKappen = true
                } else {
                    puffer = String(puffer.suffix(7))   // könnte der Anfang von </think> sein
                    break loop
                }
            } else if let r = puffer.range(of: "<think>") {
                aus += puffer[..<r.lowerBound]
                puffer = String(puffer[r.upperBound...])
                innen = true
            } else {
                let tag = "<think>"
                var halten = 0
                if !ende {
                    for k in stride(from: min(tag.count - 1, puffer.count), through: 1, by: -1)
                    where tag.hasPrefix(puffer.suffix(k)) { halten = k; break }
                }
                aus += puffer.dropLast(halten)
                puffer = String(puffer.suffix(halten))
                break loop
            }
        }
        if anfangKappen, !aus.isEmpty {
            aus = String(aus.drop(while: \.isWhitespace))
            if !aus.isEmpty { anfangKappen = false }
        }
        return aus
    }
}

enum Netz {
    static func anfrage(_ url: URL, methode: String = "GET", koerper: Data? = nil, schluessel: String? = nil) -> URLRequest {
        var a = URLRequest(url: url)
        a.httpMethod = methode
        a.timeoutInterval = 300
        if let koerper {
            a.httpBody = koerper
            a.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let schluessel, !schluessel.isEmpty { a.setValue("Bearer \(schluessel)", forHTTPHeaderField: "Authorization") }
        return a
    }

    /// Verständliche Meldung statt der URLSession-Rohtexte.
    static func uebersetze(_ fehler: Error, anbieter: AnbieterInfo) -> Error {
        if let u = fehler as? URLError {
            switch u.code {
            case .cannotConnectToHost, .networkConnectionLost, .cannotFindHost:
                if anbieter.art == .ollama { return AnbieterFehler.meldung("Ollama läuft nicht. Starten mit: ollama serve (oder die Ollama-App öffnen).") }
                return AnbieterFehler.meldung("\(anbieter.name) nicht erreichbar.")
            case .notConnectedToInternet:
                return AnbieterFehler.meldung("Keine Internetverbindung.")
            case .timedOut:
                return AnbieterFehler.meldung("\(anbieter.name) antwortet nicht (Zeitüberschreitung).")
            case .cancelled:
                return CancellationError()
            default: break
            }
        }
        return fehler
    }

    /// Liest den Fehlertext einer HTTP-Antwort (JSON `error.message` oder `error`).
    static func httpFehler(_ status: Int, koerper: String, anbieter: AnbieterInfo) -> AnbieterFehler {
        var detail = koerper.trimmingCharacters(in: .whitespacesAndNewlines)
        if let daten = detail.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: daten) as? [String: Any] {
            if let e = json["error"] as? [String: Any], let m = e["message"] as? String { detail = m }
            else if let e = json["error"] as? String { detail = e }
        }
        switch status {
        case 401, 403: return .meldung("\(anbieter.name): Schlüssel fehlt oder ist ungültig.")
        case 404 where anbieter.art == .ollama: return .meldung("Ollama: Modell nicht gefunden. Laden mit: ollama pull <modell>. \(detail)")
        case 429: return .meldung("\(anbieter.name): Zu viele Anfragen oder Guthaben aufgebraucht. \(detail)")
        default: return .meldung("\(anbieter.name) (HTTP \(status)): \(String(detail.prefix(300)))")
        }
    }

    static func lesen(_ bytes: URLSession.AsyncBytes) async -> String {
        var text = ""
        do { for try await zeile in bytes.lines { text += zeile + "\n"; if text.count > 2000 { break } } } catch {}
        return text
    }
}

// MARK: - Ollama

struct OllamaAnbieter: Anbieter {
    let info: AnbieterInfo
    let basis: String

    private func url(_ pfad: String) throws -> URL {
        guard let u = URL(string: basis.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + pfad) else {
            throw AnbieterFehler.meldung("Ollama-Adresse ungültig: \(basis)")
        }
        return u
    }

    func antworten(modell: String, nachrichten: [ChatNachricht], kontext: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { fortsetzung in
            let aufgabe = Task {
                do {
                    let koerper: [String: Any] = [
                        "model": modell,
                        "stream": true,
                        "messages": nachrichten.map { ["role": $0.rolle, "content": $0.text] },
                        "options": ["num_ctx": kontext],
                    ]
                    let daten = try JSONSerialization.data(withJSONObject: koerper)
                    let (bytes, antwort) = try await URLSession.shared.bytes(for: Netz.anfrage(url("/api/chat"), methode: "POST", koerper: daten))
                    if let http = antwort as? HTTPURLResponse, http.statusCode != 200 {
                        throw Netz.httpFehler(http.statusCode, koerper: await Netz.lesen(bytes), anbieter: info)
                    }
                    var filter = DenkFilter()
                    for try await zeile in bytes.lines {
                        guard let d = zeile.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                        if let fehler = json["error"] as? String { throw AnbieterFehler.meldung("Ollama: \(fehler)") }
                        if let m = json["message"] as? [String: Any], let teil = m["content"] as? String, !teil.isEmpty {
                            let sauber = filter.filtere(teil)
                            if !sauber.isEmpty { fortsetzung.yield(sauber) }
                        }
                    }
                    let rest = filter.filtere("", ende: true)
                    if !rest.isEmpty { fortsetzung.yield(rest) }
                    fortsetzung.finish()
                } catch {
                    fortsetzung.finish(throwing: Netz.uebersetze(error, anbieter: info))
                }
            }
            fortsetzung.onTermination = { _ in aufgabe.cancel() }
        }
    }

    func modelle() async throws -> [String] {
        do {
            let (daten, antwort) = try await URLSession.shared.data(for: Netz.anfrage(url("/api/tags")))
            if let http = antwort as? HTTPURLResponse, http.statusCode != 200 {
                throw Netz.httpFehler(http.statusCode, koerper: String(decoding: daten, as: UTF8.self), anbieter: info)
            }
            let json = try JSONSerialization.jsonObject(with: daten) as? [String: Any]
            return ((json?["models"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }.sorted()
        } catch {
            throw Netz.uebersetze(error, anbieter: info)
        }
    }
}

// MARK: - OpenAI-kompatibel (OpenAI, OpenRouter, Venice)

struct OpenAIAnbieter: Anbieter {
    let info: AnbieterInfo
    let schluessel: String?

    private func url(_ pfad: String) throws -> URL {
        guard let u = URL(string: info.basis + pfad) else { throw AnbieterFehler.meldung("Adresse ungültig.") }
        return u
    }

    private func pruefeSchluessel() throws {
        if (schluessel ?? "").isEmpty { throw AnbieterFehler.meldung("\(info.name): Kein Schlüssel hinterlegt (Einstellungen).") }
    }

    func antworten(modell: String, nachrichten: [ChatNachricht], kontext: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { fortsetzung in
            let aufgabe = Task {
                do {
                    try pruefeSchluessel()
                    var koerper: [String: Any] = [
                        "model": modell,
                        "stream": true,
                        "messages": nachrichten.map { ["role": $0.rolle, "content": $0.text] },
                    ]
                    if info.id == "venice" {
                        // Venice hängt sonst einen eigenen Systemprompt an und liefert <think>-Blöcke mit.
                        koerper["venice_parameters"] = ["include_venice_system_prompt": false, "strip_thinking_response": true]
                    }
                    let daten = try JSONSerialization.data(withJSONObject: koerper)
                    let (bytes, antwort) = try await URLSession.shared.bytes(
                        for: Netz.anfrage(url("/chat/completions"), methode: "POST", koerper: daten, schluessel: schluessel))
                    if let http = antwort as? HTTPURLResponse, http.statusCode != 200 {
                        throw Netz.httpFehler(http.statusCode, koerper: await Netz.lesen(bytes), anbieter: info)
                    }
                    var filter = DenkFilter()
                    for try await zeile in bytes.lines {
                        guard zeile.hasPrefix("data:") else { continue }
                        let nutzlast = zeile.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if nutzlast == "[DONE]" { break }
                        guard let d = nutzlast.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                        if let e = json["error"] as? [String: Any], let m = e["message"] as? String { throw AnbieterFehler.meldung("\(info.name): \(m)") }
                        if let wahl = (json["choices"] as? [[String: Any]])?.first,
                           let delta = wahl["delta"] as? [String: Any], let teil = delta["content"] as? String, !teil.isEmpty {
                            let sauber = filter.filtere(teil)
                            if !sauber.isEmpty { fortsetzung.yield(sauber) }
                        }
                    }
                    let rest = filter.filtere("", ende: true)
                    if !rest.isEmpty { fortsetzung.yield(rest) }
                    fortsetzung.finish()
                } catch {
                    fortsetzung.finish(throwing: Netz.uebersetze(error, anbieter: info))
                }
            }
            fortsetzung.onTermination = { _ in aufgabe.cancel() }
        }
    }

    func modelle() async throws -> [String] {
        do {
            try pruefeSchluessel()
            // Venice filtert selbst nach Art.
            let pfad = info.id == "venice" ? "/models?type=text" : "/models"
            let (daten, antwort) = try await URLSession.shared.data(for: Netz.anfrage(url(pfad), schluessel: schluessel))
            if let http = antwort as? HTTPURLResponse, http.statusCode != 200 {
                throw Netz.httpFehler(http.statusCode, koerper: String(decoding: daten, as: UTF8.self), anbieter: info)
            }
            let json = try JSONSerialization.jsonObject(with: daten) as? [String: Any]
            var namen = ((json?["data"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
            if info.id == "openai" {
                let kein = ["embedding", "whisper", "tts", "dall-e", "moderation", "image", "audio", "realtime", "transcribe"]
                namen = namen.filter { n in !kein.contains { n.lowercased().contains($0) } }
            }
            return namen.sorted()
        } catch {
            throw Netz.uebersetze(error, anbieter: info)
        }
    }
}
