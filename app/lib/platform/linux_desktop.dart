import 'dart:async';
import 'dart:io';

/// One line in the journal (`journalctl --user -u plauder`). Never the
/// dictated text itself, only lengths, exit codes and times.
void plog(String m) => stderr.writeln(
  '[plauder ${DateTime.now().toIso8601String().substring(11, 23)}] $m',
);

/// Which desktop runs. It decides how the pill is placed and how text is
/// pasted. Read once from the environment of the service.
enum Desktop {
  /// KDE Plasma (KWin): no virtual-keyboard protocol, so ydotool; the pill
  /// is a plain window that kdotool moves (KWin rules keep it on top).
  kwin,

  /// wlroots compositors (dwl, sway, Hyprland, river, labwc, ...): layer
  /// shell for the pill, Shift+Insert through ydotoold (wtype without it).
  wlroots,

  /// Any other Wayland desktop (GNOME, COSMIC, ...): ydotool if it runs.
  wayland,

  /// X11: xclip + xdotool.
  x11,
}

class LinuxDesktop {
  static final Desktop current = _detect();

  static Desktop _detect() {
    final env = Platform.environment;
    final forced = env['PLAUDER_DESKTOP'];
    if (forced != null) {
      for (final d in Desktop.values) {
        if (d.name == forced) return d;
      }
    }
    if ((env['WAYLAND_DISPLAY'] ?? '').isEmpty) return Desktop.x11;
    final desk = (env['XDG_CURRENT_DESKTOP'] ?? '').toLowerCase();
    if (desk.contains('kde')) return Desktop.kwin;
    const wlroots = [
      'wlroots',
      'dwl',
      'sway',
      'hyprland',
      'river',
      'labwc',
      'wayfire',
      'niri',
    ];
    if (wlroots.any(desk.contains)) return Desktop.wlroots;
    return Desktop.wayland;
  }
}

/// Runs a tool and returns its stdout, or null when it is missing or fails.
Future<String?> runTool(String cmd, List<String> args) async {
  try {
    final r = await Process.run(cmd, args);
    if (r.exitCode != 0) {
      plog(
        '$cmd ${args.join(' ')}: exit ${r.exitCode} ${'${r.stderr}'.trim()}',
      );
      return null;
    }
    return '${r.stdout}';
  } on ProcessException catch (e) {
    plog('$cmd missing: ${e.message}');
    return null;
  }
}

/// Writes [input] to a tool's stdin. [wait]: until the tool's own process
/// ends (wl-copy forks a child that serves the selection; its parent exits
/// once the selection is set, ~2 ms). xclip forks and the parent stays, so
/// it is not waited for.
Future<bool> pipeTool(
  String cmd,
  List<String> args,
  String input, {
  bool wait = true,
}) async {
  try {
    final proc = await Process.start(cmd, args);
    // Nobody reads the output; the serving child keeps the pipes open.
    proc.stdout.drain<void>().ignore();
    proc.stderr.drain<void>().ignore();
    proc.stdin.write(input);
    await proc.stdin.close();
    if (!wait) {
      unawaited(proc.exitCode);
      return true;
    }
    final code = await proc.exitCode.timeout(
      const Duration(seconds: 2),
      onTimeout: () => -1,
    );
    if (code != 0) plog('$cmd: exit $code');
    return code == 0;
  } on ProcessException catch (e) {
    plog('$cmd missing: ${e.message}');
    return false;
  }
}

/// Puts text on the clipboard and presses the paste key in the focused
/// window.
class Paster {
  /// Without an explicit type, wl-copy guessed one and offered a broken MIME
  /// type under KWin (wl-clipboard 2.2.1): wl-paste could read it, but no
  /// app found a text type, so Ctrl+V pasted nothing (2026-12-03).
  static const _wlType = ['--type', 'text/plain;charset=utf-8'];

  static const _terminals = {
    'Alacritty',
    'kitty',
    'foot',
    'com.mitchellh.ghostty',
    'org.wezfurlong.wezterm',
    'org.gnome.Ptyxis',
    'org.kde.konsole',
  };

