import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plauder/api.dart';
import 'package:plauder/db.dart';
import 'package:plauder/pipeline.dart';
import 'package:plauder/settings.dart';

/// Fake server: fails with [failure] until [online] is set.
class FakeApi extends ChukApi {
  ApiFailure failure = ApiFailure.retry;
  bool online = false;
  int transcribeCalls = 0;
  int cleanupCalls = 0;
  final models = <String>[];

  @override
  Future<String> transcribe({
    required File audio,
    required String model,
    String prompt = '',
    String language = '',
  }) async {
    transcribeCalls++;
    models.add(model);
    if (!online) throw ApiException(failure, 'offline');
    return 'das meeting ist um fünf uhr nee um sieben';
  }

  @override
  Future<CleanupResult> cleanup({
    required String text,
    required String systemPrompt,
    required String model,
  }) async {
    cleanupCalls++;
    if (!online) throw ApiException(failure, 'offline');
    return CleanupResult('Das Meeting ist um sieben Uhr.', 'stop');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late FakeApi api;
  late Pipeline pipe;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('plauder_test');
    LocalDb.overrideDir = tmp.path;
    await Settings.load();
    api = FakeApi();
    pipe = Pipeline.start(await LocalDb.open(), api: api);
  });

  tearDownAll(() => tmp.delete(recursive: true));

  Future<String> clip() async {
    final f = File(
      '${(await LocalDb.audioDir()).path}/c${DateTime.now().microsecondsSinceEpoch}.ogg',
    );
    await f.writeAsBytes([1, 2, 3]);
    return f.path;
  }

  Future<void> settle() async {
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test(
    'offline: the dictation stays queued with its audio, then finishes',
    () async {
      api.online = false;
      api.failure = ApiFailure.retry;
      final path = await clip();
      final id = await pipe.enqueue(path, 3000);
      await settle();

      var r = (await LocalDb.instance.get(id))!;
      expect(r.status, RecStatus.queued);
      expect(r.attempts, greaterThan(0));
      expect(
        File(path).existsSync(),
        isTrue,
        reason: 'audio must survive a dead network',
      );
      expect(
        pipe.blocked.value,
        isNull,
        reason: 'network loss is not a logout',
      );

      api.online = true;
      pipe.kick(resetBackoff: true);
      await settle();
      r = (await LocalDb.instance.get(id))!;
      expect(r.status, RecStatus.done);
      expect(r.text, 'Das Meeting ist um sieben Uhr.');
      expect(r.whisperOutput, 'das meeting ist um fünf uhr nee um sieben');
      expect(
        File(path).existsSync(),
        isTrue,
        reason: 'audio is kept by default, for "Transcribe again"',
      );
      expect(r.whisperModel, Settings.instance.whisperModel);
    },
  );

  test('transcribe again runs the kept audio with the chosen model', () async {
    api.online = true;
    final id = await pipe.enqueue(await clip(), 3000);
    await settle();
    expect((await LocalDb.instance.get(id))!.status, RecStatus.done);
    await pipe.retranscribe(id, 'cohere/transcribe-2');
    await settle();
    final r = (await LocalDb.instance.get(id))!;
    expect(r.status, RecStatus.done);
    expect(r.whisperModel, 'cohere/transcribe-2');
    expect(api.models.last, 'cohere/transcribe-2');
    expect(r.text, 'Das Meeting ist um sieben Uhr.');
  });

  test('without keep audio the file goes once done', () async {
    api.online = true;
    Settings.instance.keepAudio = false;
    final path = await clip();
    await pipe.enqueue(path, 3000);
    await settle();
    expect(File(path).existsSync(), isFalse);
    Settings.instance.keepAudio = true;
  });

  test('no credits blocks the queue but keeps the row', () async {
    api.online = false;
    api.failure = ApiFailure.payment;
    final id = await pipe.enqueue(await clip(), 2000);
    await settle();
    expect((await LocalDb.instance.get(id))!.status, RecStatus.queued);
    expect(pipe.blocked.value, ApiFailure.payment);

    api.online = true;
    await pipe.retry(id);
    await settle();
    expect((await LocalDb.instance.get(id))!.status, RecStatus.done);
    expect(pipe.blocked.value, isNull);
  });

  test('a cleanup that fails for good still delivers the raw text', () async {
    final failing = _CleanupFatalApi();
    final db = LocalDb.instance;
    final id = await db.insertQueued(await clip(), 1000);
    // Run one item through a second pipeline instance bypassing the singleton.
    await failing.runOnce(db, id);
    final r = (await db.get(id))!;
    expect(r.status, RecStatus.done);
    expect(r.text, 'roh');
  });

  test('waitDoneOrBlocked gives up at once when already blocked', () async {
    api.online = false;
    api.failure = ApiFailure.auth;
    await pipe.enqueue(await clip(), 1000);
    await settle(); // queue is now blocked
    final id = await pipe.enqueue(await clip(), 1000);
    pipe.kick(resetBackoff: true);
    final sw = Stopwatch()..start();
    final r = await pipe.waitDoneOrBlocked(id);
    expect(r, isNull);
    expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    expect((await LocalDb.instance.get(id))!.status, RecStatus.queued);
  });

  test('waitDone returns null after the live window', () async {
    api.online = false;
    api.failure = ApiFailure.retry;
    final id = await pipe.enqueue(await clip(), 1000);
    final r = await pipe.waitDone(
      id,
      timeout: const Duration(milliseconds: 300),
    );
    expect(r, isNull);
  });
}

class _CleanupFatalApi extends ChukApi {
  @override
  Future<String> transcribe({
    required File audio,
    required String model,
    String prompt = '',
    String language = '',
  }) async => 'roh';

  @override
  Future<CleanupResult> cleanup({
    required String text,
    required String systemPrompt,
    required String model,
  }) => throw ApiException(ApiFailure.fatal, 'unknown model', status: 400);

  Future<void> runOnce(LocalDb db, int id) async {
    final p = Pipeline.forTest(db, this);
    await p.runForTest();
  }
}
