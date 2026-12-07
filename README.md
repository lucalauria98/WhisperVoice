# WhisperVoice


**Native Mac-App, die Sprachnachrichten und YouTube-Videos lokal transkribiert und mit dem Transkript chatten lässt.**
Whisper läuft auf dem eigenen Mac, es gibt keine Cloud-Pflicht und keine Datenbank im Netz.

Swift · SwiftUI · whisper.cpp · SQLite · yt-dlp · Ollama / OpenAI / OpenRouter / Venice
<img width="1479" height="922" alt="grafik" src="https://github.com/user-attachments/assets/7251ad6c-fd39-4cab-a7ec-2c7d24da97fe" />
<img width="829" height="839" alt="grafik" src="https://github.com/user-attachments/assets/02f613fe-3c84-4a6d-92b2-01639221951d" />

## Was die App kann

| | |
|---|---|
| **Sprachnachrichten** | Datei ins Fenster ziehen (WhatsApp-Opus, M4A, MP3, Videos …), wenige Sekunden warten, Text liegt in der Zwischenablage. |
| **YouTube-Transkripte** | Link einfügen. Gibt es von Menschen erstellte Untertitel, werden sie genutzt. Sonst lädt die App den Ton und transkribiert ihn lokal mit Whisper `large-v3-turbo`. |
| **Übersicht** | Alle Transkripte mit Titel, Kanal, Dauer und Quelle, dauerhaft in SQLite gespeichert. |
| **Chat mit dem Video** | Das ganze Transkript mit `[mm:ss]`-Zeitstempeln ist der Kontext. Antworten streamen live und nennen die Fundstelle. |
| **Anbieter wählbar** | Lokal mit Ollama oder extern über OpenAI, OpenRouter und Venice. Externe Anbieter sind in der Oberfläche als „extern“ gekennzeichnet. |

## Technische Entscheidungen

- **Lokal zuerst.** Transkription und Standard-Chat laufen auf dem Mac. Externe Anbieter sind eine bewusste Wahl, API-Keys liegen im macOS-Schlüsselbund und nie im Code oder Repo.
- **Keine Paketabhängigkeiten.** Reines Swift mit System-Frameworks (`SQLite3`, `URLSession`, `Security`). Gebaut wird direkt mit `swiftc`, ohne Xcode-Projekt.
- **Sicherer Umgang mit Unterprozessen.** ffmpeg, whisper.cpp und yt-dlp werden nur mit Argument-Array gestartet, nie über eine Shell. Links werden vorher auf YouTube-Hosts und eine gültige Video-ID geprüft.
- **Ehrlich bei Grenzen.** Transkripte werden nie still gekürzt. Passt ein Transkript nicht in den Kontext, gibt es einen Hinweis. Fehler wie privates Video, Altersbeschränkung oder fehlende Verbindung bekommen verständliche deutsche Meldungen.
- **Eine Warteschlange, ein Job.** Whisper belegt die GPU, darum laufen Aufträge nacheinander. Der Status liegt in der Datenbank, unterbrochene Jobs werden beim nächsten Start wieder eingereiht, Abbrechen ist möglich.
- **Angebaut statt umgebaut.** Die Erweiterung (YouTube, Datenbank, Chat) kam als neue Module dazu. Der ursprüngliche Transkriptionskern blieb bis auf kleine Ergänzungen unverändert.

## Starten

Voraussetzungen: macOS 14 oder neuer, Apple Silicon empfohlen, [Homebrew](https://brew.sh) und die Xcode Command Line Tools (`xcode-select --install`).

```bash
brew install ffmpeg whisper-cpp yt-dlp
bash einrichten.sh      # lädt das Modell (1,6 GB) und baut die App
open WhisperVoice.app
```

Für den Chat mit lokalem Modell zusätzlich [Ollama](https://ollama.com) installieren und ein Modell laden, z. B. `ollama pull gemma3:12b`. Danach im Reiter **Einstellungen** das Modell wählen.

## Bedienung

- **Sprachnachrichten:** Datei hineinziehen oder **⌘O**. Der Text wird automatisch kopiert (abschaltbar).
- **Videos:** YouTube-Link einfügen, **Transkribieren** oder Enter. Links die Liste, rechts Transkript und Chat. **⎘** kopiert das Transkript, „Mit Zeitstempeln kopieren“ nimmt die `[mm:ss]` mit.
- **Einstellungen:** Anbieter, Modell, Schlüssel, Sprache und die Option für automatische YouTube-Untertitel (Standard aus).

## Aufbau

| Datei | Aufgabe |
|---|---|
| `Quellen/Transkription.swift` | ffmpeg → whisper.cpp → Text, Absatzlogik, Filter gegen Whisper-Halluzinationen |
| `Quellen/YouTube.swift` | Link-Prüfung, Metadaten, Untertitel und Ton per yt-dlp |
| `Quellen/Untertitel.swift` | VTT-Parser, Bereinigung von Rolling Captions, Absätze mit Zeitstempel |
| `Quellen/Datenbank.swift` | SQLite-Persistenz mit Schema-Version |
| `Quellen/Warteschlange.swift` | Ein-Job-Warteschlange für Videos |
| `Quellen/Anbieter.swift` | LLM-Schicht mit Streaming für Ollama und OpenAI-kompatible APIs, Schlüsselbund |
| `Quellen/Chat.swift` | Chat mit dem Transkript als Kontext, Verlauf in der Datenbank |
| `Quellen/*Ansicht.swift`, `YTStil.swift`, `Navigation.swift` | SwiftUI-Oberfläche |
| `einrichten.sh` | Installiert Werkzeuge, legt das Modell ab, baut und signiert die App |

## Datenschutz

Sprachnachrichten und Whisper-Transkription bleiben auf dem Mac. Nur wenn du einen externen Chat-Anbieter wählst, wird das Transkript des gerade geöffneten Videos an diesen gesendet. Die App zeigt das im Chat deutlich an.

## Hinweis

YouTube-Inhalte werden über [yt-dlp](https://github.com/yt-dlp/yt-dlp) geladen. Bitte nur Inhalte nutzen, für die du die Rechte hast, und die Nutzungsbedingungen von YouTube beachten.
