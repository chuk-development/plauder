import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../db.dart';
import '../pipeline.dart';
import 'diff.dart';
import 'theme.dart';

/// History, as in the old app: stats, search, one card per dictation.
/// A card opens to show the raw Whisper text, a word diff against the
/// cleaned text, the own correction and the actions.
class HistoryTab extends StatefulWidget {
  const HistoryTab({super.key, required this.items, required this.onCopy});
  final List<Recording> items;
  final Future<void> Function(String) onCopy;

  /// `plauder ui --open-first`: start with the newest card open (screenshots).
  static bool openFirst = false;

  @override
  State<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<HistoryTab> {
  final _search = TextEditingController();
  int? _open;
  bool _opened = false;

  static int _words(String s) =>
      s.trim().isEmpty ? 0 : s.trim().split(RegExp(r'\s+')).length;

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final all = widget.items;
    if (HistoryTab.openFirst && !_opened && all.isNotEmpty) {
      _opened = true;
      _open = all.first.id;
    }
    final shown = q.isEmpty
        ? all
        : all.where((r) => r.text.toLowerCase().contains(q)).toList();
    final now = DateTime.now();
    final today = all
        .where(
          (r) =>
              r.createdAt.year == now.year &&
              r.createdAt.month == now.month &&
              r.createdAt.day == now.day,
        )
        .length;
    final pending = all.where((r) => r.pending).length;
    final words = all.fold<int>(0, (s, r) => s + _words(r.text));

    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    final stats = [
      _Stat('${all.length}', 'DICTATIONS'),
      _Stat(_thousands(words), 'WORDS'),
      _Stat('$today', 'TODAY'),
      if (pending > 0) _Stat('$pending', 'WAITING', color: Palette.accent),
    ];
    return ListView(
      padding: EdgeInsets.fromLTRB(side, 16, side, 40),
      children: [
        Row(
          children: [
            for (var i = 0; i < stats.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: stats[i]),
            ],
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'Search transcripts…',
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 18,
              color: Palette.muted,
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (shown.isEmpty)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(
              child: Text(
                'No dictations yet.',
                style: TextStyle(color: Palette.muted),
              ),
            ),
          ),
        for (final r in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: HistoryCard(
              r: r,
              open: _open == r.id,
              onToggle: () =>
                  setState(() => _open = _open == r.id ? null : r.id),
              onCopy: widget.onCopy,
            ),
          ),
      ],
    );
  }

  static String _thousands(int n) {
    final s = '$n';
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label, {this.color});
  final String value;
  final String label;
  final Color? color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: card(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            color: color ?? Palette.ink,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: labelStyle.copyWith(fontSize: 10),
        ),
      ],
    ),
  );
}

String _date(DateTime t, {bool time = false}) {
  String two(int v) => v.toString().padLeft(2, '0');
  final d = '${two(t.month)}/${two(t.day)}';
  return time ? '$d/${t.year % 100}, ${two(t.hour)}:${two(t.minute)}' : d;
}

class HistoryCard extends StatefulWidget {
  const HistoryCard({
    super.key,
    required this.r,
    required this.open,
    required this.onToggle,
    required this.onCopy,
    this.onDeleted,
  });
  final Recording r;
  final bool open;
  final VoidCallback? onDeleted;
  final VoidCallback onToggle;
  final Future<void> Function(String) onCopy;
  @override
  State<HistoryCard> createState() => _HistoryCardState();
}

class _HistoryCardState extends State<HistoryCard> {
  late final _fix = TextEditingController(text: widget.r.text);
  bool _showDiff = true;

