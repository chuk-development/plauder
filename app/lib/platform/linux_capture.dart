import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'linux_desktop.dart';

/// Microphone capture on Linux: parecord (PulseAudio or PipeWire-Pulse)
/// gives raw PCM, Dart measures the level, ffmpeg encodes it to the file.
///
/// Replaces the `record` package on Linux. That one asked `pactl` for the
/// list of sources before it started parecord, and ran `pactl subscribe`
/// for every take; this starts parecord at once (the capture stream exists
/// ~25 ms after the key press). ffmpeg starts in parallel; PCM that comes
/// before it is ready waits in the pipe.
class LinuxCapture {
  Process? _parecord;
  Process? _ffmpeg;
  Future<void>? _pipeDone;
  StreamController<Uint8List>? _pcm;
  final _level = StreamController<double>.broadcast();
  final _sw = Stopwatch();
  int? _firstAudioMs;

  /// Loudness of each chunk in dBFS (-160 = silence), about every 50 ms.
  Stream<double> get levels => _level.stream;

  /// When the first PCM arrived after [start] was called, for the log.
  int? get firstAudioMs => _firstAudioMs;

  bool get active => _parecord != null;

  Future<void> start(
    String path, {
    required bool opus,
    int sampleRate = 16000,
    int bitRate = 24000,
  }) async {
    if (active) return;
    _sw
      ..reset()
      ..start();
    _firstAudioMs = null;
    final pcm = _pcm = StreamController<Uint8List>();
    // Both at once: parecord is the one that counts for the first word.
    final started = await Future.wait([
      Process.start('parecord', [
        '--raw',
        '--format=s16le',
        '--rate=$sampleRate',
        '--channels=1',
        '--latency-msec=50',
        '--client-name=Plauder',
        '--stream-name=Dictation',
      ]),
      Process.start('ffmpeg', [
        '-loglevel', 'error', '-nostats', //
        '-f', 's16le', '-ar', '$sampleRate', '-ac', '1', '-i', '-',
        if (opus) ...[
          '-c:a',
          'libopus',
          '-b:a',
          '${bitRate ~/ 1000}k',
        ] else ...[
          '-c:a',
          'flac',
        ],
        '-y', path,
      ]),
    ]);
    final rec = _parecord = started[0];
    final enc = _ffmpeg = started[1];
    enc.stdout.drain<void>().ignore();
    final encErr = StringBuffer();
    enc.stderr.listen((b) => encErr.write(String.fromCharCodes(b)));
    rec.stderr.listen(
      (b) => plog('parecord: ${String.fromCharCodes(b).trim()}'),
    );
    rec.stdout.listen((data) {
      final chunk = data is Uint8List ? data : Uint8List.fromList(data);
      _firstAudioMs ??= _sw.elapsedMilliseconds;
      if (!pcm.isClosed) pcm.add(chunk);
      _level.add(_dbfs(chunk));
    }, onDone: () => pcm.isClosed ? null : pcm.close());
    _pipeDone = enc.stdin.addStream(pcm.stream).then((_) => enc.stdin.close());
    unawaited(
      enc.exitCode.then((code) {
        if (code != 0) plog('ffmpeg exit $code: ${encErr.toString().trim()}');
      }),
    );
  }

  /// Ends the take; the file is complete when this returns.
  Future<void> stop() async {
    final rec = _parecord, enc = _ffmpeg;
    _parecord = null;
    _ffmpeg = null;
    if (rec == null) return;
    // parecord drops what is still in its buffers on SIGTERM: the last
    // ~120 ms of the take were missing (also with the record package), often
    // the end of the last word. Keep listening a moment before the kill.
    await Future<void>.delayed(const Duration(milliseconds: 90));
    rec.kill();
    // parecord's stdout ends -> PCM stream closes -> ffmpeg gets EOF.
    await rec.exitCode.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        rec.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    final pcm = _pcm;
    _pcm = null;
    if (pcm != null && !pcm.isClosed) await pcm.close();
    try {
      await _pipeDone;
    } catch (_) {
      // ffmpeg may have ended early (broken pipe).
    }
    if (enc != null) {
      await enc.exitCode.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          enc.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
    }
  }

  static double _dbfs(Uint8List b) {
    var peak = 0;
    final d = ByteData.sublistView(b);
    for (var i = 0; i + 1 < b.length; i += 2) {
      final v = d.getInt16(i, Endian.little).abs();
      if (v > peak) peak = v;
    }
    return peak == 0 ? -160.0 : 20 * math.log(peak / 32767.0) / math.ln10;
  }
}
