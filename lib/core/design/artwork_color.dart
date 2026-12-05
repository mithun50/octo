import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:material_color_utilities/material_color_utilities.dart';

/// Colours taken from a cover, the way Mochy does it (Theme.kt extractThemeColor /
/// extractGradientColors): quantize to at most 64 colours with Celebi, rank with Score.
@immutable
class ArtworkColors {
  const ArtworkColors({required this.accent, required this.gradient});

  /// The top-scored colour, for the chrome glass wash and page headers.
  final Color accent;

  /// Two colours for the player background, brightest first, darkened for white text.
  final List<Color> gradient;

  static const fallback = ArtworkColors(accent: Color(0xFF8E8E8E), gradient: [Color(0xFF595959), Color(0xFF0D0D0D)]);
}

final _cache = <String, ArtworkColors>{};
final _pending = <String, Future<ArtworkColors>>{};

/// Colours for the image at [url] (decoded at 112 px; the quantizer runs on a background
/// isolate). Cached per URL.
Future<ArtworkColors> artworkColors(String url) {
  final hit = _cache[url];
  if (hit != null) return SynchronousFuture(hit);
  return _pending[url] ??= _extract(url).then((c) {
    _cache[url] = c;
    _pending.remove(url);
    return c;
  }, onError: (Object _) {
    _pending.remove(url);
    return ArtworkColors.fallback;
  });
}

/// The cached colours for [url], if they were computed before.
ArtworkColors? cachedArtworkColors(String url) => _cache[url];

Future<ArtworkColors> _extract(String url) async {
  final provider = ResizeImage(NetworkImage(url), width: 112, height: 112);
  final completer = Completer<ui.Image>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener((info, _) {
    completer.complete(info.image);
    stream.removeListener(listener);
  }, onError: (e, _) {
    completer.completeError(e);
    stream.removeListener(listener);
  });
  stream.addListener(listener);
  final image = await completer.future.timeout(const Duration(seconds: 15));
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (bytes == null) return ArtworkColors.fallback;
  final argb = await compute(_quantize, bytes.buffer.asUint8List());
  return _toColors(argb);
}

/// Background isolate: RGBA bytes to ranked ARGB colours.
Future<List<int>> _quantize(Uint8List rgba) async {
  final pixels = <int>[];
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 255) continue;
    pixels.add((0xFF << 24) | (rgba[i] << 16) | (rgba[i + 1] << 8) | rgba[i + 2]);
  }
  final result = await QuantizerCelebi().quantize(pixels, 64);
  final ranked = Score.score(result.colorToCount, desired: 4, fallbackColorARGB: 0xFF8E8E8E, filter: true);
  return ranked;
}

ArtworkColors _toColors(List<int> ranked) {
  if (ranked.isEmpty) return ArtworkColors.fallback;
  final colors = ranked.map((c) => Color(c)).toList();
  final accent = colors.first;
  final byLuma = [...colors]..sort((a, b) => b.computeLuminance().compareTo(a.computeLuminance()));
  final top = _darkenIfTooLight(byLuma.first);
  final bottom = byLuma.length > 1 ? _darkenIfTooLight(byLuma[1]) : Color.lerp(top, Colors.black, 0.6)!;
  return ArtworkColors(accent: accent, gradient: [top, bottom]);
}

/// PlayerColorExtractor.darkenIfTooLight: halve saturation; values above 0.45 darken by 35%.
Color _darkenIfTooLight(Color c) {
  final hsv = HSVColor.fromColor(c);
  var v = hsv.value;
  if (v > 0.45) v = (v * 0.65).clamp(0.12, 1.0);
  return hsv.withSaturation(hsv.saturation * 0.5).withValue(v).toColor();
}
