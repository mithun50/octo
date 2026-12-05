import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/onboarding/confetti.dart';

/// Counts what the confetti draws, without a real canvas.
class _CountingCanvas implements Canvas {
  int shapes = 0;

  @override
  void drawRect(Rect rect, Paint paint) => shapes++;

  @override
  void drawCircle(Offset c, double radius, Paint paint) => shapes++;

  @override
  void save() {}

  @override
  void restore() {}

  @override
  void translate(double dx, double dy) {}

  @override
  void rotate(double radians) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('javaStringHash', () {
    test('matches String.hashCode on the JVM', () {
      expect(javaStringHash(''), 0);
      expect(javaStringHash('hello'), 99162322);
      // the classic overflow case
      expect(javaStringHash('polygenelubricants'), -2147483648);
    });
  });

  group('KotlinRandom', () {
    test('is deterministic for a seed', () {
      final a = KotlinRandom(42);
      final b = KotlinRandom(42);
      for (var i = 0; i < 100; i++) {
        expect(a.nextInt(), b.nextInt());
      }
    });

    test('nextInt stays a signed 32-bit value, nextFloat in [0, 1), nextIntBelow in range', () {
      final random = KotlinRandom(-7);
      for (var i = 0; i < 1000; i++) {
        final v = random.nextInt();
        expect(v, inInclusiveRange(-2147483648, 2147483647));
        final f = random.nextFloat();
        expect(f >= 0 && f < 1, isTrue);
        expect(random.nextIntBelow(6), inInclusiveRange(0, 5));
        expect(random.nextIntBelow(8), inInclusiveRange(0, 7));
      }
    });
  });

  group('Confetti.burst', () {
    final seed = javaStringHash('12345678901');

    test('is the same burst every time for a seed', () {
      final a = Confetti.burst(count: 90, seed: seed);
      final b = Confetti.burst(count: 90, seed: seed);
      expect(a.pieces, hasLength(90));
      expect(a.pieces, b.pieces);
    });

    test('another seed gives another burst', () {
      final a = Confetti.burst(count: 90, seed: seed);
      final b = Confetti.burst(count: 90, seed: seed + 1);
      expect(a.pieces, isNot(b.pieces));
    });

    test('pieces stay in Mochy ranges', () {
      for (final p in Confetti.burst(count: 500, seed: seed).pieces) {
        final speed = math.sqrt(p.vx * p.vx + p.vy * p.vy);
        expect(speed, inInclusiveRange(260 - 1e-6, 680 + 1e-6));
        // mostly upward: within 0.625 pi either side of straight up
        var fromUp = math.atan2(p.vy, p.vx) + math.pi / 2;
        if (fromUp > math.pi) fromUp -= 2 * math.pi;
        expect(fromUp.abs(), lessThanOrEqualTo(math.pi * 0.625 + 1e-9));
        expect(p.spin, inInclusiveRange(-360, 360));
        expect(p.flutter, inInclusiveRange(4, 12));
        expect(p.w, inInclusiveRange(5, 11));
        expect(p.h, inInclusiveRange(3, 7));
        expect(Confetti.palette, contains(p.color));
      }
    });

    test('draws nothing before the burst or after the fade', () {
      final confetti = Confetti.burst(count: 90, seed: seed);
      const size = Size(400, 800);
      const origin = Offset(200, 336);

      final before = _CountingCanvas();
      confetti.paint(before, size, origin, 0);
      expect(before.shapes, 0);

      final during = _CountingCanvas();
      confetti.paint(during, size, origin, 0.5);
      expect(during.shapes, greaterThan(0));
      expect(during.shapes, lessThanOrEqualTo(90));

      final after = _CountingCanvas();
      confetti.paint(after, size, origin, Confetti.fadeStart + Confetti.fadeLength + 0.01);
      expect(after.shapes, 0);
    });
  });
}
