import 'package:flutter/services.dart';

import '../pipeline.dart';
import '../recorder.dart';

/// Android side.
///
/// Like Wispr Flow, Plauder uses an AccessibilityService, not a keyboard:
/// it sees which text field has focus, shows a small bubble next to it and
/// writes the result straight into that field. The service runs its own
/// Flutter engine with [serviceMain] (see main.dart), so recording, queue and
/// database are the same Dart code as on Linux.
class AndroidBridge {
  static const app = MethodChannel('plauder/app');
  static const service = MethodChannel('plauder/service');

  static Future<bool> accessibilityEnabled() async =>
      await app.invokeMethod<bool>('accessibilityEnabled') ?? false;

  static Future<void> openAccessibilitySettings() =>
      app.invokeMethod('openAccessibilitySettings');

  static Future<void> copy(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  /// Called in the service engine. Kotlin drives the bubble and asks Dart to
  /// record. `stop` answers with the text when it is ready in time, or with
  /// null (then it is in the history and the queue keeps trying).
  static void serveService() {
    service.setMethodCallHandler((call) async {
      final d = Dictation.instance;
      switch (call.method) {
        case 'start':
          await d.start();
          return true;
        case 'stop':
          final id = await d.stop();
          if (id == null) return null;
          final r = await Pipeline.instance.waitDone(id);
          d.done();
          if (r == null) return {'id': id, 'queued': true};
          return {'id': id, 'text': r.text};
        case 'cancel':
          await d.cancel();
          return true;
        case 'kick':
          Pipeline.instance.kick(resetBackoff: true);
          return true;
      }
      throw MissingPluginException(call.method);
    });
  }
}
