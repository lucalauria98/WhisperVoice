// Einstellungen: Chat-Anbieter, Modell, Schlüssel (Schlüsselbund), Ollama-Adresse, YouTube.

import SwiftUI

struct EinstellungenAnsicht: View {
    @AppStorage(EinstellungVideo.anbieter) private var anbieterID = "ollama"
    @AppStorage(EinstellungVideo.ollamaAdresse) private var ollamaAdresse = ""
    @AppStorage(EinstellungVideo.autoUntertitel) private var autoUntertitel = false
    @AppStorage(EinstellungVideo.sprache) private var videoSprache = "auto"
    @AppStorage(EinstellungVideo.browserCookies) private var browserCookies = "aus"

    @State private var modell = ""
    @State private var modelle: [String] = []
    @State private var schluesselEingabe = ""
    @State private var schluesselDa = false
    @State private var rueckmeldung: String?
    @State private var beschaeftigt = false

    private var info: AnbieterInfo { AnbieterFabrik.info(anbieterID) }
    private var modelleMitAuswahl: [String] { modell.isEmpty || modelle.contains(modell) ? modelle : [modell] + modelle }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                chatFlaeche
                youtubeFlaeche
                werkzeugFlaeche
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(YT.hintergrund)
        .environment(\.colorScheme, .light)
        .navigationTitle("WhisperVoice")
        .onAppear(perform: laden)
        .onChange(of: anbieterID) { _, _ in laden() }
        .onChange(of: modell) { _, neu in
            UserDefaults.standard.set(neu.trimmingCharacters(in: .whitespaces), forKey: EinstellungVideo.modell(anbieterID))
        }
    }

    private func laden() {
        modell = UserDefaults.standard.string(forKey: EinstellungVideo.modell(anbieterID)) ?? ""
        schluesselDa = Schluesselbund.vorhanden(anbieterID)
        schluesselEingabe = ""
        modelle = []
        rueckmeldung = nil
        if info.art == .ollama { Task { await modelleLaden() } }
    }

    // MARK: Chat

    private var chatFlaeche: some View {
        VStack(alignment: .leading, spacing: 12) {
            titel("Chat-Anbieter")
            zeile("Anbieter") {
                Picker("", selection: $anbieterID) {
                    ForEach(alleAnbieter) { Text($0.extern ? "\($0.name) (extern)" : "\($0.name) (lokal)").tag($0.id) }
                }
                .labelsHidden()
                .frame(width: 220)
            }
            if info.extern {
                Text("Extern: Beim Chat wird das ganze Transkript an \(info.name) gesendet.")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 0.6, green: 0.1, blue: 0.1))
            }
            zeile("Modell") {
                if info.art == .ollama {
                    HStack(spacing: 8) {
                        Picker("", selection: $modell) {
                            if modell.isEmpty { Text("Modell wählen").tag("") }
                            ForEach(modelleMitAuswahl, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                        Button("↻") { Task { await modelleLaden() } }
                            .ytKnopf(breite: 44)
                            .help("Installierte Modelle neu laden")
                            .disabled(beschaeftigt)
                    }
                } else {
                    HStack(spacing: 8) {
                        TextField("Modellname", text: $modell).ytFeld().frame(maxWidth: 320)
                        if !modelle.isEmpty {
                            Menu("Auswählen") {
                                ForEach(modelle, id: \.self) { name in Button(name) { modell = name } }
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                        Button("Laden") { Task { await modelleLaden() } }.ytKnopf(breite: 70).disabled(beschaeftigt)
                    }
                }
            }
            if info.extern {
                zeile("Schlüssel") {
                    HStack(spacing: 8) {
                        SecureField(schluesselDa ? "im Schlüsselbund gespeichert" : "API-Key einfügen", text: $schluesselEingabe)
                            .ytFeld().frame(maxWidth: 320)
                        Button("Speichern") {
                            let wert = schluesselEingabe.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !wert.isEmpty else { return }
                            schluesselDa = Schluesselbund.speichern(anbieterID, wert)
                            schluesselEingabe = ""
                            rueckmeldung = schluesselDa ? "✅ Schlüssel gespeichert." : "❌ Schlüsselbund hat den Schlüssel nicht angenommen."
                        }
                        .ytKnopf(breite: 100)
                        .disabled(schluesselEingabe.trimmingCharacters(in: .whitespaces).isEmpty)
                        if schluesselDa {
                            Button("Entfernen") {
                                Schluesselbund.entfernen(anbieterID)
                                schluesselDa = false
                                rueckmeldung = "Schlüssel entfernt."
                            }
                            .ytKnopf(breite: 100)
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Button("Verbindung testen") { Task { await testen() } }
                    .ytKnopf(breite: 150)
                    .disabled(beschaeftigt || modell.trimmingCharacters(in: .whitespaces).isEmpty)
                if beschaeftigt { ProgressView().controlSize(.small) }
                if let r = rueckmeldung {
                    Text(r).font(.system(size: 13)).foregroundStyle(.black).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ytFlaeche(innen: 20)
    }

    private func modelleLaden() async {
        beschaeftigt = true
        defer { beschaeftigt = false }
        do {
            let geladen = try await AnbieterFabrik.erstelle(anbieterID).modelle()
            modelle = geladen
            if info.art == .ollama, modell.isEmpty, let erstes = geladen.first { modell = erstes }
            rueckmeldung = geladen.isEmpty ? "❌ Keine Modelle gefunden." : "✅ \(modelle.count) Modelle gefunden (Menü „Auswählen“)."
        } catch {
            rueckmeldung = "❌ \(error.localizedDescription)"
        }
    }

    private func testen() async {
        beschaeftigt = true
        defer { beschaeftigt = false }
        rueckmeldung = nil
        let name = modell.trimmingCharacters(in: .whitespaces)
        do {
            let antwort = try await AnbieterFabrik.erstelle(anbieterID).test(modell: name)
            rueckmeldung = "✅ Verbunden. Antwort: \(antwort.isEmpty ? "(leer)" : antwort)"
        } catch {
            rueckmeldung = "❌ \(error.localizedDescription)"
        }
    }

    // MARK: YouTube

    private var youtubeFlaeche: some View {
        VStack(alignment: .leading, spacing: 12) {
            titel("YouTube")
            Toggle(isOn: $autoUntertitel) {
                Text("Automatische YouTube-Untertitel erlauben").foregroundStyle(.black)
            }
            Text("Aus (Standard): Es zählen nur von Menschen erstellte Untertitel. Gibt es keine, transkribiert Whisper den Ton lokal. Automatische Untertitel sind schneller, aber oft ungenauer als Whisper.")
                .font(.system(size: 12))
                .foregroundStyle(.black.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
            zeile("Anmeldung") {
                Picker("", selection: $browserCookies) {
                    Text("Aus").tag("aus")
                    ForEach(["chrome": "Chrome", "firefox": "Firefox", "brave": "Brave", "edge": "Edge", "safari": "Safari"]
                        .sorted { $0.value < $1.value }, id: \.key) { Text($0.value).tag($0.key) }
                }
                .labelsHidden()
                .frame(width: 260)
            }
            Text("„Anmeldung aus Browser nutzen“: Nur bei HTTP 403 nötig. yt-dlp liest dafür die YouTube-Cookies des Browsers (lokal, nichts wird weitergegeben). Aus (Standard) ist die sichere Wahl.")
                .font(.system(size: 12))
                .foregroundStyle(.black.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
            zeile("Sprache") {
                Picker("", selection: $videoSprache) {
                    ForEach(sprachen, id: \.code) { Text($0.code == "auto" ? "Automatisch (Sprache des Videos)" : $0.name).tag($0.code) }
                }
                .labelsHidden()
                .frame(width: 260)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ytFlaeche(innen: 20)
    }

    // MARK: Werkzeuge

    private var werkzeugFlaeche: some View {
        VStack(alignment: .leading, spacing: 8) {
            titel("Werkzeuge")
            werkzeug("ffmpeg", Werkzeuge.ffmpeg, "brew install ffmpeg")
            werkzeug("whisper-cli", Werkzeuge.whisper, "brew install whisper-cpp")
            werkzeug("yt-dlp", Werkzeuge.ytdlp, "brew install yt-dlp")
            werkzeug("Whisper-Modell", Werkzeuge.modell, "bash einrichten.sh")
            Text("YouTube-Fehler trotz Internet? Dann ist yt-dlp meist veraltet: brew upgrade yt-dlp")
                .font(.system(size: 12))
                .foregroundStyle(.black.opacity(0.7))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ytFlaeche(innen: 20)
    }

    private func werkzeug(_ name: String, _ pfad: String?, _ hilfe: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(pfad == nil ? "❌" : "✅")
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
                Text(pfad ?? "fehlt. Installieren mit: \(hilfe)")
                    .font(.system(size: 11))
                    .foregroundStyle(.black.opacity(0.7))
                    .textSelection(.enabled)
            }
        }
    }

    // MARK: Bausteine

    private func titel(_ text: String) -> some View {
        Text(text).font(.system(size: 16, weight: .semibold)).foregroundStyle(.black)
    }

    private func zeile<Inhalt: View>(_ name: String, @ViewBuilder _ inhalt: () -> Inhalt) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(name).font(.system(size: 13)).foregroundStyle(.black).frame(width: 80, alignment: .leading)
            inhalt()
        }
    }
}
