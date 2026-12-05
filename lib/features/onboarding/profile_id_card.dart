import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/design/motion.dart';
import 'onboarding_design.dart';
import 'profile_provider.dart';

/// Width to height of the card, from the mock (332 x 176).
const double idCardAspect = 1.89;

/// The name the card shows: the trimmed username, or "{username}" while it is blank.
String idCardName(String username) {
  final name = username.trim();
  return name.isEmpty ? '{username}' : name;
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "joined at Nov 15, 2026", the US medium date Mochy prints under the name.
String idCardJoinedText(DateTime date) => 'joined at ${_months[date.month - 1]} ${date.day}, ${date.year}';

/// The profile ID card (Mochy ProfileIdCard.kt): dark on the Profile page, brushed silver on
/// Hello and Done. Everything scales with the card's width (unit = width / 332). Without a photo
/// (or when it fails to load) the circle shows the username's first letter ([profileInitial]).
class ProfileIdCard extends StatelessWidget {
  const ProfileIdCard({
    super.key,
    required this.username,
    this.photoPath,
    required this.cardNumber,
    required this.joinedText,
    this.silver = false,
    this.sheen = 0.5,
    this.onPhotoTap,
  });

  final String username;
  final String? photoPath;
  final String cardNumber;
  final String joinedText;
  final bool silver;

  /// Where the silver highlight sits, 0..1 across the card.
  final double sheen;

  /// Makes the photo circle tappable, with an "add" badge on its rim while there is no photo.
  final VoidCallback? onPhotoTap;

  @override
  Widget build(BuildContext context) {
    return LiveProfileIdCard(
      username: username,
      photoPath: photoPath,
      cardNumber: cardNumber,
      joinedText: joinedText,
      silver: silver,
      sheen: _ConstSheen(sheen),
      onPhotoTap: onPhotoTap,
    );
  }
}

/// [ProfileIdCard] with its silver highlight driven by [sheen], so a page can move the
/// highlight every frame and only the card's surface repaints.
class LiveProfileIdCard extends StatelessWidget {
  const LiveProfileIdCard({
    super.key,
    required this.username,
    this.photoPath,
    required this.cardNumber,
    required this.joinedText,
    this.silver = false,
    required this.sheen,
    this.onPhotoTap,
  });

  final String username;
  final String? photoPath;
  final String cardNumber;
  final String joinedText;
  final bool silver;

  /// Where the silver highlight sits, 0..1 across the card.
  final ValueListenable<double> sheen;
  final VoidCallback? onPhotoTap;

  @override
  Widget build(BuildContext context) {
    final name = idCardName(username);
    final body = silver ? const Color(0xFF111114) : Colors.white;
    final muted = silver ? const Color(0xFF3A3A40) : const Color(0xFFB5B5B5);
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.hasBoundedWidth ? constraints.maxWidth : 332.0;
      final height = width / idCardAspect;
      final u = width / 332;
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
      return SizedBox(
        width: width,
        height: height,
        // the card is a graphic scaled by its own unit, so the system font size doesn't push its
        // text out of the frame
        child: MediaQuery.withNoTextScaling(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (silver)
                  CustomPaint(painter: _SilverSurfacePainter(sheen, pixelRatio: dpr))
                else
                  const ColoredBox(color: Color(0xFF2F2F2F)),
                RepaintBoundary(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(22 * u, 20 * u, 12 * u, 18 * u),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'PROFILE USR#$cardNumber',
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.clip,
                                style: onbText(11 * u, color: muted, fontFamily: 'monospace'),
                              ),
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Row(
                                    children: [
                                      _Photo(
                                        size: 96 * u,
                                        path: photoPath,
                                        initial: profileInitial(username),
                                        color: silver ? const Color(0xFF5A5A60) : const Color(0xFF4F4F4F),
                                        letterColor: const Color(0xFFF2F2F4),
                                        ringColor: silver ? const Color(0xFFD7D9DE) : const Color(0xFF2F2F2F),
                                        onTap: onPhotoTap,
                                      ),
                                      SizedBox(width: 18 * u),
                                      Expanded(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            if (silver)
                                              Text(
                                                'ID CARD OF',
                                                maxLines: 1,
                                                style: onbText(10 * u, color: muted, fontFamily: 'monospace'),
                                              ),
                                            Text(
                                              name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: onbText(21 * u, weight: FontWeight.w700, color: body),
                                            ),
                                            Text(
                                              joinedText,
                                              maxLines: 1,
                                              overflow: TextOverflow.clip,
                                              style: onbText(10.5 * u, color: body.withValues(alpha: 0.85)),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 40 * u,
                        child: MarqueeStrip(
                          text: '$name`s CARD',
                          color: silver ? const Color(0xFF2B2B30).withValues(alpha: 0.75) : const Color(0xFF8A8A8A),
                          background: silver ? Colors.black.withValues(alpha: 0.18) : const Color(0xFF1B1B1B),
                          fontSize: 17 * u,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _Photo extends StatelessWidget {
  const _Photo({
    required this.size,
    required this.path,
    required this.initial,
    required this.color,
    required this.letterColor,
    required this.ringColor,
    this.onTap,
  });

  final double size;
  final String? path;

  /// Shown when there is no photo, or it fails to load ([profileInitial]).
  final String initial;
  final Color color;
  final Color letterColor;

  /// The card colour, around the add badge so it stands off the circle.
  final Color ringColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final path = this.path;
    final letter = Center(
      child: ExcludeSemantics(
        child: Text(
          initial,
          key: const ValueKey('profileIdCard.initial'),
          maxLines: 1,
          softWrap: false,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: size * 0.42,
            height: 1,
            fontWeight: FontWeight.w700,
            letterSpacing: 0,
            color: letterColor,
          ),
        ),
      ),
    );
    final Widget inner;
    if (path != null) {
      inner = Image.file(
        File(path),
        fit: BoxFit.cover,
        width: size,
        height: size,
        gaplessPlayback: true,
        // the bare circle while it loads, the letter when the file is gone or broken
        frameBuilder: (context, child, frame, sync) => frame == null && !sync ? const SizedBox.shrink() : child,
        errorBuilder: (context, error, stack) => letter,
      );
    } else {
      inner = letter;
    }
    Widget circle = Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: inner,
    );
    if (onTap != null) {
      if (path == null) {
        // the letter fills the circle, so the "add a photo" hint moves to a badge on its rim
        final badge = size * 0.3;
        circle = SizedBox.square(
          dimension: size,
          child: Stack(
            children: [
              circle,
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  width: badge,
                  height: badge,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEDEDED),
                    shape: BoxShape.circle,
                    border: Border.all(color: ringColor, width: size * 0.025),
                  ),
                  alignment: Alignment.center,
                  child: Icon(Icons.add_rounded, size: badge * 0.7, color: const Color(0xFF2F2F2F)),
                ),
              ),
            ],
          ),
        );
      }
      circle = Semantics(
        button: true,
        label: path == null ? 'Add a profile picture' : 'Change the profile picture',
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: circle),
      );
    }
    return circle;
  }
}

class _ConstSheen extends ValueListenable<double> {
  const _ConstSheen(this.value);

  @override
  final double value;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}

  @override
  bool operator ==(Object other) => other is _ConstSheen && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

/// Mochy's highlight is a screen blend of a gradient from transparent black to white at 55%,
/// interpolated unpremultiplied, which comes out as white at 0.55 t^2 alpha. Drawn as plain
/// source-over white with those alphas it looks the same and needs no advanced blend.
const _sheenColors = [
  Color(0x00FFFFFF),
  Color(0x09FFFFFF),
  Color(0x23FFFFFF),
  Color(0x4FFFFFFF),
  Color(0x8CFFFFFF),
  Color(0x4FFFFFFF),
  Color(0x23FFFFFF),
  Color(0x09FFFFFF),
  Color(0x00FFFFFF),
];
const _sheenStops = [0.0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875, 1.0];

/// Brushed silver: a diagonal base, fine horizontal grain every 3 device pixels, and a soft
/// diagonal highlight screened over it at the sheen position.
class _SilverSurfacePainter extends CustomPainter {
  _SilverSurfacePainter(this.sheen, {required this.pixelRatio}) : super(repaint: sheen);

  final ValueListenable<double> sheen;
  final double pixelRatio;

  Size? _cachedFor;
  Paint? _base;
  Float32List? _evenLines;
  Float32List? _oddLines;

  void _prepare(Size size) {
    if (_cachedFor == size) return;
    _cachedFor = size;
    _base = Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(size.width, size.height),
        const [Color(0xFFBFC1C6), Color(0xFFE9EAEE), Color(0xFFA9ABB2), Color(0xFFD7D9DE), Color(0xFF9C9EA5)],
        const [0, 0.35, 0.55, 0.8, 1],
      );
    // Mochy draws the grain in device pixels: a 1px line every 3px, alternating 5% and 2.5% white
    final step = 3 / pixelRatio;
    final count = (size.height * pixelRatio / 3).floor();
    final even = <double>[];
    final odd = <double>[];
    for (var i = 0; i < count; i++) {
      final y = i * step;
      (i.isEven ? even : odd).addAll([0, y, size.width, y]);
    }
    _evenLines = Float32List.fromList(even);
    _oddLines = Float32List.fromList(odd);
  }

  @override
  void paint(Canvas canvas, Size size) {
    _prepare(size);
    final rect = Offset.zero & size;
    canvas.drawRect(rect, _base!);
    final line = Paint()..strokeWidth = 1 / pixelRatio;
    canvas.drawRawPoints(ui.PointMode.lines, _evenLines!, line..color = const Color(0x0DFFFFFF));
    canvas.drawRawPoints(ui.PointMode.lines, _oddLines!, line..color = const Color(0x06FFFFFF));
    final center = sheen.value.clamp(-0.2, 1.2) * size.width;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(center - size.width * 0.35, 0),
          Offset(center + size.width * 0.15, size.height),
          _sheenColors,
          _sheenStops,
        ),
    );
  }

  @override
  bool shouldRepaint(_SilverSurfacePainter old) => old.sheen != sheen || old.pixelRatio != pixelRatio;
}

