// WhisperVoice: Sprachnachricht ins Fenster ziehen, Text kopieren.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - App

@main
struct WhisperVoiceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("WhisperVoice", id: "haupt") {
            Wurzel()
                .environmentObject(delegate.verlauf)
                .environmentObject(delegate.videothek)
        }
        .defaultSize(width: 1000, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Audiodatei öffnen …") { delegate.verlauf.dateiauswahl = true }
                    .keyboardShortcut("o")
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Letzten Text kopieren") { delegate.verlauf.letztenKopieren() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let verlauf = Verlauf()
    let videothek = Videothek()

    /// Dateien, die auf das Dock-Symbol gezogen oder per „Öffnen mit“ geöffnet werden.
    func application(_ application: NSApplication, open urls: [URL]) {
        verlauf.hinzufuegen(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        verlauf.aufraeumenBeimBeenden()
    }
}

// MARK: - Zustand

enum Einstellung {
    static let sprache = "sprache"
    static let autoKopieren = "autoKopieren"
}

let sprachen: [(code: String, name: String)] = [
    ("auto", "Automatisch"),
    ("de", "Deutsch"), ("en", "Englisch"), ("it", "Italienisch"), ("es", "Spanisch"),
    ("fr", "Französisch"), ("pt", "Portugiesisch"), ("nl", "Niederländisch"),
    ("pl", "Polnisch"), ("tr", "Türkisch"), ("hr", "Kroatisch"), ("ru", "Russisch"),
    ("uk", "Ukrainisch"), ("ar", "Arabisch"),
]

enum Status: Equatable {
    case wartet
    case laeuft(seit: Date)
    case fertig
    case fehler(String)
}

struct Eintrag: Identifiable {
    let id = UUID()
    let datei: URL
    let name: String
    /// Kopie in unserem Eingangsordner (aus einem Drag ohne echten Dateipfad).
    let temporaer: Bool
    var status: Status = .wartet
    var text = ""
    var sprache: String?
    var audioSekunden: Double?
    var rechenSekunden: Double?
}

@MainActor
final class Verlauf: ObservableObject {
    /// Neueste zuerst.
    @Published private(set) var eintraege: [Eintrag] = []
    @Published private(set) var zuletztKopiert: UUID?
    @Published var dateiauswahl = false

    private var arbeitet = false
    private var kopierAnzeige: Task<Void, Never>?

    nonisolated static let eingangsordner = FileManager.default.temporaryDirectory
        .appendingPathComponent("WhisperVoice-Eingang", isDirectory: true)

    init() {
        try? FileManager.default.removeItem(at: Self.eingangsordner)
    }

    func hinzufuegen(_ urls: [URL], temporaer: Bool = false) {
        let neu = urls
            .filter { !$0.hasDirectoryPath }
            .map { Eintrag(datei: $0, name: $0.lastPathComponent, temporaer: temporaer) }
        guard !neu.isEmpty else { return }
        eintraege.insert(contentsOf: neu.reversed(), at: 0)
        abarbeiten()
    }

    /// Nimmt gezogene Objekte an: echte Dateien direkt, sonst (z. B. aus Apps,
    /// die nur Audiodaten anbieten) eine Kopie im Eingangsordner.
    func annehmen(_ anbieter: [NSItemProvider]) -> Bool {
        var angenommen = false
        for objekt in anbieter {
            if objekt.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                angenommen = true
                _ = objekt.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in self.hinzufuegen([url]) }
                }
            } else if let typ = [UTType.audio, .audiovisualContent]
                .first(where: { objekt.hasItemConformingToTypeIdentifier($0.identifier) }) {
                angenommen = true
                let name = objekt.suggestedName
                objekt.loadFileRepresentation(forTypeIdentifier: typ.identifier) { url, _ in
                    // Die Datei existiert nur während dieses Blocks.
                    guard let url, let kopie = Self.sichern(url, name: name) else { return }
                    Task { @MainActor in self.hinzufuegen([kopie], temporaer: true) }
                }
            }
        }
        return angenommen
    }

    nonisolated private static func sichern(_ url: URL, name: String?) -> URL? {
        let ordner = eingangsordner.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var dateiname = url.lastPathComponent
        if let name, !name.isEmpty {
            let endung = url.pathExtension
            dateiname = name.replacingOccurrences(of: "/", with: "-")
            if !endung.isEmpty, !dateiname.lowercased().hasSuffix("." + endung.lowercased()) {
                dateiname += "." + endung
            }
        }
        do {
            try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
            let ziel = ordner.appendingPathComponent(dateiname)
            try FileManager.default.copyItem(at: url, to: ziel)
            return ziel
        } catch {
            return nil
        }
    }

    /// Arbeitet die Warteschlange nacheinander ab, älteste zuerst.
    private func abarbeiten() {
        guard !arbeitet else { return }
        arbeitet = true
        Task {
            while let index = eintraege.lastIndex(where: { $0.status == .wartet }) {
                let id = eintraege[index].id
                let datei = eintraege[index].datei
                let sprache = UserDefaults.standard.string(forKey: Einstellung.sprache) ?? "de"
                eintraege[index].status = .laeuft(seit: Date())

                let ergebnis = await Task.detached(priority: .userInitiated) {
                    Result { try Rechenplatz.belegt { try Transkription.ausfuehren(datei: datei, sprache: sprache) } }
                }.value

                // Während des Laufs entfernt? Dann Ergebnis verwerfen.
                guard let i = eintraege.firstIndex(where: { $0.id == id }) else { continue }
                switch ergebnis {
                case let .success(e):
                    eintraege[i].text = e.text
                    eintraege[i].sprache = e.sprache
                    eintraege[i].audioSekunden = e.audioSekunden
                    eintraege[i].rechenSekunden = e.rechenSekunden
                    eintraege[i].status = .fertig
                    let auto = UserDefaults.standard.object(forKey: Einstellung.autoKopieren) as? Bool ?? true
                    if auto { kopieren(id) }
                case let .failure(fehler):
                    eintraege[i].status = .fehler(fehler.localizedDescription)
                }
            }
            arbeitet = false
        }
    }

    func kopieren(_ id: UUID) {
        guard let eintrag = eintraege.first(where: { $0.id == id }), !eintrag.text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(eintrag.text, forType: .string)
        zuletztKopiert = id
        kopierAnzeige?.cancel()
        kopierAnzeige = Task {
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { zuletztKopiert = nil }
        }
    }

    func letztenKopieren() {
        if let eintrag = eintraege.first(where: { $0.status == .fertig && !$0.text.isEmpty }) {
            kopieren(eintrag.id)
        }
    }

    func nochmal(_ id: UUID) {
        guard let i = eintraege.firstIndex(where: { $0.id == id }) else { return }
        eintraege[i].status = .wartet
        eintraege[i].text = ""
        eintraege[i].sprache = nil
        abarbeiten()
    }

    func entfernen(_ id: UUID) {
        guard let i = eintraege.firstIndex(where: { $0.id == id }) else { return }
        aufraeumen(eintraege.remove(at: i))
    }

    func allesLeeren() {
        eintraege.forEach(aufraeumen)
        eintraege.removeAll()
    }

    func aufraeumenBeimBeenden() {
        try? FileManager.default.removeItem(at: Self.eingangsordner)
    }

    private func aufraeumen(_ eintrag: Eintrag) {
        if eintrag.temporaer {
            try? FileManager.default.removeItem(at: eintrag.datei.deletingLastPathComponent())
        }
    }
}

