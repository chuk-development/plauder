import 'package:material_ui/material_ui.dart';

import '../auth.dart';
import '../config.dart';
import '../db.dart';
import '../settings.dart';
import 'theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

const _languages = {
  '': 'Automatisch',
  'de': 'Deutsch',
  'en': 'Englisch',
  'fr': 'Französisch',
  'es': 'Spanisch',
  'it': 'Italienisch',
  'nl': 'Niederländisch',
  'pl': 'Polnisch',
  'tr': 'Türkisch',
  'ru': 'Russisch',
};

class _SettingsPageState extends State<SettingsPage> {
  final s = Settings.instance;
  late final _vocab = TextEditingController(text: s.vocabulary);
  late final _whisper = TextEditingController(text: s.whisperModel);
  late final _llm = TextEditingController(text: s.cleanupModel);
  late final _prompt = TextEditingController(text: s.systemPrompt);
  final _heard = TextEditingController();
  final _meant = TextEditingController();
  List<Correction> _corr = [];

  @override
  void initState() {
    super.initState();
    _loadCorr();
  }

  Future<void> _loadCorr() async {
    final c = await LocalDb.instance.corrections();
    if (mounted) setState(() => _corr = c);
  }

  @override
  void dispose() {
    s.vocabulary = _vocab.text;
    s.whisperModel = _whisper.text.trim().isEmpty
        ? defaultWhisperModel
        : _whisper.text.trim();
    s.cleanupModel = _llm.text.trim().isEmpty
        ? defaultCleanupModel
        : _llm.text.trim();
    s.systemPrompt = _prompt.text;
    super.dispose();
  }

  Widget _section(String title, List<Widget> children, {String? hint}) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: display(context, size: 22)),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(
              hint,
              style: TextStyle(color: p.muted, fontSize: 13, height: 1.35),
            ),
          ],
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final user = Auth.instance.session.value;
    return Scaffold(
      appBar: AppBar(
        title: Text('Einstellungen', style: display(context, size: 28)),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          _section('Sprache', [
            DropdownButtonFormField<String>(
              initialValue: _languages.containsKey(s.language)
                  ? s.language
                  : '',
              items: [
                for (final e in _languages.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => s.language = v ?? ''),
            ),
          ]),
          _section(
            'Wortschatz',
            [
              TextField(
                controller: _vocab,
                maxLines: 3,
                decoration: const InputDecoration(
                  hintText: 'Claude, Playwright, Supabase',
                ),
              ),
            ],
            hint:
                'Namen und Fachwörter, mit Komma getrennt. Whisper bekommt sie '
                'als Hinweis.',
          ),
          _section(
            'Korrekturen',
            [
              for (final c in _corr)
                Container(
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: p.line)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: Text('"${c.heard}"  →  "${c.meant}"')),
                      IconButton(
                        icon: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: p.muted,
                        ),
                        onPressed: () async {
                          await LocalDb.instance.deleteCorrection(c.id);
                          _loadCorr();
                        },
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _heard,
                      decoration: const InputDecoration(
                        hintText: 'Whisper hört',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _meant,
                      decoration: const InputDecoration(hintText: 'Ich meine'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: p.ink,
                      foregroundColor: p.bg,
                    ),
                    icon: const Icon(Icons.add_rounded),
                    onPressed: () async {
                      if (_heard.text.trim().isEmpty ||
                          _meant.text.trim().isEmpty) {
                        return;
                      }
                      await LocalDb.instance.addCorrection(
                        _heard.text.trim(),
                        _meant.text.trim(),
                      );
                      _heard.clear();
                      _meant.clear();
                      _loadCorr();
                    },
                  ),
                ],
              ),
            ],
            hint: 'Wird nach Bedeutung angewendet, nicht als Suchen und Ersetzen.',
          ),
          _section('Modelle', [
            TextField(
              controller: _whisper,
              decoration: const InputDecoration(labelText: 'Transkription'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _llm,
              decoration: const InputDecoration(labelText: 'Bereinigung (LLM)'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Text bereinigen'),
              subtitle: const Text(
                'Satzzeichen, Füllwörter, Selbstkorrekturen',
              ),
              value: s.cleanupEnabled,
              onChanged: (v) => setState(() => s.cleanupEnabled = v),
            ),
          ]),
          _section('Prompt', [
            TextField(
              controller: _prompt,
              maxLines: 10,
              style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _prompt.text = s.defaultPrompt),
                child: const Text('Standard wiederherstellen'),
              ),
            ),
          ]),
          _section('Speicher', [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Sparsamer Upload'),
              subtitle: const Text(
                'Opus statt FLAC: 5x kleiner, aber nicht verlustfrei. Nur bei sehr schlechtem Netz.',
              ),
              value: s.compactAudio,
              onChanged: (v) => setState(() => s.compactAudio = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Audio behalten'),
              subtitle: const Text(
                'Sonst wird es nach dem Transkript gelöscht',
              ),
              value: s.keepAudio,
              onChanged: (v) => setState(() => s.keepAudio = v),
            ),
            Text(
              'Diktate liegen nur auf diesem Gerät. Der Server speichert nur dein '
              'Konto und den Verbrauch.',
              style: TextStyle(color: p.muted, fontSize: 13, height: 1.35),
            ),
          ]),
          _section('Konto', [
            Text(user?.email ?? '-'),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: () async {
                  await Auth.instance.signOut();
                  if (context.mounted) Navigator.pop(context);
                },
                child: const Text('Abmelden'),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}
