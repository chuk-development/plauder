import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'config.dart';
import 'db.dart';
import 'settings.dart';
import 'text_rules.dart';

/// Offline-first dictation queue.
///
/// The audio file and its row exist BEFORE any network call. A dead network,
/// a timeout or an expired token never loses a dictation and never logs the
/// user out: the row waits and the queue tries again with backoff, on every
/// network change and on app start.
class Pipeline {
  Pipeline._(this.db, this.api);
  final LocalDb db;
  final ChukApi api;

  static Pipeline? _i;
  static Pipeline get instance => _i!;

  /// [worker] false: this process never sends anything (Linux `plauder ui`;
  /// the service does it). [kick] then calls [onKick] instead.
  static Pipeline start(LocalDb db, {ChukApi? api, bool worker = true}) {
    if (_i != null) return _i!;
    final p = _i = Pipeline._(db, api ?? ChukApi())..worker = worker;
    p.kick();
    return p;
  }

  bool worker = true;
  void Function()? onKick;

  /// A second, non-singleton instance for tests.
  @visibleForTesting
  factory Pipeline.forTest(LocalDb db, ChukApi api) => Pipeline._(db, api);

  @visibleForTesting
  Future<void> runForTest() => _run();

  final _changes = StreamController<int>.broadcast();
  bool _running = false;
  bool _again = false;
  Timer? _timer;

  /// Why the queue is stuck, for the UI ("Anmeldung nötig", "kein Guthaben").
  final ValueNotifier<ApiFailure?> blocked = ValueNotifier(null);

  /// Fires the id of every row that changed.
  Stream<int> get changes => _changes.stream;

  Future<void> dispose() async {
    _timer?.cancel();
  }

  /// Stores a finished recording and starts processing it.
  Future<int> enqueue(String audioPath, int durationMs) async {
    final id = await db.insertQueued(audioPath, durationMs);
    _changes.add(id);
    kick();
    return id;
  }

  /// Waits until row [id] is done (or [timeout] passes). Returns the row
  /// when it finished in time, else null: the caller must not paste then.
  Future<Recording?> waitDone(
    int id, {
    Duration timeout = liveDeliveryWindow,
  }) async {
    final done = Completer<Recording?>();
    late StreamSubscription<int> sub;
    Future<void> check() async {
      final r = await db.get(id);
      if (r != null &&
          (r.status == RecStatus.done || r.status == RecStatus.failed) &&
          !done.isCompleted) {
        done.complete(r.status == RecStatus.done ? r : null);
      }
    }

    sub = changes.where((c) => c == id).listen((_) => check());
    // Another process (Linux: `plauder ui`) may finish the row; its change
    // events never reach this one. So also look into the database.
    final poll = Timer.periodic(
      const Duration(milliseconds: 300),
      (_) => check(),
    );
    done.future.whenComplete(poll.cancel);
    await check();
    final timer = Timer(timeout, () {
      if (!done.isCompleted) done.complete(null);
    });
    final r = await done.future;
    timer.cancel();
    await sub.cancel();
    return r;
  }

  /// Like [waitDone], but returns null as soon as a try of this row ends
  /// with the queue blocked (no login, no credits): no point waiting for
  /// what cannot happen. The row stays queued.
  Future<Recording?> waitDoneOrBlocked(int id) {
    final c = Completer<Recording?>();
    final sub = changes.where((x) => x == id).listen((_) async {
      final r = await db.get(id);
      if (r != null && r.pending && r.attempts > 0 && blocked.value != null) {
        if (!c.isCompleted) c.complete(null);
      }
    });
    waitDone(id).then((r) {
      if (!c.isCompleted) c.complete(r);
    });
    return c.future.whenComplete(sub.cancel);
  }

  /// Runs a finished row again from its kept audio, with [model].
  /// The old texts go; a user correction stays.
  Future<void> retranscribe(int id, String model) async {
    await db.update(id, {
      'status': RecStatus.queued.name,
      'whisper_output': null,
      'whisper_model': model,
      'llm_output': null,
      'attempts': 0,
      'last_error': null,
    });
    _changes.add(id);
    await retry(id);
  }

  Future<void> retry(int id) async {
    await db.retryNow(id);
    blocked.value = null;
    kick();
  }

