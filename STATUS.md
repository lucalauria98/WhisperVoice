# Stand (2026-12-07)
- Funktioniert (headless getestet, App gebaut): YouTube-Link → Metadaten → manuelle Untertitel (sonst Ton + lokal Whisper) → SQLite → Chat (Ollama getestet, Streaming + Zeitstempel-Antwort). Warteschlange mit einem Job, Abbruch, Wiedereinreihen beim Start. Fehlertexte für privat, Alter, nicht verfügbar, offline, veraltetes yt-dlp.
- Oberfläche: Reiter Sprachnachrichten (unverändert) / Videos / Einstellungen, Optik aus dem Ordner `../YT` (blau, grün, gelb, eckige Knöpfe, Statuskasten, ⎘).
- Nicht getestet: OpenAI, OpenRouter, Venice (kein Key), Oberfläche per Augenschein (Screenshot nicht möglich), Schlüsselbund-Speichern in der Oberfläche.

# Woran gerade gearbeitet wird
Nichts offen. Neue Dateien in `Quellen/`: YouTube, Untertitel, Datenbank, Warteschlange, Anbieter, Chat, YTStil, Navigation, VideosAnsicht, EinstellungenAnsicht.
Kleine Eingriffe in Bestehendes: `Transkription.swift` (`Werkzeuge.ytdlp`, `einrichtungsProblem`, `Ergebnis.segmente`), `WhisperVoiceApp.swift` (`Wurzel()`, `videothek`, Fenstergröße 1000×700, `Rechenplatz` um den Whisper-Aufruf), `Info.plist` (lokales Netz für Ollama).

# Exakter nächster Schritt
App starten (`open WhisperVoice.app`), Reiter „Videos“: Link einfügen, Transkript prüfen, im Reiter „Einstellungen“ Modell eintragen und im Chat fragen. Optik gegen `../YT` vergleichen und Abweichungen notieren. Danach externe Anbieter mit eigenem Key testen.

# Danach (priorisiert)
1. (erledigt: committet und gepusht) 2. `einrichten.sh` um `yt-dlp` in der Paketliste ergänzen (braucht Freigabe), 3. Auslieferung: Werkzeuge in die App-Bundle, Signatur, Notarisierung, yt-dlp-Rechtslage prüfen, 4. Zusammenfassung/Kapitel als `Quellen/KI/`

# Offene Fragen / bekannte Bugs
- API-Keys für OpenAI, OpenRouter, Venice vorhanden? offen
- Abbrechen während Whisper rechnet: Prozess läuft zu Ende, Ergebnis wird verworfen (`Transkription.starte` ist privat, Kern unverändert).
- Fenster-Standardgröße auf 1000×700 gesetzt (wirkt nur beim ersten Start).
- Videos ohne Untertitel: Whisper-Laufzeit gemessen nur an einem 19-s-Video (≈ 15 s inkl. Modellstart); für lange Videos offen.

- Ollama: Kontext wird nach Länge gewählt (4096–32768); 32768 liefert bei gemma3:12b leere Antworten. Modellauswahl bei Ollama automatisch, keine Adresse in der Oberfläche.
- YouTube 403: lag an altem yt-dlp-Wrapper in /opt/homebrew/bin (jetzt `brew link --overwrite`). Option „Anmeldung aus Browser“ (Standard aus) bleibt als Notlösung.

# Letzte Änderung
2026-12-07 – README.md, STATUS.md, Quellen/* – README für Bewerbung, Chat-Kontext, Einstellungen, Commit und Push
