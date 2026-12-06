import 'dart:math' as math;

import 'package:flutter/foundation.dart';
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

/// Draws the app larger in big desktop windows. Octo's sizes are a phone's, made for a screen
/// held close; on a monitor an arm's length away the same sizes read as a stretched phone. The
/// app is laid out on a smaller canvas and scaled up, so every page grows evenly and stays
/// sharp. Phones, tablets and small windows are left alone.
class DesktopZoom extends StatelessWidget {
  const DesktopZoom({super.key, required this.child});

  final Widget child;

  /// The zoom for a window of [size] on [platform]: 1 off the desktop and under 1000dp wide,
  /// then 1.15, and 1.3 from 1500dp, never so much that the canvas gets shorter than 620dp.
  static double zoomFor(Size size, TargetPlatform platform) {
    final desktop = platform == TargetPlatform.macOS ||
        platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux;
    if (!desktop || size.width < 1000) return 1;
    final wanted = size.width >= 1500 ? 1.3 : 1.15;
    return math.max(1.0, math.min(wanted, size.height / 620));
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final platform = defaultTargetPlatform;
    final desktop = !kIsWeb &&
        (platform == TargetPlatform.macOS || platform == TargetPlatform.windows || platform == TargetPlatform.linux);
    // off desktop the zoom is always 1; on desktop the tree keeps one shape at every zoom, or
    // resizing the window across a step would rebuild the whole app from scratch
    if (!desktop) return child;
    final zoom = zoomFor(media.size, platform);
    final canvas = media.size / zoom;
    return FittedBox(
      fit: BoxFit.fill,
      child: SizedBox(
        width: canvas.width,
        height: canvas.height,
        child: MediaQuery(
          data: media.copyWith(
            size: canvas,
            devicePixelRatio: media.devicePixelRatio * zoom,
            padding: media.padding / zoom,
            viewPadding: media.viewPadding / zoom,
            viewInsets: media.viewInsets / zoom,
          ),
          child: child,
        ),
      ),
    );
  }
}
