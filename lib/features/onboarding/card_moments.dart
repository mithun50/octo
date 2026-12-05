import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/design/motion.dart';
import 'blur_capability.dart';
import 'confetti.dart';
import 'onboarding_design.dart';
import 'profile_id_card.dart';

/// Both card pages move on by themselves after this long (Mochy CardMomentMillis).
const cardMomentDuration = Duration(milliseconds: 3000);

/// Compose graphicsLayer cameraDistance = 14 * density: Android keeps the camera that many
/// inches away at 72 pixels an inch, so 14 x 72 logical pixels from the layer.
const _cameraDistance = 14.0 * 72;

const _deg = math.pi / 180;

double easeOut(double t) => 1 - (1 - t) * (1 - t) * (1 - t);

/// Mochy's easeOutBack, overshoot c1 = 1.4.
double easeOutBack(double t) {
  const c1 = 1.4;
  const c3 = c1 + 1;
  final x = t - 1;
  return 1 + c3 * x * x * x + c1 * x * x;
}

double _clamp01(double v) => v.clamp(0.0, 1.0);

/// A Compose graphicsLayer transform: scale first, then rotations about the centre seen by the
/// layer's camera, then the translation. Android's positive rotationX tips the top edge away
/// and its positive rotationY turns the right edge away; in Flutter's y-down space both are
/// negative angles.
Matrix4 cardLayerTransform({
  double scale = 1,
  double rotationX = 0,
  double rotationY = 0,
  double rotationZ = 0,
  double translationY = 0,
}) {
  final layer = Matrix4.identity()
    ..setEntry(3, 2, 1 / _cameraDistance)
    ..rotateX(-rotationX * _deg)
    ..rotateY(-rotationY * _deg)
    ..rotateZ(rotationZ * _deg)
    ..scaleByDouble(scale, scale, 1, 1);
  if (translationY == 0) return layer;
  // the translation moves the projected layer, so it comes after the camera
  return Matrix4.translationValues(0, translationY, 0)..multiply(layer);
}

/// A clock in seconds for a card moment: 0 to 3 over three seconds of real frames.
AnimationController _momentClock(TickerProvider vsync) => AnimationController(
      vsync: vsync,
      upperBound: cardMomentDuration.inMicroseconds / 1e6,
      duration: cardMomentDuration,
    );

class _Fn extends Animatable<double> {
  const _Fn(this.f);

  final double Function(double) f;

  @override
  double transform(double t) => f(t);
}

/// The Hello page (Mochy CardMoments.kt HelloCardStep): the silver card spins in over a blurred
/// glow, a sweep, a ring and confetti, while the frames are timed to judge the blur.
class HelloCardStep extends StatefulWidget {
  const HelloCardStep({
    super.key,
    required this.username,
    this.photoPath,
    required this.cardNumber,
    required this.joinedText,
    required this.onFinished,
  });

  final String username;
  final String? photoPath;
  final String cardNumber;
  final String joinedText;

  /// Called once after [cardMomentDuration] with what the frames measured.
  final ValueChanged<FrameProbe> onFinished;

  @override
  State<HelloCardStep> createState() => _HelloCardStepState();
}

class _HelloCardStepState extends State<HelloCardStep> with TickerProviderStateMixin {
  late final AnimationController _time = _momentClock(this);
  late final AnimationController _tiltX = AnimationController.unbounded(vsync: this);
  late final AnimationController _tiltY = AnimationController.unbounded(vsync: this);
  final ValueNotifier<double> _sheen = ValueNotifier(0.5);
  late final Confetti _confetti = Confetti.burst(count: 90, seed: javaStringHash(widget.cardNumber));
  late final Listenable _cardMotion = Listenable.merge([_time, _tiltX, _tiltY]);
  FrameProbeRecorder? _recorder;
  bool _finished = false;

  late final Animation<double> _glowAlpha = _time.drive(_Fn((t) => _clamp01(t / 0.5)));
  late final Animation<double> _cardAlpha = _time.drive(_Fn((t) => _clamp01(t / 0.25)));
  late final Animation<double> _textIn = _time.drive(_Fn((t) => easeOut(_clamp01((t - 0.35) / 0.6))));

