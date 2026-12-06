import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

import '../design/motion.dart';
import '../design/theme.dart';
import 'octo_mark.dart';

/// The cold-start intro: the mark blooms out of the dark, its bars rise like an equalizer, the
/// play button pops with a ripple, a shine runs across it, the word "Octo" writes itself, and then
/// the mark flies into the home header while the app fades in underneath.
class OctoIntro extends StatefulWidget {
  const OctoIntro({super.key, required this.child});

  final Widget child;

  /// Where the mark lands: the home header's mark slot sets this key.
  static final GlobalKey targetKey = GlobalKey(debugLabel: 'octo-intro-target');

  /// True once the intro has finished (or was skipped); the header mark shows itself then.
  static final ValueNotifier<bool> done = ValueNotifier(false);

  @override
  State<OctoIntro> createState() => _OctoIntroState();
}

class _OctoIntroState extends State<OctoIntro> with SingleTickerProviderStateMixin {
  static const _flyAt = 2.35; // seconds
  static const _flyFor = 0.7;
  static const _end = _flyAt + _flyFor;

  Ticker? _ticker;
  OctoMarkAssets? _assets;
  double _t = 0;
  double _skipOffset = 0; // jumps the clock forward when the user taps to skip
  Rect? _flyFrom;
  Rect? _flyTo;
  bool _finished = false;

  // springs evaluated by time, so the whole intro is a pure function of the clock
  final _markScale = SpringSimulation(composeSpring(0.62, 160), 0.72, 1, 0);
  final _barSpring = SpringSimulation(composeSpring(0.45, 260), 0, 1, 0);
  final _playSpring = SpringSimulation(composeSpring(0.42, 420), 0, 1, 0);

  @override
  void initState() {
    super.initState();
    // done already: this state was remounted mid-session, the intro must not play again
    if (!OctoMotion.enabled.value || OctoIntro.done.value) {
      _finish();
      return;
    }
    OctoMarkAssets.load().then((a) {
      if (!mounted) return;
      setState(() => _assets = a);
      _ticker = createTicker(_tick)..start();
    });
  }

  void _tick(Duration elapsed) {
    final t = elapsed.inMicroseconds / 1e6 * OctoMotion.speed.value + _skipOffset;
    if (t >= _flyAt && _flyTo == null) _captureFlight();
    if (t >= _end) {
      _finish();
      return;
    }
    setState(() => _t = t);
  }

  void _captureFlight() {
    final size = MediaQuery.sizeOf(context);
    _flyFrom = _markRect(size);
    _flyTo = _targetRect() ?? Rect.fromCenter(center: _flyFrom!.center, width: 0, height: 0);
  }

  /// The header slot as it is on screen now. The app underneath is still scaling down to 1 while
  /// the mark flies, so this is re-read every frame instead of once, or the mark lands short.
  Rect? _targetRect() {
    final box = OctoIntro.targetKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    // in the intro's own coordinates: on desktop the app is zoomed, so window coordinates differ
    return box.localToGlobal(Offset.zero, ancestor: context.findRenderObject()) & box.size;
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    _ticker?.stop();
    OctoIntro.done.value = true;
    if (mounted) setState(() {});
  }

  void _skip() {
    if (_t < _flyAt) _skipOffset += _flyAt - _t;
  }

