import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/design/tokens.dart';
import '../../../music/models.dart';

/// A cover, photo or video frame from YouTube, decoded at the size it is shown.
///
/// The URL is rewritten with [thumbnailAt] to the displayed size in physical pixels (rounded up
/// to a 60 px step so nearby sizes share the disk cache), and the in-memory decode is capped to
/// the displayed size times the device pixel ratio. Only one decode dimension is set, so the
/// picture keeps its aspect ratio for [BoxFit.cover]: the height for square and tall slots, the
/// width for wide ones.
class Art extends StatelessWidget {
  const Art({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    this.radius = 0,
    this.circle = false,
    this.placeholder,
    this.fallbackName,
    this.fadeIn = true,
  });

  /// A square [Art].
  const Art.square({
    super.key,
    required this.url,
    required double size,
    this.radius = 0,
    this.circle = false,
    this.placeholder,
    this.fallbackName,
    this.fadeIn = true,
  })  : width = size,
        height = size;

  final String? url;
  final double width;
  final double height;
  final double radius;
  final bool circle;

  /// Shown until the picture arrives, and when there is none (over the bone colour).
  final Widget? placeholder;

  /// Without a [placeholder]: the name whose first letter shows when there is no picture or it
  /// failed to load ([InitialPlaceholder]). While the picture loads the bone stays plain.
  final String? fallbackName;
  final bool fadeIn;

  /// Tests set this so no image is fetched (there is no cache directory or network there).
  @visibleForTesting
  static bool debugDisableNetwork = false;

  /// The URL size for a slot of [logical] dp at [dpr].
  static int requestSize(double logical, double dpr) {
    final px = (logical * dpr).ceil();
    return math.min(1200, math.max(60, ((px + 59) ~/ 60) * 60));
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    Widget bone(Widget? content) => SizedBox(
      width: width,
      height: height,
      child: ColoredBox(color: OctoColors.bones, child: Center(child: content)),
    );
    final name = fallbackName;
    final loading = bone(placeholder);
    // no picture, or it failed: the initial (Mochy shows a placeholder drawable for both,
    // ui/component/Items.kt:1343-1344)
    final failed = placeholder != null || name == null
        ? loading
        : bone(InitialPlaceholder(name, size: math.min(width, height)));
    Widget child = failed;
    final source = url;
    if (source != null && source.isNotEmpty) {
      if (debugDisableNetwork) {
        child = loading;
      } else {
        final wide = width > height;
        child = CachedNetworkImage(
          imageUrl: thumbnailAt(source, requestSize(math.max(width, height), dpr)),
          width: width,
          height: height,
          fit: BoxFit.cover,
          memCacheWidth: wide ? (width * dpr).round() : null,
          memCacheHeight: wide ? null : (height * dpr).round(),
          fadeInDuration: fadeIn ? const Duration(milliseconds: 160) : Duration.zero,
          fadeOutDuration: Duration.zero,
          placeholderFadeInDuration: Duration.zero,
          placeholder: (_, _) => loading,
          errorWidget: (_, _, _) => failed,
        );
      }
    }
    if (circle) return ClipOval(child: child);
    if (radius > 0) return ClipRRect(borderRadius: BorderRadius.circular(radius), child: child);
    return child;
  }
}

/// The first letter of [name] on the bone colour, for artists without a photo and covers that
/// failed to load.
class InitialPlaceholder extends StatelessWidget {
  const InitialPlaceholder(this.name, {super.key, this.size = 40});

  final String name;
  final double size;

  /// The letter shown for [name]: its first character in capitals, or "?".
  static String initialOf(String name) {
    final t = name.trim();
    return t.isEmpty ? '?' : t.characters.first.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final letter = initialOf(name);
    return Text(
      letter,
      style: TextStyle(fontFamily: 'Inter', fontSize: size * 0.4, fontWeight: FontWeight.w700, color: const Color(0x99FFFFFF)),
    );
  }
}

/// Mochy's Liked songs cover (LikedCover.kt): four corner glows run into each other under a white
/// heart outline.
class LikedArt extends StatelessWidget {
  const LikedArt({super.key, required this.size, this.radius = 0, this.circle = false});

  final double size;
  final double radius;
  final bool circle;

  static const colors = [Color(0xFF6E3F73), Color(0xFF9B6A80), Color(0xFF8C3B3E), Color(0xFF6B7438)];

  @override
  Widget build(BuildContext context) {
    Widget art = SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: const _LikedPainter(colors),
        child: Center(
          child: Icon(Icons.favorite_border_rounded, size: size * 0.4, color: Colors.white),
        ),
      ),
    );
    if (circle) {
      art = ClipOval(child: art);
    } else if (radius > 0) {
      art = ClipRRect(borderRadius: BorderRadius.circular(radius), child: art);
    }
    return RepaintBoundary(child: art);
  }
}

class _LikedPainter extends CustomPainter {
  const _LikedPainter(this.colors);

  final List<Color> colors;

  static const _anchors = [Offset(0.1, 0.08), Offset(0.94, 0.14), Offset(0.06, 0.9), Offset(0.92, 0.94)];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    var r = 0.0, g = 0.0, b = 0.0;
    for (final c in colors) {
      r += c.r;
      g += c.g;
      b += c.b;
    }
    final n = colors.length.toDouble();
    canvas.drawRect(rect, Paint()..color = Color.from(alpha: 1, red: r / n, green: g / n, blue: b / n));
    final radius = math.max(size.width, size.height) * 0.9;
    for (var i = 0; i < colors.length; i++) {
      final c = colors[i];
      final center = Offset(size.width * _anchors[i].dx, size.height * _anchors[i].dy);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            center: Alignment(center.dx / size.width * 2 - 1, center.dy / size.height * 2 - 1),
            radius: radius / math.max(size.width, size.height),
            colors: [c, c.withValues(alpha: 0.72), c.withValues(alpha: 0)],
            stops: const [0, 0.36, 1],
          ).createShader(rect),
      );
    }
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          radius: 0.78,
          colors: [Color(0x00000000), Color(0x00000000), Color(0x38000000)],
          stops: [0, 0.4, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_LikedPainter old) => !listEquals(old.colors, colors);
}
