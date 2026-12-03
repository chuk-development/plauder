import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../db.dart';
import '../pipeline.dart';
import 'history_tab.dart';
import 'theme.dart';

/// Phone home screen, built after the Wispr Flow app: a big stats card you
/// can swipe, then the dictations grouped by day in one card per day.
class PhoneHome extends StatelessWidget {
  const PhoneHome({
    super.key,
    required this.items,
    required this.onCopy,
    this.header,
  });
  final List<Recording> items;
  final Future<void> Function(String) onCopy;
  final Widget? header;

  static int words(String s) =>
      s.trim().isEmpty ? 0 : s.trim().split(RegExp(r'\s+')).length;

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<Recording>>{};
    for (final r in items.take(200)) {
      groups.putIfAbsent(_day(r.createdAt), () => []).add(r);
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
      children: [
        ?header,
        _StatsCard(items: items),
        if (items.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 40, 8, 0),
            child: Text(
              'No dictations yet.\nTap the mic to start.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Palette.muted, fontSize: 15, height: 1.5),
            ),
          ),
        for (final e in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
            child: Text(
              e.key,
              style: const TextStyle(
                color: Palette.muted,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Container(
            decoration: card(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < e.value.length; i++) ...[
                  if (i > 0)
                    const Divider(
                      height: 1,
                      thickness: 1,
                      indent: 16,
                      endIndent: 16,
                      color: Palette.line,
                    ),
                  _Entry(
                    r: e.value[i],
                    onTap: () => _openDetails(context, e.value[i].id),
                    onCopy: onCopy,
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  void _openDetails(BuildContext context, int id) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _DetailSheet(id: id, onCopy: onCopy),
    );
  }

  static String _day(DateTime t) {
    final now = DateTime.now();
    final d = DateTime(t.year, t.month, t.day);
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(d).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const mo = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${wd[t.weekday - 1]}, ${mo[t.month - 1]} ${t.day}';
  }
}

String _clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Big number in a serif face, one line under it. Swipe for the next.
class _StatsCard extends StatefulWidget {
  const _StatsCard({required this.items});
  final List<Recording> items;
  @override
  State<_StatsCard> createState() => _StatsCardState();
}

class _StatsCardState extends State<_StatsCard> {
  final _pages = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    var words = 0;
    var spokenWords = 0;
    var ms = 0;
    for (final r in items) {
      final w = PhoneHome.words(r.text);
      words += w;
      if (w > 0 && (r.audioDurationMs ?? 0) > 0) {
        spokenWords += w;
        ms += r.audioDurationMs!;
      }
    }
    final wpm = ms == 0 ? 0 : (spokenWords / (ms / 60000)).round();
    final now = DateTime.now();
    final today = items
        .where(
          (r) =>
              r.createdAt.year == now.year &&
              r.createdAt.month == now.month &&
              r.createdAt.day == now.day,
        )
        .length;
    final waiting = items.where((r) => r.pending).length;

    final stats = [
      (
        _thousands(words),
        words == 1 ? 'word' : 'words',
        "you've dictated so far.",
      ),
      ('$wpm', 'wpm', 'Your speaking speed.\nTyping is about 40 wpm.'),
      (
        '$today',
        'today',
        waiting > 0
            ? '$waiting waiting on this device to send.'
            : 'dictations since midnight.',
      ),
    ];

    return Column(
      children: [
        Container(
          height: 168,
          decoration: card(color: Palette.raised),
          clipBehavior: Clip.antiAlias,
          child: PageView(
            controller: _pages,
            onPageChanged: (i) => setState(() => _page = i),
            children: [
              for (final s in stats)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${s.$1} ${s.$2}',
                          style: const TextStyle(
                            fontFamily: 'serif',
                            fontSize: 52,
                            height: 1.1,
                            color: Palette.accent,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        s.$3,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          color: Palette.ink,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < stats.length; i++)
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i == _page ? Palette.muted : Palette.line,
                ),
              ),
          ],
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

class _Entry extends StatelessWidget {
  const _Entry({required this.r, required this.onTap, required this.onCopy});
  final Recording r;
  final VoidCallback onTap;
  final Future<void> Function(String) onCopy;

  @override
  Widget build(BuildContext context) {
    final text = r.text;
    final String? note = switch (r) {
      _ when r.status == RecStatus.failed => 'Failed',
      _ when text.isEmpty && r.pending =>
        r.attempts > 0 ? 'Saved, waiting for network' : 'Writing…',
      _ when text.isEmpty => 'No speech found',
      _ => null,
    };
    return InkWell(
      onTap: onTap,
      onLongPress: text.isEmpty ? null : () => onCopy(text),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              note ?? text,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                height: 1.45,
                color: note == null ? Palette.ink : Palette.muted,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _clock(r.createdAt.toLocal()),
              style: const TextStyle(color: Palette.faint, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full card of one dictation (raw text, diff, correction, actions).
class _DetailSheet extends StatefulWidget {
  const _DetailSheet({required this.id, required this.onCopy});
  final int id;
  final Future<void> Function(String) onCopy;
  @override
  State<_DetailSheet> createState() => _DetailSheetState();
}

class _DetailSheetState extends State<_DetailSheet> {
  Recording? _r;
  StreamSubscription<int>? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = Pipeline.instance.changes.listen((_) => _load());
  }

  Future<void> _load() async {
    final r = await LocalDb.instance.get(widget.id);
    if (mounted) setState(() => _r = r);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _Grabber(),
                if (r != null)
                  HistoryCard(
                    r: r,
                    open: true,
                    onToggle: () => Navigator.pop(context),
                    onCopy: widget.onCopy,
                    onDeleted: () => Navigator.pop(context),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Grabber extends StatelessWidget {
  const _Grabber();
  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 36,
      height: 4,
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Palette.line,
        borderRadius: BorderRadius.circular(2),
      ),
    ),
  );
}
