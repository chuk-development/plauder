import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../platform/linux_host.dart';
import '../recorder.dart';

/// Must match kOverlayWidth/kOverlayHeight in linux/runner/my_application.cc:
/// the window is exactly the pill, no transparent margin around it.
const double kOverlayWidth = 208;
const double kOverlayHeight = 44;

const _window = MethodChannel('plauder/window');

/// The Linux overlay: a small dark pill at the bottom of the screen while
/// recording. Live level bars, elapsed time, then a spinner while the text
/// is written. It never takes focus.
class OverlayApp extends StatefulWidget {
  const OverlayApp({super.key});
  @override
  State<OverlayApp> createState() => _OverlayAppState();
}

class _OverlayAppState extends State<OverlayApp> {
  static const _bars = 22;
  final List<double> _levels = List.filled(_bars, 0.0, growable: true);
  StreamSubscription<Object>? _amp;
  Timer? _tick;
  Timer? _hideTimer;
  final _sw = Stopwatch();
  OverlayStatus _status = OverlayStatus.hidden;

  @override
  void initState() {
    super.initState();
    LinuxHost.status.addListener(_onStatus);
  }

  void _onStatus() {
    final s = LinuxHost.status.value;
    setState(() => _status = s);
    _hideTimer?.cancel();
    switch (s) {
      case OverlayStatus.recording:
        _levels.fillRange(0, _bars, 0);
        _sw
          ..reset()
          ..start();
        _amp?.cancel();
        _amp = Dictation.instance.amplitude().listen((a) {
          // dBFS -> 0..1. Speech sits around -35..-10 dB.
          final v = ((a.current + 50) / 40).clamp(0.0, 1.0);
          setState(() {
            _levels.removeAt(0);
            _levels.add(v);
          });
        });
        _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
          if (mounted) setState(() {});
        });
        _showAtCursor();
      case OverlayStatus.busy:
        _stopMeter();
        _window.invokeMethod('show').then((_) => _redraw());
      case OverlayStatus.saved:
      case OverlayStatus.copied:
      case OverlayStatus.sentLate:
      case OverlayStatus.error:
        _stopMeter();
        _window.invokeMethod('show').then((_) => _redraw());
        _hideTimer = Timer(const Duration(milliseconds: 1800), () {
          LinuxHost.status.value = OverlayStatus.hidden;
        });
      case OverlayStatus.hidden:
        _stopMeter();
        _window.invokeMethod('hide');
    }
  }

  /// Shows the pill. Layer shell (dwl, sway, ...): the compositor puts it
  /// on the focused monitor. KWin: a plain window that follows the mouse;
  /// Wayland apps cannot see the pointer outside their own windows, KWin
  /// can (`kdotool`).
  Future<void> _showAtCursor() async {
    if (await _mode != 'window') {
      await _window.invokeMethod('show');
      _redraw();
      return;
    }
    final pos = await LinuxHost.cursorPosition();
    final res = await _window.invokeMethod<Map<Object?, Object?>>(
      'show',
      pos == null ? null : {'x': pos.$1, 'y': pos.$2},
    );
    final x = res?['x'], y = res?['y'];
    if (x is int && y is int) await LinuxHost.movePill(x, y);
  }

  /// A freshly mapped layer surface needs a new frame; a static label
  /// would not ask for one by itself.
  void _redraw() {
    if (!mounted) return;
    setState(() {});
    Future<void>.delayed(const Duration(milliseconds: 60), () {
      if (mounted) setState(() {});
    });
  }

  late final Future<String?> _mode = _window
      .invokeMethod<String>('mode')
      .catchError((Object _) => 'window');

  void _stopMeter() {
    _amp?.cancel();
    _amp = null;
    _tick?.cancel();
    _sw.stop();
  }

  @override
  void dispose() {
    LinuxHost.status.removeListener(_onStatus);
    _stopMeter();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF1B1A17);
    const fg = Color(0xFFF2EFE7);
    const lilac = Color(0xFFCBB9FF);
    final secs = _sw.elapsed.inSeconds;
    final time = '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';

    Widget content;
    switch (_status) {
      case OverlayStatus.recording:
        content = Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const _Dot(color: Color(0xFFE5675A)),
            const SizedBox(width: 10),
            Expanded(
              child: _Bars(levels: _levels, color: lilac),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 34,
              child: Text(
                time,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: fg,
                  fontSize: 12,
                  height: 1,
                  fontFamily: 'Figtree',
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        );
      case OverlayStatus.busy:
        content = const _Label(text: 'Writing', busy: true, color: fg);
      case OverlayStatus.saved:
        content = const _Label(text: 'Saved, sends when online', color: fg);
      case OverlayStatus.copied:
        content = const _Label(text: 'Copied to clipboard', color: fg);
      case OverlayStatus.sentLate:
        content = const _Label(text: 'Saved dictation sent, copied', color: fg);
      case OverlayStatus.error:
        content = _Label(text: LinuxHost.lastError ?? 'Error', color: fg);
      case OverlayStatus.hidden:
        content = const SizedBox();
    }

    // Idle: draw nothing. The window stays mapped (see my_application.cc),
    // so a transparent frame is what "hidden" means.
    if (_status == OverlayStatus.hidden) {
      return const Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox.shrink(),
      );
    }
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: Container(
          width: kOverlayWidth,
          height: kOverlayHeight,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(kOverlayHeight / 2),
            border: Border.all(color: const Color(0x33FFFFFF)),
          ),
          child: content,
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _Bars extends StatelessWidget {
  const _Bars({required this.levels, required this.color});
  final List<double> levels;
  final Color color;
  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.fromHeight(24),
    painter: _BarsPainter(List.of(levels), color),
  );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.levels, this.color);
  final List<double> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final n = levels.length;
    final step = size.width / n;
    final w = math.max(2.0, step * 0.5);
    final p = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w;
    final mid = size.height / 2;
    for (var i = 0; i < n; i++) {
      final h = math.max(w, levels[i] * size.height);
      final x = step * i + step / 2;
      canvas.drawLine(
        Offset(x, mid - h / 2 + w / 2),
        Offset(x, mid + h / 2 - w / 2),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => true;
}

class _Label extends StatelessWidget {
  const _Label({required this.text, required this.color, this.busy = false});
  final String text;
  final Color color;
  final bool busy;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      if (busy) ...[
        SizedBox(width: 14, height: 14, child: _Spinner(color: color)),
        const SizedBox(width: 10),
      ],
      Flexible(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: color,
            fontSize: 13,
            height: 1,
            fontFamily: 'Figtree',
          ),
        ),
      ),
    ],
  );
}

class _Spinner extends StatefulWidget {
  const _Spinner({required this.color});
  final Color color;
  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (_, _) =>
        CustomPaint(painter: _ArcPainter(_c.value, widget.color)),
  );
}

class _ArcPainter extends CustomPainter {
  _ArcPainter(this.t, this.color);
  final double t;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(Offset.zero & size, t * 2 * math.pi, 4.4, false, p);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.t != t;
}
