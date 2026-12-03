import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plauder/db.dart';
import 'package:plauder/kv.dart';

void main() {
  test('parallel writes leave a valid prefs file with all keys', () async {
    final tmp = await Directory.systemTemp.createTemp('plauder_kv');
    LocalDb.overrideDir = tmp.path;
    Kv.reset();
    final kv = await Kv.load();
    await Future.wait([
      for (var i = 0; i < 20; i++) kv.set('k$i', 'v' * (200 - i * 9)),
    ]);
    final data =
        jsonDecode(await File('${tmp.path}/prefs.json').readAsString()) as Map;
    expect(data.length, 20);
    expect(tmp.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
    await tmp.delete(recursive: true);
  });
}
