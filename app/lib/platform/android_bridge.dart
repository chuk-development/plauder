import 'dart:async';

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

  /// For the setup guide: accessibility, microphone, restricted (APK not
  /// from a store, Android 13+), battery (no battery optimization).
  static Future<Map<String, bool>> setupState() async {
    final m = await app.invokeMapMethod<String, bool>('setupState');
    return m ?? const {};
  }

  static Future<void> openAppInfo() => app.invokeMethod('openAppInfo');

  static Future<void> openAccessibilitySettings() =>
      app.invokeMethod('openAccessibilitySettings');

  /// Size of the floating bubble, 0.7..1.8 (pinch on it does the same).
  static Future<double> bubbleScale() async =>
      await app.invokeMethod<double>('bubbleScale') ?? 1.0;
  static Future<void> setBubbleScale(double v) =>
      app.invokeMethod('setBubbleScale', v);

  /// The bubble follows the text field again instead of its dragged place.
  static Future<void> resetBubblePosition() =>
      app.invokeMethod('resetBubblePosition');

  static StreamSubscription<Object>? _levels;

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
          // Mic level for the bars in the bubble pill.
          await _levels?.cancel();
          _levels = d.amplitude().listen((a) {
            // dBFS -> 0..1. Speech sits around -35..-10 dB.
            final v = ((a.current + 50) / 40).clamp(0.0, 1.0);
            service.invokeMethod('level', v);
          });
          return true;
        case 'stop':
          await _levels?.cancel();
          _levels = null;
          // Returns as soon as the mic is closed, so Kotlin can end the
          // microphone service. The text comes with 'result'.
          return await d.stop();
        case 'result':
          final id = call.arguments as int;
          final pipe = Pipeline.instance;
          final r = await pipe.waitDoneOrBlocked(id);
          d.done();
          if (r != null) return {'id': id, 'text': r.text};
          final b = pipe.blocked.value;
          return {'id': id, 'queued': true, if (b != null) 'blocked': b.name};
        case 'cancel':
          await _levels?.cancel();
          _levels = null;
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
