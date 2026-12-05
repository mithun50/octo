/// The player sheet's gesture decisions, kept pure for tests. Values are from
/// mochy:ui/component/BottomSheet.kt and ui-reference.md section 4. Lengths are
/// logical px (dp), velocities logical px per second, down positive.
library;

import 'dart:math' as math;

abstract final class SheetTuning {
  /// Summed drag past the touch slop before the sheet commits (doubled open).
  static const commit = 8.0;
  static const openCommitScale = 2.0;

  /// A quick flick down on the open player closes it, even a short one.
  static const closeFlickVelocity = 900.0;
  static const closeFlickTravel = 12.0;

  /// Faster than this the sheet goes the way the finger went.
  static const releaseVelocity = 300.0;

  /// Slower, it needs this much travel to open or close.
  static const closeTravel = 36.0;
  static const openTravel = 36.0;

  /// Pulling the mini player down this far stops playback.
  static const dismissTravel = 48.0;

  /// Critically damped settle speed (rad/s): at least the soft spring's own,
  /// at most this.
  static const settleOmega = 8.94;
  static const maxSettleOmega = 42.0;

  /// Mini pill sideways skip: physical px and physical px per ms in Mochy.
  static const skipOffsetPx = 50.0;
  static const skipSpeedPxPerMs = 2.0;
  static const skipFlingVelocity = 500.0;
}

/// Whether a held sheet let go of now ends collapsed (true) or open (false).
///
/// [heldFromMini]: the finger took the sheet out of the mini player, so the
/// release decides whether it opens; otherwise it decides whether it closes.
/// [velocityY] is the finger's speed (down positive), [travelY] its summed
/// drag (down positive).
bool sheetReleaseCollapses({required bool heldFromMini, required double velocityY, required double travelY}) {
  if (heldFromMini) {
    final opens = velocityY < -SheetTuning.releaseVelocity
        ? true
        : velocityY > SheetTuning.releaseVelocity
            ? false
            : -travelY > SheetTuning.openTravel;
    return !opens;
  }
  if (velocityY > SheetTuning.releaseVelocity) return true;
  if (velocityY < -SheetTuning.releaseVelocity) return false;
  return travelY > SheetTuning.closeTravel;
}

/// A quick flick down that ended before the finger took the open sheet.
bool sheetFlickCloses({required bool startedOpen, required double dragX, required double dragY, required double velocityY}) =>
    startedOpen &&
    dragY.abs() > dragX.abs() &&
    dragY > SheetTuning.closeFlickTravel &&
    velocityY > SheetTuning.closeFlickVelocity;

/// Whether a drag on the mini player has pulled down far enough, and clearly
/// enough downward, to dismiss it.
bool miniDismisses({required double dragX, required double dragY}) =>
    dragY > SheetTuning.dismissTravel && dragY.abs() > dragX.abs() * 2;

/// The release spring's angular frequency: at least as quick as the finger
/// was going toward [distance] away, so it neither overshoots nor stalls.
/// [speedToward] is positive when the finger moved toward the target.
double sheetReleaseOmega({required double distance, required double speedToward}) {
  final follow = distance > 0.5 && speedToward > 0 ? speedToward / distance : 0.0;
  return math.min(math.max(SheetTuning.settleOmega, follow), SheetTuning.maxSettleOmega);
}

enum MiniSkip { none, next, previous }

/// The mini pill's sideways swipe on release.
///
/// [offset] is how far the content was dragged (logical px, right positive),
/// [width] the pill's width, [averageVelocity] the drag's mean speed in
/// logical px per ms (Mochy divides the summed drag by its duration),
/// [flingVelocity] the release speed in logical px per second and [dpr] the
/// device pixel ratio, since Mochy's 50 px and 2 px/ms are physical.
/// A swipe right goes back, a swipe left goes forward.
MiniSkip miniSkipDecision({
  required double offset,
  required double width,
  required double averageVelocity,
  required double flingVelocity,
  required double dpr,
}) {
  final far = offset.abs() > width / 3;
  final quick = offset.abs() > SheetTuning.skipOffsetPx / dpr && averageVelocity.abs() > SheetTuning.skipSpeedPxPerMs / dpr;
  final flung = flingVelocity.abs() > SheetTuning.skipFlingVelocity && (offset == 0 || flingVelocity.sign == offset.sign);
  if (!far && !quick && !flung) return MiniSkip.none;
  final direction = offset.abs() > 1 ? offset : flingVelocity;
  return direction > 0 ? MiniSkip.previous : MiniSkip.next;
}

/// Sheet geometry for a screen, as top offsets of the sheet (0 = full screen).
class SheetAnchors {
  const SheetAnchors({required this.height, required this.collapsedTop, required this.dismissedTop});

  /// Places the mini pill the way the shell always has: its bottom edge
  /// 4dp into the nav pill's 80dp band, above the bottom inset.
  factory SheetAnchors.forScreen({required double height, required double bottomInset}) {
    const nav = 80.0;
    const pill = 64.0;
    final collapsed = height - bottomInset - nav + 4 - pill;
    return SheetAnchors(height: height, collapsedTop: math.max(0, collapsed), dismissedTop: height + 24);
  }

  final double height;
  final double collapsedTop;
  final double dismissedTop;
  double get expandedTop => 0;

  /// 0 collapsed (or below), 1 open.
  double progressOf(double top) => collapsedTop <= 0 ? 1 : ((collapsedTop - top) / collapsedTop).clamp(0.0, 1.0);

  double topFor(double progress) => collapsedTop * (1 - progress);
}
