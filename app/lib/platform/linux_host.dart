import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../api.dart';
import '../db.dart';
import '../pipeline.dart';
import '../recorder.dart';
import 'linux_desktop.dart';

export 'linux_desktop.dart' show plog;

/// What the overlay pill shows.
enum OverlayStatus { hidden, recording, busy, saved, copied, sentLate, error }

/// Linux service: the control socket for the hotkey, the dictation flow
/// (record, wait for the text, paste) and the pill state.
///
/// The hotkey runs `plauder-toggle` (a tiny C client, linux/toggle/). It
/// writes one line to the socket and reads one line back:
///
///   toggle | start | stop | cancel | kick | ping | status
///   rec            test: start only when idle, answers "rec N"
///   cancel N       test: cancel only the recording N
///   wav PATH       test: dictate a WAV file instead of the mic, then paste
class LinuxHost {
  static final ValueNotifier<OverlayStatus> status = ValueNotifier(
    OverlayStatus.hidden,
  );
  static String? lastError;

  /// Test hook: `start-at X Y` on the socket acts as if the mouse were there
  /// (KWin only, where the pill follows the mouse).
  static (int, int)? cursorOverride;

  /// Clipboard only (history "Copy").
  static Future<void> copy(String text) => Paster.copy(text);

  static void _fail(Object e) {
    lastError = '$e'.replaceFirst('Bad state: ', '');
    status.value = OverlayStatus.error;
  }

  static String socketPath() {
    final own = Platform.environment['PLAUDER_SOCKET'];
    if (own != null && own.isNotEmpty) return own;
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
      // Wait for the answer, so the command is surely handled.
      await s.first.timeout(
        const Duration(seconds: 2),
        onTimeout: () => Uint8List(0),
      );
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---- socket ------------------------------------------------------------

  ServerSocket? _server;

  Future<void> listen() async {
    final path = socketPath();
    final f = File(path);
    if (await f.exists()) {
      // A stale socket from a crash, or another instance.
      if (await send('ping')) {
        plog('another instance owns $path');
        return;
      }
      await f.delete();
    }
    _server = await ServerSocket.bind(
      InternetAddress(path, type: InternetAddressType.unix),
      0,
    );
    _server!.listen((client) {
      // One command per connection, one line back, then close.
      client
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .take(1)
          .listen((line) async {
            String reply;
            try {
              reply = await _handle(line.trim());
            } catch (e) {
              reply = 'error $e';
            }
            try {
              client.write('$reply\n');
              await client.flush();
            } catch (_) {}
            client.destroy();
          }, onError: (_) => client.destroy());
    });
  }

  /// Key autorepeat fires the hotkey many times (dwl repeats bindings). A
  /// toggle less than this after the previous one is ignored, and each
  /// ignored one moves the stamp: a held key counts as one press.
  static const _debounce = Duration(milliseconds: 700);
  final _sinceToggle = Stopwatch();
  int _recId = 0;

  Future<String> _handle(String cmd) async {
    final d = Dictation.instance;
    if (cmd != 'ping' && cmd != 'status') {
      plog('cmd $cmd, state ${d.state.name}');
    }
    switch (cmd) {
      case 'toggle':
        final bounce =
            _sinceToggle.isRunning && _sinceToggle.elapsed < _debounce;
        _sinceToggle
          ..reset()
          ..start();
        if (bounce) return 'ignored';
        if (d.state == DictationState.recording) {
          unawaited(stopAndPaste());
          return 'stopping';
        }
        if (d.state == DictationState.idle) {
          return await startRecording() ? 'recording' : 'error';
        }
        return d.state.name;
      case 'start':
        if (d.state == DictationState.idle) await startRecording();
        return d.state.name;
      case 'stop':
        unawaited(stopAndPaste());
        return 'stopping';
      case 'cancel':
        await d.cancel();
        status.value = OverlayStatus.hidden;
        return 'ok';
      case 'kick':
        Pipeline.instance.kick(resetBackoff: true);
        return 'ok';
      case 'ping':
        return 'pong';
      case 'status':
        return d.state.name;
      case 'rec':
        if (d.state != DictationState.idle) return 'busy ${d.state.name}';
        if (!await startRecording()) return 'error';
        return 'rec ${++_recId}';
      case final c when c.startsWith('cancel '):
        // Only the test's own recording, never one the user started.
        if (c.substring(7) != '$_recId' ||
            d.state != DictationState.recording) {
          return 'not yours';
        }
        await d.cancel();
        status.value = OverlayStatus.hidden;
        return 'ok';
      case final c when c.startsWith('wav '):
        if (d.state != DictationState.idle) return 'busy ${d.state.name}';
        final id = await _dictateFile(c.substring(4).trim());
        return id == null ? 'error' : 'row $id';
      case final c when c.startsWith('start-at '):
        final p = c.split(' ');
        if (p.length == 3 && d.state == DictationState.idle) {
          cursorOverride = (int.parse(p[1]), int.parse(p[2]));
          await startRecording();
        }
        return d.state.name;
    }
    return 'unknown';
  }

  // ---- dictation flow ----------------------------------------------------

  static Future<bool> startRecording() async {
    final sw = Stopwatch()..start();
    try {
      await Dictation.instance.start();
      // Mic first. Then: a key press means "I am here": send what is still
      // waiting, and get the connection and the login token ready while the
      // user speaks.
      Pipeline.instance.kick(resetBackoff: true);
      unawaited(Pipeline.instance.api.warmUp());
      status.value = OverlayStatus.recording;
      plog('recording (${sw.elapsedMilliseconds} ms)');
      Timer(const Duration(milliseconds: 400), () {
        final ms = Dictation.instance.firstAudioMs;
        if (ms != null) plog('first audio $ms ms after start');
      });
      return true;
    } catch (e) {
      Pipeline.instance.kick(resetBackoff: true);
      plog('start failed: $e');
      _fail(e);
      return false;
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
      await Paster.copy(r.text);
      if (Dictation.instance.state != DictationState.recording) {
        status.value = OverlayStatus.sentLate;
      }
    });
  }

