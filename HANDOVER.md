# Plauder: Stand und Übergabe (2026-12-03)

Grund für die App: `docs/WARUM.md`. Technik: `app/README.md` (mit allen Fallen).

## Was es ist

Eine Flutter-App für Linux und Android (`app/`). Die alte Tauri-App (`src/`,
`src-tauri/`) und die Shell-Skripte (`voice-input.sh` usw.) laufen nicht mehr und
können gelöscht werden.

```
Taste/Blase → Aufnahme (FLAC, verlustfrei) → SQLite (lokal, zuerst!)
  → api.chuk.chat: Whisper (Groq) → LLM-Bereinigung (gpt-oss-120b, Groq)
  → einfügen (Linux: wl-copy + ydotool Ctrl+V, Android: direkt ins Feld)
```

- Konto: chuk.chat (Supabase). Der Server speichert nur Konto und Verbrauch.
- Offline-first: Netz weg, kein Guthaben, abgelaufener Login: das Diktat bleibt
  lokal und wird nachgeschickt (Retry 2–15 s, jeder Tastendruck stößt an).
  Kommt es später als 45 s, wird es nicht eingefügt, sondern in die
  Zwischenablage gelegt, und die Pille sagt es.
- Alle Diktate, Rohtexte und (zur Zeit) alle Audios bleiben auf dem Gerät.

## Linux (dieser PC: dwl seit 2026-12-05, vorher KDE Plasma + Kiri)

| Teil | Wo |
|---|---|
| App | `~/.local/opt/plauder/` (`app/tool/install-linux.sh` baut + installiert) |
| Dienst | `plauder.service` (User): Pille, Socket, Tray-Icon, Warteschlange |
| Meta+R | `~/.local/bin/plauder-toggle` (Quelle `~/git/niri-config/config.kdl`) |
| Fenster | `plauder ui` (History, Corrections, Settings), KDE-Menü „Plauder“ |
| Daten | `~/.local/share/plauder/plauder.db`, `prefs.json`, `audio/` |
| Log | `journalctl --user -u plauder \| grep plauder` (jeder Schritt) |

Fixes an diesem PC, die nicht im Plauder-Repo stehen:
- `~/.local/bin/xdg-mime` → `~/git/plasma-setup/xdg-mime-kde6` (sonst bietet
  `wl-copy` einen kaputten Typ an, Ctrl+V fügt nichts ein, betraf alle Programme).
- Kiri-Regeln in `~/.config/kwinrc` `[Script-kiri]`: `plauder-pill`, `plauder`,
  `wl-clipboard` nicht kacheln. KWin-Regel `plauder-pill` in `~/.config/kwinrulesrc`.

## Android

Wie Wispr Flow: Bedienungshilfe + Blase am Textfeld, Text geht direkt ins Feld.
Die Blase ist rund (Mikro); beim Aufnehmen wird sie zur Desktop-Pille (roter Punkt,
Pegel-Balken, Zeit), danach „Writing“. Ziehen = frei verschieben (Platz bleibt),
Zwei-Finger-Zoom oder Settings → Bubble = Größe. Settings → Bubble → Reset: sie
sitzt wieder am Textfeld. Gespeichert in den SharedPreferences `plauder_bubble`.
App innen wie Wispr Flow: Home (Wörter/wpm/heute zum Wischen, Diktate nach Tag,
Tippen = Details mit Rohtext/Diff/Korrektur), Dictionary, Settings, schwebende
Tab-Leiste, Mikro-Knopf rechts daneben (wird beim Aufnehmen zur Pille).
Emulator-Falle: Startet `agent-device` (UiAutomation), bekommt die Bedienungshilfe
keine Events mehr. Danach Dienst per `settings put secure enabled_accessibility_services`
aus- und wieder einschalten, Taps per `adb shell input`.
Release-APK: `app/tool/build.sh android` (~8 MB arm64). Erste Schritte auf dem Handy:
anmelden, Mikrofon erlauben, Bedienungshilfe „Plauder“ einschalten.

## Offen / bekannte Probleme

1. **Benchmark der Modelle.** Das LLM ändert selten Wörter, aber manchmal falsch
   („hat“→„hast“, „unsichtlich“→„unsichtig“). Abweichungen kommen vermutlich vor
   allem von Whisper. Plan: Du tippst für einige gespeicherte Clips den echten
   Wortlaut, dann vergleichen wir Whisper Large v3 / Turbo, mit und ohne LLM.
   Bis dahin bleibt „Keep audio“ an.
2. Pille auf dem Hochkant-Monitor DP-2 unsichtbar (KWin setzt sie richtig, sie
   wird dort nicht gezeichnet). DP-1 und HDMI gehen.
3. Android: Einfügen mit echtem Login noch nicht getestet (nur Emulator ohne Login).
4. Linux außer KDE (seit 2026-12-05, getestet auf dwl): Layer-Shell-Pille und
   Shift+Insert mit Zwischenablage + Primary, siehe `app/README.md`. GNOME (kein
   Layer-Shell) ist ungetestet. Windows fehlt, Pakete (.deb/AppImage) fehlen noch.
5. Wortschatz-Lerner aus `voice-input.sh` ist nicht portiert, alter Verlauf
   (`history.db`) nicht importiert.
6. Lokales Ersatzmodell (whisper.cpp ohne Netz): Idee, nicht gebaut.
7. Tray-Paket (`tray_manager` 0.9) baut seine C++-Bibliothek beim ersten Build
   sehr lange (10–15 min), auch für Android und Tests.
8. Release-APK ist mit dem Debug-Schlüssel signiert (reicht zum Installieren,
   nicht für den Play Store).

## Server

`~/git/api_server` (api.chuk.chat): Plauder nutzt `/v1/audio/transcriptions`
(Modell `whisper-large-v3` seit Commit `762ac20`) und `/v1/chat/completions`.
Doku dort: `docs/plauder.md`.