/// One full pass of the side strip's text.
const _marqueePeriodSeconds = 5.2;

/// Vertical text turned a quarter clockwise and sliding downward forever. Drawn, not rebuilt:
/// the text is laid out once and the painter only moves it.
class MarqueeStrip extends StatefulWidget {
  const MarqueeStrip({
    super.key,
    required this.text,
    required this.color,
    required this.background,
    required this.fontSize,
  });

  final String text;
  final Color color;
  final Color background;
  final double fontSize;

  @override
  State<MarqueeStrip> createState() => _MarqueeStripState();
}

class _MarqueeStripState extends State<MarqueeStrip> with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _progress = ValueNotifier(0);

  /// Only made when motion is on. Created lazily it would first be built in dispose() when
  /// motion is off, and creating a ticker there throws (no TickerMode lookup after deactivate).
  Ticker? _ticker;
  Duration _last = Duration.zero;
  TextPainter? _text;

  @override
  void initState() {
    super.initState();
    if (OctoMotion.enabled.value) _ticker = createTicker(_tick)..start();
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    _progress.value = (_progress.value + dt / _marqueePeriodSeconds) % 1;
  }

  TextPainter _layout() {
    final existing = _text;
    if (existing != null) return existing;
    final painter = TextPainter(
      text: TextSpan(
        // the dot is U+00B7, the separator Mochy's strip uses
        text: '${widget.text}   \u00B7   ',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: widget.fontSize,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: widget.color,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return _text = painter;
  }

  @override
  void didUpdateWidget(MarqueeStrip old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || old.color != widget.color || old.fontSize != widget.fontSize) {
      _text?.dispose();
      _text = null;
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _progress.dispose();
    _text?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _MarqueePainter(_progress, _layout(), widget.background),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _MarqueePainter extends CustomPainter {
  _MarqueePainter(this.progress, this.text, this.background) : super(repaint: progress);

  final ValueListenable<double> progress;
  final TextPainter text;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = background);
    canvas.save();
    canvas.clipRect(rect);
    // turned a quarter clockwise, the text's x axis runs down the strip, so moving it +x scrolls
    // it downward
    canvas.rotate(math.pi / 2);
    canvas.translate(0, -size.width / 2 - text.height / 2);
    final step = math.max(text.width, 1.0);
    var x = -step + progress.value * step;
    while (x < size.height) {
      text.paint(canvas, Offset(x, 0));
      x += step;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarqueePainter old) =>
      old.progress != progress || old.text != text || old.background != background;
}
