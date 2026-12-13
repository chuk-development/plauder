import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

/// Status of one dictation in the local queue.
///
/// queued -> transcribed -> done. A row only moves forward. A network error
/// leaves the row where it is, and the queue tries again later. Nothing in
/// this file ever deletes audio of a row that is not `done`.
enum RecStatus { queued, transcribed, done, failed }

class Recording {
  Recording({
    required this.id,
    required this.createdAt,
    required this.status,
    this.audioPath,
    this.audioDurationMs,
    this.whisperOutput,
    this.whisperModel,
    this.llmOutput,
    this.userCorrection,
    this.whisperMs,
    this.llmMs,
    this.attempts = 0,
    this.lastError,
    this.nextTryAt = 0,
  });

  final int id;
  final DateTime createdAt;
  final RecStatus status;
  final String? audioPath;
  final int? audioDurationMs;
  final String? whisperOutput;

  /// Transcription model of this row: set by "Transcribe again" before the
  /// run, and by the pipeline after it. Null = the model in Settings.
  final String? whisperModel;
  final String? llmOutput;
  final String? userCorrection;
  final int? whisperMs;
  final int? llmMs;
  final int attempts;
  final String? lastError;
  final int nextTryAt;

  /// The text the user gets: own correction, else the cleaned text, else
  /// the raw transcript.
  String get text {
    for (final t in [userCorrection, llmOutput, whisperOutput]) {
      if (t != null && t.trim().isNotEmpty) return t;
    }
    return '';
  }

  bool get pending =>
      status == RecStatus.queued || status == RecStatus.transcribed;

  static Recording fromRow(Map<String, Object?> r) => Recording(
    id: r['id'] as int,
    createdAt: DateTime.parse(r['created_at'] as String),
    status: RecStatus.values.byName(r['status'] as String),
    audioPath: r['audio_path'] as String?,
    audioDurationMs: r['audio_duration_ms'] as int?,
    whisperOutput: r['whisper_output'] as String?,
    whisperModel: r['whisper_model'] as String?,
    llmOutput: r['llm_output'] as String?,
    userCorrection: r['user_correction'] as String?,
    whisperMs: r['whisper_ms'] as int?,
    llmMs: r['llm_ms'] as int?,
    attempts: (r['attempts'] as int?) ?? 0,
    lastError: r['last_error'] as String?,
    nextTryAt: (r['next_try_at'] as int?) ?? 0,
  );
}

class Correction {
  Correction(this.id, this.heard, this.meant);
  final int id;
  final String heard;
  final String meant;
}

/// Local SQLite store. All dictations live here and nowhere else.
class LocalDb {
  LocalDb._(this.db);
  final Database db;

  static LocalDb? _instance;
  static LocalDb get instance => _instance!;

  /// Tests point this at a temp dir.
  static String? overrideDir;

  static Future<String> dataDir() async {
    if (overrideDir != null) return overrideDir!;
    if (Platform.isLinux) {
      final xdg = Platform.environment['XDG_DATA_HOME'];
      final base = (xdg != null && xdg.isNotEmpty)
          ? xdg
          : p.join(Platform.environment['HOME'] ?? '.', '.local', 'share');
      final dir = Directory(p.join(base, 'plauder'));
      await dir.create(recursive: true);
      return dir.path;
    }
    // Android: systemTemp is <app data>/cache, so the parent is the
    // private app directory. Saves the path_provider plugin.
    final dir = Directory(p.join(Directory.systemTemp.parent.path, 'files'));
    await dir.create(recursive: true);
    return dir.path;
  }

  static Future<Directory> audioDir() async {
    final dir = Directory(p.join(await dataDir(), 'audio'));
    await dir.create(recursive: true);
    return dir;
  }

