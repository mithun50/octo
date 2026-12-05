import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/design/motion.dart';
import '../../../core/design/press.dart';
import 'music_style.dart';

/// The bar over a detail page (ui-reference.md section 8): at rest only the 36dp back button on
/// black 30%; once the page scrolls past [trigger] it morphs over 1000 ms with cubic
/// (0.59, 0.53, 0, 1) into a 140dp veil of the page colour, and the title fades in over 300 ms.
/// A colour veil, not a blur, so scrolling under it costs nothing extra.
class DetailTopBar extends StatefulWidget {
  const DetailTopBar({
    super.key,
    required this.scroll,
    required this.title,
    required this.background,
    this.trigger = 48,
    this.trailing,
  });

  final ScrollController scroll;
  final String title;
  final Color background;
  final double trigger;
  final Widget? trailing;

  static const double height = 140;

  @override
  State<DetailTopBar> createState() => _DetailTopBarState();
}

class _DetailTopBarState extends State<DetailTopBar> with SingleTickerProviderStateMixin {
  late final AnimationController _morph = AnimationController(vsync: this);
  bool _collapsed = false;

  @override
  void initState() {
    super.initState();
    widget.scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(DetailTopBar old) {
    super.didUpdateWidget(old);
    if (old.scroll != widget.scroll) {
      old.scroll.removeListener(_onScroll);
      widget.scroll.addListener(_onScroll);
    }
  }

  void _onScroll() {
    final c = widget.scroll;
    final collapsed = c.hasClients && c.positions.length == 1 && c.offset > widget.trigger;
    if (collapsed == _collapsed) return;
    setState(() => _collapsed = collapsed);
    _morph.animateTo(collapsed ? 1 : 0, duration: OctoMotion.ms(1000), curve: OctoCurves.detailBar);
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_onScroll);
    _morph.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final height = math.max(DetailTopBar.height, top + 96);
    final bg = widget.background;
    return SizedBox(
      height: height,
      child: AnimatedBuilder(
        animation: _morph,
        builder: (context, _) {
          final m = _morph.value.clamp(0.0, 1.0);
          return Stack(
            children: [
              if (m > 0.01)
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0, 0.55, 1],
                          colors: [
                            bg.withValues(alpha: 0.97 * m),
                            bg.withValues(alpha: 0.86 * m),
                            bg.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 20,
                right: 20,
                top: top + 6,
                height: 47,
                child: Row(
                  children: [
                    BackCircle(darkness: 0.3 + 0.1 * m),
                    const SizedBox(width: 12),
                    Expanded(
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: _collapsed ? 1 : 0,
                          duration: OctoMotion.ms(300),
                          child: Transform.translate(
                            offset: Offset(0, 10 * (1 - m)),
                            child: Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: mText(19, 22, weight: FontWeight.w700, tracking: -0.04, color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                    ?widget.trailing,
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The 36dp back button on a black veil.
class BackCircle extends StatelessWidget {
  const BackCircle({super.key, this.darkness = 0.3});

  final double darkness;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.85,
      semanticLabel: 'Back',
      onTap: () => Navigator.of(context).maybePop(),
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: darkness), shape: BoxShape.circle),
        alignment: Alignment.center,
        child: const Padding(
          padding: EdgeInsets.only(left: 5),
          child: Icon(Icons.arrow_back_ios_rounded, size: 16, color: Colors.white),
        ),
      ),
    );
  }
}
