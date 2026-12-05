import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../../core/design/motion.dart';
import 'music_style.dart';

/// A row that can be swiped sideways (SwipeActions.kt): right to add to the queue (#34C759),
/// left to like (#FF375F). Past the threshold (30% of the width, 100 to 150dp) the row resists
/// at 35%; letting go there runs the action, and the row springs back either way.
class SwipeActions extends StatefulWidget {
  const SwipeActions({
    super.key,
    required this.child,
    this.onSwipeRight,
    this.onSwipeLeft,
    this.rightIcon = Icons.queue_music_rounded,
    this.leftIcon = Icons.favorite_rounded,
    this.rightColor = MusicColors.queueSwipe,
    this.leftColor = MusicColors.likeSwipe,
  });

  final Widget child;

  /// Swiped to the right.
  final VoidCallback? onSwipeRight;

  /// Swiped to the left.
  final VoidCallback? onSwipeLeft;
  final IconData rightIcon;
  final IconData leftIcon;
  final Color rightColor;
  final Color leftColor;

  /// The trigger distance for a row [width] wide.
  static double thresholdFor(double width) => (width * 0.3).clamp(100.0, 150.0);

  @override
  State<SwipeActions> createState() => _SwipeActionsState();
}

class _SwipeActionsState extends State<SwipeActions> with SingleTickerProviderStateMixin {
  late final AnimationController _x = AnimationController.unbounded(vsync: this);
  double _drag = 0;
  double _width = 1;
  bool _armed = false;

  double get _threshold => SwipeActions.thresholdFor(_width);

  /// Finger travel to row offset: 1:1 up to the threshold, then 35%.
  double _offsetFor(double drag) {
    final t = _threshold;
    final a = drag.abs();
    final o = a <= t ? a : t + (a - t) * 0.35;
    return drag.sign * o;
  }

  void _update(DragUpdateDetails d) {
    var next = _drag + d.delta.dx;
    if (widget.onSwipeRight == null && next > 0) next = 0;
    if (widget.onSwipeLeft == null && next < 0) next = 0;
    _drag = next;
    _x.value = _offsetFor(_drag);
    final armed = _drag.abs() >= _threshold;
    if (armed != _armed) {
      _armed = armed;
      if (armed) HapticFeedback.selectionClick();
    }
  }

  void _end(DragEndDetails d) {
    if (_armed) {
      if (_drag > 0) {
        widget.onSwipeRight?.call();
      } else {
        widget.onSwipeLeft?.call();
      }
      HapticFeedback.mediumImpact();
    }
    _drag = 0;
    _armed = false;
    _x.animateWith(SpringSimulation(OctoMotion.spring(0.8, 500), _x.value, 0, d.primaryVelocity ?? 0));
  }

  @override
  void dispose() {
    _x.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onSwipeLeft == null && widget.onSwipeRight == null) return widget.child;
    return LayoutBuilder(builder: (context, constraints) {
      _width = constraints.maxWidth.isFinite ? constraints.maxWidth : 400;
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: _update,
        onHorizontalDragEnd: _end,
        onHorizontalDragCancel: () => _end(DragEndDetails(primaryVelocity: 0)),
        child: AnimatedBuilder(
          animation: _x,
          child: widget.child,
          builder: (context, child) {
            final x = _x.value;
            final right = x > 0;
            final progress = (x.abs() / _threshold).clamp(0.0, 1.0);
            final color = right ? widget.rightColor : widget.leftColor;
            final showing = x.abs() >= 0.5;
            return Stack(
              children: [
                Positioned.fill(
                  child: showing
                      ? ColoredBox(
                          // a colour veil that deepens with the drag, no opacity layer
                          color: Color.lerp(const Color(0x00000000), color, 0.25 + 0.75 * progress)!,
                          child: Align(
                            alignment: right ? Alignment.centerLeft : Alignment.centerRight,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 26),
                              child: Transform.scale(
                                scale: 0.7 + 0.3 * progress,
                                child: Icon(right ? widget.rightIcon : widget.leftIcon, color: Colors.white, size: 24),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                Transform.translate(
                  offset: Offset(x, 0),
                  child: ColoredBox(color: showing ? Colors.black : const Color(0x00000000), child: child),
                ),
              ],
            );
          },
        ),
      );
    });
  }
}
