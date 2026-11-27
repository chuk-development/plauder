import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'auth.dart';
import 'db.dart';
import 'pipeline.dart';
import 'platform/android_bridge.dart';
import 'platform/linux_host.dart';
import 'settings.dart';
import 'ui/home_page.dart';
import 'ui/login_page.dart';
import 'ui/overlay.dart';
import 'ui/theme.dart';

const _cliCommands = {'toggle', 'start', 'stop', 'cancel'};

Future<void> _boot() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Settings.load();
  await Auth.load();
  Pipeline.start(await LocalDb.open());
}

Future<void> main(List<String> args) async {
  final cmd = args.isNotEmpty ? args.first : null;
  if (!Platform.isLinux) {
    await _boot();
    runApp(const PlauderApp());
    return;
  }
  if (cmd != null && _cliCommands.contains(cmd)) {
    // Keybind path: hand the command to the running service and exit.
    if (await LinuxHost.send(cmd)) exit(0);
  }
  await _boot();
  if (cmd == 'ui') {
    // History and settings. The service keeps the overlay and the keybind.
    runApp(const PlauderApp());
    return;
  }
  // Service mode (autostart): socket for the keybind + the overlay pill.
  await LinuxHost().listen();
  runApp(const OverlayApp());
  if (cmd == 'toggle' || cmd == 'start') {
    // No service was running: the key press still starts a recording.
    unawaited(LinuxHost.startRecording());
  }
}

/// Entry point of the Flutter engine inside the Android AccessibilityService.
/// It has no UI; Kotlin draws the bubble.
@pragma('vm:entry-point')
Future<void> serviceMain() async {
  await _boot();
  AndroidBridge.serveService();
}

class PlauderApp extends StatelessWidget {
  const PlauderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Plauder',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: const _AuthGate(),
    );
  }
}

class _AuthGate extends StatelessWidget {
  const _AuthGate();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AuthSession?>(
      valueListenable: Auth.instance.session,
      builder: (context, session, _) {
        // An expired session still counts: the queue refreshes it when the
        // network is back. Only "Abmelden" shows the login again.
        if (session == null) return const LoginPage();
        Pipeline.instance.kick(resetBackoff: true);
        return const HomePage();
      },
    );
  }
}
