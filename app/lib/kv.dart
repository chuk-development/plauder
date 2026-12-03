import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'db.dart';

/// Tiny key-value file (`prefs.json` next to the database).
///
/// Replaces shared_preferences, which pulled in jni and Android DataStore.
/// Both Android engines (app and service) read the same file; [reload]
/// picks up what the other one wrote.
class Kv {
  Kv._(this._file);
  final File _file;
  Map<String, Object?> _data = {};

  static Kv? _i;
  static Kv get instance => _i!;

  static Future<Kv> load() async {
    if (_i != null) return _i!;
    final kv = _i = Kv._(File(p.join(await LocalDb.dataDir(), 'prefs.json')));
    await kv.reload();
    return kv;
  }

  /// Forget the instance (tests).
  static void reset() => _i = null;

  Future<void> reload() async {
    try {
      if (await _file.exists()) {
        _data = (jsonDecode(await _file.readAsString()) as Map)
            .cast<String, Object?>();
      }
    } on FormatException {
      // A torn write from a crash; keep what is in memory.
    }
  }

  String? getString(String k) => _data[k] as String?;
  bool? getBool(String k) => _data[k] as bool?;

  Future<void> _writing = Future.value();
  int _seq = 0;

  /// Writes are serialized: the settings page sets several keys at once,
  /// and parallel writes to one temp file left a corrupt prefs.json
  /// (2026-12-03). The temp name is unique per process and write, so the
  /// other engine (Android service) never shares it either.
  Future<void> set(String k, Object? v) {
    final next = _writing.then((_) => _set(k, v));
    _writing = next.catchError((_) {});
    return next;
  }

  Future<void> _set(String k, Object? v) async {
    // The other engine may have written since; merge onto its state.
    await reload();
    if (v == null) {
      _data.remove(k);
    } else {
      _data[k] = v;
    }
    // Write to a temp file and rename: never a half-written prefs file.
    final tmp = File('${_file.path}.$pid.${_seq++}.tmp');
    await tmp.writeAsString(jsonEncode(_data), flush: true);
    await tmp.rename(_file.path);
  }

  Future<void> remove(String k) => set(k, null);
}
