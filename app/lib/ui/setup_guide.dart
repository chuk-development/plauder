import 'package:material_ui/material_ui.dart';

import '../platform/android_bridge.dart';
import '../recorder.dart';
import 'theme.dart';

/// Android setup, step by step, with help for each known problem.
///
/// The hard part: Android 13+ blocks the accessibility switch for an APK that
/// came from the browser ("Restricted setting"). The user must first try to
/// turn it on, close the dialog, then allow it in App info → ⋮.
class SetupGuidePage extends StatefulWidget {
  const SetupGuidePage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const SetupGuidePage()),
  );

  @override
  State<SetupGuidePage> createState() => _SetupGuidePageState();
}

class _SetupGuidePageState extends State<SetupGuidePage>
    with WidgetsBindingObserver {
  Map<String, bool> _s = const {};

  bool get _mic => _s['microphone'] ?? false;
  bool get _a11y => _s['accessibility'] ?? false;
  bool get _restricted => _s['restricted'] ?? false;
  bool get _battery => _s['battery'] ?? false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from the system settings: show the new state.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final s = await AndroidBridge.setupState();
    if (mounted) setState(() => _s = s);
  }

  @override
  Widget build(BuildContext context) {
    var n = 0;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Palette.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('Set up Plauder', style: TextStyle(fontSize: 17)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        children: [
          const Text(
            'Plauder shows a small bubble next to each text field in every '
            'app. Tap it, speak, tap again: the text goes into the field. '
            'For this, Android needs some permissions.',
            style: TextStyle(color: Palette.muted, fontSize: 14, height: 1.45),
          ),
          const SizedBox(height: 16),
          if (_a11y)
            const _Done('Plauder is on. Open any app and tap a text field.'),
          _Step(
            n: ++n,
            title: 'Allow the microphone',
            done: _mic,
            body: const ['Plauder records only while the bubble is red.'],
            action: _mic ? null : ('Allow microphone', _askMic),
          ),
          if (_restricted)
            _Step(
              n: ++n,
              title: 'Allow restricted settings',
              done: _a11y,
              body: const [
                'Android blocks accessibility for apps that do not come from '
                    'the Play Store. You see "Restricted setting" or '
                    '"App was denied access". Do this one time:',
                '1. Tap "Open accessibility settings" below. Tap Plauder and '
                    'try to turn it on. Android shows a dialog. Tap "Close". '
                    'This first try is necessary.',
                '2. Come back here and tap "Open app info".',
                '3. Tap the menu at the top right (three dots).',
                '4. Tap "Allow restricted settings" and confirm with your '
                    'PIN or fingerprint.',
              ],
              action: ('Open accessibility settings', _openA11y),
              second: ('Open app info', AndroidBridge.openAppInfo),
            ),
          _Step(
            n: ++n,
            title: 'Turn on Plauder',
            done: _a11y,
            body: const [
              '1. Open the accessibility settings.',
              '2. Tap "Downloaded apps" or "Installed apps" (not on all '
                  'phones), then "Plauder".',
              '3. Turn on the switch and tap "Allow".',
            ],
            action: _a11y ? null : ('Open accessibility settings', _openA11y),
          ),
          _Step(
            n: ++n,
            title: 'Keep Plauder running',
            done: _battery,
            optional: true,
            body: const [
              'Some phones stop apps to save battery. Then the bubble goes '
                  'away. In App info, tap "Battery" (or "App battery usage") '
                  'and set it to "Unrestricted".',
            ],
            action: _battery ? null : ('Open app info', AndroidBridge.openAppInfo),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
            child: Text('PROBLEMS', style: labelStyle),
          ),
          Container(
            decoration: card(),
            clipBehavior: Clip.antiAlias,
            child: const Column(
              children: [
                _Problem(
                  'The switch is grey, or "Restricted setting"',
                  'Do the step "Allow restricted settings" above. You must '
                      'try to turn on Plauder one time first. Only after '
                      'that does Android show the option in App info.',
                ),
                _Problem(
                  'No "Allow restricted settings" in the menu',
                  'Open the accessibility settings, tap Plauder, try to turn '
                      'it on, and close the dialog. Then open App info again. '
                      'Close and open App info if the menu is still empty. On '
                      'some phones, the option is in App info under '
                      '"Advanced".',
                ),
                _Problem(
                  'Plauder is on, but no bubble shows',
                  'Tap into a text field: the bubble shows only next to a '
                      'field. After an update or a crash, Android can turn '
                      'the service off. Then turn it off and on again. Also '
                      'set the battery to "Unrestricted" (step above).',
                ),
                _Problem(
                  'The text did not go into the field',
                  'Some apps do not accept text from outside. Then Plauder '
                      'puts the text on the clipboard. Touch and hold the '
                      'field, then tap "Paste". All texts are also in the '
                      'history in this app.',
                ),
                _Problem(
                  'The bubble is in the way',
                  'Drag it to a different place. Pinch it to change the '
                      'size. In Settings, you can reset its position.',
                ),
                _Problem(
                  'I installed a new version, and Plauder is off',
                  'If you uninstalled the old version first, Android asks '
                      'again. Do the steps above again. A normal update '
                      'keeps the permissions.',
                  last: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _askMic() async {
    await Dictation.instance.hasPermission();
    await _load();
  }

  Future<void> _openA11y() async {
    if (!_mic) await Dictation.instance.hasPermission();
    await AndroidBridge.openAccessibilitySettings();
  }
}

class _Done extends StatelessWidget {
  const _Done(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(14),
    decoration: card(color: Palette.addedBg).copyWith(
      border: Border.all(color: const Color(0x662DD4BF)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Icon(Icons.check_circle_rounded, color: Palette.accent, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 14, height: 1.4)),
        ),
      ],
    ),
  );
}

typedef _Action = (String, Future<void> Function());

class _Step extends StatelessWidget {
  const _Step({
    required this.n,
    required this.title,
    required this.done,
    required this.body,
    this.action,
    this.second,
    this.optional = false,
  });
  final int n;
  final String title;
  final bool done;
  final bool optional;
  final List<String> body;
  final _Action? action;
  final _Action? second;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(14),
    decoration: card(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done ? Palette.accent : Palette.raised,
                border: Border.all(color: done ? Palette.accent : Palette.line),
              ),
              child: done
                  ? const Icon(Icons.check_rounded, size: 16, color: Palette.onAccent)
                  : Text(
                      '$n',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1,
                      ),
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
            if (optional && !done)
              const Text(
                'if needed',
                style: TextStyle(color: Palette.faint, fontSize: 12),
              ),
          ],
        ),
        const SizedBox(height: 8),
        for (final t in body)
          Padding(
            padding: const EdgeInsets.only(left: 36, bottom: 6),
            child: Text(
              t,
              style: const TextStyle(color: Palette.muted, fontSize: 13, height: 1.45),
            ),
          ),
        if (action != null || second != null)
          Padding(
            padding: const EdgeInsets.only(left: 36, top: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (action != null)
                  FilledButton(onPressed: action!.$2, child: Text(action!.$1)),
                if (second != null)
                  OutlinedButton(onPressed: second!.$2, child: Text(second!.$1)),
              ],
            ),
          ),
      ],
    ),
  );
}

class _Problem extends StatelessWidget {
  const _Problem(this.q, this.a, {this.last = false});
  final String q;
  final String a;
  final bool last;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: last ? null : const Border(bottom: BorderSide(color: Palette.line)),
    ),
    child: Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        title: Text(q, style: const TextStyle(fontSize: 14)),
        iconColor: Palette.muted,
        collapsedIconColor: Palette.muted,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            a,
            style: const TextStyle(color: Palette.muted, fontSize: 13, height: 1.45),
          ),
        ],
      ),
    ),
  );
}
