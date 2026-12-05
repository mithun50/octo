import 'package:flutter/material.dart';

import 'motion.dart';

/// Mochy's RevealOnAppear: content fades in and rises 20dp the first time it is built, with a
/// small stagger per [order] so a page assembles from the top down.
class RevealOnAppear extends StatefulWidget {
  const RevealOnAppear({super.key, required this.child, this.order = 0});

  final Widget child;
  final int order;

  @override
  State<RevealOnAppear> createState() => _RevealOnAppearState();
}

class _RevealOnAppearState extends State<RevealOnAppear> with SingleTickerProviderStateMixin {
  static const _curve = Cubic(0.2, 0, 0, 1);
  late final AnimationController _c = AnimationController(vsync: this, duration: OctoMotion.ms(520));

  @override
  void initState() {
    super.initState();
    final delay = OctoMotion.ms(60 * widget.order.clamp(0, 6));
    Future.delayed(delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final p = _curve.transform(_c.value);
        return Opacity(
          opacity: p,
          child: Transform.translate(offset: Offset(0, 20 * (1 - p)), child: child),
        );
      },
    );
  }
}
