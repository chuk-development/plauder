import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../db.dart';
import '../pipeline.dart';
import '../platform/android_bridge.dart';
import '../platform/linux_host.dart';
import '../recorder.dart';
import 'settings_page.dart';
import 'theme.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  List<Recording> _items = [];
  StreamSubscription<int>? _sub;
  StreamSubscription<DictationState>? _stateSub;
  Timer? _poll;
  bool _a11yOn = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _sub = Pipeline.instance.changes.listen((_) => _refresh());
    _stateSub = Dictation.instance.states.listen((_) => setState(() {}));
    // The Android service engine writes to the same DB; poll lightly.
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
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
    // Flutter's own clipboard first (the focused GTK window sets it, always
    // allowed). On Linux also wl-copy/xclip, so it survives closing the app.
    await AndroidBridge.copy(text);
    if (Platform.isLinux) await LinuxHost.copy(text);
    _snack('Kopiert');
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final pending = _items.where((r) => r.pending).length;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        title: Text('Plauder', style: display(context, size: 34)),
        actions: [
          IconButton(
            tooltip: 'Einstellungen',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const SettingsPage())),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (Platform.isAndroid && !_a11yOn)
                    _SetupCard(onDone: _checkSetup),
                  ValueListenableBuilder<ApiFailure?>(
                    valueListenable: Pipeline.instance.blocked,
                    builder: (_, f, _) =>
                        f == null ? const SizedBox() : _BlockedBanner(f),
                  ),
                  if (pending > 0) _PendingBanner(count: pending),
                  _RecordButton(
                    state: Dictation.instance.state,
                    onTap: _toggle,
                  ),
                  if (Platform.isLinux)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        'Tastenkürzel auf  plauder toggle  legen. Der Knopf hier steuert denselben Dienst.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.muted, fontSize: 13),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  'Noch keine Diktate.',
                  style: TextStyle(color: p.muted, fontSize: 15),
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: _items.length,
              itemBuilder: (c, i) {
                final r = _items[i];
                final showDay =
                    i == 0 || !_sameDay(_items[i - 1].createdAt, r.createdAt);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showDay) _DayHeader(r.createdAt),
                    _HistoryRow(
                      r: r,
                      onCopy: () => _copy(r.text),
                      onOpen: () => _openDetail(r),
                    ),
                  ],
                );
              },
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 40)),
        ],
      ),
    );
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Future<void> _openDetail(Recording r) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Palette.of(context).surface,
      builder: (_) => _Detail(r: r, onCopy: _copy),
    );
    _refresh();
  }
}

class _RecordButton extends StatelessWidget {
  const _RecordButton({required this.state, required this.onTap});
  final DictationState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final rec = state == DictationState.recording;
    final busy = state == DictationState.processing;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: rec ? p.accentInk : p.ink,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: busy ? null : onTap,
          child: SizedBox(
            height: 60,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: busy
                      ? CircularProgressIndicator(strokeWidth: 2.2, color: p.bg)
                      : Icon(
                          rec ? Icons.stop_rounded : Icons.mic_rounded,
                          color: p.bg,
                          size: 24,
                        ),
                ),
                const SizedBox(width: 10),
                Text(
                  busy
                      ? 'Wird geschrieben'
                      : rec
                      ? 'Fertig'
                      : 'Diktieren',
                  style: TextStyle(
                    color: p.bg,
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SetupCard extends StatelessWidget {
  const _SetupCard({required this.onDone});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: p.accent,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('In jeder App diktieren', style: display(context, size: 24)),
          const SizedBox(height: 6),
          Text(
            'Schalte Plauder unter Bedienungshilfen ein. Dann erscheint neben '
            'jedem Textfeld eine kleine Blase. Tippen, sprechen, nochmal '
            'tippen: der Text steht im Feld.',
            style: TextStyle(color: p.ink, height: 1.4),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: () async {
              await Dictation.instance.hasPermission();
              await AndroidBridge.openAccessibilitySettings();
              onDone();
            },
            child: const Text('Bedienungshilfe einschalten'),
          ),
        ],
      ),
    );
  }
}

class _BlockedBanner extends StatelessWidget {
  const _BlockedBanner(this.f);
  final ApiFailure f;
  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final text = switch (f) {
      ApiFailure.auth =>
        'Anmeldung abgelaufen. Deine Diktate warten, bis du '
            'dich neu anmeldest.',
      ApiFailure.payment =>
        'Kein Guthaben auf deinem chuk.chat-Konto. Die '
            'Diktate warten in der Warteschlange.',
      _ => '',
    };
    if (text.isEmpty) return const SizedBox();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: p.danger.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(text, style: TextStyle(color: p.danger, height: 1.35)),
    );
  }
}

