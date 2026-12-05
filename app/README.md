# Plauder (Flutter, Android + Linux)

Ersetzt die Tauri-GUI und `voice-input.sh`. Warum: `../docs/WARUM.md`.

## Wie es arbeitet

```
Aufnahme (FLAC 16 kHz mono, verlustfrei)
  -> Datei + Zeile in SQLite (status queued)      ab hier geht nichts verloren
  -> POST api.chuk.chat/v1/audio/transcriptions   (whisper-large-v3)
  -> POST api.chuk.chat/v1/chat/completions        (Bereinigung, gpt-oss-120b)
  -> Text einfügen
```

- Login = chuk.chat-Konto (Supabase GoTrue, eigener Mini-Client `lib/auth.dart`).
  Der Server speichert nur Konto und Verbrauch, keine Inhalte.
- Offline-Queue `lib/pipeline.dart`: Netzfehler, Timeout, 5xx = Zeile bleibt,
  Retry 3 s .. 2 min, sofort bei Netzwechsel (Android) und App-Start.
  401 und 402 sperren die Queue, bis Login/Guthaben wieder da ist. Nie ein Logout
  wegen Netz. Ergebnisse, die später als 45 s kommen, werden NICHT eingefügt
  (Cursor ist woanders), sie stehen im Verlauf.
- Daten nur lokal: Linux `~/.local/share/plauder/` (`plauder.db`, `prefs.json`,
  `audio/`), Android im privaten App-Ordner. Keine Synchronisierung.
- Audio: FLAC ist verlustfrei (geprüft: dekodiertes PCM ist bit-identisch zum WAV)
  und halb so groß wie WAV, ~16 KB/s. Schalter "Sparsamer Upload" = Opus ~3 KB/s.
  Vergleich der Transkripte: `tool/audio-ab.sh clip.wav`.

## Linux

```sh
tool/build.sh linux
B=build/linux/x64/release/bundle/plauder
$B            # Dienst: Socket + Overlay-Pille (Autostart)
$B toggle     # fürs Tastenkürzel; startet den Dienst, falls er nicht läuft
$B ui         # Verlauf, Korrekturen, Einstellungen, Login
```

- Overlay: Fenster genau so groß wie die Pille (208x44), kein Rand drumherum.
  Wayland außer KDE (dwl, sway, Hyprland, niri, river …): Layer-Shell (`gtk-layer-shell`,
  unten mittig auf dem Monitor mit Fokus, nimmt nie Fokus, wird nie gekachelt).
  KDE: normales Fenster, KWin schiebt es per `kdotool` auf den Monitor unter der Maus.
  `PLAUDER_LAYER_SHELL=1`/`0` erzwingt an/aus. X11: Fenster vom Typ Notification, ohne Fokus.
- Einfügen, überall gleich: Text in Zwischenablage **und** Primary-Auswahl, dann Shift+Insert.
  GTK, Qt, Chromium/Electron, Firefox fügen bei Shift+Insert die Zwischenablage ein, Alacritty,
  foot, kitty, Ghostty die Primary-Auswahl; beide haben denselben Text. So muss Plauder nicht
  wissen, welches Fenster den Fokus hat (das kann unter Wayland kein Client).
  Tasten: `ydotool` (uinput, braucht `ydotoold`, geht auf jedem Compositor), sonst `wtype`.
  X11: `xclip` + `xdotool`. Nur KDE: alter Weg, Klasse per `kdotool`, Terminals Ctrl+Shift+V.

### dwl (seit 2026-12-05 sein Desktop)

- Taste: `bind super+r spawn ~/.local/bin/plauder-toggle` in `~/git/dwl-rice/dwlrc`.
  Dienst-Start: `exec systemctl --user start plauder.service` dort (dwl erreicht
  `graphical-session.target` nicht, der Dienst startet sonst erst beim ersten Tastendruck).
- Falle: `kdotool` bricht außerhalb von Plasma ab („Unsupported KDE version“). Vorher hing
  daran die Terminal-Erkennung (Ctrl+V statt Ctrl+Shift+V in Alacritty = nichts eingefügt)
  und die Pille war ein normales Fenster, das dwl kachelte.
- Test ohne echten Bildschirm: headless dwl (siehe `~/git/dwl-rice/CLAUDE.md`), Alacritty +
  `wtype -M shift -k Insert -m shift` fügt ein. GTK-Felder nehmen von `wtype` keine
  Tastenkürzel an (auch Ctrl+V nicht, Problem von wtypes eigener Keymap); `ydotool` sendet
  echte Tastencodes (geprüft: `KEY_INSERT` 110 am `ydotoold virtual device`).
- Aufnahme über `ffmpeg` (Paket `record_linux`).
- SQLite kommt vom System (`libsqlite3.so.0`, in den Runner gelinkt), nicht gebündelt.
  Tests darum mit `tool/build.sh test` (preloadet die Lib).

### Auf diesem PC (KDE Plasma, Stand 2026-12-03)

- Installieren/aktualisieren: `tool/install-linux.sh` (baut, kopiert nach `~/.local/opt/plauder`,
  User-Unit `plauder.service`, `plauder.desktop` für `plauder ui`).