  @override
  void didUpdateWidget(covariant HistoryCard old) {
    super.didUpdateWidget(old);
    if (old.r.text != widget.r.text) _fix.text = widget.r.text;
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.r;
    final raw = r.whisperOutput ?? '';
    final clean = r.llmOutput ?? '';
    final pct = clean.isEmpty || raw.isEmpty ? null : diffPercent(raw, clean);
    final words = r.text.trim().isEmpty
        ? 0
        : r.text.trim().split(RegExp(r'\s+')).length;

    final String title;
    if (r.status == RecStatus.failed) {
      title = 'Failed: ${r.lastError ?? ''}';
    } else if (r.text.isEmpty && r.pending) {
      title = r.attempts > 0
          ? 'Saved on this device, waiting for network (${r.attempts} tries)'
          : 'Writing…';
    } else {
      title = r.text;
    }

    return Container(
      decoration: card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: widget.onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 28,
                    height: 20,
                    child: Icon(
                      widget.open
                          ? Icons.expand_more_rounded
                          : Icons.chevron_right_rounded,
                      size: 18,
                      color: Palette.muted,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: widget.open ? null : 1,
                          overflow: widget.open ? null : TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            height: 20 / 14,
                            color: r.text.isEmpty ? Palette.muted : Palette.ink,
                          ),
                        ),
                        if (!widget.open) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Text(
                                '${_date(r.createdAt)}  ·  $words words',
                                style: const TextStyle(
                                  color: Palette.muted,
                                  fontSize: 12,
                                ),
                              ),
                              if (pct != null) ...[
                                const Text(
                                  '  ·  ',
                                  style: TextStyle(
                                    color: Palette.muted,
                                    fontSize: 12,
                                  ),
                                ),
                                Text(
                                  '$pct% changed',
                                  style: const TextStyle(
                                    color: Palette.accent,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (r.text.isNotEmpty)
                    SizedBox(
                      width: 36,
                      height: 20,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        iconSize: 16,
                        tooltip: 'Copy',
                        icon: const Icon(
                          Icons.content_copy_rounded,
                          color: Palette.muted,
                        ),
                        onPressed: () => widget.onCopy(r.text),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (widget.open) _details(r, raw, clean, pct),
        ],
      ),
    );
  }

  Widget _chip(IconData icon, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: Palette.raised,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(icon, size: 12, color: Palette.muted),
        const SizedBox(width: 4),
        Text(
          text,
          style: const TextStyle(
            color: Palette.muted,
            fontSize: 11,
            fontFamily: 'monospace',
          ),
        ),
      ],
    ),
  );

  Widget _box(Widget child) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Palette.raised,
      borderRadius: BorderRadius.circular(8),
    ),
    child: child,
  );

  Widget _details(Recording r, String raw, String clean, int? pct) {
    final secs = ((r.audioDurationMs ?? 0) / 1000).toStringAsFixed(1);
    final hasAudio = r.audioPath != null && File(r.audioPath!).existsSync();
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Palette.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 2),
                child: Text(
                  _date(r.createdAt, time: true),
                  style: const TextStyle(color: Palette.muted, fontSize: 12),
                ),
              ),
              _chip(Icons.schedule_rounded, '${secs}s'),
              if (r.whisperMs != null)
                _chip(Icons.mic_none_rounded, '${r.whisperMs}ms'),
              if (r.whisperModel != null)
                _chip(Icons.graphic_eq_rounded, modelLabel(r.whisperModel!)),
              if (r.llmMs != null) _chip(Icons.bolt_rounded, '${r.llmMs}ms'),
              if (clean.isNotEmpty)
                TextButton.icon(
                  onPressed: () => setState(() => _showDiff = !_showDiff),
                  icon: const Icon(Icons.difference_outlined, size: 14),
                  label: Text(
                    _showDiff ? 'Hide diff' : 'Show diff',
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: Palette.muted,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
          if (raw.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('TRANSCRIPT (RAW)', style: labelStyle),
            const SizedBox(height: 6),
            _box(
              SelectableText(
                raw,
                style: const TextStyle(
                  color: Palette.muted,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
            ),
          ],
          if (_showDiff && clean.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'CHANGES (WHISPER → CLEANED) · $pct% CHANGED',
              style: labelStyle,
            ),
            const SizedBox(height: 6),
            _box(_DiffText(raw, clean)),
            const SizedBox(height: 6),
            const Row(
              children: [
                _Legend(color: Palette.danger, text: 'removed'),
                SizedBox(width: 12),
                _Legend(color: Palette.added, text: 'added'),
              ],
            ),
          ],
          if (r.lastError != null && r.pending) ...[
            const SizedBox(height: 10),
            Text(
              'Last error: ${r.lastError}',
              style: const TextStyle(color: Palette.danger, fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          const Text('CORRECTION', style: labelStyle),
          const SizedBox(height: 6),
          TextField(
            controller: _fix,
            maxLines: null,
            style: const TextStyle(fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (hasAudio && !r.pending)
                MenuAnchor(
                  menuChildren: [
                    for (final m in transcriptionModels)
                      MenuItemButton(
                        onPressed: () =>
                            Pipeline.instance.retranscribe(r.id, m.id),
                        child: Text(
                          m.id == r.whisperModel
                              ? '${m.label}  (used)'
                              : m.label,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                  ],
                  builder: (context, menu, _) => OutlinedButton.icon(
                    onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Transcribe again'),
                  ),
                ),
              if (r.pending || r.status == RecStatus.failed)
                OutlinedButton.icon(
                  onPressed: () async {
                    if (r.status == RecStatus.failed) {
                      await LocalDb.instance.update(r.id, {
                        'status': r.whisperOutput == null
                            ? RecStatus.queued.name
                            : RecStatus.transcribed.name,
                      });
                    }
                    await Pipeline.instance.retry(r.id);
                  },
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: const Text('Send now'),
                ),
              FilledButton.icon(
                onPressed: () => LocalDb.instance.update(r.id, {
                  'user_correction': _fix.text,
                }),
                icon: const Icon(Icons.save_outlined, size: 16),
                label: const Text('Save correction'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Palette.danger,
                  backgroundColor: Palette.dangerBg,
                  side: const BorderSide(color: Color(0x55EF4444)),
                ),
                onPressed: () async {
                  await LocalDb.instance.delete(r.id);
                  widget.onDeleted?.call();
                },
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label: const Text('Delete'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.text});
  final Color color;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 5),
      Text(text, style: const TextStyle(color: Palette.muted, fontSize: 11)),
    ],
  );
}

class _DiffText extends StatelessWidget {
  const _DiffText(this.a, this.b);
  final String a, b;
  @override
  Widget build(BuildContext context) {
    final spans = <TextSpan>[];
    for (final t in wordDiff(a, b)) {
      spans.add(switch (t.op) {
        DiffOp.equal => TextSpan(text: t.text),
        DiffOp.delete => TextSpan(
          text: t.text,
          style: const TextStyle(
            color: Palette.danger,
            backgroundColor: Palette.dangerBg,
            decoration: TextDecoration.lineThrough,
          ),
        ),
        DiffOp.insert => TextSpan(
          text: t.text,
          style: const TextStyle(
            color: Palette.added,
            backgroundColor: Palette.addedBg,
          ),
        ),
      });
    }
    return SelectableText.rich(
      TextSpan(
        style: const TextStyle(color: Palette.ink, fontSize: 13, height: 1.6),
        children: spans,
      ),
    );
  }
}
