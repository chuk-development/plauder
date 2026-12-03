import 'package:material_ui/material_ui.dart';

import '../db.dart';
import 'theme.dart';

/// "Whisper hears X, I mean Y" pairs. Every cleanup call gets them, applied
/// by meaning, not as search and replace.
class CorrectionsTab extends StatefulWidget {
  const CorrectionsTab({super.key});
  @override
  State<CorrectionsTab> createState() => _CorrectionsTabState();
}

class _CorrectionsTabState extends State<CorrectionsTab> {
  final _heard = TextEditingController();
  final _meant = TextEditingController();
  List<Correction> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await LocalDb.instance.corrections();
    if (mounted) setState(() => _items = c);
  }

  Future<void> _add() async {
    final h = _heard.text.trim(), m = _meant.text.trim();
    if (h.isEmpty || m.isEmpty) return;
    await LocalDb.instance.addCorrection(h, m);
    _heard.clear();
    _meant.clear();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        MediaQuery.sizeOf(context).width < 600 ? 16 : 24,
        16,
        MediaQuery.sizeOf(context).width < 600 ? 16 : 24,
        MediaQuery.sizeOf(context).width < 600 ? 110 : 40,
      ),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: card(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('ADD CORRECTION', style: labelStyle),
              const SizedBox(height: 4),
              const Text(
                'Whisper often hears a word wrong. Tell Plauder what you mean. '
                'The cleanup applies it only where the meaning fits: '
                '"Cloud → Claude" fixes "yo Cloud, check the logs" and keeps '
                '"runs in the cloud".',
                style: TextStyle(
                  color: Palette.muted,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _heard,
                      decoration: const InputDecoration(
                        hintText: 'Whisper hears: Cloud',
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 16,
                      color: Palette.muted,
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _meant,
                      onSubmitted: (_) => _add(),
                      decoration: const InputDecoration(
                        hintText: 'I mean: Claude',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _add, child: const Text('Add')),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_items.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(
              child: Text(
                'No corrections yet.',
                style: TextStyle(color: Palette.muted),
              ),
            ),
          ),
        for (final c in _items)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            decoration: card(),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: c.heard,
                          style: const TextStyle(
                            color: Palette.danger,
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                        const TextSpan(
                          text: '   →   ',
                          style: TextStyle(color: Palette.muted),
                        ),
                        TextSpan(
                          text: c.meant,
                          style: const TextStyle(color: Palette.added),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: Palette.muted,
                  ),
                  onPressed: () async {
                    await LocalDb.instance.deleteCorrection(c.id);
                    _load();
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }
}
