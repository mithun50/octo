import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/design/motion.dart';

/// One line that scrolls by once when it doesn't fit, fading where it's cut
/// (SongInfoRow.kt FadingOverflowText: 3 s delay, one iteration). A line that
/// fits is drawn plain, so whatever follows it meets its last letter.
class MarqueeText extends StatefulWidget {
  const MarqueeText(
    this.text, {
    super.key,
    required this.style,
    this.velocity = 26,
    this.delay = const Duration(seconds: 3),
    this.edgeFade = 20,
    this.gap = 40,
  });

  final String text;
  final TextStyle style;

  /// dp per second.
  final double velocity;
  final Duration delay;
  final double edgeFade;
  final double gap;

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText> with SingleTickerProviderStateMixin {
  late final AnimationController _scroll;
  Timer? _timer;
  double _armedFor = -1;

  @override
  void initState() {
    super.initState();
    _scroll = AnimationController(vsync: this);
  }

  @override
  void didUpdateWidget(MarqueeText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || old.style != widget.style) {
      _timer?.cancel();
      _scroll.value = 0;
      _armedFor = -1;
    }
  }

  void _arm(double distance) {
    if (_armedFor == distance) return;
    _armedFor = distance;
    _timer?.cancel();
    _scroll.value = 0;
    if (!OctoMotion.enabled.value) return;
    _timer = Timer(widget.delay, () {
      if (!mounted) return;
      _scroll.duration = Duration(milliseconds: (distance / widget.velocity * 1000).round());
      _scroll.forward(from: 0);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(widget.text, style: widget.style, maxLines: 1, softWrap: false);
    return LayoutBuilder(builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(text: widget.text, style: widget.style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      final height = painter.height;
      painter.dispose();
      if (width <= constraints.maxWidth + 0.5) {
        _timer?.cancel();
        _armedFor = -1;
        return text;
      }
      final distance = width + widget.gap;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _arm(distance);
      });
      final fade = (widget.edgeFade / constraints.maxWidth).clamp(0.0, 0.5);
      return SizedBox(
        width: constraints.maxWidth,
        height: height,
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            colors: const [Colors.white, Colors.white, Colors.transparent],
            stops: [0, 1 - fade, 1],
          ).createShader(rect),
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _scroll,
              builder: (context, child) => Transform.translate(
                offset: Offset(-distance * _scroll.value, 0),
                child: child,
              ),
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: 0,
                maxWidth: double.infinity,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [text, SizedBox(width: widget.gap), text],
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}
