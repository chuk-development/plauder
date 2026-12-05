import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import 'db.dart';
import 'platform/linux_capture.dart';
import 'pipeline.dart';
import 'settings.dart';

enum DictationState { idle, recording, processing }

/// One microphone session: start, stop, hand the file to the queue.
class Dictation {
  Dictation._();
  static final Dictation instance = Dictation._();

  // Linux: own parecord + ffmpeg capture (starts faster, no pactl calls).
  late final _rec = AudioRecorder();
  final LinuxCapture? _linux = Platform.isLinux ? LinuxCapture() : null;
  final _state = StreamController<DictationState>.broadcast();
  DictationState _current = DictationState.idle;
  final _sw = Stopwatch();
  String? _path;

  DictationState get state => _current;
  Stream<DictationState> get states => _state.stream;
  Stream<Amplitude> amplitude() {
    final linux = _linux;
    if (linux != null) {
      return linux.levels.map((db) => Amplitude(current: db, max: db));
    }
    return _rec.onAmplitudeChanged(const Duration(milliseconds: 80));
  }

  /// Linux: ms from start() to the first audio chunk (for the log).
  int? get firstAudioMs => _linux?.firstAudioMs;

  void _set(DictationState s) {
    _current = s;
    _state.add(s);
  }

  Future<bool> hasPermission() async =>
      _linux != null || await _rec.hasPermission();

  Future<void> start() async {
    if (_current == DictationState.recording) return;
    if (!await hasPermission()) {
      throw StateError('No microphone access');
    }
    final dir = await LocalDb.audioDir();
    // Default FLAC: lossless (checked: decoded PCM is bit-identical to the
    // WAV), ~16 KB per second at 16 kHz mono. Whisper hears exactly what the
    // mic heard. Opus (~3 KB/s, lossy) is the opt-in saver for bad networks.
    final opus = Settings.instance.compactAudio;
    _path = p.join(
      dir.path,
      'rec_${DateTime.now().millisecondsSinceEpoch}.${opus ? 'ogg' : 'flac'}',
    );
    final linux = _linux;
    if (linux != null) {
      await linux.start(_path!, opus: opus);
    } else {
      await _rec.start(
        RecordConfig(
          encoder: opus ? AudioEncoder.opus : AudioEncoder.flac,
          sampleRate: 16000,
          numChannels: 1,
          bitRate: 24000,
          autoGain: true,
          noiseSuppress: true,
        ),
        path: _path!,
      );
    }
    _sw
      ..reset()
      ..start();
    _set(DictationState.recording);
  }

  /// Stops and enqueues. Returns the row id, or null for a clip too short
  /// to hold speech.
  Future<int?> stop() async {
    if (_current != DictationState.recording) return null;
    final path = await _stopRecorder();
    _sw.stop();
    final ms = _sw.elapsedMilliseconds;
    if (path == null || ms < 400) {
      if (path != null) await _tryDelete(path);
      _set(DictationState.idle);
      return null;
    }
    _set(DictationState.processing);
    final id = await Pipeline.instance.enqueue(path, ms);
    return id;
  }

  Future<void> cancel() async {
    if (_current != DictationState.recording) return;
    final path = await _stopRecorder();
    if (path != null) await _tryDelete(path);
    _set(DictationState.idle);
  }

  void done() => _set(DictationState.idle);

  Future<String?> _stopRecorder() async {
    final linux = _linux;
    if (linux != null) {
      await linux.stop();
      return _path;
    }
    return await _rec.stop() ?? _path;
  }

  Future<void> _tryDelete(String path) async {
    final f = File(path);
    if (await f.exists()) await f.delete();
  }
}
