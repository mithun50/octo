import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../core/design/motion.dart';
import '../../core/design/theme.dart';
import '../../music/lyrics/lyrics_models.dart';
import 'player_state.dart';

/// One row of the lyrics list: a line, or the dots of an instrumental break.
class LyricEntry {
  LyricEntry.line(LyricLine this.line)
      : start = line.startMs,
        end = line.endMs;

  const LyricEntry.interlude(this.start, int this.end) : line = null;

  final LyricLine? line;
  final int start;
  final int? end;

  bool get isInterlude => line == null;
}

/// Gaps this long between lines show interlude dots (ui-reference.md 6).
const int interludeMinGapMs = 4000;

/// The rows for [lines]: timed lines in order, with interlude dots in every
/// gap of 4 s or more (before the first line, after a line's known end, or at
/// an empty LRC line), and short empty lines dropped.
List<LyricEntry> buildLyricEntries(List<LyricLine> lines, {bool synced = true}) {
  if (!synced) return [for (final l in lines) LyricEntry.line(l)];
  final out = <LyricEntry>[];
  final timed = [...lines]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final firstText = timed.indexWhere((l) => l.text.trim().isNotEmpty);
  if (firstText < 0) return const [];
  if (timed[firstText].startMs >= interludeMinGapMs) out.add(LyricEntry.interlude(0, timed[firstText].startMs));
  for (var i = firstText; i < timed.length; i++) {
    final l = timed[i];
    final nextStart = () {
      for (var j = i + 1; j < timed.length; j++) {
        if (timed[j].text.trim().isNotEmpty) return timed[j].startMs;
      }
      return null;
    }();
    if (l.text.trim().isEmpty) {
      if (nextStart != null && nextStart - l.startMs >= interludeMinGapMs) {
        out.add(LyricEntry.interlude(l.startMs, nextStart));
      }
      continue;
    }
    out.add(LyricEntry.line(l));
    final end = l.endMs;
    if (!l.isBackground && end != null && nextStart != null && nextStart - end >= interludeMinGapMs) {
      out.add(LyricEntry.interlude(end, nextStart));
    }
  }
  return out;
}

