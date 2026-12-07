// Optik aus dem früheren Web-Projekt `YT` (style.css): blauer Grund, grüne Flächen,
// gelbes Transkriptfeld, schwarze 1-px-Rahmen, eckige blaue Knöpfe, blauer Statuskasten.

import SwiftUI

enum YT {
    static let hintergrund = Color(red: 37 / 255, green: 150 / 255, blue: 190 / 255)   // rgb(37,150,190)
    static let gruen = Color(red: 56 / 255, green: 226 / 255, blue: 150 / 255)         // rgb(56,226,150)
    static let blau = Color(red: 0x20 / 255, green: 0x5d / 255, blue: 0xc1 / 255)      // #205dc1
    static let blauHell = Color(red: 0x63 / 255, green: 0x8a / 255, blue: 0xde / 255)  // #638ade
    static let gelb = Color(red: 1, green: 0xf4 / 255, blue: 0xbe / 255)               // #fff4be
    static let rahmen = Color(red: 2 / 255, green: 2 / 255, blue: 2 / 255)             // #020202
    static let rot = Color(red: 0xdc / 255, green: 0x35 / 255, blue: 0x45 / 255)       // #dc3545 (Abmelden-Knopf)
}

struct YTKnopfStil: ButtonStyle {
    var breite: CGFloat?

    func makeBody(configuration: Configuration) -> some View {
        Inhalt(konfiguration: configuration, breite: breite)
    }

    private struct Inhalt: View {
        let konfiguration: ButtonStyleConfiguration
        let breite: CGFloat?
        @State private var hover = false
        @Environment(\.isEnabled) private var aktiv

        var body: some View {
            konfiguration.label
                .font(.system(size: 14))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(width: breite, height: 38)
                .background(hover || konfiguration.isPressed ? YT.blauHell : YT.blau)
                .overlay(Rectangle().stroke(YT.rahmen, lineWidth: 1))
                .opacity(aktiv ? 1 : 0.5)
                .onHover { hover = $0 }
        }
    }
}

private struct YTFeld: ViewModifier {
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 15))
            .foregroundStyle(.black)
            .padding(.horizontal, 6)
            .frame(height: 34)
            .background(Color.white)
            .overlay(Rectangle().stroke(hover ? YT.blauHell : YT.rahmen, lineWidth: 1))
            .onHover { hover = $0 }
    }
}

extension View {
    func ytKnopf(breite: CGFloat? = nil) -> some View { buttonStyle(YTKnopfStil(breite: breite)) }
    func ytFeld() -> some View { modifier(YTFeld()) }

    /// Grüne Fläche mit schwarzem Rahmen (`.main-container`).
    func ytFlaeche(innen: CGFloat = 16) -> some View {
        padding(innen)
            .background(YT.gruen)
            .overlay(Rectangle().stroke(YT.rahmen, lineWidth: 1))
    }
}

/// Blauer Kasten mit weißem Text (`.status-container`).
struct YTStatus: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .frame(minWidth: 150, maxWidth: 260)
            .background(YT.blau)
            .overlay(Rectangle().stroke(YT.rahmen, lineWidth: 1))
            .help(text)
    }
}

extension VideoStatus {
    var symbol: String {
        switch self {
        case .wartet: return "⏳"
        case .laeuft: return "🔄"
        case .fertig: return "✅"
        case .fehler: return "❌"
        }
    }
}

func dauerText(_ sekunden: Int) -> String {
    sekunden >= 3600
        ? String(format: "%d:%02d:%02d", sekunden / 3600, (sekunden / 60) % 60, sekunden % 60)
        : String(format: "%d:%02d", sekunden / 60, sekunden % 60)
}

func quelleText(_ quelle: String?) -> String? {
    switch quelle {
    case "untertitel": return "Untertitel"
    case "untertitel_auto": return "Auto-Untertitel"
    case "whisper": return "Whisper"
    default: return nil
    }
}