  Rect _markRect(Size screen) {
    final w = screen.width * 0.64;
    final h = w * 809 / 951;
    return Rect.fromCenter(center: Offset(screen.width / 2, screen.height * 0.42), width: w, height: h);
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  static double _seg(double t, double from, double to) => ((t - from) / (to - from)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final appReveal = _finished ? 1.0 : Curves.easeOut.transform(_seg(_t, _flyAt - 0.05, _end));
    final assets = _assets;
    final size = MediaQuery.sizeOf(context);
    // the app keeps the same place in the tree before and after the intro, so nothing in it is
    // rebuilt from scratch (scroll positions, the hero's page) when the intro ends
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(
          opacity: appReveal,
          child: Transform.scale(scale: 1.06 - 0.06 * appReveal, child: widget.child),
        ),
        if (!_finished)
          // The intro sits above the app's Navigator, where there is no Material: without one
          // its text is drawn with Flutter's yellow "missing Material" double underline.
          Material(
            type: MaterialType.transparency,
            child: assets != null ? _buildIntro(assets, size, appReveal) : const ColoredBox(color: Colors.black),
          ),
      ],
    );
  }

  Widget _buildIntro(OctoMarkAssets assets, Size size, double appReveal) {
    final t = _t;
    final spec = assets.spec;
    final flying = t >= _flyAt && _flyFrom != null && _flyTo != null;
    if (flying) _flyTo = _targetRect() ?? _flyTo;
    final fly = OctoCurves.fastOutSlowIn.transform(_seg(t, _flyAt, _end));
    final rect = flying ? Rect.lerp(_flyFrom, _flyTo, fly)! : _markRect(size);

    // the mark: fade, focus and settle
    final appear = Curves.easeOutCubic.transform(_seg(t, 0.05, 0.6));
    final scale = t < 0.05 ? 0.72 : _markScale.x(t - 0.05);
    final blur = 18.0 * (1 - Curves.easeOut.transform(_seg(t, 0.05, 0.75)));

    // bars rise from the inside out, then start to dance
    final n = spec.bars.length;
    final dance = equalizerLevels(n, t, energy: 0.55 * _seg(t, 1.1, 1.6));
    final levels = List<double>.generate(n, (i) {
      final fromCentre = i < n / 2 ? (n / 2 - 1 - i) : (i - n / 2);
      final start = 0.42 + fromCentre * 0.08;
      final rise = t < start ? 0.0 : _barSpring.x(t - start);
      return rise * dance[i];
    });

    final pop = t < 0.82 ? 0.0 : _playSpring.x(t - 0.82);
    final glow = 0.7 * math.exp(-math.max(0, t - 0.85) * 4) * (t > 0.85 ? 1 : 0);
    final sweep = t < 1.0 ? -1.0 : -0.4 + _seg(t, 1.0, 1.75) * 2.0;
    final wave = 0.22 + 1.0 * math.exp(-2.4 * t);

    final pose = OctoMarkPose(
      time: t,
      wave: wave,
      sweep: sweep,
      glow: glow,
      bodyOpacity: appear,
      playScale: pop,
      barLevels: levels,
    );

    final introFade = 1 - appReveal;
    final word = _seg(t, 1.2, 2.0);
    final wordOut = 1 - _seg(t, _flyAt - 0.1, _flyAt + 0.25);

    final headCentre = Offset(
      rect.left + rect.width * (spec.play?.center.dx ?? spec.size.width / 2) / spec.size.width,
      rect.top + rect.height * (spec.play?.center.dy ?? spec.size.height * 0.25) / spec.size.height,
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _skip,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // the dark, with a soft silver bloom behind the mark
          IgnorePointer(
            child: Opacity(
              opacity: introFade,
              child: CustomPaint(painter: _BloomPainter(t: t, centre: _markRect(size).center, size: size)),
            ),
          ),
          // the ripple when the play button pops
          if (t > 0.82 && t < 2.0)
            IgnorePointer(child: CustomPaint(painter: _RipplePainter(t: t - 0.82, centre: headCentre, scale: rect.width / 600))),
          Positioned.fromRect(
            rect: rect,
            child: ImageFiltered(
              enabled: blur > 0.3,
              imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.decal),
              child: Transform.scale(
                scale: flying ? 1 : scale,
                child: CustomPaint(painter: OctoMarkPainter(assets, pose)),
              ),
            ),
          ),
          // the word mark
          Positioned(
            left: 0,
            right: 0,
            top: _markRect(size).bottom + 34,
            child: Opacity(opacity: wordOut, child: _WordMark(progress: word)),
          ),
        ],
      ),
    );
  }
}

class _WordMark extends StatelessWidget {
  const _WordMark({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    const word = 'Octo';
    final letters = <Widget>[];
    for (var i = 0; i < word.length; i++) {
      final p = Curves.easeOutCubic.transform(((progress - i * 0.12) / 0.5).clamp(0.0, 1.0));
      final blur = 8 * (1 - p);
      letters.add(Opacity(
        opacity: p,
        child: Transform.translate(
          offset: Offset(0, 16 * (1 - p)),
          child: ImageFiltered(
            enabled: blur > 0.3,
            imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.decal),
            child: Text(word[i], style: octoText(56, 60, weight: FontWeight.w700, color: Colors.white)),
          ),
        ),
      ));
    }
    final tag = Curves.easeOut.transform(((progress - 0.55) / 0.45).clamp(0.0, 1.0));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: letters),
        const SizedBox(height: 6),
        Opacity(
          opacity: tag,
          child: Text(
            'MUSIC  ·  WATCH',
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              letterSpacing: 4,
              color: Color(0x80FFFFFF),
            ),
          ),
        ),
      ],
    );
  }
}

class _BloomPainter extends CustomPainter {
  _BloomPainter({required this.t, required this.centre, required this.size});

  final double t;
  final Offset centre;
  final Size size;

  @override
  void paint(Canvas canvas, Size s) {
    canvas.drawRect(Offset.zero & s, Paint()..color = Colors.black);
    final grow = Curves.easeOutCubic.transform((t / 1.1).clamp(0.0, 1.0));
    final radius = size.shortestSide * (0.25 + 0.75 * grow);
    final peak = t < 0.35 ? t / 0.35 : 1 - 0.55 * ((t - 0.35) / 1.2).clamp(0.0, 1.0);
    final alpha = 0.32 * peak;
    canvas.drawCircle(
      centre,
      radius,
      Paint()
        ..shader = ui.Gradient.radial(centre, radius, [
          const Color(0xFF9A9AA2).withValues(alpha: alpha),
          const Color(0xFF3A3A40).withValues(alpha: alpha * 0.45),
          const Color(0x00000000),
        ], [0, 0.45, 1]),
    );
  }

  @override
  bool shouldRepaint(_BloomPainter old) => old.t != t || old.centre != centre;
}

class _RipplePainter extends CustomPainter {
  _RipplePainter({required this.t, required this.centre, required this.scale});

  final double t; // seconds since the pop
  final Offset centre;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    for (var k = 0; k < 2; k++) {
      final local = t - k * 0.16;
      if (local <= 0) continue;
      final p = (local / 0.95).clamp(0.0, 1.0);
      final r = (40 + 340 * Curves.easeOutCubic.transform(p)) * scale;
      final a = (1 - p) * (k == 0 ? 0.55 : 0.3);
      canvas.drawCircle(
        centre,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (k == 0 ? 2.2 : 1.4)
          ..color = Colors.white.withValues(alpha: a),
      );
    }
  }

  @override
  bool shouldRepaint(_RipplePainter old) => old.t != t || old.centre != centre;
}