  /// Runs the queue. Safe to call often; only one run at a time.
  void kick({bool resetBackoff = false}) {
    if (!worker) {
      onKick?.call();
      return;
    }
    if (resetBackoff) {
      blocked.value = null;
      db.db
          .update('recordings', {
            'next_try_at': 0,
          }, where: "status IN ('queued','transcribed')")
          .then((_) => kick());
      return;
    }
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    _run().whenComplete(() {
      _running = false;
      if (_again) {
        _again = false;
        kick();
      }
    });
  }

  Future<void> _run() async {
    final s = Settings.instance;
    await s.reload();
    for (final r in await db.due()) {
      if (!await db.lease(r.id, const Duration(minutes: 3))) continue;
      try {
        await _process(r, s);
      } on ApiException catch (e) {
        await _backoff(r, e);
        if (e.failure == ApiFailure.auth || e.failure == ApiFailure.payment) {
          blocked.value = e.failure;
          break; // all other rows would fail the same way
        }
      } catch (e) {
        await _backoff(r, ApiException(ApiFailure.retry, '$e'));
      } finally {
        await db.release(r.id);
        _changes.add(r.id);
      }
    }
    _schedule();
  }

  Future<void> _backoff(Recording r, ApiException e) async {
    if (e.failure == ApiFailure.fatal) {
      await db.update(r.id, {
        'status': RecStatus.failed.name,
        'last_error': e.message,
        'attempts': r.attempts + 1,
      });
      return;
    }
    // Short steps: a clip is a few KB, and the network often comes back
    // within seconds. Network changes (Android) also kick the queue.
    // A clip is a few KB: try again soon. The network is usually back within
    // seconds, and every key press kicks the queue as well.
    const steps = [2, 5, 10, 15];
    final wait = steps[r.attempts.clamp(0, steps.length - 1)];
    await db.update(r.id, {
      'attempts': r.attempts + 1,
      'last_error': e.message,
      'next_try_at': DateTime.now().millisecondsSinceEpoch + wait * 1000,
    });
  }

  void _schedule() async {
    _timer?.cancel();
    final t = await db.nextRetryAt();
    if (t == null) return;
    final ms = t - DateTime.now().millisecondsSinceEpoch;
    _timer = Timer(Duration(milliseconds: ms.clamp(1000, 15000)), kick);
  }

  Future<void> _process(Recording r, Settings s) async {
    final corrections = await db.corrections();
    final vocab = mergeVocabulary(s.vocabulary, corrections);

    var raw = r.whisperOutput;
    if (r.status == RecStatus.queued || raw == null) {
      final file = File(r.audioPath ?? '');
      if (!await file.exists()) {
        throw ApiException(ApiFailure.fatal, 'Audio file is missing');
      }
      final model = r.whisperModel ?? s.whisperModel;
      final sw = Stopwatch()..start();
      raw = stripCreditHallucination(
        await api.transcribe(
          audio: file,
          model: model,
          // No prompt. Any prompt (also a neutral one) made Groq's Whisper
          // drop whole sentences after a pause, deterministic at
          // temperature 0 (row 770: last 12 s gone). Without a prompt 0 of
          // 30 long takes lost text. Punctuation and the vocabulary are the
          // LLM stage's job.
          language: whisperLanguage(s.language),
        ),
      );
      await db.update(r.id, {
        'status': RecStatus.transcribed.name,
        'whisper_output': raw,
        'whisper_model': model,
        'whisper_ms': sw.elapsedMilliseconds,
        'last_error': null,
      });
      _changes.add(r.id);
    }

    String? clean;
    int? llmMs;
    if (s.cleanupEnabled && raw.trim().isNotEmpty) {
      final sw = Stopwatch()..start();
      try {
        final res = await api.cleanup(
          text: raw,
          systemPrompt:
              s.systemPrompt +
              vocabularyContext(vocab) +
              correctionsContext(corrections),
          model: s.cleanupModel,
        );
        clean = acceptCleanup(raw, res.content, res.finishReason);
      } on ApiException catch (e) {
        // A cleanup that can never work must not hold the raw text back.
        if (e.failure != ApiFailure.fatal) rethrow;
      }
      llmMs = sw.elapsedMilliseconds;
    }

    await db.update(r.id, {
      'status': RecStatus.done.name,
      'llm_output': clean,
      'llm_ms': llmMs,
      'last_error': null,
    });
    blocked.value = null;
    if (!s.keepAudio && r.audioPath != null) {
      final f = File(r.audioPath!);
      if (await f.exists()) await f.delete();
      await db.update(r.id, {'audio_path': null});
    } else if (s.keepAudio) {
      await db.pruneAudio();
    }
  }
}
