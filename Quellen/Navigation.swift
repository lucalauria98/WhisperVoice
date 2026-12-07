// Einhängepunkt: Reiter „Sprachnachrichten“ (bisherige Ansicht), „Videos“, „Einstellungen“.

import SwiftUI

enum Reiter: String, CaseIterable, Identifiable {
    case nachrichten = "Sprachnachrichten"
    case videos = "Videos"
    case einstellungen = "Einstellungen"
    var id: String { rawValue }
}

struct Wurzel: View {
    @AppStorage("reiter") private var reiter = Reiter.nachrichten.rawValue

    private var aktuell: Reiter { Reiter(rawValue: reiter) ?? .nachrichten }

    var body: some View {
        Group {
            switch aktuell {
            case .nachrichten: Hauptansicht()
            case .videos: VideosAnsicht().frame(minWidth: 860, minHeight: 520)
            case .einstellungen: EinstellungenAnsicht().frame(minWidth: 620, minHeight: 520)
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Bereich", selection: $reiter) {
                    ForEach(Reiter.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 340)
            }
        }
    }
}