// MARK: - Ansichten

struct Hauptansicht: View {
    @EnvironmentObject private var verlauf: Verlauf
    @AppStorage(Einstellung.sprache) private var sprache = "de"
    @AppStorage(Einstellung.autoKopieren) private var autoKopieren = true
    @State private var zielAktiv = false

    var body: some View {
        inhalt
            .frame(minWidth: 480, minHeight: 420)
            .overlay { if zielAktiv { ablageRahmen } }
            .onDrop(of: [.fileURL, .audio, .audiovisualContent], isTargeted: $zielAktiv) { anbieter in
                verlauf.annehmen(anbieter)
            }
            .fileImporter(
                isPresented: $verlauf.dateiauswahl,
                allowedContentTypes: [.audiovisualContent, .data],
                allowsMultipleSelection: true
            ) { ergebnis in
                if case let .success(urls) = ergebnis { verlauf.hinzufuegen(urls) }
            }
            .toolbar { werkzeugleiste }
            .navigationTitle("WhisperVoice")
    }

    @ViewBuilder private var inhalt: some View {
        if verlauf.eintraege.isEmpty {
            LeererZustand(autoKopieren: autoKopieren)
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(verlauf.eintraege) { eintrag in
                        Karte(eintrag: eintrag)
                    }
                }
                .padding(16)
            }
        }
    }

    private var ablageRahmen: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.accentColor.opacity(0.08))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 6]))
            )
            .padding(10)
            .allowsHitTesting(false)
    }

    @ToolbarContentBuilder private var werkzeugleiste: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("Sprache", selection: $sprache) {
                ForEach(sprachen, id: \.code) { Text($0.name).tag($0.code) }
            }
            .pickerStyle(.menu)
            .help("Sprache der Nachricht. Eine feste Sprache ist etwas genauer als „Automatisch“.")

            Toggle(isOn: $autoKopieren) {
                Label("Automatisch kopieren", systemImage: "doc.on.clipboard")
            }
            .help("Fertigen Text sofort in die Zwischenablage legen")

            Button { verlauf.dateiauswahl = true } label: {
                Label("Datei öffnen", systemImage: "plus")
            }
            .help("Audiodatei auswählen (⌘O)")

            Button { verlauf.allesLeeren() } label: {
                Label("Liste leeren", systemImage: "trash")
            }
            .disabled(verlauf.eintraege.isEmpty)
            .help("Alle Einträge entfernen")
        }
    }
}

