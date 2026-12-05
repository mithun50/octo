import 'dart:math' as math;
import 'dart:ui';

/// Kotlin's seeded `Random(seed: Int)` (kotlin.random.XorWowRandom), ported with 32-bit integer
/// semantics so a seed produces the same sequence as on Mochy.
class KotlinRandom {
  factory KotlinRandom(int seed) {
    final s = seed.toSigned(32);
    return KotlinRandom._(s, s >> 31);
  }

  KotlinRandom._(int seed1, int seed2)
      : _x = seed1,
        _y = seed2,
        _z = 0,
        _w = 0,
        _v = (~seed1).toSigned(32),
        _addend = ((seed1 << 10) ^ (seed2.toUnsigned(32) >> 4)).toSigned(32) {
    assert((_x | _y | _z | _w | _v) != 0, 'Initial state must have at least one non-zero element.');
    // some trivial seeds produce several values with zeroes in the upper bits, so the first 64 go
    for (var i = 0; i < 64; i++) {
      nextInt();
    }
  }

  int _x;
  int _y;
  int _z;
  int _w;
  int _v;
  int _addend;

  /// A signed 32-bit value.
  int nextInt() {
    var t = _x;
    t = (t ^ (t.toUnsigned(32) >> 2)).toSigned(32);
    _x = _y;
    _y = _z;
    _z = _w;
    final v0 = _v;
    _w = v0;
    t = (t ^ (t << 1) ^ v0 ^ (v0 << 4)).toSigned(32);
    _v = t;
    _addend = (_addend + 362437).toSigned(32);
    return (t + _addend).toSigned(32);
  }

  /// The upper [bitCount] bits of the next value (Kotlin takeUpperBits).
  int nextBits(int bitCount) {
    if (bitCount <= 0) return 0;
    return (nextInt().toUnsigned(32) >> (32 - bitCount)).toSigned(32);
  }

  /// Uniform in [0, 1), from 24 bits, as Kotlin's nextFloat.
  double nextFloat() => nextBits(24) / (1 << 24);

  /// Uniform in [0, until), as Kotlin's nextInt(until).
  int nextIntBelow(int until) {
    if (until <= 0) throw ArgumentError.value(until, 'until', 'must be positive');
    final n = until;
    if ((n & -n) == n) return nextBits(n.bitLength - 1);
    int bits;
    int v;
    do {
      bits = nextInt().toUnsigned(32) >> 1;
      v = bits % n;
    } while ((bits - v + (n - 1)).toSigned(32) < 0);
    return v;
  }
}

/// Java and Kotlin's String.hashCode, which Mochy uses to seed the confetti from the card number.
int javaStringHash(String s) {
  var h = 0;
  for (final unit in s.codeUnits) {
    h = (31 * h + unit).toSigned(32);
  }
  return h;
}

/// One piece of confetti, velocities and sizes in units of min(width, height) / 400.
class ConfettiPiece {
  const ConfettiPiece({
    required this.vx,
    required this.vy,
    required this.spin,
    required this.flutter,
    required this.w,
    required this.h,
    required this.round,
    required this.color,
  });

  final double vx;
  final double vy;

  /// Degrees per second.
  final double spin;
  final double flutter;
  final double w;
  final double h;
  final bool round;
  final Color color;

  @override
  bool operator ==(Object other) =>
      other is ConfettiPiece &&
      other.vx == vx &&
      other.vy == vy &&
      other.spin == spin &&
      other.flutter == flutter &&
      other.w == w &&
      other.h == h &&
      other.round == round &&
      other.color == color;

  @override
  int get hashCode => Object.hash(vx, vy, spin, flutter, w, h, round, color);
}

/// Silver confetti (Mochy CardMoments.kt Confetti): one burst from the card, falling with a
/// little flutter.
class Confetti {
  Confetti._(this.pieces);

  final List<ConfettiPiece> pieces;

  static const palette = [
    Color(0xFFFFFFFF),
    Color(0xFFE9EAEE),
    Color(0xFFC4C6CC),
    Color(0xFF9EA1A8),
    Color(0xFFF5F5F7),
    Color(0xFF7D8088),
  ];

  /// When the pieces start to fade, and how long they take, in seconds of burst time.
  static const fadeStart = 1.9;
  static const fadeLength = 0.9;

  factory Confetti.burst({int count = 90, required int seed}) {
    final random = KotlinRandom(seed);
    final pieces = List<ConfettiPiece>.generate(count, (_) {
      // mostly upward, fanning out; gravity brings everything back down past the card
      final angle = -math.pi / 2 + (random.nextFloat() - 0.5) * math.pi * 1.25;
      final speed = 260 + random.nextFloat() * 420;
      return ConfettiPiece(
        vx: math.cos(angle) * speed,
        vy: math.sin(angle) * speed,
        spin: (random.nextFloat() - 0.5) * 720,
        flutter: 4 + random.nextFloat() * 8,
        w: 5 + random.nextFloat() * 6,
        h: 3 + random.nextFloat() * 4,
        round: random.nextFloat() < 0.25,
        color: palette[random.nextIntBelow(palette.length)],
      );
    }, growable: false);
    return Confetti._(pieces);
  }

  final Paint _paint = Paint();

  /// Draws the burst [time] seconds after it left [origin]. Nothing before zero or after the fade.
  void paint(Canvas canvas, Size size, Offset origin, double time) {
    if (time <= 0) return;
    final fade = (1 - (time - fadeStart) / fadeLength).clamp(0.0, 1.0);
    if (fade <= 0) return;
    final unit = size.shortestSide / 400;
    final gravity = 900 * unit;
    for (final p in pieces) {
      final x = origin.dx + p.vx * unit * time + math.sin(time * p.flutter) * 10 * unit;
      final y = origin.dy + p.vy * unit * time + 0.5 * gravity * time * time;
      if (y > size.height + 20) continue;
      final w = p.w * unit;
      final h = p.h * unit * (0.35 + 0.65 * math.cos(time * p.flutter).abs());
      _paint.color = p.color.withValues(alpha: p.color.a * fade);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(p.spin * time * math.pi / 180);
      if (p.round) {
        canvas.drawCircle(Offset.zero, w / 2, _paint);
      } else {
        canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: w, height: h), _paint);
      }
      canvas.restore();
    }
  }
}
