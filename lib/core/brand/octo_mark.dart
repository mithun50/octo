import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Layout of the mark's layers, written by tool/logo/process_logo.py.
class OctoMarkSpec {
  const OctoMarkSpec({
    required this.size,
    required this.bars,
    required this.play,
    required this.barTop,
    required this.barBottom,
  });

  final Size size;
  final List<Rect> bars;
  final Rect? play;
  final Color barTop;
  final Color barBottom;

  static Color _hex(String s) => Color(int.parse('FF${s.substring(1)}', radix: 16));

  static OctoMarkSpec fromJson(Map<String, dynamic> j) {
    Rect r(Map<String, dynamic> m) => Rect.fromLTWH(
          (m['x'] as num).toDouble(),
          (m['y'] as num).toDouble(),
          (m['w'] as num).toDouble(),
          (m['h'] as num).toDouble(),
        );
    return OctoMarkSpec(
      size: Size((j['width'] as num).toDouble(), (j['height'] as num).toDouble()),
      bars: [for (final b in j['bars'] as List) r(b as Map<String, dynamic>)],
      play: j['play'] == null ? null : r(j['play'] as Map<String, dynamic>),
      barTop: _hex(j['barTop'] as String),
      barBottom: _hex(j['barBottom'] as String),
    );
  }
}

/// Everything the mark needs, loaded once: layout, body and play layers, and the shader.
class OctoMarkAssets {
  OctoMarkAssets._(this.spec, this.body, this.play, this.program);

  final OctoMarkSpec spec;
  final ui.Image body;
  final ui.Image play;
  final ui.FragmentProgram? program;

  static Future<OctoMarkAssets>? _loading;

  static Future<OctoMarkAssets> load() => _loading ??= _load();

  static Future<ui.Image> _image(String asset) async {
    final data = await rootBundle.load(asset);
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    return (await codec.getNextFrame()).image;
  }

  static Future<OctoMarkAssets> _load() async {
    final json = jsonDecode(await rootBundle.loadString('assets/brand/octo_mark_layout.json'));
    final spec = OctoMarkSpec.fromJson(json as Map<String, dynamic>);
    final images = await Future.wait([
      _image('assets/brand/octo_body.png'),
      _image('assets/brand/octo_play.png'),
    ]);
    ui.FragmentProgram? program;
    try {
      program = await ui.FragmentProgram.fromAsset('shaders/octo_mark.frag');
    } catch (_) {
      program = null; // the mark still draws, without the wave and shine
    }
    return OctoMarkAssets._(spec, images[0], images[1], program);
  }
}

/// The state of every animated part of the mark at one instant. The intro drives it frame by
/// frame; the idle mark derives it from time.
@immutable
class OctoMarkPose {
  const OctoMarkPose({
    this.time = 0,
    this.wave = 0.25,
    this.sweep = -1,
    this.glow = 0,
    this.bodyOpacity = 1,
    this.playScale = 1,
    this.barLevels = const [],
    this.barsOpacity = 1,
  });

  final double time;
  final double wave;
  final double sweep;
  final double glow;
  final double bodyOpacity;
  final double playScale;

  /// Per bar vertical scale, 0..~1.3, in the order of [OctoMarkSpec.bars]. Empty means 1.
  final List<double> barLevels;
  final double barsOpacity;
}

/// Bar heights for a gentle equalizer, by bar index and time; centre bars move most.
List<double> equalizerLevels(int count, double t, {double energy = 1}) {
  return List<double>.generate(count, (i) {
    final mirror = i < count / 2 ? i : count - 1 - i; // 0 outermost
    final phase = mirror * 1.7 + (i < count / 2 ? 0 : 0.9);
    final wobble = 0.5 + 0.5 * math.sin(t * (3.1 + mirror * 0.7) + phase);
    final fast = 0.5 + 0.5 * math.sin(t * 7.3 + phase * 2.1);
    return 1 - energy * (0.35 * wobble + 0.15 * fast);
  });
}

/// Paints the mark for a pose. The body goes through the wave shader when it is available.
class OctoMarkPainter extends CustomPainter {
  OctoMarkPainter(this.assets, this.pose);

  final OctoMarkAssets assets;
  final OctoMarkPose pose;

  @override
  void paint(Canvas canvas, Size size) {
    final spec = assets.spec;
    final scale = math.min(size.width / spec.size.width, size.height / spec.size.height);
    final drawn = spec.size * scale;
    final origin = Offset((size.width - drawn.width) / 2, (size.height - drawn.height) / 2);
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(scale);

    _paintBars(canvas, spec);
    _paintBody(canvas, spec);
    _paintPlay(canvas, spec);
    canvas.restore();
  }

