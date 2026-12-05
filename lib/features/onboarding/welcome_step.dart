import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

import '../../core/brand/octo_mark.dart';
import '../../core/design/motion.dart';
import 'onboarding_design.dart';
import 'welcome_backdrop.dart';

/// Where everything on the welcome page sits, from one size unit so a tablet gets the same
/// picture scaled up (Mochy WelcomeStep.kt welcomeLayout). Tall windows get the phone layout;
/// wide ones (tablets, foldables, landscape) their own.
class WelcomeLayout {
  const WelcomeLayout({
    required this.unit,
    required this.titleStart,
    required this.titleTop,
    required this.wordsSize,
    required this.wordsTop,
    required this.dots,
    required this.fadeHeight,
    required this.mark,
  });

  final double unit;
  final double titleStart;
  final double titleTop;
  final double wordsSize;
  final double wordsTop;
  final double dots;
  final double fadeHeight;

  /// Where the Octo mark is drawn, in its own shape, standing where Mochy's girl stands.
  final Rect mark;

  /// The mark's artwork is 951 x 809.
  static const markAspect = 951 / 809;

  factory WelcomeLayout.of(Size size) {
    final w = size.width;
    final h = size.height;
    if (w / h < 0.9) {
      final u = (math.min(w / 393, h / 820)).clamp(0.8, 1.9);
      final titleTop = math.max(64.0, 76 * u);
      // big like a wallpaper, between the title and the closing lines, where the girl stands
      final top = math.max(titleTop + 98 * u, h * 0.25);
      final bottom = h - 120 * u;
      final markWidth = math.max(0.0, math.min(w * 0.86, (bottom - top) * markAspect));
      final markHeight = markWidth / markAspect;
      return WelcomeLayout(
        unit: u,
        titleStart: math.max(24, 36 * u),
        titleTop: titleTop,
        wordsSize: 128 * u,
        wordsTop: h * 0.235,
        dots: 17.5 * u,
        fadeHeight: h * 0.3,
        mark: Rect.fromCenter(center: Offset(w / 2, (top + bottom) / 2), width: markWidth, height: markHeight),
      );
    }
    final u = (math.min(w / 900, h / 520)).clamp(0.7, 1.8);
    // on the right like the girl, with the title on the left
    final markHeight = math.min(h * 0.62, w * 0.42 / markAspect);
    final markWidth = markHeight * markAspect;
    final right = w - math.max(24.0, w * 0.06);
    return WelcomeLayout(
      unit: u,
      titleStart: 48 * u,
      titleTop: math.max(56, h * 0.16),
      wordsSize: 128 * u,
      wordsTop: h * 0.06,
      dots: 17.5 * u,
      fadeHeight: h * 0.26,
      mark: Rect.fromLTWH(math.max(w * 0.4, right - markWidth), h * 0.5 - markHeight / 2, markWidth, markHeight),
    );
  }
}

/// The first onboarding page: the Octo mark over drifting welcomes. A tap anywhere moves on.
///
/// Everything that moves reads one clock, [_seconds], ticked by one ticker, and is drawn by
/// painters that repaint from it; no widget rebuilds per frame. The clock only runs while the
/// page can be seen (tickers follow [TickerMode]) and animations are on.
class WelcomeStep extends StatefulWidget {
  const WelcomeStep({super.key, required this.onNext});

  /// Called once, 400 ms after the first tap, while the page plays its leaving animation.
  final VoidCallback onNext;

  @override
  State<WelcomeStep> createState() => _WelcomeStepState();
}