  /// Clipboard only (a late result: the cursor is somewhere else by now).
  static Future<void> copy(String text) async {
    if (LinuxDesktop.current == Desktop.x11) {
      await pipeTool(
        'xclip',
        ['-selection', 'clipboard', '-i'],
        text,
        wait: false,
      );
    } else {
      await pipeTool('wl-copy', _wlType, text);
    }
  }

  /// Returns false when the text is only on the clipboard (no key sent).
  static Future<bool> paste(String text) async {
    switch (LinuxDesktop.current) {
      case Desktop.x11:
        await Future.wait([
          pipeTool(
            'xclip',
            ['-selection', 'clipboard', '-i'],
            text,
            wait: false,
          ),
          pipeTool('xclip', ['-selection', 'primary', '-i'], text, wait: false),
        ]);
        // xclip's parent does not tell when the selection is owned.
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return await runTool('xdotool', [
              'key',
              '--delay',
              '20',
              'shift+Insert',
            ]) !=
            null;
      case Desktop.kwin:
        return _pasteKwin(text);
      case Desktop.wlroots:
      case Desktop.wayland:
        return _pasteShiftInsert(text);
    }
  }

  /// Shift+Insert with the text in both the clipboard and the primary
  /// selection. One key for every app, no need to know the focused window
  /// (wlroots has no protocol that tells it): GTK, Qt, Chromium/Electron,
  /// Firefox and Flutter paste the clipboard; terminals (foot, Alacritty,
  /// kitty, ghostty) paste the primary selection, which holds the same text.
  static Future<bool> _pasteShiftInsert(String text) async {
    final ok = await Future.wait([
      pipeTool('wl-copy', _wlType, text),
      pipeTool('wl-copy', ['--primary', ..._wlType], text),
    ]);
    if (!ok[0]) return false;
    // ydotoold first: its uinput device is a real keyboard for the
    // compositor (same keymap as the user's keyboard). wtype uploads its own
    // keymap, and GTK3 then misses every shortcut: Ctrl+V and Shift+Insert
    // pasted nothing into a GtkEntry under dwl (typed letters did arrive,
    // tested 2026-12-05). wtype stays the fallback without the daemon.
    if (ydotoold &&
        await runTool('ydotool', ['key', '--delay', '0', 'shift+insert']) !=
            null) {
      return true;
    }
    if (LinuxDesktop.current == Desktop.wlroots &&
        await runTool('wtype', [
              '-M', 'shift', '-P', 'Insert', '-s', '12', '-p', 'Insert', //
              '-m', 'shift',
            ]) !=
            null) {
      return true;
    }
    return false;
  }

  /// ydotoold runs (ydotool 0.1.8 socket). Without it, ydotool makes a new
  /// uinput device per call, and the compositor may miss the first key.
  static bool get ydotoold {
    final own = Platform.environment['YDOTOOL_SOCKET'];
    return File(own ?? '/tmp/.ydotool_socket').existsSync();
  }

  /// KDE: Ctrl+V, or Ctrl+Shift+V in terminals (window class from kdotool),
  /// through ydotool (KWin has no virtual-keyboard protocol). Same as
  /// plasma-setup's sprecho-paste-bridge-kde.
  static Future<bool> _pasteKwin(String text) async {
    final results = await Future.wait([
      pipeTool('wl-copy', _wlType, text),
      runTool(kdotool(), ['getactivewindow', 'getwindowclassname']),
    ]);
    final cls = (results[1] as String?)?.trim();
    if (cls == 'dev.chuk.plauder') return false; // our own window: no field
    final keys = _terminals.contains(cls) ? 'ctrl+shift+v' : 'ctrl+v';
    plog('active window $cls, keys $keys');
    return await runTool('ydotool', ['key', '--delay', '30', keys]) != null;
  }

  static String kdotool() {
    final local = '${Platform.environment['HOME']}/.cargo/bin/kdotool';
    return File(local).existsSync() ? local : 'kdotool';
  }
}
