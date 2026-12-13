import 'package:flutter/services.dart';

import 'config.dart';
import 'kv.dart';

/// User settings, stored on the device only.
class Settings {
  Settings._(this._p, this._defaultPrompt);
  final Kv _p;
  final String _defaultPrompt;

  static Settings? _i;
  static Settings get instance => _i!;

  static Future<Settings> load() async {
    if (_i != null) return _i!;
    final prompt = await rootBundle.loadString('assets/cleanup_prompt.txt');
    return _i = Settings._(await Kv.load(), prompt);
  }

  /// Another engine (Android service) may have written new values.
  Future<void> reload() => _p.reload();

  /// Stored as 'lang' (auto:de, auto, de, ...). Before 2026-12-03 the key
  /// was 'language' with '' for auto and 'de' as the default.
  String get language {
    final v = _p.getString('lang');
    if (v != null && languageChoices.containsKey(v)) return v;
    final old = _p.getString('language');
    if (old == null || old == 'de') return 'auto:de';
    if (old.isEmpty) return 'auto';
    return languageChoices.containsKey(old) ? old : 'auto:de';
  }

  set language(String v) => _p.set('lang', v);

  String get vocabulary => _p.getString('vocabulary') ?? '';
  set vocabulary(String v) => _p.set('vocabulary', v);

  String get whisperModel {
    final v = _p.getString('whisper_model');
    return transcriptionModels.any((m) => m.id == v) ? v! : defaultWhisperModel;
  }

  set whisperModel(String v) => _p.set('whisper_model', v);

  String get cleanupModel {
    final v = _p.getString('cleanup_model');
    return cleanupModels.any((m) => m.id == v) ? v! : defaultCleanupModel;
  }

  set cleanupModel(String v) => _p.set('cleanup_model', v);

  bool get cleanupEnabled => _p.getBool('cleanup_enabled') ?? true;
  set cleanupEnabled(bool v) => _p.set('cleanup_enabled', v);

  String get defaultPrompt => _defaultPrompt;
  String get systemPrompt {
    final s = _p.getString('system_prompt');
    return (s == null || s.trim().isEmpty) ? _defaultPrompt : s;
  }

  set systemPrompt(String v) => v.trim() == _defaultPrompt.trim()
      ? _p.remove('system_prompt')
      : _p.set('system_prompt', v);

  /// Keep audio of finished dictations ("Transcribe again", model tests).
  /// On by default; only the newest [LocalDb.keptAudio] files stay.
  bool get keepAudio => _p.getBool('keep_audio') ?? true;
  set keepAudio(bool v) => _p.set('keep_audio', v);

  /// Opus instead of FLAC: 5x smaller upload, but lossy.
  bool get compactAudio => _p.getBool('compact_audio') ?? false;
  set compactAudio(bool v) => _p.set('compact_audio', v);
}