class _WelcomeStepState extends State<WelcomeStep> with TickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(vsync: this, duration: OctoMotion.ms(650));
  late final AnimationController _leave = AnimationController(vsync: this, duration: OctoMotion.ms(380));
  late final AnimationController _wordsIn = AnimationController(vsync: this, duration: OctoMotion.ms(700));
  late final AnimationController _appear = AnimationController.unbounded(vsync: this);
  late final Animation<double> _enterCurve = _enter.drive(CurveTween(curve: OctoCurves.fastOutSlowIn));
  late final Animation<double> _leaveCurve = _leave.drive(CurveTween(curve: OctoCurves.fastOutSlowIn));
  late final Animation<double> _wordsAlpha = _wordsIn.drive(CurveTween(curve: OctoCurves.fastOutSlowIn));
  late final Animation<double> _textAlpha = _Fade(_enterCurve, _leaveCurve);

  /// The page's one clock, in seconds: the words and the mark read it.
  final ValueNotifier<double> _seconds = ValueNotifier(0);
  late final Ticker _clock = createTicker(_tick);
  Duration _lastTick = Duration.zero;

  /// The mark once its images are in; until then it simply draws nothing.
  final ValueNotifier<_LoadedMark?> _mark = ValueNotifier(null);

  WelcomeWordStrip? _strip;
  WelcomeWordStripBuilder? _building;
  double? _stripFor;
  bool _leaving = false;
  Timer? _next;

  @override
  void initState() {
    super.initState();
    _enter.forward();
    if (OctoMotion.enabled.value) _clock.start();
    // not awaited: in tests and on a cold start the images may take a while, or never come
    OctoMarkAssets.load().then(_onMarkLoaded, onError: (Object error, StackTrace stack) {
      debugPrint('onboarding: the Octo mark did not load: $error');
    });
  }

  void _onMarkLoaded(OctoMarkAssets assets) {
    if (!mounted) return;
    _mark.value = _LoadedMark(assets, _seconds.value);
    // Mochy's girl rises in on spring(0.9, 90) once her layers are decoded
    if (OctoMotion.enabled.value) {
      _appear.animateWith(SpringSimulation(OctoMotion.spring(0.9, 90), 0, 1, 0)).then((_) {
        if (mounted) _appear.value = 1;
      });
    } else {
      _appear.value = 1;
    }
  }

  void _tick(Duration elapsed) {
    // a stall only counts as a short step, so nothing leaps forward after a hitch
    final dt = ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastTick = elapsed;
    _seconds.value += dt;
  }

  /// Lays the words out a few per frame after the first one, then fades them in, so the page
  /// shows at once.
  void _ensureStrip(double fontSize) {
    if (_stripFor == fontSize) return;
    _stripFor = fontSize;
    _building?.dispose();
    final builder = _building = WelcomeWordStripBuilder(fontSize);
    void step(Duration _) {
      if (!mounted || _building != builder) return;
      if (!builder.step(const Duration(milliseconds: 4))) {
        SchedulerBinding.instance.addPostFrameCallback(step);
        SchedulerBinding.instance.scheduleFrame();
        return;
      }
      _building = null;
      final strip = builder.finish();
      setState(() {
        _strip?.dispose();
        _strip = strip;
      });
      _wordsIn.forward();
    }

    SchedulerBinding.instance.addPostFrameCallback(step);
  }

  void _onTap() {
    // a second tap while the page is leaving would skip a step
    if (_leaving) return;
    _leaving = true;
    _leave.forward();
    _next = Timer(const Duration(milliseconds: 400), widget.onNext);
  }

  @override
  void dispose() {
    _next?.cancel();
    _clock.dispose();
    _enter.dispose();
    _leave.dispose();
    _wordsIn.dispose();
    _appear.dispose();
    _seconds.dispose();
    _mark.dispose();
    _building?.dispose();
    _strip?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Semantics(
      button: true,
      label: 'Tap anywhere to continue',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _onTap,
        child: ColoredBox(
          color: WelcomeColors.page,
          child: LayoutBuilder(builder: (context, constraints) {
            final size = constraints.biggest;
            final layout = WelcomeLayout.of(size);
            final u = layout.unit;
            _ensureStrip(layout.wordsSize);
            final strip = _strip;
            final textAlpha = _textAlpha;
            return Stack(
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(painter: WelcomeDotsPainter(spacing: layout.dots)),
                  ),
                ),
                if (strip != null)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: WelcomeWordsPainter(
                          strip: strip,
                          seconds: _seconds,
                          fade: _wordsAlpha,
                          top: layout.wordsTop,
                        ),
                      ),
                    ),
                  ),
                // the glow holds still, so it only repaints while the mark fades
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _MarkGlowPainter(rect: layout.mark, appear: _appear, leave: _leaveCurve),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _WelcomeMarkPainter(
                        mark: _mark,
                        rect: layout.mark,
                        seconds: _seconds,
                        appear: _appear,
                        leave: _leaveCurve,
                      ),
                    ),
                  ),
                ),
                // the bottom of the art melts into the page under the closing line
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: layout.fadeHeight,
                  child: const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x00000000), Color(0xDB1C1C1C), WelcomeColors.page],
                          stops: [0, 0.55, 1],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: layout.titleStart,
                  top: layout.titleTop,
                  right: 24,
                  child: FadeTransition(
                    opacity: textAlpha,
                    child: LiveTransform(
                      listenable: _enterCurve,
                      transform: (_) => Matrix4.translationValues(0, (1 - _enterCurve.value) * 18, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Welcome to',
                            style: onbText(26 * u,
                                lineHeight: 30 * u, color: const Color(0xFFA7A7A7), tracking: Onb.titleTracking),
                          ),
                          Text(
                            'Octo',
                            style: onbText(58 * u,
                                lineHeight: 60 * u, weight: FontWeight.w700, tracking: Onb.titleTracking),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: layout.titleStart,
                  right: 24,
                  bottom: 30 + bottomInset,
                  child: FadeTransition(
                    opacity: textAlpha,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          "Let's start listening!",
                          style: onbText(23 * u,
                              lineHeight: 27 * u,
                              weight: FontWeight.w700,
                              color: const Color(0xFFD0D0D0),
                              tracking: Onb.titleTracking),
                        ),
                        Text(
                          'Tap anywhere to continue',
                          style: onbText(14 * u, lineHeight: 18 * u, color: Onb.muted),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }
}

/// The mark's images, and the page clock's reading when they arrived.
@immutable
class _LoadedMark {
  const _LoadedMark(this.assets, this.startedAt);

  final OctoMarkAssets assets;
  final double startedAt;
}

/// The Octo mark, drawn with [OctoMarkPainter] from the page clock: one shine as it appears,
/// then the bars dance and the body waves while it floats 6 dp up and down every 4 s. It
/// rises 40 dp as it appears and drops 56 dp as the page leaves, like Mochy's girl.
class _WelcomeMarkPainter extends CustomPainter {
  _WelcomeMarkPainter({
    required this.mark,
    required this.rect,
    required this.seconds,
    required this.appear,
    required this.leave,
  }) : super(repaint: Listenable.merge([mark, seconds, appear, leave]));

  final ValueListenable<_LoadedMark?> mark;
  final Rect rect;
  final ValueListenable<double> seconds;
  final ValueListenable<double> appear;
  final ValueListenable<double> leave;

  static const _introSeconds = 1.6;

  @override
  void paint(Canvas canvas, Size size) {
    final loaded = mark.value;
    if (loaded == null || rect.isEmpty) return;
    final shown = appear.value;
    final gone = leave.value;
    final alpha = shown.clamp(0.0, 1.0) * (1 - gone);
    if (alpha <= 0.001) return;

    final now = seconds.value;
    final t = math.max(0.0, now - loaded.startedAt);
    final energy = 1 - math.exp(-t * 2.5);
    final spec = loaded.assets.spec;
    final pose = OctoMarkPose(
      time: t,
      wave: 0.12 + 0.18 * energy,
      sweep: t < _introSeconds ? -0.4 + (t / _introSeconds) * 2.0 : -1,
      barLevels: equalizerLevels(spec.bars.length, t, energy: 0.85 * energy),
    );
    final float = math.sin(now * 2 * math.pi / 4) * 6;
    final dy = float + (1 - shown) * 40 + gone * 56;

    canvas.save();
    canvas.translate(rect.left, rect.top + dy);
    final layered = alpha < 0.99;
    if (layered) {
      canvas.saveLayer(Offset.zero & rect.size, Paint()..color = Color.fromRGBO(0, 0, 0, alpha));
    }
    OctoMarkPainter(loaded.assets, pose).paint(canvas, rect.size);
    if (layered) canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WelcomeMarkPainter old) =>
      old.mark != mark || old.rect != rect || old.seconds != seconds || old.appear != appear || old.leave != leave;
}

/// A soft silver glow behind the mark, so the silver reads against the dark page. Still: it
/// repaints only while the mark appears or leaves.
class _MarkGlowPainter extends CustomPainter {
  _MarkGlowPainter({required this.rect, required this.appear, required this.leave})
      : super(repaint: Listenable.merge([appear, leave]));

  final Rect rect;
  final Animation<double> appear;
  final Animation<double> leave;

  @override
  void paint(Canvas canvas, Size size) {
    final alpha = appear.value.clamp(0.0, 1.0) * (1 - leave.value);
    if (alpha <= 0.001 || rect.isEmpty) return;
    final center = rect.center;
    final radius = rect.longestSide * 0.62;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          radius,
          [
            const Color(0xFFD7D9DE).withValues(alpha: 0.18 * alpha),
            const Color(0xFFD7D9DE).withValues(alpha: 0.07 * alpha),
            const Color(0x00D7D9DE),
          ],
          const [0, 0.45, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_MarkGlowPainter old) => old.rect != rect || old.appear != appear || old.leave != leave;
}

/// enter x (1 - leave), the alpha of the page's text, without rebuilding anything.
class _Fade extends CompoundAnimation<double> {
  _Fade(Animation<double> enter, Animation<double> leave) : super(first: enter, next: leave);

  @override
  double get value => first.value * (1 - next.value);
}
