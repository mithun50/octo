/// Mochy's flagship transport glyphs (mochy:ui/player/flagship/TransportIcons.kt),
/// drawn from the same paths as assets/icons/transport/*.svg so they can
/// squash and run without a picture cache.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/design/motion.dart';

/// The play triangle, in its own 119.25 x 131.26 units.
final Path _playPath = Path()
  ..moveTo(108.75, 47.4435)
  ..cubicTo(122.75, 55.5264, 122.75, 75.7336, 108.75, 83.8165)
  ..lineTo(31.5, 128.417)
  ..cubicTo(17.5, 136.5, 0, 126.396, 0, 110.23)
  ..lineTo(0, 21.0297)
  ..cubicTo(0, 4.8639, 17.5, -5.23975, 31.5, 2.8432)
  ..close();
const Size _playSize = Size(119.25, 131.26);

/// One skip triangle, in its own 96.32 x 116.66 units.
final Path _skipPath = Path()
  ..moveTo(89.517, 45.7706)
  ..cubicTo(98.582, 51.69, 98.582, 64.97, 89.517, 70.8894)
  ..lineTo(23.201, 114.194)
  ..cubicTo(13.224, 120.709, 0, 113.55, 0, 101.634)
  ..lineTo(0, 15.0258)
  ..cubicTo(0, 3.11, 13.224, -4.0486, 23.201, 2.4664)
  ..close();
const Size _skipSize = Size(96.32, 116.66);
const double _skipStep = 61;
const double _pairWidth = 157.32;
const double _playShift = 12.88;

/// The flagship glyph sizes for a transport button's icon size
/// (PlayerControls.kt: SkipPairWidth 0.96, PlayTriangleHeight).
double playGlyphHeight(double iconSize) => iconSize * 0.96 * (131.26 / 157.32);
double skipGlyphWidth(double iconSize) => iconSize * 0.96;

/// Play or pause. On a change it squeezes to half size over 110 ms, swaps
/// while small, then bounces back on spring (0.34, 420).
class PlayPauseGlyph extends StatefulWidget {
  const PlayPauseGlyph({super.key, required this.playing, required this.height, this.color = Colors.white});

  final bool playing;

  /// The play triangle's height.
  final double height;
  final Color color;

  @override
  State<PlayPauseGlyph> createState() => _PlayPauseGlyphState();
}

class _PlayPauseGlyphState extends State<PlayPauseGlyph> with SingleTickerProviderStateMixin {
  late final AnimationController _squash = AnimationController.unbounded(vsync: this, value: 1);
  late final ValueNotifier<bool> _showsPause = ValueNotifier(widget.playing);
  int _gen = 0;

  @override
  void didUpdateWidget(PlayPauseGlyph old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) _swap(widget.playing);
  }

  Future<void> _swap(bool playing) async {
    final gen = ++_gen;
    if (!OctoMotion.enabled.value) {
      _showsPause.value = playing;
      return;
    }
    await _squash
        .animateTo(0.5, duration: OctoMotion.ms(110), curve: const Cubic(0.4, 0, 1, 1))
        .orCancel
        .catchError((Object _) {});
    if (!mounted || gen != _gen) return;
    _showsPause.value = playing;
    _squash.animateWith(SpringSimulation(OctoMotion.spring(0.34, 420), _squash.value, 1, _squash.velocity));
  }

  @override
  void dispose() {
    _squash.dispose();
    _showsPause.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: widget.height,
      child: CustomPaint(
        painter: _PlayPausePainter(_squash, _showsPause, widget.color),
      ),
    );
  }
}

class _PlayPausePainter extends CustomPainter {
  _PlayPausePainter(this.squash, this.showsPause, this.color) : super(repaint: Listenable.merge([squash, showsPause]));

  final Animation<double> squash;
  final ValueListenable<bool> showsPause;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.height / _playSize.height;
    final s = squash.value;
    final cx = size.width / 2;
    final cy = size.height / 2;
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    canvas.save();
    canvas.translate(cx, cy);
    canvas.scale(s, s);
    canvas.translate(-cx, -cy);
    if (showsPause.value) {
      final ph = _playSize.height * unit;
      final barW = ph * 0.29;
      final barH = ph * 0.86;
      final gap = ph * 0.145;
      final r = Radius.circular(barW / 2);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(cx - gap / 2 - barW, cy - barH / 2, barW, barH), r), paint);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(cx + gap / 2, cy - barH / 2, barW, barH), r), paint);
    } else {
      final w = _playSize.width * unit;
      final h = _playSize.height * unit;
      canvas.translate(cx + _playShift * unit - w / 2, cy - h / 2);
      canvas.scale(unit, unit);
      canvas.drawPath(_playPath, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PlayPausePainter old) =>
      old.color != color || old.squash != squash || old.showsPause != showsPause;
}