/// The row playing at [positionMs]: the last one started, or -1 before the
/// first. A background line never takes over from the line it belongs to.
int activeLyricIndex(List<LyricEntry> entries, int positionMs) {
  var lo = 0;
  var hi = entries.length - 1;
  var found = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (entries[mid].start <= positionMs) {
      found = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  while (found > 0 && (entries[found].line?.isBackground ?? false)) {
    found--;
  }
  return found;
}

enum LyricLineState { active, upcoming, past, other }

/// Mochy's line states (LyricsScreen.kt): the playing row, the one after it,
/// the ones sung, and the rest. Unsynced lyrics show every line as active.
LyricLineState lyricLineState(int index, int active, {bool synced = true}) {
  if (!synced) return LyricLineState.active;
  if (index == active) return LyricLineState.active;
  if (index == active + 1) return LyricLineState.upcoming;
  if (index < active) return LyricLineState.past;
  return LyricLineState.other;
}

double lyricAlpha(LyricLineState s) => switch (s) {
      LyricLineState.active => 1,
      LyricLineState.upcoming => 0.5,
      LyricLineState.past => 0.24,
      LyricLineState.other => 0.38,
    };

double lyricScale(LyricLineState s) => switch (s) {
      LyricLineState.active => 1.06,
      LyricLineState.upcoming => 0.98,
      LyricLineState.past => 0.93,
      LyricLineState.other => 0.95,
    };

/// Synced lyrics that follow the song: the playing line 5.5% down the view
/// (at least 72dp), recentred over 950 ms; a scroll by the user pauses that
/// for 3.5 s; a tap seeks. Only the playing line repaints per frame, and only
/// while it has word timing or is an interlude.
class LyricsView extends StatefulWidget {
  const LyricsView({
    super.key,
    required this.lyrics,
    required this.clock,
    required this.onSeek,
    this.onPullDown,
    this.footer,
  });

  final Lyrics lyrics;
  final PlaybackClock clock;
  final ValueChanged<Duration> onSeek;

  /// A downward pull at the very top: the sheet closes.
  final VoidCallback? onPullDown;
  final Widget? footer;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> with SingleTickerProviderStateMixin {
  late List<LyricEntry> _entries;
  late List<GlobalKey> _keys;
  final _scroll = ScrollController();
  final ValueNotifier<int> _ms = ValueNotifier(0);
  late final Ticker _ticker = createTicker((_) => _tick());
  Timer? _boundary;
  Timer? _idle;
  bool _userScrolling = false;
  int _active = -1;
  double _viewport = 0;

  bool get _synced => widget.lyrics.sync != LyricsSync.plain;

  @override
  void initState() {
    super.initState();
    _rebuildEntries();
    widget.clock.addListener(_sync);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _sync();
      _recenter(animate: false);
    });
  }

  @override
  void didUpdateWidget(LyricsView old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) {
      old.clock.removeListener(_sync);
      widget.clock.addListener(_sync);
    }
    if (old.lyrics != widget.lyrics) {
      _rebuildEntries();
      _active = -1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_scroll.hasClients) _scroll.jumpTo(0);
        _sync();
        _recenter(animate: false);
      });
    }
  }

  void _rebuildEntries() {
    _entries = buildLyricEntries(widget.lyrics.lines, synced: _synced);
    _keys = [for (var i = 0; i < _entries.length; i++) GlobalKey()];
  }

  void _tick() {
    final ms = widget.clock.now.inMilliseconds;
    _ms.value = ms;
    final next = _active + 1;
    if (next < _entries.length && ms >= _entries[next].start) _sync();
  }

  /// Works out the playing row and whether anything needs frames.
  void _sync() {
    if (!mounted || !_synced) return;
    final ms = widget.clock.now.inMilliseconds;
    _ms.value = ms;
    final idx = activeLyricIndex(_entries, ms);
    if (idx != _active) {
      setState(() => _active = idx);
      _recenter();
    }
    final playing = widget.clock.playing;
    final entry = idx >= 0 ? _entries[idx] : null;
    final animating = playing && entry != null && (entry.isInterlude || (entry.line?.hasWords ?? false));
    if (animating && !_ticker.isActive) {
      _ticker.start();
    } else if (!animating && _ticker.isActive) {
      _ticker.stop();
    }
    // without a ticker, wake up when the next row starts
    _boundary?.cancel();
    if (playing && !animating && idx + 1 < _entries.length) {
      final wait = _entries[idx + 1].start - ms;
      _boundary = Timer(Duration(milliseconds: math.max(16, wait)), _sync);
    }
  }

  double get _anchor => math.max(72, _viewport * 0.055);

  void _recenter({bool animate = true}) {
    if (_userScrolling || !_scroll.hasClients) return;
    final i = _active < 0 ? 0 : _active;
    if (i >= _keys.length) return;
    final ctx = _keys[i].currentContext;
    final box = ctx?.findRenderObject();
    if (box == null || !box.attached) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final reveal = viewport.getOffsetToReveal(box, 0).offset;
    final target = (reveal - _anchor).clamp(0.0, _scroll.position.maxScrollExtent);
    if ((target - _scroll.offset).abs() < 0.5) return;
    if (!animate || !OctoMotion.enabled.value) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(target, duration: OctoMotion.ms(950), curve: OctoCurves.lyricsRecenter);
    }
  }

  bool _onScroll(ScrollNotification n) {
    if (n is UserScrollNotification) {
      if (n.direction != ScrollDirection.idle) {
        _userScrolling = true;
        _idle?.cancel();
      } else {
        _idle?.cancel();
        _idle = Timer(const Duration(milliseconds: 3500), () {
          _userScrolling = false;
          if (mounted) _recenter();
        });
      }
    } else if (n is OverscrollNotification && n.overscroll < -2 && n.dragDetails != null && n.metrics.pixels <= 0) {
      widget.onPullDown?.call();
    }
    return false;
  }

  void _tap(LyricEntry e) {
    if (!_synced) return;
    _userScrolling = false;
    _idle?.cancel();
    widget.onSeek(Duration(milliseconds: e.start));
  }

  @override
  void dispose() {
    widget.clock.removeListener(_sync);
    _ticker.dispose();
    _boundary?.cancel();
    _idle?.cancel();
    _scroll.dispose();
    _ms.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, constraints) {
      _viewport = constraints.maxHeight;
      return NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: SingleChildScrollView(
          controller: _scroll,
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.only(top: _anchor, bottom: constraints.maxHeight * 0.55),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _entries.length; i++)
                KeyedSubtree(
                  key: _keys[i],
                  child: RepaintBoundary(
                    child: _entries[i].isInterlude
                        ? _InterludeRow(
                            entry: _entries[i],
                            active: i == _active,
                            ms: i == _active ? _ms : null,
                          )
                        : _LyricLineRow(
                            line: _entries[i].line!,
                            state: lyricLineState(i, _active, synced: _synced),
                            plain: !_synced,
                            sweep: i == _active && _entries[i].line!.hasWords ? _ms : null,
                            dpr: dpr,
                            onTap: _synced ? () => _tap(_entries[i]) : null,
                          ),
                  ),
                ),
              ?widget.footer,
            ],
          ),
        ),
      );
    });
  }
}