- Meta+R = `~/.local/bin/plauder-toggle` (Quelle: `~/git/niri-config/config.kdl` Mod+R, daraus
  generiert niri2kiri `~/.local/share/applications/kiri-bind-Meta_2b_R.desktop`).
- Falle: KDE (kglobalaccel in KWin) merkt sich den Befehl einer Bind-Datei bis zum nächsten Login.
  Nach einer Änderung ohne Abmelden: `qdbus org.kde.kglobalaccel /kglobalaccel
  org.kde.KGlobalAccel.unregister kiri-bind-Meta_2b_R.desktop _launch`, dann `kbuildsycoca6` mit der
  Umgebung von `kwin_wayland`. Prüfen: `qdbus --literal org.kde.kglobalaccel
  /component/kiri_bind_Meta_2b_R_desktop org.kde.kglobalaccel.Component.allShortcutInfos`.
- Supabase-Werte in `defines.json` stammen aus dem gebauten chuk_chat-Client (öffentlicher
  Publishable-Key, Projekt `xooposctxswumvgtyqlg`; das zweite Projekt im Client ist chukdoo).
- Falle unsichtbare Fenster: ohne `EGL_PLATFORM=wayland` (fehlt unter systemd und beim Start aus dem
  KDE-Menü) zeichnete Flutter auf NVIDIA nichts, Pille und `plauder ui` blieben unsichtbar.
  `linux/runner/main.cc` setzt die Variable jetzt selbst. Die Pille erscheint auf dem Monitor, auf
  dem KWin gerade den Fokus hat.
- Falle Pille nur einmal sichtbar: nach `gtk_widget_hide` + `show` bekam die Layer-Fläche kein neues
  Bild mehr (sichtbar nur bei der ersten Aufnahme nach einem Neustart). Jetzt bleibt sie dauerhaft
  gemappt, zeichnet im Leerlauf nichts und hat eine leere Eingaberegion (Klicks gehen durch).
- Kiri kachelte die Pille (Klasse `plauder`) wie ein Fenster und halbierte die Spalten. Regel in
  `~/.config/kwinrc` `[Script-kiri] windowRules`: `{"appId":"^plauder$","tile":false,...}`, danach
  Kiri per `/Scripting unloadScript kiri` + `start` neu laden.
- Falle Zwischenablage: `wl-copy` ohne `--type` bot unter KWin einen kaputten MIME-Typ an.
  `wl-paste` las ihn, aber keine App fand Text, Ctrl+V fügte nichts ein. Darum immer
  `--type 'text/plain;charset=utf-8'`. `ydotool` 0.1.8 (mit `ydotoold`) liefert Tasten korrekt,
  Tastenname für Enter ist `enter`, nicht `Return`.
- Sprecho sagte "geht nicht", weil das Abo abgelaufen ist (`no_active_plan` in
  `~/.local/share/Sprecho/logs/sprecho.log`).

## Android

So wie Wispr Flow (APK 2.8.8 untersucht): **keine eigene Tastatur**, sondern ein
AccessibilityService. Er sieht das fokussierte Textfeld, zeigt daneben eine Blase
(TYPE_ACCESSIBILITY_OVERLAY, braucht kein "über anderen Apps"-Recht) und schreibt den
Text direkt ins Feld: ab API 33 per InputConnection (`flagInputMethodEditor`), sonst
`ACTION_SET_TEXT`, sonst Zwischenablage + Einfügen. Mikrofon im Hintergrund per
Foreground-Service Typ microphone, nur während der Aufnahme.

Der Service startet eine eigene Flutter-Engine (`serviceMain` in `lib/main.dart`),
also läuft dieselbe Dart-Pipeline wie auf Linux. Beide Engines teilen die DB (WAL)
und `prefs.json`; eine Zeile nimmt sich immer nur eine Engine (Lease).

```sh
tool/build.sh android    # ~8 MB arm64
```

Größe: Die Flutter-Engine allein ist komprimiert 5,4 MB. Darum keine großen Pakete:
kein Supabase-SDK, kein shared_preferences, kein path_provider, kein connectivity_plus,
keine gebündelte SQLite, Fonts auf Latin gekürzt.

## Konfiguration

`app/defines.json` (gitignored): `{"SUPABASE_URL": "...", "SUPABASE_ANON_KEY": "..."}`
(dasselbe Projekt wie chuk.chat). Optional `API_BASE_URL` (Standard `https://api.chuk.chat`).

## Testen im Emulator (Falle)

agent-device (T3-Device-Panel) hält für `snapshot`/`--settle` eine UiAutomation-Sitzung.
Solange die läuft, bindet Android **keinen** anderen Accessibility-Dienst
(`dumpsys accessibility` zeigt `Bound services:{}`), die Blase erscheint also nicht.
Vor dem Test: `adb shell am force-stop com.callstack.agentdevice.snapshothelper`,
danach nur `agent-device press X Y` ohne `--settle` und `device_screenshot`.
Geprüft 2026-11-27 (Android 16): Blase am Suchfeld, Aufnahme (FLAC), Mikro-Dienst
erlaubt (`UID_VISIBLE`), endet direkt nach dem Stopp, Zeile bleibt in der Queue.
Noch nicht geprüft: Einfügen des Textes (braucht Login).
