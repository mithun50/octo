import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/design/responsive.dart';
import '../../core/design/tokens.dart';
import '../../app/shell/mini_pill.dart' show MiniPillGeometry;

/// Where things sit in the player sheet, in the sheet's own coordinates (its
/// top-left is the screen's top-left when open, the pill's top-left inset by
/// the nav margin when collapsed). From MorphingCover.kt and
/// PlayerCoverLayout.kt (the squared cover).
///
/// Phones in portrait stack the cover over the controls. Short screens shrink
/// the cover so the controls keep the room they need. Landscape screens
/// ([sideBySide]) put the cover on the left and the controls on the right.
class PlayerLayout {
  const PlayerLayout({required this.size, required this.padding, this.textScale = 1});

  final Size size;
  final EdgeInsets padding;

  /// The user's text scale; the controls grow with it.
  final double textScale;

  double get width => size.width;
  double get height => size.height;

  /// The largest cover, and the widest column of controls, on big screens.
  static const maxCover = 560.0;
  static const maxControls = 480.0;

  /// The space between the cover and the controls under it (stacked) or
  /// beside it ([sideBySide]).
  static const coverGap = 24.0;
  static const sideGutter = 48.0;

  /// Cover on the left, controls on the right: landscape screens at least
  /// 600 wide, and smaller landscape screens where the stacked controls
  /// would leave the cover too small.
  bool get sideBySide {
    if (OctoLayout.isWide(size)) return true;
    if (width <= height) return false;
    return height - controlsMinHeight - coverGap - (padding.top + 16) < minStackedCover;
  }

  /// The smallest cover worth stacking over the controls.
  static const minStackedCover = 120.0;

  /// The mini pill's width, capped on wide screens, and its side margins
  /// (it stays centred).
  double get pillWidth =>
      math.max(0.0, math.min(width - OctoSizes.navOuterHorizontal * 2, OctoLayout.chromeMaxWidth));
  double get pillInset => (width - pillWidth) / 2;

  /// What the controls need, at the text scale: title and artist, the seek
  /// bar with its times, the smallest transport, the tools row and the
  /// up-next card down to the bottom edge.
  double get controlsMinHeight {
    final t = textScale;
    return (28 + 24) * t + 16 + (28 + 16 * t) + 64 + 34 + 14 + (9 + 54) + padding.bottom;
  }

  /// The side padding of the stacked controls: Mochy's 32 on phones, more
  /// on tablets so the controls are at most [maxControls] wide.
  double get controlsInset => math.max(32.0, (width - maxControls) / 2);

  /// The cover region is the top 63% of the screen; a squared cover keeps
  /// 24dp each side, sits under the status bar and centres in the region.
  /// It shrinks when the controls under it would not fit.
  double get coverSide {
    if (sideBySide) return _wide.side;
    final region = height * 0.63;
    final room = region - (padding.top + 16) - 8;
    final fit = height - controlsMinHeight - coverGap - (padding.top + 16);
    return math.max(48, math.min(math.min(width - 48, maxCover), math.min(room, fit)));
  }

  Rect get fullArt {
    final side = coverSide;
    if (sideBySide) {
      final w = _wide;
      return Rect.fromLTWH(w.left, w.top, side, side);
    }
    final region = height * 0.63;
    final top = padding.top + 16;
    var y = math.max((region - side) / 2, top);
    // the controls under it must fit on short screens
    y = math.max(top, math.min(y, height - controlsMinHeight - coverGap - side));
    return Rect.fromLTWH((width - side) / 2, y, side, side);
  }

  /// The controls beside the cover ([sideBySide]): their column, from the
  /// top of the cover's band to the screen's bottom.
  Rect get sideControls {
    final w = _wide;
    final left = w.left + w.side + sideGutter;
    return Rect.fromLTRB(left, padding.top + 28, left + w.controls, height);
  }

  /// Beside the cover, the up-next card only shows when the column has room
  /// for it under the controls (the tools row gets a queue button instead).
  bool get sideShowsUpNext => sideControls.height >= controlsMinHeight + 16;

  ({double side, double left, double top, double controls}) get _wide {
    final marginLeft = math.max(32.0, padding.left + 16);
    final marginRight = math.max(32.0, padding.right + 16);
    // under the handle, and clear of the bottom edge
    final top = padding.top + 28;
    final bottom = padding.bottom + 24;
    final room = width - marginLeft - marginRight - sideGutter;
    final side = math.max(48.0, math.min(math.min(height - top - bottom, room * 0.5), maxCover));
    final controls = math.max(0.0, math.min(room - side, maxControls));
    final group = side + sideGutter + controls;
    final left = marginLeft + math.max(0.0, (width - marginLeft - marginRight - group) / 2);
    final y = top + math.max(0.0, (height - top - bottom - side) / 2);
    return (side: side, left: left, top: y, controls: controls);
  }

  Rect get miniArt => Rect.fromLTWH(
        pillInset + MiniPillGeometry.artInset,
        (OctoSizes.miniPillHeight - MiniPillGeometry.artSize) / 2,
        MiniPillGeometry.artSize,
        MiniPillGeometry.artSize,
      );

  /// The queue and lyrics pages' column: the whole width on phones, centred
  /// and at most [OctoLayout.contentMaxWidth] wide on bigger screens.
  double get pageInset => OctoLayout.centerInset(width);

  /// The cover as the queue and lyrics pages' header art.
  Rect get headerArt => Rect.fromLTWH(pageInset + 36, padding.top + 28, 60, 60);

  /// Where a page's content starts, below its header.
  double get pageTop => headerArt.bottom + 14;

  /// The cover at sheet progress [p] and page progress [lp].
  Rect artRect(double p, double lp) {
    final morph = Rect.lerp(miniArt, fullArt, p.clamp(0.0, 1.0))!;
    if (lp <= 0) return morph;
    return Rect.lerp(morph, headerArt, lp.clamp(0.0, 1.0))!;
  }

  /// The cover's corner: 10 in the pill, 22 open, 12 as a page header.
  double artRadius(double p, double lp) {
    final r = 10 + (22 - 10) * p.clamp(0.0, 1.0);
    return r + (12 - r) * lp.clamp(0.0, 1.0);
  }

  /// One song's step in the cover carousel: the pill's width collapsed, the
  /// cover plus a 20dp gap open. Beside the controls the step is long enough
  /// for the neighbours to come in from off the screen.
  double carouselPitch(double p) {
    var open = coverSide + 20;
    if (sideBySide) {
      final art = fullArt;
      open = math.max(open, math.max(width - art.left, art.right));
    }
    return pillWidth + (open - pillWidth) * p.clamp(0.0, 1.0);
  }

  /// The visible part of the sheet at progress [p], in sheet coordinates: the
  /// pill frame collapsed, the whole screen open.
  RRect visibleShape(double p) {
    final q = p.clamp(0.0, 1.0);
    final inset = pillInset * (1 - q);
    final h = OctoSizes.miniPillHeight + (height - OctoSizes.miniPillHeight) * q;
    final r = OctoSizes.miniPillRadius * (1 - q);
    return RRect.fromLTRBR(inset, 0, width - inset, h, Radius.circular(r));
  }

  @override
  bool operator ==(Object other) =>
      other is PlayerLayout && other.size == size && other.padding == padding && other.textScale == textScale;

  @override
  int get hashCode => Object.hash(size, padding, textScale);
}
