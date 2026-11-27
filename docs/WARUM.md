# Warum Plauder

Stand: 2026-11-27. Aus einem Diktat aufgeschrieben.

## Was passiert ist

- Ich nutze für Diktate Sprecho, eine Alternative zu Wispr Flow.
- Auf Android ist sie unbrauchbar. Bei schlechter Verbindung bricht sie im
  Netzwerk ab. Das Transkript kommt nicht an. Sie loggt mich dabei sogar aus.
- Das Diktat ist dann weg. Wer zehn Minuten spricht und alles verliert, macht
  das kein zweites Mal.
- Die App kostet ein Abo. Plauder kostet fast nichts: Groq Whisper rechnet
  pro Minute Audio und ist sehr billig.

## Was Plauder darum anders macht

1. **Offline-first.** Jede Aufnahme liegt zuerst lokal auf dem Gerät. Erst
   dann geht sie an die API. Bricht das Netz ab, bleibt die Aufnahme in einer
   Warteschlange. Plauder schickt sie neu, sobald das Netz wieder da ist.
   Kein Diktat geht verloren, und Netzprobleme loggen nie aus.
2. **Privatsphäre.** Diktate, Audio und Verlauf bleiben nur lokal (SQLite auf
   Android, SQLite auf Linux). Es gibt keine Synchronisierung. Ein Server
   speichert nur Login-Daten und den Verbrauch, nie Inhalte.
3. **Billig.** Transkription mit Groq `whisper-large-v3-turbo` (oder
   `whisper-large-v3`), danach Bereinigung durch ein LLM mit Prompt.
   Das Modell ist austauschbar, damit später ein besseres Modell geht.
4. **Klein.** Die App macht nur drei Dinge: aufnehmen, eine API-Anfrage
   senden, lokal speichern. Darum Flutter statt Tauri/WebView: eine App für
   Android und Linux, Impeller als Rendering-Engine, kleines Paket.
5. **Gutes Design.** Android funktioniert wie Wispr Flow (Blase am Textfeld,
   Text direkt ins Feld). Unter Linux eine kleine Pille wie bei Sprecho, aber das
   Fenster ist genau so groß wie die Pille (Sprecho nimmt 400x200 für eine
   viel kleinere Leiste).
