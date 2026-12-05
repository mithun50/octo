import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/design/motion.dart';
import 'transport_glyphs.dart';

/// The player's 34dp round action button (SongInfoRow.kt
/// PressScaleActionButton): white 15% behind the icon, 30% when [active].
class PlayerActionButton extends StatelessWidget {
  const PlayerActionButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.label,
    this.active = false,
    this.size = 34,
    this.iconSize = 18,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String label;
  final bool active;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      onTap: onTap,
      semanticLabel: label,
      child: SizedBox.square(
        dimension: size,
        child: AnimatedContainer(
          duration: OctoMotion.ms(280),
          curve: OctoCurves.fastOutSlowIn,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: active ? 0.30 : 0.15),
          ),
          child: Icon(icon, size: iconSize, color: Colors.white.withValues(alpha: active ? 1 : 0.85)),
        ),
      ),
    );
  }
}

/// The like button: pops to 1.32 and springs back (0.3, 360) when a song is
/// liked, throwing eight small hearts (LikeBurst.kt, ui-reference.md 5).
class LikeButton extends StatefulWidget {
  const LikeButton({super.key, required this.liked, required this.onToggle});

  final bool liked;
  final VoidCallback onToggle;

  @override
  State<LikeButton> createState() => _LikeButtonState();
}

class _LikeButtonState extends State<LikeButton> with TickerProviderStateMixin {
  late final AnimationController _pop = AnimationController.unbounded(vsync: this, value: 1);
  late final AnimationController _burst = AnimationController(vsync: this);

  Future<void> _celebrate() async {
    if (!OctoMotion.enabled.value) return;
    _burst.duration = OctoMotion.ms(460);
    _burst.forward(from: 0);
    await _pop.animateTo(1.32, duration: OctoMotion.ms(140), curve: OctoCurves.pop).orCancel.catchError((Object _) {});
    if (!mounted) return;
    _pop.animateWith(SpringSimulation(OctoMotion.spring(0.3, 360), _pop.value, 1, _pop.velocity));
  }

  void _tap() {
    if (!widget.liked) _celebrate();
    widget.onToggle();
  }

  @override
  void dispose() {
    _pop.dispose();
    _burst.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        Positioned(
          left: -40,
          top: -40,
          right: -40,
          bottom: -40,
          child: IgnorePointer(
            child: CustomPaint(painter: _BurstPainter(_burst)),
          ),
        ),
        ScaleTransition(
          scale: _pop,
          child: PlayerActionButton(
            icon: widget.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            label: widget.liked ? 'Unlike' : 'Like',
            active: widget.liked,
            onTap: _tap,
          ),
        ),
      ],
    );
  }
}

Path heartPath(Rect r) {
  final w = r.width;
  final h = r.height;
  final x = r.left;
  final y = r.top;
  return Path()
    ..moveTo(x + w * 0.5, y + h * 0.92)
    ..cubicTo(x + w * 0.1, y + h * 0.62, x - w * 0.02, y + h * 0.34, x + w * 0.16, y + h * 0.16)
    ..cubicTo(x + w * 0.3, y + h * 0.02, x + w * 0.46, y + h * 0.1, x + w * 0.5, y + h * 0.24)
    ..cubicTo(x + w * 0.54, y + h * 0.1, x + w * 0.7, y + h * 0.02, x + w * 0.84, y + h * 0.16)
    ..cubicTo(x + w * 1.02, y + h * 0.34, x + w * 0.9, y + h * 0.62, x + w * 0.5, y + h * 0.92)
    ..close();
}

class _BurstPainter extends CustomPainter {
  _BurstPainter(this.t) : super(repaint: t);

  final Animation<double> t;
  static const _colors = [Color(0xFFFF2D55), Color(0xFFFF8FAB)];
  static const _travel = Cubic(0.3, 1.22, 0.5, 1);

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value;
    if (v <= 0 || v >= 1) return;
    final c = size.center(Offset.zero);
    final d = 14 + 26 * _travel.transform(v);
    final alpha = (1 - v) * (1 - v);
    for (var i = 0; i < 8; i++) {
      final a = -math.pi / 2 + i * math.pi / 4;
      final s = 14 * (0.45 + 0.35 * (1 - v)) * (i.isEven ? 1 : 0.75);
      final at = c + Offset(math.cos(a), math.sin(a)) * d;
      canvas.drawPath(
        heartPath(Rect.fromCenter(center: at, width: s, height: s)),
        Paint()..color = _colors[i % 2].withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.t != t;
}
