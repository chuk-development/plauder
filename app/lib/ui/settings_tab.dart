import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../auth.dart';
import '../config.dart';
import '../platform/android_bridge.dart';
import '../settings.dart';
import 'select.dart';
import 'setup_guide.dart';
import 'theme.dart';

/// Settings in groups. Each row: title and one line of help on the left,
/// the control on the right, a divider between rows. Only real choices,
/// no free text for model names.
class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});
  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  final s = Settings.instance;
  late final _vocab = TextEditingController(text: s.vocabulary);
  late final _prompt = TextEditingController(text: s.systemPrompt);
  bool _showPrompt = false;
  double? _bubble;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      AndroidBridge.bubbleScale().then((v) {
        if (mounted) setState(() => _bubble = v);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = Auth.instance.session.value;
    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(side, 16, side, side < 24 ? 110 : 40),
      children: [
        _Group('Speech', [
          _Row(
            title: 'Language',
            help: 'Auto-detect also catches English; "mostly German" helps short clips.',
            control: Select<String>(
              value: s.language,
              options: [
                for (final e in languageChoices.entries)
                  SelectOption(e.key, e.value),
              ],
              onChanged: (v) => setState(() => s.language = v),
            ),
          ),
          _Row(
            title: 'Transcription model',
            help: _detail(transcriptionModels, s.whisperModel),
            control: Select<String>(
              value: s.whisperModel,
              options: [
                for (final m in transcriptionModels)
                  SelectOption(m.id, m.label, m.detail),
              ],
              onChanged: (v) => setState(() => s.whisperModel = v),
            ),
          ),
          _Row(
            title: 'Vocabulary',
            help: 'Names and jargon, separated by commas. Whisper gets them as a hint.',
            below: TextField(
              controller: _vocab,
              minLines: 1,
              maxLines: 3,
              onChanged: (v) => s.vocabulary = v,
              decoration: const InputDecoration(
                hintText: 'Claude, Playwright, Supabase',
              ),
            ),
          ),
        ]),
        _Group('Cleanup', [
          _Row(
            title: 'Clean up text',
            help:
                'Punctuation, filler words, self-corrections. Your words stay.',
            control: Switch(
              value: s.cleanupEnabled,
              onChanged: (v) => setState(() => s.cleanupEnabled = v),
            ),
          ),
          if (s.cleanupEnabled)
            _Row(
              title: 'Cleanup model',
              help: _detail(cleanupModels, s.cleanupModel),
              control: Select<String>(
                value: s.cleanupModel,
                options: [
                  for (final m in cleanupModels)
                    SelectOption(m.id, m.label, m.detail),
                ],
                onChanged: (v) => setState(() => s.cleanupModel = v),
              ),
            ),
          if (s.cleanupEnabled)
            _Row(
              title: 'Cleanup prompt',
              help: 'The rules the model follows. Change only to tune it.',
              control: TextButton(
                onPressed: () => setState(() => _showPrompt = !_showPrompt),
                child: Text(_showPrompt ? 'Hide' : 'Edit'),
              ),
              below: !_showPrompt
                  ? null
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _prompt,
                          maxLines: 14,
                          onChanged: (v) => s.systemPrompt = v,
                          style: const TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                            height: 1.4,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () => setState(() {
                              _prompt.text = s.defaultPrompt;
                              s.systemPrompt = s.defaultPrompt;
                            }),
                            child: const Text('Restore default'),
                          ),
                        ),
                      ],
                    ),
            ),
        ]),
        if (Platform.isAndroid)
          _Group('Bubble', [
            _Row(
              title: 'Setup guide',
              help: 'Permissions step by step, and help when the bubble does not work.',
              control: OutlinedButton(
                onPressed: () => SetupGuidePage.open(context),
                child: const Text('Open guide'),
              ),
            ),
            _Row(
              title: 'Size',
              help: 'Or pinch the bubble with two fingers.',
              below: Slider(
                value: (_bubble ?? 1).clamp(0.7, 1.8),
                min: 0.7,
                max: 1.8,
                divisions: 11,
                onChanged: (v) => setState(() => _bubble = v),
                onChangeEnd: AndroidBridge.setBubbleScale,
              ),
            ),
            _Row(
              title: 'Position',
              help:
                  'Drag the bubble where you want it. It stays there. '
                  'Reset: it sits next to the text field again.',
              control: OutlinedButton(
                onPressed: AndroidBridge.resetBubblePosition,
                child: const Text('Reset'),
              ),
            ),
          ]),
        _Group(
          'Storage',
          [
            _Row(
              title: 'Keep audio',
              help: 'Needed to transcribe again. Keeps the newest 200 recordings.',
              control: Switch(
                value: s.keepAudio,
                onChanged: (v) => setState(() => s.keepAudio = v),
              ),
            ),
            _Row(
              title: 'Small uploads',
              help: 'Opus instead of FLAC: 5x smaller, but not lossless.',
              control: Switch(
                value: s.compactAudio,
                onChanged: (v) => setState(() => s.compactAudio = v),
              ),
            ),
          ],
          footer: 'Dictations stay on this device. The server keeps only your account and usage.',
        ),
        _Group('Account', [
          _Row(
            title: user?.email ?? 'Not signed in',
            help: 'chuk.chat account',
            control: OutlinedButton(
              onPressed: () => Auth.instance.signOut(),
              child: const Text('Sign out'),
            ),
          ),
        ]),
      ],
    );
  }

  static String _detail(List<ModelChoice> list, String id) =>
      list.firstWhere((m) => m.id == id, orElse: () => list.first).detail;
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.rows, {this.footer});
  final String title;
  final List<Widget> rows;
  final String? footer;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(title.toUpperCase(), style: labelStyle),
        ),
        Container(
          decoration: card(),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0)
                  const Divider(height: 1, thickness: 1, color: Palette.line),
                rows[i],
              ],
            ],
          ),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              footer!,
              style: const TextStyle(
                color: Palette.faint,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ),
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    required this.help,
    this.control,
    this.below,
  });
  final String title;
  final String help;
  final Widget? control;
  final Widget? below;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Narrow (phone): the control goes under the text.
      final narrow = box.maxWidth < 520;
      final text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            help,
            style: const TextStyle(
              color: Palette.muted,
              fontSize: 12,
              height: 1.35,
            ),
          ),
        ],
      );
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (narrow) ...[
              text,
              if (control != null) ...[
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerLeft, child: control!),
              ],
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: text),
                  if (control != null) ...[const SizedBox(width: 16), control!],
                ],
              ),
            if (below != null) ...[const SizedBox(height: 12), below!],
          ],
        ),
      );
    },
  );
}
