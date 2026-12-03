import 'package:material_ui/material_ui.dart';

import '../auth.dart';
import '../config.dart';
import '../settings.dart';
import 'theme.dart';

const _languages = {
  '': 'Auto-detect',
  'de': 'German',
  'en': 'English',
  'fr': 'French',
  'es': 'Spanish',
  'it': 'Italian',
  'nl': 'Dutch',
  'pl': 'Polish',
  'tr': 'Turkish',
  'ru': 'Russian',
};

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});
  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  final s = Settings.instance;
  late final _vocab = TextEditingController(text: s.vocabulary);
  late final _whisper = TextEditingController(text: s.whisperModel);
  late final _llm = TextEditingController(text: s.cleanupModel);
  late final _prompt = TextEditingController(text: s.systemPrompt);

  @override
  void dispose() {
    _save();
    super.dispose();
  }

  void _save() {
    s.vocabulary = _vocab.text;
    s.whisperModel = _whisper.text.trim().isEmpty
        ? defaultWhisperModel
        : _whisper.text.trim();
    s.cleanupModel = _llm.text.trim().isEmpty
        ? defaultCleanupModel
        : _llm.text.trim();
    s.systemPrompt = _prompt.text;
  }

  Widget _section(String title, List<Widget> children, {String? hint}) =>
      Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: card(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title.toUpperCase(), style: labelStyle),
            if (hint != null) ...[
              const SizedBox(height: 4),
              Text(
                hint,
                style: const TextStyle(
                  color: Palette.muted,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      );

  Widget _switch(
    String title,
    String sub,
    bool value,
    ValueChanged<bool> onChanged,
  ) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 14)),
            Text(
              sub,
              style: const TextStyle(color: Palette.muted, fontSize: 12),
            ),
          ],
        ),
      ),
      Switch(value: value, onChanged: onChanged),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final user = Auth.instance.session.value;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        _section('Language', [
          DropdownButtonFormField<String>(
            initialValue: _languages.containsKey(s.language) ? s.language : '',
            dropdownColor: Palette.raised,
            items: [
              for (final e in _languages.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => s.language = v ?? ''),
          ),
        ]),
        _section(
          'Vocabulary',
          [
            TextField(
              controller: _vocab,
              maxLines: 3,
              onChanged: (_) => _save(),
              decoration: const InputDecoration(
                hintText: 'Claude, Playwright, Supabase',
              ),
            ),
          ],
          hint: 'Names and jargon, separated by commas. Whisper gets them as a hint.',
        ),
        _section('Models', [
          TextField(
            controller: _whisper,
            onChanged: (_) => _save(),
            decoration: const InputDecoration(labelText: 'Transcription'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _llm,
            onChanged: (_) => _save(),
            decoration: const InputDecoration(labelText: 'Cleanup (LLM)'),
          ),
          const SizedBox(height: 10),
          _switch(
            'Clean up text',
            'Punctuation, filler words, self-corrections',
            s.cleanupEnabled,
            (v) => setState(() => s.cleanupEnabled = v),
          ),
        ]),
        _section('Cleanup prompt', [
          TextField(
            controller: _prompt,
            maxLines: 12,
            onChanged: (_) => _save(),
            style: const TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              height: 1.4,
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() {
                _prompt.text = s.defaultPrompt;
                _save();
              }),
              child: const Text('Restore default'),
            ),
          ),
        ]),
        _section(
          'Storage',
          [
            _switch(
              'Keep audio',
              'Needed to transcribe again and to compare models',
              s.keepAudio,
              (v) => setState(() => s.keepAudio = v),
            ),
            const SizedBox(height: 8),
            _switch(
              'Small uploads',
              'Opus instead of FLAC: 5x smaller, not lossless',
              s.compactAudio,
              (v) => setState(() => s.compactAudio = v),
            ),
          ],
          hint:
              'Dictations stay on this device. The server keeps only your '
              'account and your usage.',
        ),
        _section('Account', [
          Text(user?.email ?? '-'),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: () => Auth.instance.signOut(),
              child: const Text('Sign out'),
            ),
          ),
        ]),
      ],
    );
  }
}