  @override
  void initState() {
    super.initState();
    _time.addListener(_onFrame);
    _tiltY.addListener(_updateSheen);
    _time.addStatusListener((status) {
      if (status == AnimationStatus.completed) _finish();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_recorder == null) {
      _recorder = FrameProbeRecorder(refreshRateOrDefault(View.maybeOf(context)?.display.refreshRate));
      _time.forward();
    }
  }

  void _onFrame() {
    final elapsed = _time.lastElapsedDuration;
    if (elapsed != null) _recorder?.onFrame(elapsed);
    _updateSheen();
  }

  void _updateSheen() {
    _sheen.value = 0.5 + (_tiltY.value + math.cos(_time.value * 1.4) * 7) / 45;
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    widget.onFinished(
      _recorder?.result() ?? const FrameProbe(frames: 0, slowFrames: 0, averageFrameMs: 0, refreshHz: 60),
    );
  }

  void _drag(DragUpdateDetails d) {
    _tiltY.value = (_tiltY.value + d.delta.dx * 0.12).clamp(-35.0, 35.0);
    _tiltX.value = (_tiltX.value - d.delta.dy * 0.12).clamp(-35.0, 35.0);
  }

  void _release() {
    // Spring.StiffnessLow is 200
    final spring = OctoMotion.spring(0.45, 200);
    for (final c in [_tiltX, _tiltY]) {
      if (OctoMotion.enabled.value) {
        c.animateWith(SpringSimulation(spring, c.value, 0, 0));
      } else {
        c.value = 0;
      }
    }
  }

  Matrix4 _cardTransform(Size size) {
    final t = _time.value;
    final enter = easeOutBack(_clamp01(t / 0.75));
    return cardLayerTransform(
      scale: 0.6 + 0.4 * enter,
      rotationZ: -8 * enter,
      rotationY: (1 - enter) * -55 + _tiltY.value + math.cos(t * 1.4) * 7,
      rotationX: _tiltX.value + math.sin(t * 1.1) * 4,
    );
  }

  @override
  void dispose() {
    _time.dispose();
    _tiltX.dispose();
    _tiltY.dispose();
    _sheen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // Compose BlurEffect takes a radius in pixels; Android turns it into sigma 0.57735 r + 0.5 px
    final sigma = (0.57735 * 56 + 0.5) / dpr;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: _drag,
      onPanEnd: (_) => _release(),
      onPanCancel: _release,
      child: LayoutBuilder(builder: (context, constraints) {
        final size = constraints.biggest;
        final cardWidth = math.min(size.width * 0.86, 420.0);
        final cardHeight = cardWidth / idCardAspect;
        const centerFromTop = 0.42;
        return Stack(
          children: [
            Positioned.fill(child: CustomPaint(painter: _HelloBackdropPainter(dpr))),
            // the benchmark load: a soft silver glow, blurred every frame like the app's glass is
            Positioned.fill(
              child: FadeTransition(
                opacity: _glowAlpha,
                child: RepaintBoundary(
                  child: ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal),
                    child: CustomPaint(painter: _OrbsPainter(_time, centerFromTop)),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: RepaintBoundary(child: CustomPaint(painter: _SweepPainter(_time, centerFromTop, dpr))),
            ),
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(painter: _ConfettiPainter(_time, _confetti, centerFromTop)),
              ),
            ),
            Positioned(
              left: (size.width - cardWidth) / 2,
              top: math.max(0, size.height * centerFromTop - cardHeight / 2),
              width: cardWidth,
              height: cardHeight,
              child: FadeTransition(
                opacity: _cardAlpha,
                child: LiveTransform(
                  listenable: _cardMotion,
                  transform: _cardTransform,
                  child: LiveProfileIdCard(
                    username: widget.username,
                    photoPath: widget.photoPath,
                    cardNumber: widget.cardNumber,
                    joinedText: widget.joinedText,
                    silver: true,
                    sheen: _sheen,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 28,
              right: 28,
              bottom: 40 + bottom,
              child: FadeTransition(
                opacity: _textIn,
                child: LiveTransform(
                  listenable: _textIn,
                  transform: (_) => Matrix4.translationValues(0, (1 - _textIn.value) * 40, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Hello!',
                        style: onbText(64, lineHeight: 66, weight: FontWeight.w700).copyWith(letterSpacing: -2),
                      ),
                      Text('welcome to octo!', style: onbText(15, weight: FontWeight.w700)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      }),
    );
  }
}

/// #2A2A2A to #0E0E0E from the centre, 1400 device pixels out, as Compose's radialGradient.
class _HelloBackdropPainter extends CustomPainter {
  const _HelloBackdropPainter(this.pixelRatio);

  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.radial(
          size.center(Offset.zero),
          1400 / pixelRatio,
          const [Color(0xFF2A2A2A), Color(0xFF0E0E0E)],
        ),
    );
  }

  @override
  bool shouldRepaint(_HelloBackdropPainter old) => old.pixelRatio != pixelRatio;
}

class _OrbsPainter extends CustomPainter {
  _OrbsPainter(this.time, this.centerFromTop) : super(repaint: time);

  final Animation<double> time;
  final double centerFromTop;
  final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final c = Offset(size.width / 2, size.height * centerFromTop);
    for (var i = 0; i < 4; i++) {
      final a = t * (0.6 + i * 0.17) + i * 1.7;
      _paint.color = const Color(0xFFD7D9DE).withValues(alpha: 0.22 - i * 0.04);
      canvas.drawCircle(
        c + Offset(math.cos(a) * size.width * 0.12, math.sin(a * 1.3) * size.width * 0.1),
        size.width * (0.28 + 0.05 * i),
        _paint,
      );
    }
  }

  @override
  bool shouldRepaint(_OrbsPainter old) => old.time != time || old.centerFromTop != centerFromTop;
}

/// The circle that sweeps out from the card as the page opens, and a ring behind it.
class _SweepPainter extends CustomPainter {
  _SweepPainter(this.time, this.centerFromTop, this.pixelRatio) : super(repaint: time);

  final Animation<double> time;
  final double centerFromTop;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final c = Offset(size.width / 2, size.height * centerFromTop);
    final far = math.sqrt(size.width * size.width + size.height * size.height);
    final p = easeOut(_clamp01(t / 0.9));
    if (p < 1) {
      canvas.drawCircle(c, far * p, Paint()..color = Colors.white.withValues(alpha: 0.10 * (1 - p)));
    }
    final ring = easeOut(_clamp01((t - 0.12) / 1.1));
    if (ring >= 0.001 && ring <= 0.999) {
      canvas.drawCircle(
        c,
        far * 0.75 * ring,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3 * (1 - ring) + 1 / pixelRatio
          ..color = Colors.white.withValues(alpha: 0.35 * (1 - ring)),
      );
    }
  }

  @override
  bool shouldRepaint(_SweepPainter old) =>
      old.time != time || old.centerFromTop != centerFromTop || old.pixelRatio != pixelRatio;
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.time, this.confetti, this.centerFromTop) : super(repaint: time);

  final Animation<double> time;
  final Confetti confetti;
  final double centerFromTop;

  @override
  void paint(Canvas canvas, Size size) {
    confetti.paint(canvas, size, Offset(size.width / 2, size.height * centerFromTop), time.value - 0.15);
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) =>
      old.time != time || old.confetti != confetti || old.centerFromTop != centerFromTop;
}

/// The Done page (Mochy CardMoments.kt DoneStep): a tick lands, a faint wave goes out, and the
/// silver card flies up under "You're good to go".
class DoneStep extends StatefulWidget {
  const DoneStep({
    super.key,
    required this.username,
    this.photoPath,
    required this.cardNumber,
    required this.joinedText,
    required this.onFinished,
    this.detail,
  });

  final String username;
  final String? photoPath;
  final String cardNumber;
  final String joinedText;

  /// Called once after [cardMomentDuration].
  final VoidCallback onFinished;

  /// A small line under "You're good to go", such as the providers being downloaded.
  final String? detail;

  @override
  State<DoneStep> createState() => _DoneStepState();
}

class _DoneStepState extends State<DoneStep> with SingleTickerProviderStateMixin {
  late final AnimationController _time = _momentClock(this);
  final ValueNotifier<double> _sheen = ValueNotifier(0.3);
  bool _finished = false;

  late final Animation<double> _labelAlpha = _time.drive(_Fn((t) => _clamp01((t - 0.2) / 0.4)));
  late final Animation<double> _cardAlpha = _time.drive(_Fn((t) => _clamp01((t - 0.15) / 0.3)));

  @override
  void initState() {
    super.initState();
    _time.addListener(() => _sheen.value = 0.3 + _time.value / 3);
    _time.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_finished) {
        _finished = true;
        widget.onFinished();
      }
    });
    _time.forward();
  }

