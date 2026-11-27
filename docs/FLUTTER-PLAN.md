# Plan: Plauder in Flutter (Android + Linux)

Stand: 2026-11-27. Grund: siehe `WARUM.md`.

## Ziel

Eine Flutter-App (`app/`, Flutter 3.50, Impeller) für Android und Linux.
Sie ersetzt die Tauri-GUI (`src/`, `src-tauri/`). Die Logik aus
`voice-input.sh` (Prompt, Anti-Swallow, Wortschatz-Lernen) zieht nach Dart um.

## Ablauf einer Aufnahme

```
Taste / Mic-Knopf → Aufnahme (Opus, 16 kHz mono)
  → Datei + Zeile in SQLite (status = queued)      ← ab hier geht nichts verloren
  → Upload: Whisper  → status = transcribed
  → LLM-Bereinigung  → status = done
  → Text einfügen (Linux: Clipboard + Paste, Android: Tastatur/Clipboard)
Netzfehler → status bleibt, Retry mit Backoff, sobald Netz da ist.
```

## Bausteine

| Teil | Lösung |
|---|---|
| Aufnahme | Paket `record` (Android: Opus/AAC, Linux: über `parecord`/PipeWire) |
| Speicher | SQLite (`drift` oder `sqflite` + `sqflite_common_ffi`), Schema wie `history.db` + Spalte `status` |
| API | `TranscriptionProvider` / `CleanupProvider` als Interface; erste Umsetzung Groq |
| Queue | Eigener Worker in Dart, `connectivity_plus` als Auslöser für Retry |
| Linux | Keybind ruft `plauder toggle` → Socket zur laufenden App; Paste per `xdotool`/`wtype` |
| Android | offen, siehe Fragen |
| Server | offen, siehe Fragen. Speichert nur Konto + Verbrauch |

## Stand 2026-11-27

Umgesetzt in `app/` (Details: `app/README.md`):

- Server: api.chuk.chat (Repo `~/git/api_server`), chuk.chat-Konto.
- Android: wie Wispr Flow (AccessibilityService + Blase), nicht als Tastatur.
- Linux: Dienst mit Overlay-Pille + `plauder toggle` + `plauder ui`.
- Audio FLAC (verlustfrei), Opus optional.
- APK ~8 MB arm64 (Flutter-Engine allein 5,4 MB).

Offen:

- Wortschatz-Lerner aus `voice-input.sh` (learn_vocabulary) nach Dart portieren.
- Alten Verlauf (`~/.local/share/plauder/history.db`) importieren.
- Tauri-GUI und Shell-Skripte löschen, wenn Flutter auf Linux im Alltag läuft.
- Autostart-Unit + .desktop für den Linux-Dienst.
- A/B-Test FLAC gegen Opus mit echten Clips (`app/tool/audio-ab.sh`).
