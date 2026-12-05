import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import 'motion.dart';

/// Mochy's pressBounce (TouchFeedback.kt): squish under the finger, overshoot back on release.
class PressBounce extends StatefulWidget {
  const PressBounce({
    super.key,
    required this.child,
    this.pressedScale = 0.85,
    this.onTap,
    this.onLongPress,
    this.behavior = HitTestBehavior.opaque,
    this.semanticLabel,
  });

  final Widget child;
  final double pressedScale;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final HitTestBehavior behavior;
  final String? semanticLabel;

  @override
  State<PressBounce> createState() => _PressBounceState();
}

class _PressBounceState extends State<PressBounce> with SingleTickerProviderStateMixin {
  late final AnimationController _scale = AnimationController.unbounded(vsync: this, value: 1);

  void _down() {
    _scale.animateWith(SpringSimulation(OctoSprings.pressIn, _scale.value, widget.pressedScale, _scale.velocity));
  }

  Future<void> _up() async {
    if ((_scale.value - widget.pressedScale).abs() > 0.01) {
      await _scale.animateTo(widget.pressedScale, duration: OctoMotion.ms(70), curve: Curves.linear);
    }
    if (!mounted) return;
    _scale.animateWith(SpringSimulation(OctoSprings.pressOut, _scale.value, 1, _scale.velocity));
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget result = GestureDetector(
      behavior: widget.behavior,
      onTapDown: (_) => _down(),
      onTapUp: (_) => _up(),
      onTapCancel: _up,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
    if (widget.semanticLabel != null) {
      result = Semantics(button: true, label: widget.semanticLabel, child: result);
    }
    return result;
  }
}

/// Mochy's press3D (Press3D.kt): the surface tilts toward the finger and sinks a little.
class Press3D extends StatefulWidget {
  const Press3D({super.key, required this.child, this.maxTilt = 7, this.pressedScale = 0.97});

  final Widget child;
  final double maxTilt; // degrees
  final double pressedScale;

  @override
  State<Press3D> createState() => _Press3DState();
}

class _Press3DState extends State<Press3D> with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController.unbounded(vsync: this);
  Offset _n = Offset.zero;
  Size _size = Size.zero;

  void _to(double target) {
    _t.animateWith(SpringSimulation(OctoSprings.tilt, _t.value, target, _t.velocity));
  }

  void _track(Offset local) {
    if (_size.isEmpty) return;
    _n = Offset(
      ((local.dx / _size.width) * 2 - 1).clamp(-1.0, 1.0),
      ((local.dy / _size.height) * 2 - 1).clamp(-1.0, 1.0),
    );
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      _size = constraints.biggest;
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) {
          _track(e.localPosition);
          _to(1);
        },
        onPointerMove: (e) => _track(e.localPosition),
        onPointerUp: (_) => _to(0),
        onPointerCancel: (_) => _to(0),
        child: AnimatedBuilder(
          animation: _t,
          child: widget.child,
          builder: (context, child) {
            final t = _t.value.clamp(0.0, 1.2);
            if (t <= 0.0001) return child!;
            const toRad = 3.1415926535 / 180;
            final s = 1 - (1 - widget.pressedScale) * t;
            final distance = (_size.width.isFinite && _size.width > 0) ? _size.width * 3 : 1000.0;
            final m = Matrix4.identity()
              ..setEntry(3, 2, 1 / distance)
              ..rotateX(-_n.dy * widget.maxTilt * t * toRad)
              ..rotateY(_n.dx * widget.maxTilt * t * toRad)
              ..scaleByDouble(s, s, 1, 1);
            return Transform(transform: m, alignment: Alignment.center, child: child);
          },
        ),
      );
    });
  }
}