  Matrix4 _badgeTransform(Size size) {
    final s = easeOutBack(_clamp01(_time.value / 0.5));
    return Matrix4.diagonal3Values(s, s, 1);
  }

  Matrix4 _cardTransform(Size size) {
    final t = _time.value;
    final p = easeOutBack(_clamp01((t - 0.15) / 0.8));
    return cardLayerTransform(
      translationY: (1 - p) * size.height * 1.4,
      rotationZ: -6 + (1 - p) * 10,
      rotationY: math.sin(t * 1.2) * 6,
    );
  }

  @override
  void dispose() {
    _time.dispose();
    _sheen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Onb.page,
      child: LayoutBuilder(builder: (context, constraints) {
        // the card gives way on short (landscape) screens so the tick and the words still fit
        final scaler = MediaQuery.textScalerOf(context);
        final above = 68 + 18 + scaler.scale(24) + (widget.detail == null ? 0 : 4 + scaler.scale(18) * 2) + 36 + 24;
        final cardHeight = math.min(
          math.min(constraints.maxWidth * 0.86, 420.0) / idCardAspect,
          math.max(80.0, constraints.maxHeight - above),
        );
        final cardWidth = cardHeight * idCardAspect;
        return Stack(
          children: [
            Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _DoneRingPainter(_time)))),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LiveTransform(
                    listenable: _time,
                    transform: _badgeTransform,
                    child: const PageBadge(Icons.check_rounded, size: 68, iconSize: 34),
                  ),
                  const SizedBox(height: 18),
                  FadeTransition(
                    opacity: _labelAlpha,
                    child: Text("You're good to go", style: onbText(20, weight: FontWeight.w700, color: Onb.subtitle)),
                  ),
                  if (widget.detail != null) ...[
                    const SizedBox(height: 4),
                    FadeTransition(
                      opacity: _labelAlpha,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: Text(
                          widget.detail!,
                          textAlign: TextAlign.center,
                          style: onbText(13, lineHeight: 18, weight: FontWeight.w700, color: Onb.muted),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 36),
                  SizedBox(
                    width: cardWidth,
                    height: cardHeight,
                    child: FadeTransition(
                      opacity: _cardAlpha,
                      child: LiveTransform(
                        listenable: _time,
                        transform: _cardTransform,
                        child: LiveProfileIdCard(
                          username: widget.username,
                          photoPath: widget.photoPath,
                          cardNumber: widget.cardNumber,
                          joinedText: widget.joinedText,
                          silver: true,
                          sheen: _sheen,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      }),
    );
  }
}

/// A faint wave out from the tick as it lands.
class _DoneRingPainter extends CustomPainter {
  _DoneRingPainter(this.time) : super(repaint: time);

  final Animation<double> time;

  @override
  void paint(Canvas canvas, Size size) {
    final ring = easeOut(_clamp01((time.value - 0.1) / 1.0));
    if (ring < 0.001 || ring > 0.999) return;
    canvas.drawCircle(
      size.center(Offset.zero),
      size.width * 0.9 * ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white.withValues(alpha: 0.22 * (1 - ring)),
    );
  }

  @override
  bool shouldRepaint(_DoneRingPainter old) => old.time != time;
}
