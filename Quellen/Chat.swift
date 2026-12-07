// Chat mit einem Transkript: das ganze Transkript mit [mm:ss] steht im Systemprompt.
// Verlauf liegt in der Datenbank. Nichts wird still gekürzt: passt das Transkript nicht
// in den Kontext, gibt es einen Hinweis und das Senden wird verweigert.

import Foundation

@MainActor
final class ChatModell: ObservableObject {
    struct Zeile: Identifiable, Equatable {
        let id = UUID()
        let rolle: String       // user | assistant | fehler
        var text: String
    }

    /// Kontextgröße für Ollama (bei 24 GB RAM ist mehr nicht sinnvoll).
    static let ollamaKontext = 32_768

    @Published private(set) var zeilen: [Zeile] = []
    @Published private(set) var laeuft = false

    let video: Video
    private let datenbank: Datenbank
    private let transkript: String
    private var chatID: Int64?
    private var aufgabe: Task<Void, Never>?
    /// Wird bei „Neuer Chat“ erhöht: eine alte, noch endende Antwort fasst dann nichts mehr an.
    private var generation = 0

    init(video: Video, datenbank: Datenbank, segmente: [Segment]) {
        self.video = video
        self.datenbank = datenbank
        let absaetze = Untertitel.absaetze(segmente)
        transkript = Untertitel.text(absaetze, mitZeit: true, mitStunden: video.dauer >= 3600)
        if let chat = try? datenbank.vorhandenerChat(video: video.id) {
            chatID = chat
            zeilen = ((try? datenbank.nachrichten(chat: chat)) ?? []).map { Zeile(rolle: $0.rolle, text: $0.text) }
        }
    }

    // MARK: Kontext

    var systemPrompt: String {
        """
        Du beantwortest Fragen zu einem Video anhand seines Transkripts.
        Titel: \(video.titel)
        Kanal: \(video.kanal)
        Quelle: \(video.quelle == "whisper" ? "automatische Spracherkennung (kann Fehler enthalten)" : video.quelle == "untertitel_auto" ? "automatische YouTube-Untertitel (können Fehler enthalten)" : "YouTube-Untertitel")

        Regeln:
        - Stütze dich nur auf das Transkript. Steht etwas nicht darin, sage das offen.
        - Das Transkript hat Zeitstempel in eckigen Klammern. Nenne bei Aussagen die passende Stelle, z. B. [12:34].
        - Antworte in der Sprache der Frage, knapp und konkret.

        Transkript:
        \(transkript)
        """
    }

    /// Grobe Schätzung (Zeichen / 3), bewusst vorsichtig.
    func geschaetzteTokens(mitVerlauf: Bool = true) -> Int {
        var zeichen = systemPrompt.utf8.count
        if mitVerlauf { zeichen += zeilen.filter { $0.rolle != "fehler" }.reduce(0) { $0 + $1.text.utf8.count } }
        return zeichen / 3
    }

    /// Hinweis zur Länge, `nil` wenn alles passt.
    func laengenHinweis(anbieter: AnbieterInfo) -> String? {
        let tokens = geschaetzteTokens()
        if anbieter.art == .ollama, tokens > Self.ollamaKontext * 9 / 10 {
            return "Das Transkript ist mit etwa \(tokens) Tokens zu lang für den Ollama-Kontext (\(Self.ollamaKontext)). Es wird nicht gekürzt. Bitte einen Anbieter mit größerem Kontext wählen."
        }
        if tokens > 100_000 {
            return "Sehr langes Transkript (etwa \(tokens) Tokens). Die Anfrage kann teuer sein und das Modell kann an Grenzen stoßen."
        }
        return nil
    }

    // MARK: Senden