  static Future<void> stopAndPaste() async {
    final d = Dictation.instance;
    final sw = Stopwatch()..start();
    int? id;
    try {
      id = await d.stop();
      if (id == null) {
        status.value = OverlayStatus.hidden;
        return;
      }
      // The mic is free again: the next key press may start a new
      // dictation at once, while this one is still being written.
      d.done();
      await _deliver(id, sw);
    } catch (e) {
      plog('stop failed: $e');
      d.done();
      _fail(e);
    }
  }

  /// Waits for row [id] and pastes it. [sw] runs since the stop.
  static Future<void> _deliver(int id, Stopwatch sw) async {
    _live.add(id);
    final d = Dictation.instance;
    try {
      status.value = OverlayStatus.busy;
      final row = await Pipeline.instance.db.get(id);
      plog(
        'stopped, row $id, ${row?.audioDurationMs} ms audio, '
        'saved after ${sw.elapsedMilliseconds} ms',
      );
      final r = await Pipeline.instance.waitDoneOrBlocked(id);
      final tDone = sw.elapsedMilliseconds;
      final blocked = Pipeline.instance.blocked.value;
      if (r == null && blocked != null) {
        plog('row $id blocked: ${blocked.name}');
        _fail(
          blocked == ApiFailure.payment
              ? 'No credits, dictation saved'
              : 'Please sign in: plauder ui',
        );
        return;
      }
      if (r == null) {
        // Too slow or offline: it is safe in the queue, never pasted late.
        plog('row $id not done in time, stays queued');
        status.value = OverlayStatus.saved;
        return;
      }
      // A new recording started meanwhile: keep its pill.
      if (d.state != DictationState.recording) {
        status.value = OverlayStatus.hidden;
      }
      if (r.text.isEmpty) {
        plog('row $id: empty text after $tDone ms');
        return;
      }
      final keyed = await Paster.paste(r.text);
      if (!keyed && d.state != DictationState.recording) {
        status.value = OverlayStatus.copied;
      }
      plog(
        'row $id: ${r.text.length} chars, text after $tDone ms '
        '(whisper ${r.whisperMs}, llm ${r.llmMs}), '
        '${keyed ? 'pasted' : 'copied'} after ${sw.elapsedMilliseconds} ms',
      );
    } finally {
      // Not pasted live (offline/slow): a later finish is announced instead.
      final r = await Pipeline.instance.db.get(id);
      if (r?.status == RecStatus.done) _announced.add(id);
      _live.remove(id);
    }
  }

  /// Test path: a WAV file as if it had been dictated, then pasted like a
  /// real one. Keeps the user's microphone out of tests.
  static Future<int?> _dictateFile(String path) async {
    final src = File(path);
    if (!await src.exists()) return null;
    final ms = await _wavDurationMs(src);
    final dir = await LocalDb.audioDir();
    final copy = await src.copy(
      p.join(dir.path, 'test_${DateTime.now().millisecondsSinceEpoch}.wav'),
    );
    final sw = Stopwatch()..start();
    final id = await Pipeline.instance.enqueue(copy.path, ms);
    unawaited(_deliver(id, sw));
    return id;
  }

  static Future<int> _wavDurationMs(File f) async {
    final raf = await f.open();
    try {
      final h = await raf.read(44);
      final bd = ByteData.sublistView(h);
      final byteRate = bd.getUint32(28, Endian.little);
      final len = await f.length();
      return byteRate == 0 ? 1000 : ((len - 44) * 1000 ~/ byteRate);
    } finally {
      await raf.close();
    }
  }

  // ---- KWin: the pill follows the mouse ----------------------------------

  /// Global pointer position from KWin, or null (other desktops: the
  /// compositor places the layer-shell pill itself).
  static Future<(int, int)?> cursorPosition() async {
    final o = cursorOverride;
    if (o != null) {
      cursorOverride = null;
      return o;
    }
    if (LinuxDesktop.current != Desktop.kwin) return null;
    final out = await runTool(Paster.kdotool(), ['getmouselocation']);
    final m = RegExp(r'x:(-?\d+) y:(-?\d+)').firstMatch(out ?? '');
    if (m == null) return null;
    return (int.parse(m.group(1)!), int.parse(m.group(2)!));
  }

  static (int, int)? _pillAt;

  /// Moves the overlay window (title `plauder-pill`) through KWin. Only when
  /// the target changed: one KWin script run costs ~100 ms.
  static Future<void> movePill(int x, int y) async {
    if (LinuxDesktop.current != Desktop.kwin || _pillAt == (x, y)) return;
    final id = (await runTool(Paster.kdotool(), [
      'search',
      '--name',
      r'^plauder-pill$',
    ]))?.trim().split('\n').first;
    if (id == null || id.isEmpty) return;
    if (await runTool(Paster.kdotool(), ['windowmove', id, '$x', '$y']) !=
        null) {
      _pillAt = (x, y);
      plog('pill moved to $x,$y');
    }
  }
}
