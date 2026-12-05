import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/player/sheet_physics.dart';

void main() {
  group('sheetReleaseCollapses, held from the mini player', () {
    bool collapses(double v, double travel) =>
        sheetReleaseCollapses(heldFromMini: true, velocityY: v, travelY: travel);

    test('a quick flick up opens it, whatever the distance', () {
      expect(collapses(-301, -5), isFalse);
      expect(collapses(-1200, 10), isFalse);
    });

    test('a quick flick down drops it back, whatever the distance', () {
      expect(collapses(301, -300), isTrue);
    });

    test('slow: opens past 36dp up, drops back short of it', () {
      expect(collapses(-100, -37), isFalse);
      expect(collapses(-100, -35), isTrue);
      expect(collapses(300, -40), isFalse, reason: '300 is not faster than 300');
      expect(collapses(0, 0), isTrue);
    });
  });

  group('sheetReleaseCollapses, held from the open player', () {
    bool collapses(double v, double travel) =>
        sheetReleaseCollapses(heldFromMini: false, velocityY: v, travelY: travel);

    test('fast down closes, fast up stays open', () {
      expect(collapses(301, 2), isTrue);
      expect(collapses(-301, 200), isFalse);
    });

    test('slow: closes past 36dp down', () {
      expect(collapses(50, 37), isTrue);
      expect(collapses(50, 36), isFalse);
      expect(collapses(-300, 80), isTrue);
    });
  });

  test('a flick down closes the open player after 12dp at more than 900dp/s', () {
    expect(sheetFlickCloses(startedOpen: true, dragX: 2, dragY: 13, velocityY: 901), isTrue);
    expect(sheetFlickCloses(startedOpen: true, dragX: 2, dragY: 11, velocityY: 2000), isFalse);
    expect(sheetFlickCloses(startedOpen: true, dragX: 2, dragY: 30, velocityY: 899), isFalse);
    expect(sheetFlickCloses(startedOpen: false, dragX: 2, dragY: 30, velocityY: 2000), isFalse);
    expect(sheetFlickCloses(startedOpen: true, dragX: 40, dragY: 30, velocityY: 2000), isFalse, reason: 'mostly sideways');
  });

  test('the mini player is dismissed by a clear 48dp pull down', () {
    expect(miniDismisses(dragX: 0, dragY: 49), isTrue);
    expect(miniDismisses(dragX: 0, dragY: 47), isFalse);
    expect(miniDismisses(dragX: 30, dragY: 55), isFalse, reason: 'a slanted skip swipe keeps the queue');
  });

  group('sheetReleaseOmega', () {
    test('a slow release settles at the soft pace', () {
      expect(sheetReleaseOmega(distance: 500, speedToward: 100), closeTo(8.94, 1e-9));
      expect(sheetReleaseOmega(distance: 500, speedToward: -2000), closeTo(8.94, 1e-9), reason: 'moving away');
    });

    test('a fast finger raises it to match, capped at 42', () {
      expect(sheetReleaseOmega(distance: 100, speedToward: 2000), closeTo(20, 1e-9));
      expect(sheetReleaseOmega(distance: 10, speedToward: 5000), 42);
    });

    test('no distance left is the soft pace', () {
      expect(sheetReleaseOmega(distance: 0, speedToward: 5000), closeTo(8.94, 1e-9));
    });
  });

  group('miniSkipDecision', () {
    MiniSkip decide(double offset, {double avg = 0, double fling = 0, double width = 363, double dpr = 2.625}) =>
        miniSkipDecision(offset: offset, width: width, averageVelocity: avg, flingVelocity: fling, dpr: dpr);

    test('past a third of the pill skips: left is next, right is previous', () {
      expect(decide(-122), MiniSkip.next);
      expect(decide(122), MiniSkip.previous);
      expect(decide(-120), MiniSkip.none);
    });

    test('50 physical px at 2 physical px/ms skips', () {
      // 50 px at DPR 2.625 is 19.05dp; 2 px/ms is 0.762 dp/ms
      expect(decide(-20, avg: -0.8), MiniSkip.next);
      expect(decide(-18, avg: -0.8), MiniSkip.none);
      expect(decide(-20, avg: -0.7), MiniSkip.none);
    });

    test('a fling over 500dp/s skips the way it went', () {
      expect(decide(-5, fling: -600), MiniSkip.next);
      expect(decide(5, fling: 600), MiniSkip.previous);
      expect(decide(-5, fling: -400), MiniSkip.none);
      expect(decide(-5, fling: 600), MiniSkip.none, reason: 'flung back against the drag');
    });
  });

  test('anchors put the pill 4dp into the nav band above the inset', () {
    final a = SheetAnchors.forScreen(height: 900, bottomInset: 24);
    expect(a.collapsedTop, 900 - 24 - 80 + 4 - 64);
    expect(a.progressOf(a.collapsedTop), 0);
    expect(a.progressOf(0), 1);
    expect(a.progressOf(a.collapsedTop / 2), closeTo(0.5, 1e-9));
    expect(a.progressOf(a.dismissedTop), 0);
    expect(a.topFor(0.25), closeTo(a.collapsedTop * 0.75, 1e-9));
  });
}