class _Look {
  const _Look(this.alpha, this.scale);
  final double alpha;
  final double scale;
}

class _LookTween extends Tween<_Look> {
  _LookTween({super.end});

  @override
  _Look lerp(double t) {
    final a = begin ?? end!;
    final b = end ?? begin!;
    return _Look(ui.lerpDouble(a.alpha, b.alpha, t)!, ui.lerpDouble(a.scale, b.scale, t)!);
  }
}

/// One line: 32/40sp, bold while playing, its alpha and scale easing over
/// 600 ms between states (LyricsGlowLine.kt). Lines start 28dp in (the art's
/// 36 less the 8dp tap padding) and keep 36dp at the end for the zoom.
class _LyricLineRow extends StatelessWidget {
  const _LyricLineRow({
    required this.line,
    required this.state,
    required this.plain,
    required this.sweep,
    required this.dpr,
    required this.onTap,
  });

  final LyricLine line;
  final LyricLineState state;
  final bool plain;
  final ValueListenable<int>? sweep;
  final double dpr;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final active = state == LyricLineState.active;
    final background = line.isBackground;
    final size = plain ? 26.0 : (background ? 24.0 : 32.0);
    final height = plain ? 34.0 : (background ? 32.0 : 40.0);
    final style = octoText(size, height, weight: active && !plain ? FontWeight.w700 : FontWeight.w600, color: Colors.white);
    final target = plain ? const _Look(0.9, 1) : _Look(lyricAlpha(state) * (background ? 0.8 : 1), lyricScale(state));
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 12, 36, 0),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: TweenAnimationBuilder<_Look>(
            tween: _LookTween(end: target),
            duration: OctoMotion.ms(600),
            curve: Curves.ease,
            builder: (context, look, _) {
              final text = sweep != null
                  ? _SweepText(line: line, style: style, alpha: look.alpha, ms: sweep!, dpr: dpr)
                  : Text(line.text, style: style.copyWith(color: Colors.white.withValues(alpha: look.alpha)));
              return Transform.scale(scale: look.scale, alignment: Alignment.centerLeft, child: text);
            },
          ),
        ),
      ),
    );
  }
}

/// The playing word-timed line: painted unsung (white 58%) and sung (white),
/// the sung copy cut at the current word with a soft 26 px edge running 6 px
/// ahead. Repaints from [ms] only.
class _SweepText extends StatefulWidget {
  const _SweepText({required this.line, required this.style, required this.alpha, required this.ms, required this.dpr});

  final LyricLine line;
  final TextStyle style;
  final double alpha;
  final ValueListenable<int> ms;
  final double dpr;

  @override
  State<_SweepText> createState() => _SweepTextState();
}

class _SweepTextState extends State<_SweepText> {
  TextPainter? _unsung;
  TextPainter? _sung;
  double _width = -1;
  String _text = '';
  List<(int, int)> _ranges = const [];

  void _layout(double width, TextScaler scaler, TextDirection dir) {
    final words = widget.line.words!;
    final text = words.map((w) => w.text).join();
    if (width == _width && text == _text && _unsung != null) return;
    _width = width;
    _text = text;
    var at = 0;
    _ranges = [
      for (final w in words) (at, at += w.text.length),
    ];
    _unsung?.dispose();
    _sung?.dispose();
    _unsung = TextPainter(
      text: TextSpan(text: text, style: widget.style.copyWith(color: Colors.white.withValues(alpha: 0.58))),
      textDirection: dir,
      textScaler: scaler,
    )..layout(maxWidth: width);
    _sung = TextPainter(
      text: TextSpan(text: text, style: widget.style.copyWith(color: Colors.white)),
      textDirection: dir,
      textScaler: scaler,
    )..layout(maxWidth: width);
  }

  @override
  void didUpdateWidget(_SweepText old) {
    super.didUpdateWidget(old);
    if (old.style != widget.style || old.line != widget.line) _width = -1;
  }

  @override
  void dispose() {
    _unsung?.dispose();
    _sung?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      _layout(constraints.maxWidth, MediaQuery.textScalerOf(context), Directionality.of(context));
      final unsung = _unsung!;
      return SizedBox(
        width: unsung.width,
        height: unsung.height,
        child: CustomPaint(
          painter: _SweepPainter(
            unsung: unsung,
            sung: _sung!,
            words: widget.line.words!,
            ranges: _ranges,
            ms: widget.ms,
            alpha: widget.alpha,
            feather: 26 / widget.dpr,
            lead: 6 / widget.dpr,
          ),
        ),
      );
    });
  }
}

