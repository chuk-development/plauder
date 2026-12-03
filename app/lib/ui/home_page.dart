import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../db.dart';
import '../pipeline.dart';
import '../platform/android_bridge.dart';
import '../platform/linux_host.dart';
import '../recorder.dart';
import 'corrections_tab.dart';
import 'history_tab.dart';
import 'settings_tab.dart';
import 'theme.dart';

/// Main window, laid out like the old Plauder app: header with the record
/// button, tabs History / Corrections / Settings.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  /// `plauder ui --tab=1|2`: start on another tab (screenshots).
  static int initialTab = 0;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  List<Recording> _items = [];
  StreamSubscription<int>? _sub;
  StreamSubscription<DictationState>? _stateSub;
  Timer? _poll;
  bool _a11yOn = true;
  int _tab = HomePage.initialTab;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _sub = Pipeline.instance.changes.listen((_) => _refresh());
    _stateSub = Dictation.instance.states.listen((_) => setState(() {}));
    // The service (Linux) or the Android service engine writes to the same
    // database from another process.
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
    _checkSetup();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      _checkSetup();
      Pipeline.instance.kick(resetBackoff: true);
    }
  }

  Future<void> _checkSetup() async {
    if (!Platform.isAndroid) return;
    final on = await AndroidBridge.accessibilityEnabled();
    if (mounted) setState(() => _a11yOn = on);
  }

  Future<void> _refresh() async {
    final items = await LocalDb.instance.list();
    if (mounted) setState(() => _items = items);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _stateSub?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _toggle() async {
    // Linux: the service owns mic, overlay and paste; this window only asks.
    if (Platform.isLinux && await LinuxHost.send('toggle')) return;
    final d = Dictation.instance;
    try {
      if (d.state == DictationState.recording) {
        final id = await d.stop();
        if (id == null) return;
        final r = await Pipeline.instance.waitDone(id);
        d.done();
        if (r != null && r.text.isNotEmpty) await _copy(r.text);
      } else if (d.state == DictationState.idle) {
        await d.start();
      }
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _copy(String text) async {
    await AndroidBridge.copy(text);
    if (Platform.isLinux) await LinuxHost.copy(text);
    _snack('Copied');
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final recording = Dictation.instance.state == DictationState.recording;
    final busy = Dictation.instance.state == DictationState.processing;
    return Scaffold(
      body: SafeArea(
        child: _Centered(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: Palette.line)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: const Color(0x222DD4BF),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: const Icon(
                        Icons.mic_rounded,
                        size: 16,
                        color: Palette.accent,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      'Plauder',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 10),
                    ValueListenableBuilder<ApiFailure?>(
                      valueListenable: Pipeline.instance.blocked,
                      builder: (_, f, _) => _StatusDot(blocked: f),
                    ),
                    const Spacer(),
                    FilledButton.icon(
                      onPressed: busy ? null : _toggle,
                      style: recording
                          ? FilledButton.styleFrom(
                              backgroundColor: Palette.danger,
                              foregroundColor: Palette.bg,
                            )
                          : null,
                      icon: Icon(
                        recording ? Icons.stop_rounded : Icons.mic_rounded,
                        size: 16,
                      ),
                      label: Text(
                        busy
                            ? 'Writing…'
                            : recording
                            ? 'Stop'
                            : 'Record',
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Send waiting dictations',
                      icon: const Icon(
                        Icons.refresh_rounded,
                        size: 20,
                        color: Palette.muted,
                      ),
                      onPressed: () {
                        Pipeline.instance.kick(resetBackoff: true);
                        _refresh();
                      },
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _Tabs(
                      index: _tab,
                      onChanged: (i) => setState(() => _tab = i),
                      tabs: const [
                        (Icons.history_rounded, 'History'),
                        (Icons.spellcheck_rounded, 'Corrections'),
                        (Icons.settings_outlined, 'Settings'),
                      ],
                    ),
                  ],
                ),
              ),
              if (Platform.isAndroid && !_a11yOn)
                _SetupBanner(onDone: _checkSetup),
              ValueListenableBuilder<ApiFailure?>(
                valueListenable: Pipeline.instance.blocked,
                builder: (_, f, _) =>
                    f == null ? const SizedBox() : _BlockedBanner(f),
              ),
              Expanded(
                child: switch (_tab) {
                  0 => HistoryTab(items: _items, onCopy: _copy),
                  1 => const CorrectionsTab(),
                  _ => const SettingsTab(),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One centred column, at most 880 px wide, on every screen size.
class _Centered extends StatelessWidget {
  const _Centered({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 880),
      child: child,
    ),
  );
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.blocked});
  final ApiFailure? blocked;
  @override
  Widget build(BuildContext context) {
    final (color, text) = switch (blocked) {
      null => (Palette.accent, 'live'),
      ApiFailure.auth => (Palette.danger, 'signed out'),
      ApiFailure.payment => (Palette.warn, 'no credits'),
      _ => (Palette.muted, 'offline'),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(text, style: const TextStyle(color: Palette.muted, fontSize: 12)),
      ],
    );
  }
}

class _Tabs extends StatelessWidget {
  const _Tabs({
    required this.index,
    required this.onChanged,
    required this.tabs,
  });
  final int index;
  final ValueChanged<int> onChanged;
  final List<(IconData, String)> tabs;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: Palette.surface,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: Palette.line),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < tabs.length; i++)
          InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: () => onChanged(i),
            child: Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: i == index ? Palette.raised : Colors.transparent,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    tabs[i].$1,
                    size: 15,
                    color: i == index ? Palette.ink : Palette.muted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    tabs[i].$2,
                    style: TextStyle(
                      fontSize: 13,
                      color: i == index ? Palette.ink : Palette.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

class _SetupBanner extends StatelessWidget {
  const _SetupBanner({required this.onDone});
  final VoidCallback onDone;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
    padding: const EdgeInsets.all(14),
    decoration: card().copyWith(
      border: Border.all(color: const Color(0x662DD4BF)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Dictate in every app',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        const Text(
          'Turn on Plauder in the accessibility settings. A small bubble then '
          'shows next to each text field. Tap it, speak, tap again: the text '
          'is in the field.',
          style: TextStyle(color: Palette.muted, fontSize: 13, height: 1.4),
        ),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: () async {
            await Dictation.instance.hasPermission();
            await AndroidBridge.openAccessibilitySettings();
            onDone();
          },
          child: const Text('Open accessibility settings'),
        ),
      ],
    ),
  );
}

class _BlockedBanner extends StatelessWidget {
  const _BlockedBanner(this.f);
  final ApiFailure f;
  @override
  Widget build(BuildContext context) {
    final text = switch (f) {
      ApiFailure.auth => 'You are signed out. Your dictations wait on this device until you sign in again.',
      ApiFailure.payment =>
        'No credits on your chuk.chat account. Your dictations wait on this device '
            'and are sent when you have credits again.',
      _ => '',
    };
    if (text.isEmpty) return const SizedBox();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      padding: const EdgeInsets.all(12),
      decoration: card(color: Palette.dangerBg)
          .copyWith(border: Border.all(color: const Color(0x55EF4444))),
      child: Text(
        text,
        style: const TextStyle(
          color: Palette.danger,
          fontSize: 13,
          height: 1.4,
        ),
      ),
    );
  }
}
