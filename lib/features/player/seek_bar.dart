import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/design/motion.dart';
import '../../core/design/theme.dart';
import 'player_state.dart';

/// Mochy's default seek bar (PlayerProgressSlider.kt, SeekBarStyles.kt): a
/// 28dp touch row with no thumb, 7dp thick at rest and 14dp held on spring
/// (0.72, 520). Dragging past either end stretches it up to 26dp, springing
/// back on (0.45, 420). The times under it drop 4dp and grow 10% while held.
///
/// It repaints from [clock] alone, so a moving position never rebuilds the
/// player around it.
class SeekBar extends StatefulWidget {
  const SeekBar({super.key, required this.clock, required this.onSeek, this.horizontalPadding = 32});

  final PlaybackClock clock;
  final ValueChanged<Duration> onSeek;
  final double horizontalPadding;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> with TickerProviderStateMixin {
  late final AnimationController _expand = AnimationController.unbounded(vsync: this);
  late final AnimationController _stretch = AnimationController.unbounded(vsync: this);
  final ValueNotifier<double?> _scrub = ValueNotifier(null);
  final ValueNotifier<int> _shownSecond = ValueNotifier(0);
  final ValueNotifier<int> _totalSecond = ValueNotifier(0);
  final ValueNotifier<bool> _remaining = ValueNotifier(false);
  double? _pending;
  Timer? _pendingTimer;
  int _pointers = 0;

  static const _stretchMax = 26.0;

  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_onClock);
    _scrub.addListener(_onClock);
    _onClock();
  }

  @override
  void didUpdateWidget(SeekBar old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) {
      old.clock.removeListener(_onClock);
      widget.clock.addListener(_onClock);
    }
  }

  Duration get _duration => widget.clock.duration ?? Duration.zero;

  double _fractionNow() {
    final d = _duration.inMilliseconds;
    if (d <= 0) return 0;
    final scrub = _scrub.value;
    if (scrub != null) return scrub;
    final pending = _pending;
    if (pending != null) return pending;
    return (widget.clock.now.inMilliseconds / d).clamp(0.0, 1.0);
  }

  void _onClock() {
    final pending = _pending;
    if (pending != null && _scrub.value == null) {
      // the player has caught up once it reports within 1.5 s of the seek
      final target = pending * _duration.inMilliseconds;
      if ((widget.clock.reported.inMilliseconds - target).abs() < 1500) _clearPending();
    }
    final second = (_fractionNow() * _duration.inMilliseconds) ~/ 1000;
    _shownSecond.value = second;
    _totalSecond.value = _duration.inSeconds;
  }

  void _clearPending() {
    _pendingTimer?.cancel();
    _pending = null;
  }

  void _springExpand(double target) {
    _expand.animateWith(SpringSimulation(OctoMotion.spring(0.72, 520), _expand.value, target, _expand.velocity));
  }

  double _fractionAt(double x, double width) {
    final track = width - widget.horizontalPadding * 2;
    if (track <= 0) return 0;
    return ((x - widget.horizontalPadding) / track).clamp(0.0, 1.0);
  }

  double _overshoot(double x, double width) {
    final left = widget.horizontalPadding;
    final right = width - widget.horizontalPadding;
    final over = x < left ? x - left : (x > right ? x - right : 0.0);
    // rubber band: follows the finger at first, never past the reach
    return _stretchMax * over / (_stretchMax + over.abs());
  }

  void _commit(double fraction) {
    final d = _duration;
    if (d <= Duration.zero) return;
    _pending = fraction;
    _pendingTimer?.cancel();
    _pendingTimer = Timer(const Duration(milliseconds: 1500), () {
      _pending = null;
      if (mounted) _onClock();
    });
    widget.onSeek(Duration(milliseconds: (fraction * d.inMilliseconds).round()));
  }

  void _releaseStretch() {
    if (_stretch.value == 0) return;
    _stretch.animateWith(SpringSimulation(OctoMotion.spring(0.45, 420), _stretch.value, 0, 0));
  }

  @override
  void dispose() {
    widget.clock.removeListener(_onClock);
    _pendingTimer?.cancel();
    _expand.dispose();
    _stretch.dispose();
    _scrub.dispose();
    _shownSecond.dispose();
    _totalSecond.dispose();
    _remaining.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(builder: (context, constraints) {
          final width = constraints.maxWidth;
          return Listener(
            onPointerDown: (_) {
              _pointers++;
              _springExpand(1);
            },
            onPointerUp: (_) {
              _pointers = math.max(0, _pointers - 1);
              if (_pointers == 0) _springExpand(0);
            },
            onPointerCancel: (_) {
              _pointers = math.max(0, _pointers - 1);
              if (_pointers == 0) _springExpand(0);
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => _commit(_fractionAt(d.localPosition.dx, width)),
              onHorizontalDragStart: (d) {
                _stretch.stop();
                _scrub.value = _fractionAt(d.localPosition.dx, width);
              },
              onHorizontalDragUpdate: (d) {
                _scrub.value = _fractionAt(d.localPosition.dx, width);
                _stretch.value = _overshoot(d.localPosition.dx, width);
              },
              onHorizontalDragEnd: (_) {
                final f = _scrub.value;
                if (f != null) _commit(f);
                _scrub.value = null;
                _releaseStretch();
              },
              onHorizontalDragCancel: () {
                _scrub.value = null;
                _releaseStretch();
              },
              child: Semantics(
                slider: true,
                label: 'Seek',
                child: SizedBox(
                  height: 28,
                  width: double.infinity,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: SeekBarPainter(
                        fraction: _fractionNow,
                        expand: _expand,
                        stretch: _stretch,
                        repaint: Listenable.merge([widget.clock, _scrub, _expand, _stretch]),
                        padding: widget.horizontalPadding,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding + 4),
          child: AnimatedBuilder(
            animation: Listenable.merge([_expand, _stretch]),
            builder: (context, _) {
              final open = _expand.value;
              final alpha = (0.85 + 0.15 * open).clamp(0.0, 1.0);
              final style = octoText(12, 16, color: Colors.white.withValues(alpha: alpha));
              final s = 1 + 0.1 * open;
              Widget lift(Widget child, Alignment pivot, double dx) => Transform(
                    alignment: pivot,
                    transform: Matrix4.identity()
                      ..translateByDouble(dx, 4 * open, 0, 1)
                      ..scaleByDouble(s, s, 1, 1),
                    child: child,
                  );
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  lift(
                    ValueListenableBuilder<int>(
                      valueListenable: _shownSecond,
                      builder: (context, sec, _) => Text(formatClock(Duration(seconds: sec)), style: style),
                    ),
                    Alignment.centerLeft,
                    math.min(_stretch.value, 0),
                  ),
                  lift(
                    GestureDetector(
                      onTap: () => _remaining.value = !_remaining.value,
                      child: ListenableBuilder(
                        listenable: Listenable.merge([_shownSecond, _remaining, _totalSecond]),
                        builder: (context, _) {
                          final total = Duration(seconds: _totalSecond.value);
                          final text = _remaining.value
                              ? '-${formatClock(total - Duration(seconds: _shownSecond.value))}'
                              : formatClock(total);
                          return Text(text, style: style);
                        },
                      ),
                    ),
                    Alignment.centerRight,
                    math.max(_stretch.value, 0),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Paints the bar: inactive track white 24%, played part white, round ends.
class SeekBarPainter extends CustomPainter {
  SeekBarPainter({
    required this.fraction,
    required this.expand,
    required this.stretch,
    required Listenable repaint,
    required this.padding,
  }) : super(repaint: repaint);

  final double Function() fraction;
  final ValueListenable<double> expand;
  final ValueListenable<double> stretch;
  final double padding;

  @override
  void paint(Canvas canvas, Size size) {
    final open = expand.value.clamp(0.0, 1.4);
    final s = stretch.value;
    final pull = (s.abs() / 26).clamp(0.0, 1.0);
    final h = (7 + 7 * open) * (1 - 0.18 * pull);
    final y = size.height / 2;
    var left = padding;
    var right = size.width - padding;
    if (s > 0) right += s;
    if (s < 0) left += s;
    if (right - left < h) return;
    final f = fraction().clamp(0.0, 1.0);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = h;
    canvas.drawLine(Offset(left + h / 2, y), Offset(right - h / 2, y), paint..color = const Color(0x3DFFFFFF));
    final end = math.max(left + h / 2, left + h / 2 + (right - left - h) * f);
    canvas.drawLine(Offset(left + h / 2, y), Offset(end, y), paint..color = Colors.white);
  }

  @override
  bool shouldRepaint(SeekBarPainter old) => old.padding != padding || old.fraction != fraction;
}
