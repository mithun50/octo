import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// The welcome page's colours (Mochy welcome/WelcomeBackdrop.kt).
abstract final class WelcomeColors {
  static const page = Color(0xFF1C1C1C);
  static const dot = Color(0xFF2F2F2F);
  static const outline = Color(0xFF343434);
}

/// "Welcome" in twenty languages (Mochy mochy_strings.xml welcome_words), the same in every
/// locale on purpose.
const welcomeWords = [
  'WELCOME',
  'SELAMAT DATANG',
  'ようこそ',
  '欢迎',
  '환영합니다',
  'BIENVENIDO',
  'BIENVENUE',
  'WILLKOMMEN',
  'BENVENUTO',
  'BEM-VINDO',
  'ДОБРО ПОЖАЛОВАТЬ',
  'أهلاً وسهلاً',
  'स्वागत है',
  'ยินดีต้อนรับ',
  'CHÀO MỪNG',
  'HOŞ GELDİNİZ',
  'WELKOM',
  'SUGENG RAWUH',
  'MABUHAY',
  'ΚΑΛΩΣ ΗΡΘΑΤΕ',
];

/// The dot grid: one batch of round points, recorded once.
class WelcomeDotsPainter extends CustomPainter {
  const WelcomeDotsPainter({required this.spacing});

  final double spacing;

  @override
  void paint(Canvas canvas, Size size) {
    final points = <Offset>[];
    for (var y = spacing / 2; y < size.height; y += spacing) {
      for (var x = spacing / 2; x < size.width; x += spacing) {
        points.add(Offset(x, y));
      }
    }
    canvas.drawPoints(
      ui.PointMode.points,
      points,
      Paint()
        ..color = WelcomeColors.dot
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(WelcomeDotsPainter old) => old.spacing != spacing;
}

/// The twenty outlined words, each recorded once into a picture at one font size. Rows only
/// ever translate them.
class WelcomeWordStrip {
  WelcomeWordStrip._(this.fontSize, this.pictures, this.widths, this.length);

  final double fontSize;
  final List<ui.Picture> pictures;
  final List<double> widths;

  /// One full pass of the strip: every word plus its gap.
  final double length;

  double get gap => fontSize * 0.45;
  double get pitch => fontSize * 0.92;

  /// Lays out every word at once. The page uses [WelcomeWordStripBuilder] instead, which
  /// spreads the work over frames.
  factory WelcomeWordStrip.build(double fontSize, {List<String> words = welcomeWords}) {
    final builder = WelcomeWordStripBuilder(fontSize, words: words);
    while (!builder.step(const Duration(days: 1))) {}
    return builder.finish();
  }

  void dispose() {
    for (final p in pictures) {
      p.dispose();
    }
  }
}

/// Lays the words out a few at a time: twenty big lines with script fallbacks take long enough
/// to drop frames if done at once (Mochy does it off the main thread, which Flutter can't).
class WelcomeWordStripBuilder {
  WelcomeWordStripBuilder(this.fontSize, {this.words = welcomeWords})
      : _style = TextStyle(
          fontFamily: 'Inter',
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.02 * fontSize,
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = WelcomeColors.outline,
        );

  final double fontSize;
  final List<String> words;
  final TextStyle _style;
  final List<ui.Picture> _pictures = [];
  final List<double> _widths = [];
  bool _finished = false;

  bool get isDone => _pictures.length >= words.length;

  /// Lays out words until [budget] has passed, at least one. True once every word is done.
  bool step(Duration budget) {
    final clock = Stopwatch()..start();
    while (!isDone) {
      final painter = TextPainter(
        text: TextSpan(text: words[_pictures.length], style: _style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), Offset.zero);
      _widths.add(painter.width);
      _pictures.add(recorder.endRecording());
      painter.dispose();
      if (clock.elapsed >= budget) break;
    }
    return isDone;
  }

  /// The finished strip; the builder hands its pictures over.
  WelcomeWordStrip finish() {
    assert(isDone && !_finished);
    _finished = true;
    var length = 0.0;
    for (final w in _widths) {
      length += w + fontSize * 0.45;
    }
    return WelcomeWordStrip._(fontSize, List.unmodifiable(_pictures), List.unmodifiable(_widths), length);
  }

  /// Drops the words laid out so far, when the page goes or its size changes mid-way.
  void dispose() {
    if (_finished) return;
    _finished = true;
    for (final p in _pictures) {
      p.dispose();
    }
    _pictures.clear();
  }
}

/// Rows of giant outlined welcomes, each row drifting the other way to the one above, looping
/// seamlessly. Repaints from [seconds] and only translates the recorded words; fades in with
/// [fade] through a layer that exists only while the fade runs.
class WelcomeWordsPainter extends CustomPainter {
  WelcomeWordsPainter({required this.strip, required this.seconds, required this.fade, required this.top})
      : super(repaint: Listenable.merge([seconds, fade]));

  final WelcomeWordStrip strip;
  final ValueListenable<double> seconds;
  final ValueListenable<double> fade;
  final double top;

  List<List<double>>? _starts;
  List<List<int>>? _order;
  int _rowsFor = -1;

  void _prepare(int rows) {
    if (_rowsFor == rows) return;
    _rowsFor = rows;
    final n = strip.pictures.length;
    // each row starts somewhere else in the list, so no two rows say the same word at once
    final order = [
      for (var row = 0; row < rows; row++) [for (var i = 0; i < n; i++) (i + row * 7) % n],
    ];
    _order = order;
    _starts = [
      for (var row = 0; row < rows; row++)
        () {
          final starts = List<double>.filled(n, 0);
          var x = 0.0;
          for (var i = 0; i < n; i++) {
            starts[i] = x;
            x += strip.widths[order[row][i]] + strip.gap;
          }
          return starts;
        }(),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final length = strip.length;
    final alpha = fade.value.clamp(0.0, 1.0);
    if (length <= 0 || strip.pictures.isEmpty || alpha <= 0) return;
    final pitch = strip.pitch;
    final rows = math.max(1, ((size.height - top) / pitch).ceil());
    _prepare(rows);
    final order = _order!;
    final starts = _starts!;
    final t = seconds.value;
    final speed = strip.fontSize * 0.18;
    final layered = alpha < 1;
    if (layered) canvas.saveLayer(Offset.zero & size, Paint()..color = Color.fromRGBO(0, 0, 0, alpha));
    for (var row = 0; row < rows; row++) {
      final direction = row.isEven ? 1.0 : -1.0;
      // Dart's % on doubles is never negative, so both directions wrap the same way
      final shift = (t * speed * direction + row * length * 0.37) % length;
      final y = top + row * pitch;
      for (var i = 0; i < order[row].length; i++) {
        final word = order[row][i];
        final w = strip.widths[word];
        // the strip repeats, so a word can show a loop before or after its own place too
        final home = starts[row][i] - shift;
        for (var loop = -1; loop <= 1; loop++) {
          final x = home + loop * length;
          if (x > size.width || x + w < 0) continue;
          canvas.save();
          canvas.translate(x, y);
          canvas.drawPicture(strip.pictures[word]);
          canvas.restore();
        }
      }
    }
    if (layered) canvas.restore();
  }

  @override
  bool shouldRepaint(WelcomeWordsPainter old) =>
      old.strip != strip || old.seconds != seconds || old.fade != fade || old.top != top;
}