class _SweepPainter extends CustomPainter {
  _SweepPainter({
    required this.unsung,
    required this.sung,
    required this.words,
    required this.ranges,
    required this.ms,
    required this.alpha,
    required this.feather,
    required this.lead,
  }) : super(repaint: ms);

  final TextPainter unsung;
  final TextPainter sung;
  final List<LyricWord> words;
  final List<(int, int)> ranges;
  final ValueListenable<int> ms;
  final double alpha;
  final double feather;
  final double lead;

  @override
  void paint(Canvas canvas, Size size) {
    final layerAlpha = alpha.clamp(0.0, 1.0);
    final fading = layerAlpha < 0.999;
    if (fading) canvas.saveLayer(Offset.zero & size, Paint()..color = Color.fromRGBO(0, 0, 0, layerAlpha));
    unsung.paint(canvas, Offset.zero);
    final t = ms.value;
    var k = -1;
    for (var i = 0; i < words.length; i++) {
      if (words[i].startMs <= t) k = i;
    }
    if (k >= 0) {
      final w = words[k];
      final span = math.max(1, w.endMs - w.startMs);
      final f = ((t - w.startMs) / span).clamp(0.0, 1.0);
      final boxes = unsung.getBoxesForSelection(TextSelection(baseOffset: ranges[k].$1, extentOffset: ranges[k].$2));
      if (boxes.isNotEmpty) {
        final box = boxes.first;
        if (box.direction == TextDirection.rtl) {
          // right-to-left lines light up whole while playing
          sung.paint(canvas, Offset.zero);
        } else {
          final x = box.left + (box.right - box.left) * f;
          final lineTop = box.top;
          final lineBottom = box.bottom;
          // lines above the current one are fully sung
          if (lineTop > 0.5) {
            canvas.save();
            canvas.clipRect(Rect.fromLTRB(0, 0, size.width, lineTop));
            sung.paint(canvas, Offset.zero);
            canvas.restore();
          }
          final band = Rect.fromLTRB(0, lineTop, size.width, lineBottom);
          canvas.saveLayer(band, Paint());
          canvas.clipRect(band);
          sung.paint(canvas, Offset.zero);
          final edge = x + lead;
          canvas.drawRect(
            band,
            Paint()
              ..blendMode = BlendMode.dstIn
              ..shader = ui.Gradient.linear(
                Offset(edge - feather, 0),
                Offset(edge, 0),
                const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
              ),
          );
          canvas.restore();
        }
      }
    }
    if (fading) canvas.restore();
  }

  @override
  bool shouldRepaint(_SweepPainter old) =>
      old.unsung != unsung || old.sung != sung || old.alpha != alpha || old.ms != ms || old.words != words;
}

/// Three dots for a break of 4 s or more: they fill one by one over the gap
/// and bob gently while it plays (LyricsInterludeDots.kt: 12dp, 7dp apart,
/// a 56dp row, rest alpha 0.3, filled 0.75 + 0.25 x fill, bob 2600 ms).
class _InterludeRow extends StatelessWidget {
  const _InterludeRow({required this.entry, required this.active, required this.ms});

  final LyricEntry entry;
  final bool active;
  final ValueListenable<int>? ms;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 36, top: 12),
      child: SizedBox(
        height: 56,
        child: CustomPaint(painter: _DotsPainter(entry, active, ms)),
      ),
    );
  }
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.entry, this.active, this.ms) : super(repaint: ms);

  final LyricEntry entry;
  final bool active;
  final ValueListenable<int>? ms;

  @override
  void paint(Canvas canvas, Size size) {
    const d = 12.0;
    const gap = 7.0;
    final t = ms?.value ?? 0;
    final span = math.max(1, (entry.end ?? entry.start + 1) - entry.start);
    final progress = active ? ((t - entry.start) / span).clamp(0.0, 1.0) : 0.0;
    final bob = active ? math.sin(2 * math.pi * (t % 2600) / 2600) * 1.8 : 0.0;
    for (var i = 0; i < 3; i++) {
      final fill = (progress * 3 - i).clamp(0.0, 1.0);
      final alpha = fill <= 0 ? 0.3 : 0.75 + 0.25 * fill;
      final c = Offset(d / 2 + i * (d + gap), size.height / 2 + bob);
      canvas.drawCircle(c, d / 2, Paint()..color = Colors.white.withValues(alpha: alpha));
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.active != active || old.entry != entry || old.ms != ms;
}
