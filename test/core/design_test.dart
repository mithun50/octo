import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/app/shell/nav_pill.dart';
import 'package:octo/core/brand/octo_mark.dart';
import 'package:octo/core/design/chrome_glass.dart';
import 'package:octo/core/design/motion.dart';
import 'package:octo/core/design/tokens.dart';

void main() {
  group('composeSpring', () {
    test('keeps stiffness and turns the damping ratio into damping at mass 1', () {
      final s = composeSpring(0.82, 700);
      expect(s.mass, 1);
      expect(s.stiffness, 700);
      expect(s.damping, closeTo(2 * 0.82 * math.sqrt(700), 1e-9));
    });

    test('speed scales stiffness by its square', () {
      expect(composeSpring(1, 400, speed: 2).stiffness, 1600);
      expect(composeSpring(1, 400, speed: 0.5).stiffness, 100);
    });
  });

  group('blurSigmaFor', () {
    test('converts Mochy radius 48 px to a logical sigma on the reference device', () {
      // 0.57735 * 48 + 0.5 = 28.2128 px; / 2.625 DPR
      expect(blurSigmaFor(48, 2.625), closeTo(10.748, 0.001));
    });

    test('scales with blur strength and is zero at zero radius', () {
      expect(blurSigmaFor(48, 1, strength: 50), closeTo(0.57735 * 96 + 0.5, 1e-9));
      expect(blurSigmaFor(0, 2), 0);
    });
  });

  group('JavaRandom', () {
    test('matches java.util.Random(0).nextInt()', () {
      // new java.util.Random(0).nextInt() == -1155484576
      expect(JavaRandom(0).next(32), -1155484576);
    });

    test('grain tile is deterministic and 64x64 RGBA', () {
      final a = grainPixels();
      final b = grainPixels();
      expect(a.length, 64 * 64 * 4);
      expect(a, b);
      // every pixel is pure white or pure black with some alpha
      for (var i = 0; i < 64 * 64; i++) {
        final v = a[i * 4];
        expect(v == 0 || v == 255, isTrue);
        expect(a[i * 4 + 1], v);
        expect(a[i * 4 + 2], v);
      }
    });
  });

  group('nav highlight', () {
    const size = Size(352, 64);

    test('sits 8dp in from the edges at rest', () {
      final r = NavHighlightPainter.highlightRect(size, 5, 0, 0);
      expect(r.top, OctoSizes.navHighlightInset);
      expect(r.bottom, size.height - OctoSizes.navHighlightInset);
      expect(r.left, OctoSizes.navHighlightGap / 2);
      expect(r.width, size.width / 5 - OctoSizes.navHighlightGap);
    });

    test('stretches across both slots while the edges are apart', () {
      final r = NavHighlightPainter.highlightRect(size, 5, 1, 2);
      expect(r.left, closeTo(size.width / 5 + 2, 1e-9));
      expect(r.right, closeTo(3 * size.width / 5 - 2, 1e-9));
    });
  });

  test('equalizer levels stay within the bar range', () {
    for (var t = 0.0; t < 10; t += 0.137) {
      for (final v in equalizerLevels(8, t, energy: 1)) {
        expect(v, inInclusiveRange(0.5, 1.0));
      }
    }
  });

  test('motion durations follow the speed setting', () {
    OctoMotion.speed.value = 2;
    expect(OctoMotion.ms(400), const Duration(milliseconds: 200));
    OctoMotion.speed.value = 1;
    OctoMotion.enabled.value = false;
    expect(OctoMotion.ms(400), Duration.zero);
    OctoMotion.enabled.value = true;
  });
}