  static Future<LocalDb> open() async {
    if (_instance != null) return _instance!;
    final DatabaseFactory factory;
    if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
      ffi.sqfliteFfiInit();
      factory = ffi.databaseFactoryFfi;
    } else {
      factory = databaseFactory;
    }
    final path = p.join(await dataDir(), 'plauder.db');
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
        onUpgrade: (db, from, _) async {
          if (from < 2) {
            await db.execute(
              'ALTER TABLE recordings ADD COLUMN whisper_model TEXT',
            );
          }
        },
        onConfigure: (db) async {
          // Two Flutter engines (app + Android service) can open this file.
          await db.rawQuery('PRAGMA journal_mode=WAL');
          await db.rawQuery('PRAGMA busy_timeout=5000');
        },
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE recordings (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              created_at TEXT NOT NULL,
              status TEXT NOT NULL,
              audio_path TEXT,
              audio_duration_ms INTEGER,
              whisper_output TEXT,
              whisper_model TEXT,
              llm_output TEXT,
              user_correction TEXT,
              whisper_ms INTEGER,
              llm_ms INTEGER,
              attempts INTEGER NOT NULL DEFAULT 0,
              last_error TEXT,
              next_try_at INTEGER NOT NULL DEFAULT 0,
              lease_until INTEGER NOT NULL DEFAULT 0
            )''');
          await db.execute(
            'CREATE INDEX idx_rec_status ON recordings(status, next_try_at)',
          );
          await db.execute('''
            CREATE TABLE corrections (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              whisper_pattern TEXT NOT NULL,
              intended_text TEXT NOT NULL,
              created_at TEXT NOT NULL
            )''');
        },
      ),
    );
    return _instance = LocalDb._(db);
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  Future<int> insertQueued(String audioPath, int durationMs) {
    return db.insert('recordings', {
      'created_at': DateTime.now().toIso8601String(),
      'status': RecStatus.queued.name,
      'audio_path': audioPath,
      'audio_duration_ms': durationMs,
    });
  }

  Future<Recording?> get(int id) async {
    final rows = await db.query('recordings', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Recording.fromRow(rows.first);
  }

  Future<List<Recording>> list({int limit = 300}) async {
    final rows = await db.query('recordings', orderBy: 'id DESC', limit: limit);
    return rows.map(Recording.fromRow).toList();
  }

  /// Rows the queue may work on now, oldest first.
  Future<List<Recording>> due() async {
    final rows = await db.query(
      'recordings',
      where:
          "status IN ('queued','transcribed') AND next_try_at <= ? "
          'AND lease_until <= ?',
      whereArgs: [_now(), _now()],
      orderBy: 'id ASC',
    );
    return rows.map(Recording.fromRow).toList();
  }

  Future<int?> nextRetryAt() async {
    final r = await db.rawQuery(
      "SELECT min(next_try_at) AS t FROM recordings WHERE status IN ('queued','transcribed')",
    );
    return r.first['t'] as int?;
  }

  /// Takes a row for one worker. Returns false when another engine has it.
  Future<bool> lease(int id, Duration d) async {
    final n = await db.rawUpdate(
      'UPDATE recordings SET lease_until = ? WHERE id = ? AND lease_until <= ?',
      [_now() + d.inMilliseconds, id, _now()],
    );
    return n == 1;
  }

  Future<void> release(int id) => db.update(
    'recordings',
    {'lease_until': 0},
    where: 'id = ?',
    whereArgs: [id],
  );

  Future<void> update(int id, Map<String, Object?> values) =>
      db.update('recordings', values, where: 'id = ?', whereArgs: [id]);

  Future<void> retryNow(int id) => db.update(
    'recordings',
    {'next_try_at': 0, 'lease_until': 0},
    where: "id = ? AND status IN ('queued','transcribed')",
    whereArgs: [id],
  );

  /// Audio files kept for "Transcribe again": the newest this many.
  static const keptAudio = 200;

  /// Deletes the audio of finished rows older than the newest [keptAudio].
  /// Rows that still wait for the network keep theirs.
  Future<void> pruneAudio() async {
    final rows = await db.query(
      'recordings',
      columns: ['id', 'audio_path'],
      where: "audio_path IS NOT NULL AND status IN ('done','failed')",
      orderBy: 'id DESC',
      offset: keptAudio,
      limit: 1000,
    );
    for (final r in rows) {
      final f = File(r['audio_path'] as String);
      if (await f.exists()) await f.delete();
      await update(r['id'] as int, {'audio_path': null});
    }
  }

  Future<void> delete(int id) async {
    final r = await get(id);
    await db.delete('recordings', where: 'id = ?', whereArgs: [id]);
    final path = r?.audioPath;
    if (path != null) {
      final f = File(path);
      if (await f.exists()) await f.delete();
    }
  }

  // --- corrections ---------------------------------------------------------

  Future<List<Correction>> corrections() async {
    final rows = await db.query('corrections', orderBy: 'created_at DESC');
    return rows
        .map(
          (r) => Correction(
            r['id'] as int,
            r['whisper_pattern'] as String,
            r['intended_text'] as String,
          ),
        )
        .toList();
  }

  Future<void> addCorrection(String heard, String meant) =>
      db.insert('corrections', {
        'whisper_pattern': heard,
        'intended_text': meant,
        'created_at': DateTime.now().toIso8601String(),
      });

  Future<void> deleteCorrection(int id) =>
      db.delete('corrections', where: 'id = ?', whereArgs: [id]);
}
