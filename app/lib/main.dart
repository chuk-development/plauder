import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'auth.dart';
import 'db.dart';
import 'pipeline.dart';
import 'platform/android_bridge.dart';
import 'platform/linux_host.dart';
import 'platform/linux_tray.dart';
import 'settings.dart';
import 'ui/history_tab.dart';
import 'ui/home_page.dart';
import 'ui/login_page.dart';
import 'ui/overlay.dart';
import 'ui/select.dart';
import 'ui/theme.dart';

const _cliCommands = {'toggle', 'start', 'stop', 'cancel'};

Future<void> _boot({bool worker = true}) async {
  WidgetsFlutterBinding.ensureInitialized();
  await Settings.load();
  await Auth.load();
  Pipeline.start(await LocalDb.open(), worker: worker);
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
  // `plauder ui` only shows; the service sends (one sender, no races).
  await _boot(worker: cmd != 'ui');
  if (cmd == 'ui') {
    Pipeline.instance.onKick = () => LinuxHost.send('kick');
    HistoryTab.openFirst = args.contains('--open-first');
    Select.openFirstOnStart = args.contains('--open-select');
    for (final a in args) {
      if (a.startsWith('--tab=')) {
        HomePage.initialTab = int.tryParse(a.substring(6)) ?? 0;
      }
    }
    // History and settings. The service keeps the overlay and the keybind.
    runApp(const PlauderApp());
    return;
  }
  // Service mode (autostart): socket for the keybind + the overlay pill.
  await LinuxHost().listen();
  LinuxHost.watchLateResults();
  runApp(const OverlayApp());
  if (Platform.environment['PLAUDER_NO_TRAY'] != '1') {
    LinuxTray.instance.start().catchError((Object e) => plog('tray: $e'));
  }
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
      theme: buildTheme(),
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
