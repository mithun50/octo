import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/design/artwork_color.dart';
import '../../core/design/motion.dart';
import '../../music/models.dart';

/// The open player's backdrop: a dark base, the cover's two colours, and the
/// cover itself blurred once at 64 px and stretched (never a live blur). It
/// fades in by 18% open and scales 1.10 to 1.0 as the sheet opens, and
/// crossfades over 650 ms when the song changes (ui-reference.md section 5).
class PlayerBackdrop extends StatefulWidget {
  const PlayerBackdrop({super.key, required this.thumbnail, required this.progress});

  /// The current song's thumbnail URL, any size.
  final String? thumbnail;
  final ValueListenable<double> progress;

  @override
  State<PlayerBackdrop> createState() => _PlayerBackdropState();
}

class _BackdropLayer {
  _BackdropLayer(this.url, this.colors, this.image);
  final String? url;
  final ArtworkColors colors;
  final ui.Image? image;

  void dispose() => image?.dispose();
}

class _PlayerBackdropState extends State<PlayerBackdrop> with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(vsync: this, value: 1);
  _BackdropLayer? _previous;
  _BackdropLayer? _current;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load(widget.thumbnail);
  }

  @override
  void didUpdateWidget(PlayerBackdrop old) {
    super.didUpdateWidget(old);
    if (old.thumbnail != widget.thumbnail) _load(widget.thumbnail);
  }

  Future<void> _load(String? url) async {
    final gen = ++_gen;
    _BackdropLayer layer;
    if (url == null) {
      layer = _BackdropLayer(null, ArtworkColors.fallback, null);
    } else {
      final results = await Future.wait<Object?>([
        artworkColors(url).timeout(const Duration(seconds: 4), onTimeout: () => ArtworkColors.fallback),
        blurredCover(url).timeout(const Duration(seconds: 4), onTimeout: () => null).catchError((Object _) => null),
      ]);
      final image = results[1] as ui.Image?;
      if (!mounted || gen != _gen) {
        image?.dispose();
        return;
      }
      layer = _BackdropLayer(url, results[0] as ArtworkColors, image);
    }
    if (!mounted) return;
    setState(() {
      _previous?.dispose();
      _previous = _current;
      _current = layer;
    });
    if (_previous == null) {
      _fade.value = 1;
    } else {
      _fade.duration = OctoMotion.ms(650);
      _fade.forward(from: 0).whenComplete(() {
        if (!mounted || _fade.value < 1) return;
        setState(() {
          _previous?.dispose();
          _previous = null;
        });
      });
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _previous?.dispose();
    _current?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _BackdropPainter(
          progress: widget.progress,
          fade: _fade,
          previous: _previous,
          current: _current,
        ),
      ),
    );
  }
}

/// The cover at 64 px, blurred once into a new image. Null when it can't load.
Future<ui.Image?> blurredCover(String url, {int size = 64, double sigma = 2.6}) async {
  final provider = ResizeImage(CachedNetworkImageProvider(thumbnailAt(url, 144)), width: size, height: size);
  final completer = Completer<ui.Image?>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener((info, _) {
    if (!completer.isCompleted) completer.complete(info.image.clone());
    info.dispose();
    stream.removeListener(listener);
  }, onError: (Object e, StackTrace? _) {
    if (!completer.isCompleted) completer.complete(null);
    stream.removeListener(listener);
  });
  stream.addListener(listener);
  final source = await completer.future;
  if (source == null) return null;
  try {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final dst = Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble());
    canvas.drawImageRect(
      source,
      Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
      dst,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
    );
    final picture = recorder.endRecording();
    final out = await picture.toImage(size, size);
    picture.dispose();
    return out;
  } finally {
    source.dispose();
  }
}

/// How solid the backdrop is at sheet progress [p]: all there by 18% open,
/// with the sheet still little more than the pill (MorphingCover.kt).
double backdropAlpha(double p) => OctoCurves.fastOutSlowIn.transform((p / 0.18).clamp(0.0, 1.0));

class _BackdropPainter extends CustomPainter {
  _BackdropPainter({required this.progress, required this.fade, required this.previous, required this.current})
      : super(repaint: Listenable.merge([progress, fade]));

  final ValueListenable<double> progress;
  final Animation<double> fade;
  final _BackdropLayer? previous;
  final _BackdropLayer? current;

  static const _base = [Color(0xFF2A2A2E), Color(0xFF1A1A1D), Color(0xFF0E0E10)];

  void _layer(Canvas canvas, Rect rect, _BackdropLayer layer, double alpha) {
    if (alpha <= 0.002) return;
    final a = alpha.clamp(0.0, 1.0);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [for (final c in _base) c.withValues(alpha: a)],
          stops: const [0, 0.55, 1],
        ).createShader(rect),
    );
    final g = layer.colors.gradient;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [g.first.withValues(alpha: 0.9 * a), g.last.withValues(alpha: 0.9 * a)],
        ).createShader(rect),
    );
    final image = layer.image;
    if (image != null) {
      // the square cover, cropped to fill the screen
      final side = rect.longestSide;
      final dst = Rect.fromCenter(center: rect.center, width: side, height: side);
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        dst,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(0, 0, 0, 0.55 * a),
      );
    }
    // keeps white text readable over a light cover
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.fromRGBO(0, 0, 0, 0.12 * a),
            Color.fromRGBO(0, 0, 0, 0.30 * a),
            Color.fromRGBO(0, 0, 0, 0.62 * a),
          ],
          stops: const [0, 0.5, 1],
        ).createShader(rect),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final p = progress.value.clamp(0.0, 1.0);
    final alpha = backdropAlpha(p);
    if (alpha <= 0.002) return;
    final rect = Offset.zero & size;
    final s = 1.10 - 0.10 * p;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(s, s);
    canvas.translate(-size.width / 2, -size.height / 2);
    final t = OctoCurves.fastOutSlowIn.transform(fade.value.clamp(0.0, 1.0));
    final prev = previous;
    final cur = current;
    if (prev != null && t < 1) _layer(canvas, rect, prev, alpha);
    if (cur != null) {
      _layer(canvas, rect, cur, prev != null ? alpha * t : alpha);
    } else {
      _layer(canvas, rect, _BackdropLayer(null, ArtworkColors.fallback, null), alpha);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      old.previous != previous || old.current != current || old.progress != progress || old.fade != fade;
}