    func senden(_ frage: String) {
        let text = frage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !laeuft else { return }

        let anbieterID = UserDefaults.standard.string(forKey: EinstellungVideo.anbieter) ?? "ollama"
        let info = AnbieterFabrik.info(anbieterID)
        let modell = (UserDefaults.standard.string(forKey: EinstellungVideo.modell(anbieterID)) ?? "")
            .trimmingCharacters(in: .whitespaces)
        guard !modell.isEmpty else {
            zeilen.append(Zeile(rolle: "fehler", text: "Kein Modell gewählt. Bitte in den Einstellungen ein Modell für \(info.name) eintragen."))
            return
        }

        // Fragen ohne Antwort (z. B. nach einem Fehler) nicht erneut mitschicken.
        let echte = zeilen.filter { $0.rolle != "fehler" }
        let verlauf = echte.enumerated().filter { i, z in
            z.rolle != "user" || (i + 1 < echte.count && echte[i + 1].rolle == "assistant")
        }.map { ChatNachricht(rolle: $0.element.rolle, text: $0.element.text) }
        let nachrichten = [ChatNachricht(rolle: "system", text: systemPrompt)]
            + verlauf + [ChatNachricht(rolle: "user", text: text)]

        if info.art == .ollama {
            let tokens = (nachrichten.reduce(0) { $0 + $1.text.utf8.count }) / 3
            if tokens > Self.ollamaKontext * 9 / 10 {
                zeilen.append(Zeile(rolle: "fehler", text: laengenHinweis(anbieter: info)
                    ?? "Der Verlauf ist zu lang für den Ollama-Kontext. Bitte „Neuer Chat“ wählen."))
                return
            }
        }

        do {
            let chat = try chatID ?? datenbank.chatID(video: video.id, anbieter: anbieterID, modell: modell)
            chatID = chat
            try datenbank.neueNachricht(chat: chat, rolle: "user", text: text)
        } catch {
            zeilen.append(Zeile(rolle: "fehler", text: error.localizedDescription))
            return
        }
        zeilen.append(Zeile(rolle: "user", text: text))
        let antwortZeile = Zeile(rolle: "assistant", text: "")
        zeilen.append(antwortZeile)
        laeuft = true
        let meine = generation

        // Kontext passend zur Länge (+ Platz für die Antwort). Ein zu großer Kontext
        // liefert bei Ollama je nach Speicher eine leere Antwort und ist langsamer.
        let bedarf = (nachrichten.reduce(0) { $0 + $1.text.utf8.count }) / 3 + 2048
        let kontext = [4096, 8192, 16384, Self.ollamaKontext].first { $0 >= bedarf } ?? Self.ollamaKontext

        let anbieter = AnbieterFabrik.erstelle(anbieterID)
        aufgabe = Task {
            var antwort = ""
            var fehlerText: String?
            do {
                for try await teil in anbieter.antworten(modell: modell, nachrichten: nachrichten, kontext: kontext) {
                    guard meine == generation else { return }
                    antwort += teil
                    setze(antwortZeile.id, antwort)
                }
            } catch is CancellationError {
            } catch {
                fehlerText = error.localizedDescription
            }
            guard meine == generation else { return }
            if Task.isCancelled { fehlerText = nil }
            else if antwort.isEmpty, fehlerText == nil {
                fehlerText = "Leere Antwort von \(info.name). Bei Ollama liegt das oft an zu wenig Speicher für den Kontext (hier \(kontext) Tokens) oder an einem Modell ohne Chat-Funktion."
            }
            if antwort.isEmpty {
                zeilen.removeAll { $0.id == antwortZeile.id }
            } else if let chat = chatID {
                try? datenbank.neueNachricht(chat: chat, rolle: "assistant", text: antwort)
            }
            if let fehlerText { zeilen.append(Zeile(rolle: "fehler", text: fehlerText)) }
            laeuft = false
        }
    }

    private func setze(_ id: UUID, _ text: String) {
        if let i = zeilen.firstIndex(where: { $0.id == id }) { zeilen[i].text = text }
    }

    func stoppen() { aufgabe?.cancel() }

    func neuerChat() {
        generation += 1
        stoppen()
        aufgabe = nil
        laeuft = false
        if let chat = chatID { try? datenbank.loescheNachrichten(chat: chat) }
        zeilen = []
    }
}
