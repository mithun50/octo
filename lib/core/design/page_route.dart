import 'package:flutter/material.dart';

import 'motion.dart';

/// Detail pages (album, artist, playlist, watch details): Mochy fades the page in over 300 ms
/// while it grows from 0.94, and on pop scales it down over 260 ms while fading out in 180 ms.
/// The page behind recedes a little. Pushed onto the current tab's navigator, so the nav pill
/// and mini player stay put.
class OctoPageRoute<T> extends PageRoute<T> {
  OctoPageRoute({required this.builder, super.settings});

  final WidgetBuilder builder;

  @override
  Duration get transitionDuration => OctoMotion.ms(380);

  @override
  Duration get reverseTransitionDuration => OctoMotion.ms(260);

  @override
  bool get opaque => true;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final enter = CurvedAnimation(parent: animation, curve: OctoCurves.fastOutSlowIn, reverseCurve: Curves.easeIn);
    final behind = CurvedAnimation(parent: secondaryAnimation, curve: OctoCurves.fastOutSlowIn);
    return AnimatedBuilder(
      animation: Listenable.merge([enter, behind]),
      child: child,
      builder: (context, child) {
        final s = 0.94 + 0.06 * enter.value - 0.04 * behind.value;
        final fade = animation.status == AnimationStatus.reverse
            ? Interval(0.3, 1).transform(animation.value)
            : Interval(0, 0.8).transform(animation.value);
        return Opacity(
          opacity: fade,
          child: Transform.scale(scale: s, child: child),
        );
      },
    );
  }
}

/// Pushes [page] on the current tab with the Mochy detail transition.
Future<T?> pushPage<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(OctoPageRoute<T>(builder: (_) => page));