struct LeererZustand: View {
    let autoKopieren: Bool
    @EnvironmentObject private var verlauf: Verlauf

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform.circle")
                .font(.system(size: 60, weight: .light))
                .foregroundStyle(.tint)
            Text("Sprachnachricht hierher ziehen")
                .font(.title2.weight(.semibold))
            Text(autoKopieren
                 ? "WhatsApp-Audio (.opus), Sprachmemos, MP3, M4A oder Videos.\nDer Text landet danach direkt in der Zwischenablage."
                 : "WhatsApp-Audio (.opus), Sprachmemos, MP3, M4A oder Videos.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Datei auswählen …") { verlauf.dateiauswahl = true }
                .controlSize(.large)
                .padding(.top, 4)

            if let problem = Werkzeuge.einrichtungsProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.1)))
                    .padding(.top, 10)
            } else {
                Text("Läuft komplett auf diesem Mac. Nichts wird hochgeladen.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 10)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Karte: View {
    let eintrag: Eintrag
    @EnvironmentObject private var verlauf: Verlauf

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            kopfzeile
            inhalt
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor))
        )
    }

    private var kopfzeile: some View {
        HStack(spacing: 8) {
            symbol.frame(width: 16, height: 16)
            Text(eintrag.name)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(eintrag.name)
            Spacer(minLength: 8)
            if let info {
                Text(info)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .help(rechenzeit ?? "")
            }
            menue
        }
    }

    @ViewBuilder private var symbol: some View {
        switch eintrag.status {
        case .wartet:
            Image(systemName: "clock").foregroundStyle(.secondary)
        case .laeuft:
            ProgressView().controlSize(.small)
        case .fertig:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .fehler:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var inhalt: some View {
        switch eintrag.status {
        case .wartet:
            Text("Wartet …").foregroundStyle(.secondary)
        case let .laeuft(seit):
            TimelineView(.periodic(from: seit, by: 1)) { kontext in
                Text("Wird transkribiert … \(Int(kontext.date.timeIntervalSince(seit))) s")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        case .fertig:
            if eintrag.text.isEmpty {
                Text("Kein gesprochener Text erkannt.").foregroundStyle(.secondary).italic()
            } else {
                Text(eintrag.text)
                    .font(.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    kopierKnopf
                }
            }
        case let .fehler(meldung):
            Text(meldung)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var kopierKnopf: some View {
        let kopiert = verlauf.zuletztKopiert == eintrag.id
        return Button { verlauf.kopieren(eintrag.id) } label: {
            Label(kopiert ? "Kopiert" : "Kopieren", systemImage: kopiert ? "checkmark" : "doc.on.doc")
                .frame(minWidth: 86)
        }
        .buttonStyle(.borderedProminent)
        .tint(kopiert ? Color.green : Color.accentColor)
        .animation(.easeOut(duration: 0.15), value: kopiert)
    }

    private var menue: some View {
        Menu {
            if eintrag.status == .fertig, !eintrag.text.isEmpty {
                Button("Text kopieren") { verlauf.kopieren(eintrag.id) }
            }
            Button("Nochmal transkribieren") { verlauf.nochmal(eintrag.id) }
                .disabled(laeuftOderWartet)
            if !eintrag.temporaer {
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([eintrag.datei]) }
            }
            Divider()
            Button("Entfernen", role: .destructive) { verlauf.entfernen(eintrag.id) }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Weitere Aktionen")
    }

    private var laeuftOderWartet: Bool {
        switch eintrag.status {
        case .wartet, .laeuft: return true
        default: return false
        }
    }

    private var info: String? {
        var teile: [String] = []
        if let s = eintrag.audioSekunden {
            let gesamt = Int(s.rounded())
            teile.append(String(format: "%d:%02d", gesamt / 60, gesamt % 60))
        }
        if let code = eintrag.sprache, let name = Locale.current.localizedString(forLanguageCode: code) {
            teile.append(name)
        }
        return teile.isEmpty ? nil : teile.joined(separator: " · ")
    }

    private var rechenzeit: String? {
        guard let s = eintrag.rechenSekunden else { return nil }
        return String(format: "In %.1f s transkribiert", s)
    }
}