class _PendingBanner extends StatelessWidget {
  const _PendingBanner({required this.count});
  final int count;
  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.cloud_off_rounded, size: 18, color: p.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              count == 1
                  ? '1 Diktat ist sicher gespeichert und wird gesendet, sobald Netz da ist.'
                  : '$count Diktate sind sicher gespeichert und werden gesendet, sobald Netz da ist.',
              style: TextStyle(color: p.muted, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader(this.d);
  final DateTime d;
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    final label = diff == 0
        ? 'Heute'
        : diff == 1
        ? 'Gestern'
        : '${d.day}.${d.month}.${d.year}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 6),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          color: Palette.of(context).muted,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.r,
    required this.onCopy,
    required this.onOpen,
  });
  final Recording r;
  final VoidCallback onCopy;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = r.createdAt;
    final time =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final String body;
    if (r.status == RecStatus.failed) {
      body = 'Fehlgeschlagen: ${r.lastError ?? ''}';
    } else if (r.text.isEmpty) {
      body = r.attempts > 0
          ? 'Wartet auf Netz (${r.attempts}. Versuch)'
          : 'Wird geschrieben';
    } else {
      body = r.text;
    }
    return InkWell(
      onTap: onOpen,
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: p.line)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 52,
              height: 22,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  time,
                  style: TextStyle(color: p.muted, fontSize: 13, height: 1),
                ),
              ),
            ),
            Expanded(
              child: Text(
                body,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  height: 22 / 15,
                  color: r.text.isEmpty ? p.muted : p.ink,
                  fontStyle: r.text.isEmpty
                      ? FontStyle.italic
                      : FontStyle.normal,
                ),
              ),
            ),
            if (r.text.isNotEmpty)
              SizedBox(
                width: 40,
                height: 22,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  tooltip: 'Kopieren',
                  icon: Icon(Icons.content_copy_rounded, color: p.muted),
                  onPressed: onCopy,
                ),
              )
            else
              const SizedBox(width: 40),
          ],
        ),
      ),
    );
  }
}

class _Detail extends StatefulWidget {
  const _Detail({required this.r, required this.onCopy});
  final Recording r;
  final Future<void> Function(String) onCopy;
  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  late final _edit = TextEditingController(text: widget.r.text);

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final r = widget.r;
    final secs = ((r.audioDurationMs ?? 0) / 1000).toStringAsFixed(1);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Diktat', style: display(context, size: 28)),
            const SizedBox(height: 4),
            Text(
              '$secs s Audio'
              '${r.whisperMs != null ? ' · Whisper ${r.whisperMs} ms' : ''}'
              '${r.llmMs != null ? ' · LLM ${r.llmMs} ms' : ''}',
              style: TextStyle(color: p.muted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _edit,
              maxLines: null,
              decoration: const InputDecoration(hintText: 'Text'),
            ),
            if (r.whisperOutput != null && r.whisperOutput != r.text) ...[
              const SizedBox(height: 14),
              Text(
                'ROH (WHISPER)',
                style: TextStyle(
                  color: p.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 4),
              SelectableText(
                r.whisperOutput!,
                style: TextStyle(color: p.muted, height: 1.4),
              ),
            ],
            if (r.lastError != null) ...[
              const SizedBox(height: 12),
              Text(
                'Letzter Fehler: ${r.lastError}',
                style: TextStyle(color: p.danger, fontSize: 13),
              ),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton(
                  onPressed: () => widget.onCopy(_edit.text),
                  child: const Text('Kopieren'),
                ),
                if (_edit.text != r.text || r.userCorrection != null)
                  OutlinedButton(
                    onPressed: () async {
                      await LocalDb.instance.update(r.id, {
                        'user_correction': _edit.text,
                      });
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Korrektur speichern'),
                  ),
                if (r.pending || r.status == RecStatus.failed)
                  OutlinedButton(
                    onPressed: () async {
                      if (r.status == RecStatus.failed) {
                        await LocalDb.instance.update(r.id, {
                          'status': r.whisperOutput == null
                              ? RecStatus.queued.name
                              : RecStatus.transcribed.name,
                        });
                      }
                      await Pipeline.instance.retry(r.id);
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Jetzt senden'),
                  ),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(foregroundColor: p.danger),
                  onPressed: () async {
                    await LocalDb.instance.delete(r.id);
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('Löschen'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
