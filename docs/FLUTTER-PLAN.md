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

## Offene Fragen

1. Server: eigener Proxy (Login, Verbrauch, Groq-Key liegt auf dem Server)
   oder jeder Nutzer trägt seinen Groq-Key selbst ein?
2. Android-Eingabe: eigene Tastatur (IME) mit Mic-Knopf, schwebende Blase
   über allen Apps, oder nur App + Clipboard?
3. Name der Alternative, deren Design übernommen werden soll.
4. Tauri-Version: löschen, sobald Flutter auf Linux läuft, oder behalten?
