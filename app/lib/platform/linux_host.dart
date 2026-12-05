import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../api.dart';
import '../db.dart';
import '../pipeline.dart';
import '../recorder.dart';

/// Linux side: a Unix socket for the global keybind, and paste into the
/// focused window.
///
/// The window manager binds a key to `plauder toggle`. That second process
/// only writes "toggle" to the socket of the running app and exits.
enum OverlayStatus { hidden, recording, busy, saved, copied, sentLate, error }

/// One line in the journal (`journalctl --user -u plauder`). Never the
/// dictated text itself, only lengths and exit codes.
void plog(String m) => stderr.writeln(
  '[plauder ${DateTime.now().toIso8601String().substring(11, 23)}] $m',
);

class LinuxHost {
  /// What the overlay pill shows.
  static final ValueNotifier<OverlayStatus> status = ValueNotifier(
    OverlayStatus.hidden,
  );
  static String? lastError;

  /// Test hook: `start-at X Y` on the socket acts as if the mouse were there.
  static (int, int)? cursorOverride;

  static void _fail(Object e) {
    lastError = '$e'.replaceFirst('Bad state: ', '');
    status.value = OverlayStatus.error;
  }

  static Future<void> startRecording() async {
    // A key press means "I am here": send what is still waiting.
    Pipeline.instance.kick(resetBackoff: true);
    try {
      await Dictation.instance.start();
      status.value = OverlayStatus.recording;
      plog('recording');
    } catch (e) {
      plog('start failed: $e');
      _fail(e);
    }
  }

  static String socketPath() {
    final run = Platform.environment['XDG_RUNTIME_DIR'] ?? '/tmp';
    return p.join(run, 'plauder.sock');
  }

  /// Sends [cmd] to a running instance. Returns false when none runs.
  static Future<bool> send(String cmd) async {
    try {
      final s = await Socket.connect(
        InternetAddress(socketPath(), type: InternetAddressType.unix),
        0,
        timeout: const Duration(milliseconds: 500),
      );
      s.write('$cmd\n');
      await s.flush();
      await s.close();
      return true;
    } catch (_) {
      return false;
    }
  }

  ServerSocket? _server;

  Future<void> listen() async {
    final path = socketPath();
    final f = File(path);
    if (await f.exists()) {
      // A stale socket from a crash, or another instance.
      if (await send('ping')) return;
      await f.delete();
    }
    _server = await ServerSocket.bind(
      InternetAddress(path, type: InternetAddressType.unix),
      0,
    );
    _server!.listen((client) {
      // One command per connection. Close right after the first line, else
      // a client that waits for EOF (nc) hangs, and the keybind with it.
      client
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .take(1)
          .listen((line) {
            client.destroy();
            _handle(line.trim());
          }, onError: (_) => client.destroy());
    });
  }

  Future<void> _handle(String cmd) async {
    plog('cmd $cmd, state ${Dictation.instance.state.name}');
    final d = Dictation.instance;
    switch (cmd) {
      case 'toggle':
        if (d.state == DictationState.recording) {
          await stopAndPaste();
        } else if (d.state == DictationState.idle) {
          await startRecording();
        }
      case 'start':
        if (d.state == DictationState.idle) await startRecording();
      case 'stop':
        await stopAndPaste();
      case final c when c.startsWith('start-at '):
        final p = c.split(' ');
        if (p.length == 3 && d.state == DictationState.idle) {
          cursorOverride = (int.parse(p[1]), int.parse(p[2]));
          await startRecording();
        }
      case 'kick':
        Pipeline.instance.kick(resetBackoff: true);
      case 'cancel':
        await d.cancel();
        status.value = OverlayStatus.hidden;
    }
  }

  /// Rows a key press is waiting for right now (pasted live).
  static final Set<int> _live = {};
  static final Set<int> _announced = {};

  /// A dictation that was saved offline and finished later: put it on the
  /// clipboard and say so. Never typed into a window (the cursor moved on).
  static void watchLateResults() {
    Pipeline.instance.changes.listen((id) async {
      if (_live.contains(id) || _announced.contains(id)) return;
      final r = await Pipeline.instance.db.get(id);
      if (r == null || r.status != RecStatus.done || r.attempts == 0) return;
      if (DateTime.now().difference(r.createdAt) > const Duration(hours: 12)) {
        return;
      }
      _announced.add(id);
      plog('row $id finished late, ${r.text.length} chars, copied');
      await copy(r.text);
      if (Dictation.instance.state != DictationState.recording) {
        status.value = OverlayStatus.sentLate;
      }
    });
  }

