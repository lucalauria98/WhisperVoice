# WhisperVoice

Kleine Mac-App: Sprachnachricht ins Fenster ziehen, ein paar Sekunden warten, Text kopieren.
Gedacht für WhatsApp-Sprachnachrichten, nimmt aber alles, was ffmpeg lesen kann (Opus, M4A, MP3, WAV, Videos …).

Die Transkription läuft komplett lokal mit [whisper.cpp](https://github.com/ggml-org/whisper.cpp) und dem Modell `large-v3-turbo` auf der Grafikeinheit des Macs. Eine Nachricht von einer Minute braucht auf dem M4 Pro nur wenige Sekunden. Es wird nichts hochgeladen.

## Starten

```bash
open WhisperVoice.app
```

Am bequemsten ist es, `WhisperVoice.app` einmal ins Dock zu ziehen. Dann kannst du Sprachnachrichten auch direkt auf das Dock-Symbol fallen lassen. Im Finder geht außerdem Rechtsklick auf eine Audiodatei → Öffnen mit → WhisperVoice.

## Benutzen

- **Datei hineinziehen** oder **⌘O**. Mehrere Dateien auf einmal gehen auch, sie werden nacheinander abgearbeitet.
- **Automatisch kopieren** (Symbol in der Werkzeugleiste, standardmäßig an): Der fertige Text liegt sofort in der Zwischenablage, du kannst ihn direkt mit ⌘V einfügen.
- **Kopieren**-Knopf an jeder Nachricht, oder **⇧⌘C** für den neuesten Text. Teile des Textes lassen sich auch markieren und mit ⌘C kopieren.
- **Sprache** oben rechts. Eine feste Sprache ist etwas genauer als „Automatisch“. Bei „Automatisch“ steht die erkannte Sprache neben der Nachricht.
- **⋯-Menü** an jeder Nachricht: nochmal transkribieren (z. B. nach Wechsel der Sprache), im Finder zeigen, entfernen.

Nach einer längeren Pause am Satzende beginnt im Text ein neuer Absatz.

## Sprachnachrichten aus WhatsApp holen

- **iPhone:** Sprachnachricht lange drücken → Weiterleiten → Teilen-Symbol unten rechts → *AirDrop* an den Mac oder *In Dateien sichern*. Die Datei heißt dann z. B. `WhatsApp Audio 2026-11-25 at 10.15.32.opus`.
- **WhatsApp für Mac:** die Sprachnachricht direkt ins WhisperVoice-Fenster ziehen. Klappt das in deiner WhatsApp-Version nicht, den Weg übers iPhone nehmen.

## Einrichten und neu bauen

```bash
bash einrichten.sh
```

Das Skript
1. prüft `ffmpeg` und `whisper-cpp` und installiert sie bei Bedarf über Homebrew,
2. legt das Modell nach `modelle/`. Liegt es schon in `../sprachmemos/modelle/`, wird es dort als harter Link übernommen, ohne zusätzlichen Speicherplatz. Sonst lädt es das Modell (1,6 GB) von Hugging Face,
3. baut die App mit `swiftc` (dafür sind die Xcode Command Line Tools nötig),
4. zeichnet das App-Symbol und signiert die App lokal.

Nach Änderungen am Code einfach nochmal ausführen.

## Aufbau

| Datei | Inhalt |
|---|---|
| `Quellen/Transkription.swift` | Die Kette ffmpeg (16 kHz Mono-WAV) → `whisper-cli` → Text. Sucht Programme und Modell, setzt Segmente zu Absätzen zusammen und filtert typische Whisper-Halluzinationen bei Stille („Untertitel im Auftrag des ZDF …“). |
| `Quellen/WhisperVoiceApp.swift` | SwiftUI-Oberfläche, Warteschlange, Zwischenablage, Drag & Drop, „Öffnen mit“. |
| `Info.plist` | App-Beschreibung. `WVModell` (Pfad zum Modell) trägt `einrichten.sh` beim Bauen ein. |
| `werkzeuge/symbol.swift` | Zeichnet das App-Symbol. |

Ein anderes Modell lässt sich ohne Neubau über die Umgebungsvariable `WHISPERVOICE_MODELL` setzen, z. B. beim Start aus dem Terminal:

```bash
WHISPERVOICE_MODELL=~/pfad/zu/ggml-medium.bin WhisperVoice.app/Contents/MacOS/WhisperVoice
```
