import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'tokens.dart';

/// Glass settings the user controls (Settings > Appearance). Plain notifiers until the
/// preferences layer exists.
class GlassSettings {
  GlassSettings._();
  static final ValueNotifier<bool> blur = ValueNotifier(true);
  static final ValueNotifier<bool> highQuality = ValueNotifier(false);
  static final ValueNotifier<bool> pureBlack = ValueNotifier(false);
  static final ValueNotifier<double> strength = ValueNotifier(25);

  /// The accent of the page on screen, washed over the chrome glass (Requirement 2.7).
  static final ValueNotifier<Color?> accent = ValueNotifier(null);
}

/// Mochy's chrome blur radius (GlassKit.kt GlassChromeBlurRadius), in physical pixels.
const double chromeBlurRadiusPx = 48;

/// Android's RenderEffect turns a radius in physical px into a Gaussian sigma with Skia's
/// ConvertRadiusToSigma; Flutter sigmas are logical px. See design.md section 6.3.
double blurSigmaFor(double radiusPx, double devicePixelRatio, {double strength = 25}) {
  final r = radiusPx * (strength / 25);
  final sigmaPx = r > 0 ? 0.57735 * r + 0.5 : 0.0;
  return sigmaPx / devicePixelRatio;
}

/// The frosted glass behind the nav pill and the mini pill (FrostedGlass.kt).
class ChromeGlass extends StatelessWidget {
  const ChromeGlass({
    super.key,
    required this.borderRadius,
    this.child,
    this.accent,
    this.edgeAlpha = 1,
  });

  final BorderRadius borderRadius;
  final Widget? child;

  /// The open page's accent colour, washed over the glass at up to 55%.
  final Color? accent;

  /// Fades the hairline and shadow (the mini pill loses them as it opens).
  final double edgeAlpha;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        GlassSettings.blur,
        GlassSettings.highQuality,
        GlassSettings.pureBlack,
        GlassSettings.strength,
      ]),
      builder: (context, _) {
        final base = GlassSettings.pureBlack.value ? Colors.black : OctoColors.chrome;
        final sigma = blurSigmaFor(chromeBlurRadiusPx, dpr, strength: GlassSettings.strength.value);
        final blurOn = GlassSettings.blur.value;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            boxShadow: [
              BoxShadow(
                color: OctoColors.chromeShadow.withValues(alpha: 0.12 * edgeAlpha),
                blurRadius: 6.3,
                spreadRadius: 2,
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: borderRadius,
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                Positioned.fill(
                  child: blurOn
                      ? BackdropFilter.grouped(
                          filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
                          child: const SizedBox.expand(),
                        )
                      : ColoredBox(color: base),
                ),
                Positioned.fill(child: ColoredBox(color: base.withValues(alpha: 0.78))),
                if (accent != null)
                  Positioned.fill(
                    child: TweenAnimationBuilder<Color?>(
                      tween: ColorTween(end: accent!.withValues(alpha: 0.55)),
                      duration: const Duration(milliseconds: 500),
                      builder: (_, c, _) => ColoredBox(color: c ?? Colors.transparent),
                    ),
                  ),
                if (GlassSettings.highQuality.value) const Positioned.fill(child: _Grain()),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(painter: _HairlinePainter(borderRadius, dpr, edgeAlpha)),
                  ),
                ),
                ?child,
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HairlinePainter extends CustomPainter {
  _HairlinePainter(this.radius, this.dpr, this.alpha);

  final BorderRadius radius;
  final double dpr;
  final double alpha;

  @override
  void paint(Canvas canvas, Size size) {
    final width = 2 / dpr; // 2 physical pixels, as Mochy
    final rect = (Offset.zero & size).deflate(width / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = OctoColors.chromeHairline.withValues(alpha: 0.05 * alpha);
    canvas.drawRRect(radius.toRRect(rect), paint);
  }

  @override
  bool shouldRepaint(_HairlinePainter old) =>
      old.radius != radius || old.dpr != dpr || old.alpha != alpha;
}

/// Mochy's 64px grain tile, made with the same java.util.Random sequence (seed 0x6A55).
class _Grain extends StatefulWidget {
  const _Grain();

  @override
  State<_Grain> createState() => _GrainState();
}

class _GrainState extends State<_Grain> {
  static ui.Image? _tile;

  @override
  void initState() {
    super.initState();
    if (_tile == null) {
      grainTile().then((img) {
        _tile = img;
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tile = _tile;
    if (tile == null) return const SizedBox.shrink();
    return IgnorePointer(child: CustomPaint(painter: _GrainPainter(tile)));
  }
}

class _GrainPainter extends CustomPainter {
  _GrainPainter(this.tile);
  final ui.Image tile;

  @override
  void paint(Canvas canvas, Size size) {
    final shader = ImageShader(tile, TileMode.repeated, TileMode.repeated, Matrix4.identity().storage);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = shader
        ..color = const Color.fromRGBO(0, 0, 0, 0.035),
    );
  }

  @override
  bool shouldRepaint(_GrainPainter old) => old.tile != tile;
}

/// Pixels of the grain tile, RGBA, matching FrostedGlass.kt FrostGrainBrush.
Uint8List grainPixels({int size = 64, int seed = 0x6A55}) {
  final random = JavaRandom(seed);
  final out = Uint8List(size * size * 4);
  for (var i = 0; i < size * size; i++) {
    final alpha = random.nextInt(256);
    final light = random.nextBoolean();
    final v = light ? 255 : 0;
    out[i * 4] = v;
    out[i * 4 + 1] = v;
    out[i * 4 + 2] = v;
    out[i * 4 + 3] = alpha;
  }
  return out;
}

Future<ui.Image> grainTile() {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(grainPixels(), 64, 64, ui.PixelFormat.rgba8888, completer.complete);
  return completer.future;
}

/// A port of java.util.Random, so the grain tile matches Mochy's pixel for pixel.
class JavaRandom {
  JavaRandom(int seed) : _seed = (seed ^ _multiplier) & _mask;

  static const _multiplier = 0x5DEECE66D;
  static const _mask = (1 << 48) - 1;
  int _seed;

  int next(int bits) {
    _seed = (_seed * _multiplier + 0xB) & _mask;
    return (_seed >> (48 - bits)).toSigned(32);
  }

  int nextInt(int bound) {
    if (bound & -bound == bound) {
      return ((bound * next(31)) >> 31).toSigned(32);
    }
    int bits, val;
    do {
      bits = next(31);
      val = bits % bound;
    } while (bits - val + (bound - 1) < 0);
    return val;
  }

  bool nextBoolean() => next(1) != 0;
}