  static Future<void> stopAndPaste() async {
    final d = Dictation.instance;
    int? liveId;
    try {
      final id = await d.stop();
      liveId = id;
      if (id != null) _live.add(id);
      if (id == null) {
        status.value = OverlayStatus.hidden;
        return;
      }
      // The mic is free again: the next key press may start a new
      // dictation at once, while this one is still being written.
      d.done();
      status.value = OverlayStatus.busy;
      final row = await Pipeline.instance.db.get(id);
      final f = File(row?.audioPath ?? '');
      plog(
        'stopped, row $id, ${row?.audioDurationMs} ms, '
        '${await f.exists() ? await f.length() : -1} bytes',
      );
      final r = await Pipeline.instance.waitDoneOrBlocked(id);
      plog(
        'row $id: ${r == null ? 'not done in time' : 'done, ${r.text.length} chars'}'
        ' blocked=${Pipeline.instance.blocked.value?.name}',
      );
      final blocked = Pipeline.instance.blocked.value;
      if (r == null && blocked != null) {
        _fail(
          blocked == ApiFailure.payment
              ? 'No credits, dictation saved'
              : 'Please sign in: plauder ui',
        );
        return;
      }
      if (r == null) {
        // Too slow or offline: it is safe in the queue, never pasted late.
        status.value = OverlayStatus.saved;
        return;
      }
      // A new recording started meanwhile: keep its pill.
      if (d.state != DictationState.recording) {
        status.value = OverlayStatus.hidden;
      }
      if (r.text.isNotEmpty) await paste(r.text);
    } catch (e) {
      plog('stop failed: $e');
      d.done();
      _fail(e);
    } finally {
      // Not pasted live (offline/slow): a later finish is announced instead.
      if (liveId != null) {
        final r = await Pipeline.instance.db.get(liveId);
        if (r?.status == RecStatus.done) _announced.add(liveId);
        _live.remove(liveId);
      }
    }
  }

  /// Without an explicit type, wl-copy guesses one and offered a broken MIME
  /// type here (KWin, wl-clipboard 2.2.1): wl-paste could read it, but no app
  /// found a text type, so Ctrl+V pasted nothing (2026-12-03).
  static const _wlType = ['--type', 'text/plain;charset=utf-8'];

  static bool get _wayland =>
      (Platform.environment['XDG_SESSION_TYPE'] ?? '') == 'wayland';

  static const _terminals = {
    'Alacritty',
    'kitty',
    'foot',
    'com.mitchellh.ghostty',
    'org.wezfurlong.wezterm',
    'org.gnome.Ptyxis',
    'org.kde.konsole',
  };

  /// KDE Plasma (KWin): kdotool can read the active window and the mouse
  /// and move windows. Everywhere else (dwl, sway, Hyprland, niri, GNOME)
  /// no client can do that, so the code below must not depend on it.
  static bool get _kde =>
      (Platform.environment['XDG_CURRENT_DESKTOP'] ?? '')
          .toUpperCase()
          .split(':')
          .contains('KDE');

