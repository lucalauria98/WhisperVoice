// Oberfläche „Videos“: Link einfügen, Liste aller Transkripte, Detail mit Transkript und Chat.
// Layout und Farben wie im Web-Projekt YT (siehe YTStil.swift).

import AppKit
import SwiftUI

struct VideosAnsicht: View {
    @EnvironmentObject private var videothek: Videothek
    @State private var eingabe = ""
    @FocusState private var fokus: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            liste.frame(width: 260)
            haupt
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(YT.hintergrund)
        .environment(\.colorScheme, .light)
        .navigationTitle("WhisperVoice")
        .onAppear { fokus = true }
    }

    // MARK: Liste

    private var liste: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Transkripte")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.black)
            if videothek.videos.isEmpty {
                Text("Noch keine Videos.\nYouTube-Link rechts einfügen.")
                    .font(.system(size: 13))
                    .foregroundStyle(.black.opacity(0.65))
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(videothek.videos) { video in
                            ListenZeile(video: video, gewaehlt: video.id == videothek.auswahl)
                                .onTapGesture { videothek.auswahl = video.id }
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .ytFlaeche()
    }

    // MARK: Hauptfläche

    private var haupt: some View {
        VStack(alignment: .leading, spacing: 16) {
            eingabeZeile
            if let fehler = videothek.datenbankFehler {
                Text("❌ \(fehler)").foregroundStyle(.black).textSelection(.enabled)
            }
            if let video = videothek.video(videothek.auswahl) {
                VideoDetail(video: video).id(video.id)
            } else {
                Text("YouTube-Link einfügen. Gibt es von Menschen erstellte Untertitel, werden sie genutzt. Sonst transkribiert Whisper den Ton lokal auf diesem Mac.")
                    .font(.system(size: 14))
                    .foregroundStyle(.black.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ytFlaeche(innen: 20)
    }

    private var statusText: String? {
        if let m = videothek.meldung { return "❌ \(m)" }
        guard let v = videothek.video(videothek.auswahl) else { return nil }
        switch v.status {
        case .wartet: return "⏳ Wartet …"
        case .laeuft: return "🔄 \(videothek.phasen[v.id] ?? "Läuft …")"
        case .fehler: return "❌ Fehler"
        case .fertig: return nil
        }
    }

    private var eingabeZeile: some View {
        HStack(spacing: 8) {
            TextField("YouTube-URL eingeben", text: $eingabe)
                .ytFeld()
                .frame(maxWidth: 440)
                .focused($fokus)
                .onSubmit(absenden)
                .onChange(of: eingabe) { _, _ in videothek.meldung = nil }
            Button("Transkribieren", action: absenden)
                .ytKnopf(breite: 140)
                .disabled(eingabe.trimmingCharacters(in: .whitespaces).isEmpty)
            if let status = statusText { YTStatus(text: status) }
            Spacer(minLength: 0)
        }
    }

    private func absenden() {
        let text = eingabe.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if videothek.hinzufuegen(text) { eingabe = "" }
    }
}

// MARK: - Zeile in der Liste

private struct ListenZeile: View {
    let video: Video
    let gewaehlt: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 6) {
                Text(video.status.symbol).font(.system(size: 12))
                Text(video.titel)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.black)
            }
            if !info.isEmpty {
                Text(info)
                    .font(.system(size: 11))
                    .foregroundStyle(.black.opacity(0.65))
                    .lineLimit(1)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(gewaehlt ? YT.gelb : Color.white)
        .overlay(Rectangle().stroke(gewaehlt ? YT.blau : YT.rahmen, lineWidth: gewaehlt ? 2 : 1))
        .contentShape(Rectangle())
    }

    private var info: String {
        [video.kanal.isEmpty ? nil : video.kanal,
         video.dauer > 0 ? dauerText(video.dauer) : nil,
         quelleText(video.quelle)]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - Detail

private struct Geladen {
    let id = UUID()
    let absaetze: [Absatz]
    let segmente: [Segment]
}

private struct VideoDetail: View {
    let video: Video
    @EnvironmentObject private var videothek: Videothek
    @State private var geladen: Geladen?
    @State private var kopiert = false

    private var stunden: Bool { video.dauer >= 3600 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            kopf
            HStack(alignment: .top, spacing: 16) {
                transkriptFeld.frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                if video.status == .fertig, let g = geladen, let db = videothek.datenbank {
                    ChatFeld(video: video, datenbank: db, segmente: g.segmente)
                        .id(g.id)
                        .frame(minWidth: 300, idealWidth: 360, maxWidth: 440, maxHeight: .infinity)
                }
            }
        }
        .task(id: "\(video.id)-\(video.status.rawValue)") {
            if video.status == .fertig {
                let s = videothek.segmente(video.id)
                geladen = Geladen(absaetze: Untertitel.absaetze(s), segmente: s)
            } else {
                geladen = nil
            }
        }
    }

    private var kopf: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(video.titel)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.black)
                .lineLimit(2)
                .textSelection(.enabled)
            Text(meta)
                .font(.system(size: 12))
                .foregroundStyle(.black.opacity(0.7))
            HStack(spacing: 8) {
                Button("Mit Zeitstempeln kopieren") { kopieren(mitZeit: true) }
                    .ytKnopf()
                    .disabled(geladen == nil)
                Button("Neu transkribieren") { videothek.neuTranskribieren(video.id) }
                    .ytKnopf()
                    .disabled(video.status == .laeuft || video.status == .wartet)
                Button("Löschen") { videothek.loeschen(video.id) }
                    .ytKnopf()
                if let url = URL(string: video.url) {
                    Button("YouTube") { NSWorkspace.shared.open(url) }.ytKnopf()
                }
            }
        }
    }

    private var meta: String {
        [video.kanal.isEmpty ? nil : video.kanal,
         video.dauer > 0 ? dauerText(video.dauer) : nil,
         quelleText(video.quelle).map { "Quelle: \($0)" },
         video.sprache.flatMap { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Transkript (gelbes Feld mit ⎘-Knopf)

    private var transkriptFeld: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                switch video.status {
                case .fertig: transkriptText
                case .wartet:
                    hinweis("Wartet auf den Start …", abbrechen: true)
                case .laeuft:
                    hinweis(videothek.phasen[video.id] ?? "Läuft …", abbrechen: true)
                case .fehler:
                    hinweis(video.fehler ?? "Fehler.", abbrechen: false, fehler: true)
                }
            }
            if video.status == .fertig, geladen != nil {
                Button { kopieren(mitZeit: false) } label: {
                    Text("⎘")
                        .font(.system(size: 18))
                        .scaleEffect(x: -1, y: 1)
                        .foregroundStyle(kopiert ? Color(red: 0.30, green: 0.69, blue: 0.31) : Color(white: 0.2))
                        .opacity(kopiert ? 1 : 0.6)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .help("Transkript kopieren")
                .padding(.trailing, 14)
                .padding(.top, 8)
            }
        }
        .background(YT.gelb)
        .overlay(Rectangle().stroke(YT.rahmen, lineWidth: 1))
    }

    @ViewBuilder private var transkriptText: some View {
        if let g = geladen {
            if g.absaetze.isEmpty {
                Text("Kein Text vorhanden.").foregroundStyle(.black.opacity(0.6)).padding(16)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(g.absaetze) { absatz in
                            Text(zeile(absatz))
                                .font(.system(size: 14))
                                .lineSpacing(5)
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .textSelection(.enabled)
                    .padding(.leading, 16)
                    .padding(.trailing, 44)
                    .padding(.vertical, 16)
                }
            }
        } else {
            ProgressView().controlSize(.small).padding(16)
        }
    }

    private func zeile(_ absatz: Absatz) -> AttributedString {
        var zeit = AttributedString("[\(Untertitel.zeit(absatz.startMs, mitStunden: stunden))] ")
        zeit.foregroundColor = YT.blau
        zeit.font = .system(size: 12, weight: .semibold).monospacedDigit()
        return zeit + AttributedString(absatz.text)
    }

    private func hinweis(_ text: String, abbrechen: Bool, fehler: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(fehler ? Color(red: 0.6, green: 0.1, blue: 0.1) : .black)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if abbrechen {
                Button("Abbrechen") { videothek.abbrechen(video.id) }.ytKnopf()
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func kopieren(mitZeit: Bool) {
        guard let g = geladen else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Untertitel.text(g.absaetze, mitZeit: mitZeit, mitStunden: stunden), forType: .string)
        kopiert = true
        Task {
            try? await Task.sleep(for: .seconds(1))
            kopiert = false
        }
    }
}

// MARK: - Chat

private struct ChatFeld: View {
    @StateObject private var chat: ChatModell
    @AppStorage(EinstellungVideo.anbieter) private var anbieterID = "ollama"
    @State private var frage = ""

    init(video: Video, datenbank: Datenbank, segmente: [Segment]) {
        _chat = StateObject(wrappedValue: ChatModell(video: video, datenbank: datenbank, segmente: segmente))
    }

    private var info: AnbieterInfo { AnbieterFabrik.info(anbieterID) }
    private var modell: String { UserDefaults.standard.string(forKey: EinstellungVideo.modell(anbieterID)) ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            kopf
            Divider().overlay(YT.rahmen)
            nachrichten
            Divider().overlay(YT.rahmen)
            eingabe
        }
        .background(Color.white)
        .overlay(Rectangle().stroke(YT.rahmen, lineWidth: 1))
    }

    private var kopf: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Chat").font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                Spacer()
                Button("Neuer Chat") { chat.neuerChat() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(YT.blau)
                    .disabled(chat.zeilen.isEmpty)
            }
            Text(modell.isEmpty ? "\(info.name) · kein Modell gewählt" : "\(info.name) · \(modell)")
                .font(.system(size: 11))
                .foregroundStyle(.black.opacity(0.65))
                .lineLimit(1)
            if info.extern {
                Text("Extern: Das ganze Transkript wird an \(info.name) gesendet.")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(red: 0.6, green: 0.1, blue: 0.1))
            }
            if let hinweis = chat.laengenHinweis(anbieter: info) {
                Text(hinweis)
                    .font(.system(size: 11))
                    .foregroundStyle(.black)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(YT.gelb)
                    .overlay(Rectangle().stroke(YT.rahmen, lineWidth: 1))
            }
        }
        .padding(10)
    }

    private var nachrichten: some View {
        ScrollViewReader { leser in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if chat.zeilen.isEmpty {
                        Text("Frag etwas zum Video, z. B. „Fasse die Hauptpunkte zusammen“ oder „Wo geht es um …?“. Antworten nennen die Stelle mit Zeitstempel.")
                            .font(.system(size: 12))
                            .foregroundStyle(.black.opacity(0.6))
                    }
                    ForEach(chat.zeilen) { zeile in Blase(zeile: zeile) }
                    Color.clear.frame(height: 1).id("ende")
                }
                .padding(10)
            }
            .onChange(of: chat.zeilen) { _, _ in leser.scrollTo("ende") }
        }
        .frame(maxHeight: .infinity)
    }

    private var eingabe: some View {
        HStack(spacing: 8) {
            TextField("Frage zum Video …", text: $frage)
                .ytFeld()
                .onSubmit(senden)
            if chat.laeuft {
                Button("Stopp") { chat.stoppen() }.ytKnopf(breite: 70)
            } else {
                Button("Senden", action: senden)
                    .ytKnopf(breite: 70)
                    .disabled(frage.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(10)
    }

    private func senden() {
        let text = frage
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !chat.laeuft else { return }
        frage = ""
        chat.senden(text)
    }
}

private struct Blase: View {
    let zeile: ChatModell.Zeile

    var body: some View {
        switch zeile.rolle {
        case "user":
            Text(zeile.text)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .textSelection(.enabled)
                .padding(8)
                .background(YT.blau)
                .overlay(Rectangle().stroke(YT.rahmen, lineWidth: 1))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case "fehler":
            Text("❌ \(zeile.text)")
                .font(.system(size: 12))
                .foregroundStyle(Color(red: 0.6, green: 0.1, blue: 0.1))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 1, green: 0.9, blue: 0.9))
                .overlay(Rectangle().stroke(YT.rahmen, lineWidth: 1))
        default:
            Group {
                if zeile.text.isEmpty {
                    Text("…").foregroundStyle(.black.opacity(0.5))
                } else {
                    Text(markdown(zeile.text)).foregroundStyle(.black)
                }
            }
            .font(.system(size: 13))
            .lineSpacing(3)
            .textSelection(.enabled)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(YT.gelb)
            .overlay(Rectangle().stroke(YT.rahmen, lineWidth: 1))
        }
    }

    private func markdown(_ text: String) -> AttributedString {
        let optionen = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: optionen)) ?? AttributedString(text)
    }
}
