# Projekt
WhisperVoice – native SwiftUI-Mac-App: Sprachnachrichten und Videos lokal mit whisper.cpp (`large-v3-turbo`) transkribieren. Wird erweitert um YouTube-Transkripte, Übersicht und Chat mit einem Transkript. Details und Reihenfolge: `ERWEITERUNG.md`.

# Struktur
- `Quellen/Transkription.swift` – ffmpeg + whisper-cli, Werkzeugsuche, Absatzlogik
- `Quellen/WhisperVoiceApp.swift` – App, Verlauf, Oberfläche
- `einrichten.sh` – installiert Programme, legt Modell ab, baut die App mit `swiftc` (alle `Quellen/*.swift`)
- `modelle/` – Whisper-Modell, `werkzeuge/symbol.swift` – Icon

# Konventionen
- Swift/SwiftUI, kein Xcode-Projekt, keine Paketabhängigkeiten ohne Rückfrage.
- UI-Texte und Bezeichner auf Deutsch.
- Kern nicht umbauen: `Transkription.swift`. Neue Funktionen werden ANGEBAUT (neue Dateien in `Quellen/`).
- Umbenennen, Verschieben, Ersetzen von Kernmodulen oder Abhängigkeiten: NUR nach Rückfrage, auch bei aktiviertem Bypass.
- Unterprozesse nur per Argument-Array, keine Shell. API-Keys nur im Schlüsselbund.
- NICHT tun: Cloud-Datenbank einführen, Transkripttext still kürzen.

# Entscheidungslog
- 2026-12-07: Erweiterung direkt in WhisperVoice (Swift) statt separater Web-App. Ziel: eine Mac-App, später ausliefern.
- 2026-12-07: Transkript-Quelle: manuelle YouTube-Untertitel, sonst lokal Whisper. Automatische YT-Untertitel nur per Einstellung (Standard aus).
- 2026-12-07: Chat-Anbieter: Ollama, OpenAI, OpenRouter, Venice. Ganzes Transkript mit `[mm:ss]` als Kontext.
- 2026-12-07: Eine Warteschlange, ein Job gleichzeitig.

# Arbeitsregeln für Agenten
1. Zu Sessionbeginn AGENTS.md und STATUS.md lesen, in einem Satz bestätigen, wo du einsetzt.
2. Diese Datei strikt befolgen, bei Widerspruch nachfragen.
3. Nach jedem Teilschritt STATUS.md aktualisieren (überschreiben).
4. Auf Deutsch kommunizieren.
