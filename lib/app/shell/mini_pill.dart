import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/design/motion.dart';
import '../../core/design/press.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../features/player/player_state.dart';
import '../../music/models.dart';
import '../../playback/playback_providers.dart';

/// Where the mini pill's parts sit, pill-local (MorphingCover.kt endpoints):
/// the art 48dp at 8 in, two 36dp buttons (skip 12 from the end, play 8 left
/// of it), the text from 12 after the art to 10 before the first button.
abstract final class MiniPillGeometry {
  static const artInset = 8.0;
  static const artSize = OctoSizes.miniArt;
  static const button = OctoSizes.miniButton;
  static const skipEndInset = 12.0;
  static const buttonGap = 8.0;
  static const textStart = artInset + artSize + 12;

  static double skipX(double pillWidth) => pillWidth - skipEndInset - button;
  static double playX(double pillWidth) => skipX(pillWidth) - buttonGap - button;
  static double textWidth(double pillWidth) => (playX(pillWidth) - 10 - textStart).clamp(0.0, double.infinity);
}

/// The mini player's row inside the collapsed sheet: title and "artist -
/// album" (sliding with the sideways swipe, neighbours following), and the
/// play/pause and next buttons. The cover is drawn by the sheet's morphing
/// cover, in the gap at the start.
///
/// [carousel] is the sideways swipe in songs (-1: the next song has slid into
/// place). [progress] is the sheet's: text and buttons fade by 50% open and
/// the buttons grow as they go (MorphingCover.kt MiniSongInfo).
class MiniPillBar extends StatelessWidget {
  const MiniPillBar({
    super.key,
    required this.pillWidth,
    required this.progress,
    required this.carousel,
    required this.previous,
    required this.current,
    required this.next,
  });

  final double pillWidth;
  final Animation<double> progress;
  final Animation<double> carousel;
  final SongItem? previous;
  final SongItem current;
  final SongItem? next;

  @override
  Widget build(BuildContext context) {
    final fade = progress.drive(_Map((p) => (1 - p.clamp(0.0, 1.0) / 0.5).clamp(0.0, 1.0)));
    final grow = progress.drive(_Map((p) => 1 + p.clamp(0.0, 1.0)));
    final textWidth = MiniPillGeometry.textWidth(pillWidth);
    return SizedBox(
      width: pillWidth,
      height: OctoSizes.miniPillHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: MiniPillGeometry.textStart,
            top: 0,
            bottom: 0,
            width: textWidth,
            child: FadeTransition(
              opacity: fade,
              child: ShaderMask(
                // the end fade, 82% to the edge
                shaderCallback: (rect) => const LinearGradient(
                  colors: [Colors.white, Colors.white, Colors.transparent],
                  stops: [0, 0.82, 1],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: ClipRect(
                  child: AnimatedBuilder(
                    animation: carousel,
                    builder: (context, _) {
                      final c = carousel.value;
                      final moving = c.abs() > 0.001;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          if (moving && previous != null) _slot(previous!, c - 1, textWidth),
                          _slot(current, c, textWidth),
                          if (moving && next != null) _slot(next!, c + 1, textWidth),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: MiniPillGeometry.playX(pillWidth) - 4,
            top: 4,
            child: FadeTransition(
              opacity: fade,
              child: ScaleTransition(
                scale: grow,
                child: const _PlayPauseButton(),
              ),
            ),
          ),
          Positioned(
            left: MiniPillGeometry.skipX(pillWidth) - 4,
            top: 4,
            child: FadeTransition(
              opacity: fade,
              child: ScaleTransition(
                scale: grow,
                child: const _NextButton(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _slot(SongItem song, double offset, double textWidth) {
    final subtitle = [song.artistsText, ?song.album?.name].where((s) => s.isNotEmpty).join(' - ');
    return Positioned(
      key: ValueKey('mini-text-${song.id}'),
      left: offset * pillWidth,
      top: 0,
      bottom: 0,
      width: textWidth,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(song.title,
              maxLines: 1, softWrap: false, overflow: TextOverflow.clip, style: octoText(14, 20, color: Colors.white)),
          if (subtitle.isNotEmpty)
            Text(subtitle,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
                style: octoText(12, 16, color: OctoColors.onSurfaceVariant)),
        ],
      ),
    );
  }
}

/// Maps a sheet value through [f] (lets transitions read the sheet without rebuilds).
class _Map extends Animatable<double> {
  _Map(this.f);
  final double Function(double) f;

  @override
  double transform(double t) => f(t);
}

/// Mochy's mini glyph swap: in, fade 160 + scale 220 from 0.6; out, fade
/// 120 + scale 160 to 0.6.
Widget _glyphSwap(Widget child, Animation<double> a) {
  // the outgoing glyph runs the same animation backwards over 160 ms
  final scale = Tween(begin: 0.6, end: 1.0)
      .animate(CurvedAnimation(parent: a, curve: OctoCurves.fastOutSlowIn, reverseCurve: Curves.linear));
  final fade = CurvedAnimation(parent: a, curve: const Interval(0, 160 / 220), reverseCurve: const Interval(0.25, 1));
  return FadeTransition(opacity: fade, child: ScaleTransition(scale: scale, child: child));
}

class _PlayPauseButton extends ConsumerWidget {
  const _PlayPauseButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(playerNowProvider.select((n) => n.playing));
    return _GlyphButton(
      label: playing ? 'Pause' : 'Play',
      onTap: () => ref.read(playerActionsProvider).toggle(),
      child: AnimatedSwitcher(
        duration: OctoMotion.ms(220),
        reverseDuration: OctoMotion.ms(160),
        transitionBuilder: _glyphSwap,
        child: SvgPicture.asset(
          playing ? 'assets/icons/transport/pause.svg' : 'assets/icons/transport/play.svg',
          key: ValueKey(playing),
          height: 19,
        ),
      ),
    );
  }
}

class _NextButton extends ConsumerWidget {
  const _NextButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _GlyphButton(
      label: 'Next',
      onTap: () => ref.read(playerActionsProvider).next(),
      child: SvgPicture.asset('assets/icons/transport/skip_next.svg', width: 19),
    );
  }
}

/// A 36dp Mochy button in a 44x56 touch target, so the glyph sits where Mochy
/// puts it with a finger-sized hit area. The press lights a white 12%
/// highlight (corner 22, spilling 4dp) and bounces the glyph.
class _GlyphButton extends StatefulWidget {
  const _GlyphButton({required this.child, required this.onTap, required this.label});

  final Widget child;
  final VoidCallback onTap;
  final String label;

  @override
  State<_GlyphButton> createState() => _GlyphButtonState();
}

class _GlyphButtonState extends State<_GlyphButton> {
  bool _lit = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => setState(() => _lit = true),
      onPointerUp: (_) => setState(() => _lit = false),
      onPointerCancel: (_) => setState(() => _lit = false),
      child: PressBounce(
        pressedScale: 0.8,
        onTap: widget.onTap,
        semanticLabel: widget.label,
        child: SizedBox(
          width: 44,
          height: 56,
          child: Center(
            child: SizedBox.square(
              dimension: MiniPillGeometry.button,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Positioned(
                    left: -4,
                    top: -4,
                    right: -4,
                    bottom: -4,
                    child: AnimatedContainer(
                      duration: OctoMotion.ms(_lit ? 90 : 410),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        color: Colors.white.withValues(alpha: _lit ? 0.12 : 0),
                      ),
                    ),
                  ),
                  widget.child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