  /// Clipboard, then the paste key.
  ///
  /// KDE: the active window class comes from kdotool. Terminals take
  /// Ctrl+Shift+V, the rest Ctrl+V (as plasma-setup's
  /// sprecho-paste-bridge-kde).
  ///
  /// Every other Wayland desktop: a client cannot see which window has the
  /// focus. So the text goes into the clipboard AND the primary selection,
  /// and the key is Shift+Insert. GTK, Qt, Chromium/Electron and Firefox
  /// paste the clipboard on Shift+Insert; Alacritty, foot, kitty and Ghostty
  /// paste the primary selection. Both hold the same text, so one key works
  /// in all of them. Same idea as the X11 path.
  ///
  /// Keys: ydotool (uinput, needs ydotoold, works on every compositor),
  /// else wtype (virtual-keyboard protocol: wlroots compositors).
  /// X11: xclip + xdotool Shift+Insert.
  static Future<void> paste(String text) async {
    if (!_wayland) {
      await _pipe('xclip', ['-selection', 'clipboard', '-i'], text);
      await _pipe('xclip', ['-selection', 'primary', '-i'], text);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await _run('xdotool', ['key', '--delay', '50', 'shift+Insert']);
      return;
    }
    await _pipe('wl-copy', _wlType, text);
    if (!_kde) await _pipe('wl-copy', ['--primary', ..._wlType], text);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    plog('clipboard set (${text.length} chars)');
    if (!_kde) {
      plog('keys shift+insert');
      await _keys('shift+insert', ['-M', 'shift', '-k', 'Insert', '-m', 'shift']);
      return;
    }
    var keys = 'ctrl+v';
    final cls = await _run(_kdotool(), [
      'getactivewindow',
      'getwindowclassname',
    ]);
    if (cls != null && _terminals.contains(cls.trim())) keys = 'ctrl+shift+v';
    plog('active window ${cls?.trim()}, keys $keys');
    if (cls?.trim() == 'dev.chuk.plauder') {
      // Our own window has no text field: Ctrl+V would go nowhere.
      status.value = OverlayStatus.copied;
      return;
    }
    await _keys(
      keys,
      keys == 'ctrl+v'
          ? ['-M', 'ctrl', '-k', 'v', '-m', 'ctrl']
          : ['-M', 'ctrl', '-M', 'shift', '-k', 'v', '-m', 'shift', '-m', 'ctrl'],
    );
  }

  /// One key combination: ydotool, else wtype with [wtypeArgs].
  static Future<void> _keys(String ydo, List<String> wtypeArgs) async {
    if (await _run('ydotool', ['key', '--delay', '30', ydo]) != null) return;
    // No ydotool(d): wlroots compositors have the protocol for wtype.
    await _run('wtype', wtypeArgs);
  }

  /// Global pointer position from KWin, or null.
  static Future<(int, int)?> cursorPosition() async {
    final o = cursorOverride;
    if (o != null) {
      cursorOverride = null;
      return o;
    }
    // Elsewhere the layer-shell pill sits on the focused monitor by itself.
    if (!_kde) return null;
    final out = await _run(_kdotool(), ['getmouselocation']);
    final m = RegExp(r'x:(-?\d+) y:(-?\d+)').firstMatch(out ?? '');
    if (m == null) return null;
    return (int.parse(m.group(1)!), int.parse(m.group(2)!));
  }

  static (int, int)? _pillAt;

  /// Moves the overlay window (title `plauder-pill`) through KWin. Only when
  /// the target changed: one KWin script run costs ~100 ms.
  static Future<void> movePill(int x, int y) async {
    if (!_wayland || !_kde || _pillAt == (x, y)) return;
    final id = (await _run(_kdotool(), [
      'search',
      '--name',
      r'^plauder-pill$',
    ]))?.trim().split('\n').first;
    if (id == null || id.isEmpty) return;
    if (await _run(_kdotool(), ['windowmove', id, '$x', '$y']) != null) {
      _pillAt = (x, y);
      plog('pill moved to $x,$y');
    }
  }

  static String _kdotool() {
    final local = '${Platform.environment['HOME']}/.cargo/bin/kdotool';
    return File(local).existsSync() ? local : 'kdotool';
  }

  /// Runs a tool; null when it is missing or fails.
  static Future<String?> _run(String cmd, List<String> args) async {
    try {
      final r = await Process.run(cmd, args);
      if (r.exitCode != 0) {
        plog('$cmd ${args.first} exit ${r.exitCode}: ${'${r.stderr}'.trim()}');
      }
      return r.exitCode == 0 ? '${r.stdout}' : null;
    } on ProcessException catch (e) {
      plog('$cmd missing: ${e.message}');
      return null;
    }
  }

  static Future<void> copy(String text) async {
    if (_wayland) {
      await _pipe('wl-copy', _wlType, text);
    } else {
      await _pipe('xclip', ['-selection', 'clipboard', '-i'], text);
    }
  }

  static Future<void> _pipe(String cmd, List<String> args, String input) async {
    try {
      final proc = await Process.start(cmd, args);
      proc.stdin.write(input);
      await proc.stdin.close();
      // xclip forks and keeps serving the selection; do not wait on it.
      unawaited(proc.exitCode);
    } on ProcessException catch (e) {
      // Tool missing; the UI still has the text.
      plog('$cmd missing: ${e.message}');
    }
  }
}
