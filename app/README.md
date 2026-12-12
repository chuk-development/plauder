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
- **Whisper bekommt keinen Prompt (Falle, 2026-12-12).** Mit Prompt („Kurze Notiz
  zum Projekt…“, aber auch mit neutralen Sätzen) ließ Groq-Whisper nach einer
  Pause ganze Sätze weg, deterministisch bei temperature 0. Beispiel: 48,8 s Audio,
  Text endete bei 36 s. Test mit 30 langen Takes: alter Prompt 3 mit fehlendem
  Text, neutrale Prompts 1–2, ohne Prompt 0. Satzzeichen und Vokabular macht die
  LLM-Stufe. Darum hat `auto:de` keinen Sprach-Hinweis mehr (nur Auto-Erkennung).
  Fehlt Text: Audio (`audio/`) lokal mit faster-whisper gegenhören, Server-Log
  (`docker logs chukchat-api-…` auf dps, UTC) zeigt `seconds=` und `text_chars=`.

## Linux

```sh
tool/build.sh linux
B=build/linux/x64/release/bundle/plauder
$B            # Dienst: Socket + Overlay-Pille (Autostart)
$B toggle     # fürs Tastenkürzel; startet den Dienst, falls er nicht läuft
$B ui         # Verlauf, Korrekturen, Einstellungen, Login
```

- Overlay: Fenster genau so groß wie die Pille (208x44), kein Rand drumherum.
  wlroots (dwl, sway, Hyprland ...): Layer-Shell-Fläche (`gtk-layer-shell`, Ebene
  overlay, unten mittig, nimmt nie Fokus, Klicks gehen durch). Sie wird nur beim
  Anzeigen gemappt; der Compositor legt sie auf den Monitor mit dem Fokus.
  KWin: normales Fenster, das Dart per `kdotool` zur Maus schiebt (KWin-Regeln).
  X11: Fenster vom Typ Notification, ohne Fokus, unten mittig.
  `PLAUDER_LAYER_SHELL=0/1` erzwingt den Weg, `PLAUDER_PILL_REMAP=0` lässt die
  Layer-Fläche dauerhaft gemappt.
- Einfügen (`lib/platform/linux_desktop.dart`, Desktop aus `XDG_CURRENT_DESKTOP`,
  `PLAUDER_DESKTOP` erzwingt ihn):
  - wlroots/andere Wayland: Text per `wl-copy` in Zwischenablage UND Primary, dann
    Shift+Insert per `ydotool` (braucht `ydotoold`), sonst `wtype`. Shift+Insert geht
    überall: GTK/Qt/Chromium/Firefox/Flutter nehmen die Zwischenablage, Terminals
    (foot, Alacritty, kitty) die Primary-Auswahl mit demselben Text. Der fokussierte
    App-Name ist unter wlroots nicht abfragbar, darum kein Ctrl+V/Ctrl+Shift+V.
  - KWin: `wl-copy` + `ydotool` Ctrl+V, Terminals Ctrl+Shift+V (Klasse per `kdotool`).
  - X11: `xclip` + `xdotool` Shift+Insert.
- Aufnahme Linux: eigenes `lib/platform/linux_capture.dart` (`parecord` -> Pegel in
  Dart -> `ffmpeg` FLAC/Opus), nicht das `record`-Paket (Android nutzt es weiter).
- Hotkey-Client: `linux/toggle/plauder-toggle.c` (wird beim Installieren mit `cc`
  gebaut, Fallback Shellskript `linux/plauder-toggle`). Socket-Protokoll: eine Zeile
  hin, eine Zeile zurück (`toggle`, `start`, `stop`, `cancel`, `status`, `kick`,
  `ping`). Test-Befehle: `rec` (startet nur im Leerlauf, Antwort `rec N`), `cancel N`
  (bricht nur die eigene Aufnahme ab), `wav PFAD` (WAV statt Mikrofon, dann einfügen).
  Die Entprellung (700 ms, gehaltene Taste = ein Druck) macht der Dienst.
- Log: `journalctl --user -u plauder | grep plauder`, pro Diktat Zeiten:
  `recording (N ms)`, `first audio`, `stopped ... saved after`, `text after ... pasted after`.
- SQLite kommt vom System (`libsqlite3.so.0`, in den Runner gelinkt), nicht gebündelt.
  Tests darum mit `tool/build.sh test` (preloadet die Lib).

### dwl (seit 2026-12-05, Repo `~/git/dwl-rice`)

- Super+R = `bind super+r spawn ~/.local/bin/plauder-toggle` in `dwlrc`. dwl wiederholt
  gehaltene Bindings (repeat 25/600); der Dienst entprellt.
- Kein Fensterregel nötig: die Pille ist eine Layer-Fläche, kein Client (nicht
  gekachelt, nicht im Fokus-Stapel, auf jedem Tag sichtbar).
- Tray: dwl-Leiste zeigt das Icon (IconPixmap), Menü als vicinae-Liste.
- Autostart: dwl erreicht `graphical-session.target` nie. Darum
  `exec systemctl --user start plauder.service` in `dwlrc`; sonst startet der Dienst
  erst beim ersten Super+R (~1 s, die Aufnahme beginnt trotzdem).
- Testen ohne den echten Bildschirm: `tool/dwl-test.sh` (headless dwl + eigene Instanz
  mit eigenem Socket und Daten, ohne Tray und ohne ydotool, denn ydotool ginge über
  uinput an die echte Sitzung). Anleitung im Kopf des Skripts.
  Am Live-Dienst nur `rec`/`cancel N`/`wav`, nie blind `cancel`: am 2026-12-05 hat ein
  Test-`cancel` ein laufendes Diktat des Users gelöscht.

Fallen unter dwl/wlroots:
- **wtype + GTK3:** wtype lädt eine eigene Tastaturbelegung. GTK3 findet danach keine
  Tastenkürzel: Ctrl+V und Shift+Insert fügten in ein GtkEntry nichts ein, Buchstaben
  kamen an. Darum zuerst `ydotool` (uinput = echte Tastatur), `wtype` nur ohne Daemon.
- **Pille nach Remap leer:** GTK macht beim erneuten Zeigen eine neue `wl_surface`, mappt
  aber die Kind-Widgets davor. Flutters Renderer hängt seine Subsurface nur bei map oder
  size-allocate um und fand keine Fläche: die Pille blieb leer (das war auch die alte
  KWin-Falle "Pille nur einmal sichtbar"). Fix in `my_application.cc`
  (`map_layer_surface`): nach `gtk_widget_show` alle Widgets `queue_resize`.
- **kdotool** gibt es nur unter KDE ("Unsupported KDE version"); vorher fiel dadurch
  das Einfügen in Terminals auf Ctrl+V zurück (in Alacritty kein Einfügen).
- **Ende der Aufnahme:** `parecord` verwirft bei SIGTERM seinen Puffer, ~120 ms fehlten
  am Ende (auch mit dem `record`-Paket). Jetzt 90 ms Nachlauf vor dem Kill.
- **Alter Hotkey (nc):** die Shellversion schickte bei einem Fehler von `nc` den Befehl
  ein zweites Mal (Start + sofort Stopp). Der C-Client schickt nie doppelt.

### KDE Plasma (bis 2026-12-05, Stand 2026-12-03)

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