/// A skip button's cycle: each press moves it one step on a spring
/// (0.6, 320), so quick presses run together.
class SkipCycle {
  SkipCycle(TickerProvider vsync) : position = AnimationController.unbounded(vsync: vsync);

  final AnimationController position;
  int _target = 0;

  void step() {
    _target += 1;
    if (!OctoMotion.enabled.value) {
      position.value = _target.toDouble();
      return;
    }
    position.animateWith(SpringSimulation(OctoMotion.spring(0.6, 320), position.value, _target.toDouble(), position.velocity));
  }

  /// How far into the newest step it is (1 at rest).
  double get phase {
    final f = position.value - (_target - 1);
    return f >= 0 ? f : position.value - position.value.floorToDouble();
  }

  void dispose() => position.dispose();
}

/// The two skip triangles; on each step the front one runs off and shrinks,
/// the back one takes its place and a new one grows in behind.
class SkipGlyph extends StatelessWidget {
  const SkipGlyph({super.key, required this.cycle, required this.width, this.backwards = false, this.color = Colors.white});

  final SkipCycle cycle;
  final double width;
  final bool backwards;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: width * (_skipSize.height / _pairWidth),
      child: CustomPaint(painter: _SkipPainter(cycle, backwards, color)),
    );
  }
}

class _SkipPainter extends CustomPainter {
  _SkipPainter(this.cycle, this.backwards, this.color) : super(repaint: cycle.position);

  final SkipCycle cycle;
  final bool backwards;
  final Color color;

  void _triangle(Canvas canvas, double x, double y, double w, double h, double unit, double scale, double alpha) {
    if (scale <= 0.001 || alpha <= 0.001) return;
    canvas.save();
    canvas.translate(x + w / 2, y + h / 2);
    canvas.scale(scale, scale);
    canvas.translate(-(x + w / 2), -(y + h / 2));
    canvas.translate(x, y);
    canvas.scale(unit, unit);
    canvas.drawPath(_skipPath, Paint()..color = color.withValues(alpha: color.a * alpha.clamp(0.0, 1.0)));
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / _pairWidth;
    final w = _skipSize.width * unit;
    final h = _skipSize.height * unit;
    final step = _skipStep * unit;
    final left = size.width / 2 - _pairWidth * unit / 2;
    final top = size.height / 2 - h / 2;
    final f = cycle.phase < 0 ? 0.0 : cycle.phase;
    final gone = f > 1 ? 1.0 : f;
    canvas.save();
    if (backwards) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    _triangle(canvas, left, top, w, h, unit, f, (f * 2.5).clamp(0.0, 1.0));
    _triangle(canvas, left + step * f, top, w, h, unit, 1, 1);
    if (gone < 1) _triangle(canvas, left + step + step * 0.8 * gone, top, w, h, unit, 1 - gone, 1 - gone);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SkipPainter old) => old.cycle != cycle || old.backwards != backwards || old.color != color;
}

/// Shrinks what it holds while pressed, on spring (0.54, 720) to [pressedScale],
/// while the touch target itself holds still (SongInfoRow.kt PressScaleActionButton).
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    required this.child,
    required this.onTap,
    this.pressedScale = 0.86,
    this.semanticLabel,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback onTap;
  final double pressedScale;
  final String? semanticLabel;
  final bool enabled;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> with SingleTickerProviderStateMixin {
  late final AnimationController _scale = AnimationController.unbounded(vsync: this, value: 1);

  void _to(double target) {
    _scale.animateWith(SpringSimulation(OctoMotion.spring(0.54, 720), _scale.value, target, _scale.velocity));
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      excludeSemantics: widget.semanticLabel != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.enabled ? (_) => _to(widget.pressedScale) : null,
        onTapUp: widget.enabled ? (_) => _to(1) : null,
        onTapCancel: () => _to(1),
        onTap: widget.enabled ? widget.onTap : null,
        child: ScaleTransition(scale: _scale, child: widget.child),
      ),
    );
  }
}
