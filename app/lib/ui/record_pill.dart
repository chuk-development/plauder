import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../recorder.dart';

/// The recording pill of the Linux overlay, inside the app: red dot, live
/// level bars, elapsed time; "Writing" with a spinner after stop.
/// Same colours as lib/ui/overlay.dart and the Android bubble.
class RecordPill extends StatefulWidget {
  const RecordPill({super.key, required this.onTap, this.height = 52});
  final VoidCallback onTap;
  final double height;
  @override
  State<RecordPill> createState() => _RecordPillState();
}

class _RecordPillState extends State<RecordPill>
    with SingleTickerProviderStateMixin {
  static const bg = Color(0xFF1B1A17);
  static const fg = Color(0xFFF2EFE7);
  static const lilac = Color(0xFFCBB9FF);
  static const red = Color(0xFFE5675A);
  static const _bars = 32;

  final List<double> _levels = List.filled(_bars, 0.0, growable: true);
  final _sw = Stopwatch();
  StreamSubscription<DictationState>? _stateSub;
  StreamSubscription<Object>? _amp;
  Timer? _tick;
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    _stateSub = Dictation.instance.states.listen(_onState);
    _onState(Dictation.instance.state);
  }

  void _onState(DictationState s) {
    if (s == DictationState.recording && _amp == null) {
      _levels.fillRange(0, _bars, 0);
      _sw
        ..reset()
        ..start();
      _amp = Dictation.instance.amplitude().listen((a) {
        final v = ((a.current + 50) / 40).clamp(0.0, 1.0);
        if (!mounted) return;
        setState(() {
          _levels.removeAt(0);
          _levels.add(v);
        });
      });
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (mounted) setState(() {});
      });
    } else if (s != DictationState.recording) {
      _sw.stop();
      _amp?.cancel();
      _amp = null;
      _tick?.cancel();
    }
    if (s == DictationState.processing) {
      _spin.repeat();
    } else {
      _spin.stop();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _amp?.cancel();
    _tick?.cancel();
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final busy = Dictation.instance.state == DictationState.processing;
    final secs = _sw.elapsed.inSeconds;
    final time = '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
    final h = widget.height;
    return Semantics(
      button: true,
      label: busy ? 'Writing' : 'Stop recording',
      child: GestureDetector(
        onTap: busy ? null : widget.onTap,
        child: Container(
          height: h,
          padding: EdgeInsets.symmetric(horizontal: h * 0.36),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(h / 2),
            border: Border.all(color: const Color(0x33FFFFFF)),
            boxShadow: const [
              BoxShadow(color: Color(0x99000000), blurRadius: 24),
            ],
          ),
          child: busy
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: AnimatedBuilder(
                        animation: _spin,
                        builder: (_, _) =>
                            CustomPaint(painter: _ArcPainter(_spin.value, fg)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      'Writing',
                      style: TextStyle(color: fg, fontSize: 15, height: 1),
                    ),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(
                        color: red,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: h * 0.6,
                        child: CustomPaint(
                          painter: _BarsPainter(List.of(_levels), lilac),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      time,
                      style: const TextStyle(
                        color: fg,
                        fontSize: 15,
                        height: 1,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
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
