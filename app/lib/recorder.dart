import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import 'db.dart';
import 'pipeline.dart';
import 'settings.dart';

enum DictationState { idle, recording, processing }

/// One microphone session: start, stop, hand the file to the queue.
class Dictation {
  Dictation._();
  static final Dictation instance = Dictation._();

  final _rec = AudioRecorder();
  final _state = StreamController<DictationState>.broadcast();
  DictationState _current = DictationState.idle;
  final _sw = Stopwatch();
  String? _path;

  DictationState get state => _current;
  Stream<DictationState> get states => _state.stream;
  Stream<Amplitude> amplitude() =>
      _rec.onAmplitudeChanged(const Duration(milliseconds: 80));

  void _set(DictationState s) {
    _current = s;
    _state.add(s);
  }

  Future<bool> hasPermission() => _rec.hasPermission();

  Future<void> start() async {
    if (_current == DictationState.recording) return;
    if (!await _rec.hasPermission()) {
      throw StateError('Kein Mikrofon-Zugriff');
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
    _sw
      ..reset()
      ..start();
    _set(DictationState.recording);
  }

  /// Stops and enqueues. Returns the row id, or null for a clip too short
  /// to hold speech.
  Future<int?> stop() async {
    if (_current != DictationState.recording) return null;
    final path = await _rec.stop() ?? _path;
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
    final path = await _rec.stop() ?? _path;
    if (path != null) await _tryDelete(path);
    _set(DictationState.idle);
  }

  void done() => _set(DictationState.idle);

  Future<void> _tryDelete(String path) async {
    final f = File(path);
    if (await f.exists()) await f.delete();
  }
}
