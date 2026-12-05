import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/design/motion.dart';

/// Keeps every tab's navigator alive and slides the new tab in by an eighth of the width in tab
/// order with a 200 ms fade (Mochy MainActivity.kt tab transition).
class TabSwitcher extends StatefulWidget {
  const TabSwitcher({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<TabSwitcher> createState() => _TabSwitcherState();
}

class _TabSwitcherState extends State<TabSwitcher> with TickerProviderStateMixin {
  late int _current = widget.index;
  int? _previous;
  int _direction = 1;
  late final AnimationController _fade = AnimationController(vsync: this, value: 1);
  late final AnimationController _slide = AnimationController.unbounded(vsync: this, value: 1);

  @override
  void didUpdateWidget(TabSwitcher old) {
    super.didUpdateWidget(old);
    if (widget.index != _current) {
      _direction = widget.index > _current ? 1 : -1;
      _previous = _current;
      _current = widget.index;
      _fade.duration = OctoMotion.ms(200);
      _fade.forward(from: 0).whenComplete(() {
        if (mounted) setState(() => _previous = null);
      });
      // slideInHorizontally's default spring: no bounce, medium-low stiffness
      _slide.animateWith(SpringSimulation(OctoMotion.spring(1.0, 400), 0, 1, 0));
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final shift = constraints.maxWidth / 8;
      return Stack(
        fit: StackFit.expand,
        children: [
          for (var i = 0; i < widget.children.length; i++)
            if (i == _current)
              AnimatedBuilder(
                key: ValueKey('tab$i'),
                animation: Listenable.merge([_fade, _slide]),
                builder: (context, child) => Opacity(
                  opacity: _fade.value,
                  child: Transform.translate(offset: Offset(_direction * shift * (1 - _slide.value), 0), child: child),
                ),
                child: TickerMode(enabled: true, child: widget.children[i]),
              )
            else if (i == _previous)
              AnimatedBuilder(
                key: ValueKey('tab$i'),
                animation: Listenable.merge([_fade, _slide]),
                builder: (context, child) => IgnorePointer(
                  child: Opacity(
                    opacity: 1 - _fade.value,
                    child: Transform.translate(offset: Offset(-_direction * shift * _slide.value, 0), child: child),
                  ),
                ),
                child: TickerMode(enabled: false, child: widget.children[i]),
              )
            else
              Offstage(
                key: ValueKey('tab$i'),
                child: TickerMode(enabled: false, child: widget.children[i]),
              ),
        ],
      );
    });
  }
}