  void _paintBody(Canvas canvas, OctoMarkSpec spec) {
    if (pose.bodyOpacity <= 0) return;
    final rect = Offset.zero & spec.size;
    final program = assets.program;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    if (pose.bodyOpacity < 1) {
      canvas.saveLayer(rect, Paint()..color = Color.fromRGBO(255, 255, 255, pose.bodyOpacity));
    }
    if (program != null) {
      final shader = program.fragmentShader()
        ..setFloat(0, spec.size.width)
        ..setFloat(1, spec.size.height)
        ..setFloat(2, pose.time)
        ..setFloat(3, pose.wave)
        ..setFloat(4, pose.sweep)
        ..setFloat(5, pose.glow)
        ..setImageSampler(0, assets.body);
      canvas.drawRect(rect, paint..shader = shader);
    } else {
      canvas.drawImage(assets.body, Offset.zero, paint);
    }
    if (pose.bodyOpacity < 1) canvas.restore();
  }

  void _paintPlay(Canvas canvas, OctoMarkSpec spec) {
    final play = spec.play;
    if (play == null || pose.playScale <= 0.001) return;
    canvas.save();
    final c = play.center;
    canvas.translate(c.dx, c.dy);
    canvas.scale(pose.playScale);
    canvas.translate(-c.dx, -c.dy);
    // the play layer is the full mark canvas with only the triangle left in it
    canvas.drawImage(assets.play, Offset.zero, Paint()..filterQuality = FilterQuality.medium);
    canvas.restore();
  }

  void _paintBars(Canvas canvas, OctoMarkSpec spec) {
    if (pose.barsOpacity <= 0) return;
    for (var i = 0; i < spec.bars.length; i++) {
      final bar = spec.bars[i];
      final level = i < pose.barLevels.length ? pose.barLevels[i] : 1.0;
      if (level <= 0.001) continue;
      final h = math.max(bar.width, bar.height * level);
      final r = Rect.fromCenter(center: bar.center, width: bar.width, height: h);
      final paint = Paint()
        ..shader = ui.Gradient.linear(
          r.topCenter,
          r.bottomCenter,
          [
            spec.barTop.withValues(alpha: pose.barsOpacity),
            spec.barBottom.withValues(alpha: pose.barsOpacity),
          ],
        );
      canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(bar.width / 2)), paint);
    }
  }

  @override
  bool shouldRepaint(OctoMarkPainter old) => true;
}

/// The mark. It plays one shine when it appears and then holds still, so an idle screen draws no
/// frames. While [playing], its bars dance, updated at most 30 times a second.
class OctoMark extends StatefulWidget {
  const OctoMark({super.key, this.size = 40, this.playing = false, this.animate = true});

  final double size;
  final bool playing;
  final bool animate;

  @override
  State<OctoMark> createState() => _OctoMarkState();
}

class _OctoMarkState extends State<OctoMark> with SingleTickerProviderStateMixin {
  static const _introSeconds = 1.6;
  OctoMarkAssets? _assets;
  Ticker? _ticker;
  double _t = 0;
  double _lastPainted = -1;
  double _energy = 0;

  @override
  void initState() {
    super.initState();
    OctoMarkAssets.load().then((a) {
      if (!mounted) return;
      setState(() => _assets = a);
      _ticker = createTicker(_tick);
      if (widget.animate) _ticker!.start();
    });
  }

  @override
  void didUpdateWidget(OctoMark old) {
    super.didUpdateWidget(old);
    final ticker = _ticker;
    if (ticker != null && widget.playing && widget.animate && !ticker.isActive) {
      _offset = _introSeconds + _t; // no second intro shine
      ticker.start();
    }
  }

  double _offset = 0;

  void _tick(Duration elapsed) {
    final t = elapsed.inMicroseconds / 1e6 + _offset;
    final target = widget.playing ? 1.0 : 0.0;
    _energy += (target - _energy) * 0.12;
    final inIntro = t < _introSeconds;
    final settled = !widget.playing && _energy < 0.01 && !inIntro;
    if (settled) {
      _ticker?.stop();
      setState(() {
        _t = t;
        _energy = 0;
      });
      return;
    }
    if (!inIntro && t - _lastPainted < 1 / 30) return; // the bars do not need 120 fps
    _lastPainted = t;
    setState(() => _t = t);
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final assets = _assets;
    final aspect = assets == null ? 951 / 809 : assets.spec.size.width / assets.spec.size.height;
    final w = widget.size * aspect;
    if (assets == null) return SizedBox(width: w, height: widget.size);
    final sweep = _t < _introSeconds ? -0.4 + (_t / _introSeconds) * 2.0 : -1.0;
    final pose = OctoMarkPose(
      time: _t,
      wave: 0.12 + 0.18 * _energy,
      sweep: sweep,
      barLevels: equalizerLevels(assets.spec.bars.length, _t, energy: 0.85 * _energy),
    );
    return RepaintBoundary(
      child: CustomPaint(size: Size(w, widget.size), painter: OctoMarkPainter(assets, pose)),
    );
  }
}
