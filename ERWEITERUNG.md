# Erweiterung WhisperVoice: YouTube-Transkripte + Chat

Ziel: Zur bestehenden Mac-App kommen dazu: YouTube-Link einfügen → Transkript, Übersicht aller Transkripte, Chat mit einem Transkript (Ollama, OpenAI, OpenRouter, Venice). Alles lokal, ohne Cloud-Zwang. Später auslieferbar (DMG, signiert, notarisiert).

## Regeln
- Bestehende Dateien (`Transkription.swift`, `WhisperVoiceApp.swift`) möglichst nicht umbauen. Neue Funktionen kommen als NEUE Dateien in `Quellen/`. Kleine Einhängepunkte in `WhisperVoiceApp.swift` (Tab/Navigation) sind erlaubt.
- Änderungen an `einrichten.sh` (außer dem Bauen aller `Quellen/*.swift`, das schon so ist) und neue Abhängigkeiten: erst Rückfrage.
- Unterprozesse nur mit `Process` und Argument-Array, nie über eine Shell. URLs vorher auf YouTube-Hosts prüfen (youtube.com, www., m., music.youtube.com, youtu.be).
- Pfade zu ffmpeg, whisper-cli, yt-dlp nur über `Werkzeuge` (später austauschbar, damit sie in die App-Bundle wandern können).
- API-Keys: im macOS-Schlüsselbund, nie im Code, nie in Dateien im Repo. Externe Anbieter in der UI als „extern“ kennzeichnen.
- Untertitel- oder Transkripttext nie still kürzen.
- UI-Texte, Bezeichner und Fehlermeldungen auf Deutsch, kurz.
- Nach jedem Schritt: bauen mit `bash einrichten.sh`, App starten, prüfen, STATUS.md aktualisieren, committen.

## Schritte (in dieser Reihenfolge, jeweils einzeln abschließen)

### 1. Werkzeuge erweitern (`Werkzeuge` in `Transkription.swift` nur ergänzen)
- `yt-dlp` hinzufügen (`brew install yt-dlp`), `einrichtungsProblem` um yt-dlp ergänzen.

### 2. `Quellen/YouTube.swift`
- URL prüfen und Video-ID extrahieren.
- Metadaten per `yt-dlp --dump-single-json --no-playlist <url>`: Titel, Kanal, Dauer, Thumbnail-URL.
- Untertitel: nur von Menschen erstellte (`--write-subs --skip-download --sub-format vtt`, ohne `--write-auto-subs`). Sprachwahl: gewählte Sprache, sonst Videosprache, sonst erste vorhandene.
- Gibt es keine: Audio laden (`-x --audio-format wav` oder `-f bestaudio`) und über die vorhandene `Transkription.ausfuehren` laufen lassen.
- Einstellung „Automatische YouTube-Untertitel erlauben“, Standard aus.

### 3. `Quellen/Untertitel.swift`
- VTT parsen zu Segmenten `(startMs, endMs, text)`. Doppelte Zeilen, Tags und Rolling-Captions bereinigen. Absätze nach 1500 ms Pause nach Satzende, wie in `Transkription.zusammensetzen`.

### 4. `Quellen/Datenbank.swift` (Persistenz)
- SQLite über das System-`SQLite3` (kein Paket). Datei in `~/Library/Application Support/WhisperVoice/app.db`. Schema-Version über `PRAGMA user_version`.
- Tabellen: `videos` (id, youtube_id, url, titel, kanal, dauer, quelle `untertitel|whisper`, sprache, status, fehler, erstellt), `segmente` (video_id, start_ms, ende_ms, text), `chats` (id, video_id, anbieter, modell, erstellt), `nachrichten` (chat_id, rolle, text, erstellt).
- Auch die bisherigen Sprachnachrichten dürfen weiter nur im Speicher bleiben.

### 5. Warteschlange
- Genau ein Job gleichzeitig (Whisper belegt die GPU). Status in der Datenbank: `wartet`, `laeuft`, `fertig`, `fehler`. Beim App-Start unterbrochene Jobs wieder einreihen. Abbrechen möglich.
- Die bestehende `Verlauf`-Logik für Dateien bleibt, YouTube-Jobs laufen über dieselbe Abarbeitung oder eine eigene neue Klasse. Keine zwei Jobs parallel.

### 6. Oberfläche
- Neue Seitenleiste oder Tabs: „Sprachnachrichten“ (bisherige Ansicht, unverändert), „Videos“, „Einstellungen“.
- „Videos“: Eingabefeld für den Link (⌘V erkennt YouTube-Links), Liste aller Transkripte mit Titel, Kanal, Dauer, Quelle, Status. Klick öffnet die Detailansicht: Transkript mit `[mm:ss]`, daneben der Chat.
- Detailansicht: Kopieren, Löschen, Neu transkribieren.

### 7. `Quellen/Anbieter.swift` (LLM-Schicht)
- Protokoll `Anbieter` mit Streaming (`AsyncThrowingStream<String, Error>`), Modellliste, Verbindungstest.
- Ollama: native API `http://127.0.0.1:11434/api/chat`, `num_ctx` setzen (max. 32768 bei 24 GB RAM).
- OpenAI, OpenRouter, Venice: OpenAI-kompatibel (`/v1/chat/completions`, `stream: true`), jeweils eigene Basis-URL und eigener Key. Venice-Parameter aus `../RAG/anbieter.py` übernehmen.
- `<think>…</think>`-Blöcke aus Antworten filtern (Logik aus `../RAG/anbieter.py`).
- Nur `URLSession`, keine neuen Pakete.

### 8. `Quellen/Chat.swift`
- Systemprompt mit dem ganzen Transkript inklusive `[mm:ss]`-Zeitstempeln als Kontext (kein RAG pro Video). Verlauf in der Datenbank. Antwort streamt in die UI. Passt das Transkript nicht in den Kontext: Hinweis anzeigen, nicht still kürzen.

### 9. Einstellungen
- Anbieter wählen, Modell wählen, Keys eintragen (Schlüsselbund), Ollama-Adresse, Option für automatische YT-Untertitel, Standardsprache.

### 10. Fehlerfälle und Feinschliff
- Video ohne Untertitel und zu lang, Altersbeschränkung, privates Video, kein Internet, yt-dlp veraltet (Hinweis „brew upgrade yt-dlp“), Ollama läuft nicht.

## Später
- Auslieferung: Werkzeuge (ffmpeg, whisper-cli, yt-dlp) in die App-Bundle und mitsignieren, Modell beim ersten Start laden, Developer-ID-Signatur und Notarisierung. Rechtliche Lage von yt-dlp vorher prüfen.
- iPhone: Kurzbefehl, der den Link an einen kleinen HTTP-Server der Mac-App schickt (nur mit Token, nie offen im Netz).
- Weitere KI-Funktionen (Zusammenfassung, Kapitel), als neue Dateien `Quellen/KI/`.

## Vorlagen im eigenen Projekt
- `Quellen/Transkription.swift`: ffmpeg- und whisper-cli-Aufruf, Absatzlogik, Halluzinationsfilter, Modellsuche.
- `../RAG/anbieter.py`, `../RAG/einstellungen.py`: Anbieter-Schicht, Venice-Parameter, `<think>`-Filter.
