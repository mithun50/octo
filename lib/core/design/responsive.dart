import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Size rules for small phones and large screens. The phone look (Mochy's, at 411dp wide) is
/// the base: below [OctoLayout.compactWidth] and above [OctoLayout.contentMaxWidth] these
/// helpers adapt it, and in between they change nothing.
abstract final class OctoLayout {
  /// Long lists and text pages stop growing at this width and sit centred on wider screens.
  static const contentMaxWidth = 720.0;

  /// The floating chrome (the mini pill and the nav pill) stops growing at this width, so it
  /// stays a pill on tablets and desktops.
  static const chromeMaxWidth = 560.0;

  /// Below this width a phone counts as small (320 and 360dp phones).
  static const compactWidth = 380.0;

  /// Landscape and at least 600 wide: phones on their side, tablets in landscape, desktops.
  /// Two-pane layouts (the player's cover beside its controls, a collection's cover beside its
  /// title) start here.
  static bool isWide(Size size) => size.width > size.height && size.width >= 600;

  /// The side inset that centres a column of at most [maxWidth] in [width]; 0 when it fits.
  static double centerInset(double width, [double maxWidth = contentMaxWidth]) =>
      math.max(0.0, (width - maxWidth) / 2);

  /// How many columns of at least [minExtent] fit in [width] with [spacing] between them,
  /// between [min] and [max].
  static int columnsFor(double width, {required double minExtent, double spacing = 0, int min = 1, int max = 12}) {
    final n = ((width + spacing) / (minExtent + spacing)).floor();
    return n.clamp(min, math.max(min, max));
  }

  /// A hero [fraction] of the screen tall, as Mochy's are on phones. Landscape screens cap it
  /// at half the height (but at least [minLandscape], room for the hero's text) so the content
  /// under it shows without scrolling a whole screen first.
  static double heroHeight(Size size, {double fraction = 0.6, double minLandscape = 240}) {
    final h = size.height * fraction;
    if (size.width <= size.height) return h;
    return math.min(h, math.max(size.height * 0.5, minLandscape));
  }
}

/// Caps [child] at [maxWidth] and centres it horizontally; on screens narrower than that it
/// changes nothing.
class ContentWidth extends StatelessWidget {
  const ContentWidth({super.key, required this.child, this.maxWidth = OctoLayout.contentMaxWidth});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      heightFactor: 1,
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
    );
  }
}

/// The sliver form of [ContentWidth]: pads [sliver] on both sides so its content is at most
/// [maxWidth] wide and centred. Wrap several slivers in a `SliverMainAxisGroup` to cap them
/// together.
class SliverContentWidth extends StatelessWidget {
  const SliverContentWidth({super.key, required this.sliver, this.maxWidth = OctoLayout.contentMaxWidth});

  final Widget sliver;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final side = OctoLayout.centerInset(constraints.crossAxisExtent, maxWidth);
        if (side == 0) return sliver;
        return SliverPadding(padding: EdgeInsets.symmetric(horizontal: side), sliver: sliver);
      },
    );
  }
}
