import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;

import '../../core/design/motion.dart';
import '../../core/design/theme.dart';
import '../../library/library_store.dart';
import '../../music/models.dart';
import '../../playback/playback_providers.dart';
import '../music/widgets/art.dart' show InitialPlaceholder;
import 'like_button.dart';
import 'marquee_text.dart';
import 'player_layout.dart';
import 'player_state.dart';
import 'seek_bar.dart';
import 'transport_glyphs.dart';

/// The open player under the cover (Flagship-lite, ui-reference.md section 5):
/// the handle, title and artist with the format badge, like and close,
/// the seek bar, the transport, shuffle / lyrics / repeat, and the "next
/// song" card that opens the queue. On landscape screens these sit in a
/// column beside the cover ([PlayerLayout.sideBySide]).
class FullPlayer extends ConsumerWidget {
  const FullPlayer({
    super.key,
    required this.layout,
    required this.onClose,
    required this.onOpenQueue,
    required this.onOpenLyrics,
    this.handleBent,
    this.touches,
  });

  final PlayerLayout layout;
  final VoidCallback onClose;
  final VoidCallback onOpenQueue;
  final VoidCallback onOpenLyrics;

  /// True while a finger holds the sheet: the handle bends into a chevron.
  final ValueListenable<bool>? handleBent;

  /// Ticks on every touch of the sheet: the handle brightens, then dims
  /// after 4 s without one.
  final ValueListenable<int>? touches;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final art = layout.fullArt;
    final handle = Positioned(
      top: math.max(0.0, layout.padding.top + 10 - 14),
      left: 0,
      right: 0,
      child: Center(
        child: PlayerHandle(bent: handleBent, touches: touches, onTap: onClose),
      ),
    );
    Widget seekBar({double inset = 32}) => Consumer(
          builder: (context, ref, _) => SeekBar(
            clock: ref.watch(playbackClockProvider),
            onSeek: (d) => ref.read(playerActionsProvider).seek(d),
            horizontalPadding: inset,
          ),
        );
    if (layout.sideBySide) {
      // landscape and wide screens: the cover on the left, the controls beside it
      final pane = layout.sideControls;
      final upNext = layout.sideShowsUpNext;
      return Stack(
        children: [
          handle,
          Positioned.fromRect(
            rect: pane,
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SongInfoRow(onClose: onClose),
                        const SizedBox(height: 16),
                        seekBar(inset: 0),
                        const SizedBox(height: 8),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: TransportRow(width: pane.width, horizontalPadding: 0),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // a short screen has no room for the up-next card: the queue is a button
                        _ToolsRow(onOpenLyrics: onOpenLyrics, onOpenQueue: upNext ? null : onOpenQueue, inset: 0),
                      ],
                    ),
                  ),
                ),
                if (upNext) ...[
                  const SizedBox(height: 14),
                  UpNextCard(onTap: onOpenQueue, bottomInset: layout.padding.bottom, inset: 0),
                ] else
                  SizedBox(height: layout.padding.bottom + 16),
              ],
            ),
          ),
        ],
      );
    }
    // the stacked column keeps Mochy's 32dp on phones and stops growing on tablets
    final side = layout.controlsInset - 32;
    return Stack(
      children: [
        handle,
        Positioned(
          left: side,
          right: side,
          top: art.bottom + PlayerLayout.coverGap,
          bottom: 0,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: SongInfoRow(onClose: onClose),
              ),
              const SizedBox(height: 16),
              seekBar(),
              Expanded(
                child: Center(
                  child: FittedBox(fit: BoxFit.scaleDown, child: TransportRow(width: layout.width - side * 2)),
                ),
              ),
              _ToolsRow(onOpenLyrics: onOpenLyrics),
              const SizedBox(height: 14),
              UpNextCard(onTap: onOpenQueue, bottomInset: layout.padding.bottom),
            ],
          ),
        ),
      ],
    );
  }
}

/// Mochy's player handle (PlayerHandle.kt): a 100x5 bar 10dp under the status
/// bar, 60% white while in use and 15% after 4 s alone, bending into a 44x10
/// chevron on spring (0.82, 420) while the sheet is held. Tap closes.
class PlayerHandle extends StatefulWidget {
  const PlayerHandle({super.key, this.bent, this.touches, required this.onTap});

  final ValueListenable<bool>? bent;
  final ValueListenable<int>? touches;
  final VoidCallback onTap;

  @override
  State<PlayerHandle> createState() => _PlayerHandleState();
}

class _PlayerHandleState extends State<PlayerHandle> with SingleTickerProviderStateMixin {
  late final AnimationController _bend = AnimationController.unbounded(vsync: this);
  Timer? _idle;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    widget.bent?.addListener(_onBent);
    widget.touches?.addListener(_onTouch);
    _onTouch();
  }

  @override
  void didUpdateWidget(PlayerHandle old) {
    super.didUpdateWidget(old);
    if (old.bent != widget.bent) {
      old.bent?.removeListener(_onBent);
      widget.bent?.addListener(_onBent);
    }
    if (old.touches != widget.touches) {
      old.touches?.removeListener(_onTouch);
      widget.touches?.addListener(_onTouch);
    }
  }

  void _onBent() {
    final target = (widget.bent?.value ?? false) ? 1.0 : 0.0;
    _bend.animateWith(SpringSimulation(OctoMotion.spring(0.82, 420), _bend.value, target, _bend.velocity));
  }

  void _onTouch() {
    _idle?.cancel();
    if (!_active && mounted) setState(() => _active = true);
    _idle = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _active = false);
    });
  }

  @override
  void dispose() {
    _idle?.cancel();
    widget.bent?.removeListener(_onBent);
    widget.touches?.removeListener(_onTouch);
    _bend.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Close player',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox(
          width: 150,
          height: 28,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: _active ? 0.6 : 0.15),
            duration: OctoMotion.ms(300),
            builder: (context, alpha, _) => CustomPaint(painter: _HandlePainter(_bend, alpha)),
          ),
        ),
      ),
    );
  }
}

class _HandlePainter extends CustomPainter {
  _HandlePainter(this.bend, this.alpha) : super(repaint: bend);

  final Animation<double> bend;
  final double alpha;

  @override
  void paint(Canvas canvas, Size size) {
    final b = bend.value.clamp(-0.2, 1.2);
    final w = 100 + (44 - 100) * b;
    final d = 10 * b;
    final c = size.center(Offset.zero);
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final half = (w - 5) / 2;
    final path = Path()
      ..moveTo(c.dx - half, c.dy - d / 2)
      ..lineTo(c.dx, c.dy + d / 2)
      ..lineTo(c.dx + half, c.dy - d / 2);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_HandlePainter old) => old.alpha != alpha || old.bend != bend;
}

/// Title (bold, scrolling once when too long), the format badge, the artist
/// at white 70%, and the like and close buttons (SongInfoRow.kt).
class SongInfoRow extends ConsumerWidget {
  const SongInfoRow({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(playerNowProvider.select((n) => n.current));
    if (song == null) return const SizedBox(height: 52);
    final liked = ref.watch(libraryProvider.select((s) => s.isLiked(song.id)));
    final badge = ref.watch(playerNowProvider.select((n) => streamBadgeText(n.stream?.codecLabel, n.stream?.sampleRate)));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: MarqueeText(song.title, style: octoText(22, 28, weight: FontWeight.w700, color: Colors.white)),
                  ),
                  AnimatedSize(
                    duration: OctoMotion.ms(280),
                    curve: OctoCurves.fastOutSlowIn,
                    alignment: Alignment.centerLeft,
                    child: AnimatedSwitcher(
                      duration: OctoMotion.ms(220),
                      reverseDuration: OctoMotion.ms(160),
                      child: badge == null
                          ? const SizedBox.shrink(key: ValueKey('no-badge'))
                          : Padding(
                              key: ValueKey(badge),
                              padding: const EdgeInsets.only(left: 8),
                              child: FormatBadge(text: badge),
                            ),
                    ),
                  ),
                ],
              ),
              if (song.artistsText.isNotEmpty)
                MarqueeText(
                  song.artistsText,
                  style: octoText(16, 24, color: Colors.white.withValues(alpha: 0.7)),
                ),
            ],
          ),
        ),
        const SizedBox(width: 7),
        LikeButton(liked: liked, onToggle: () => ref.read(libraryProvider.notifier).toggleLike(song)),
        const SizedBox(width: 7),
        PlayerActionButton(icon: Icons.keyboard_arrow_down_rounded, label: 'Close player', onTap: onClose, iconSize: 22),
      ],
    );
  }
}

/// "OPUS", or "AAC \u00B7 44,1 KHz": an outlined tag, every proportion a
/// fraction of its height (StreamFormatBadge.kt).
class FormatBadge extends StatelessWidget {
  const FormatBadge({super.key, required this.text, this.height = 20});

  final String text;
  final double height;

  @override
  Widget build(BuildContext context) {
    const color = Color(0x8CFFFFFF);
    return Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: height * 0.29),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        border: Border.all(color: color, width: height * 0.0625),
        borderRadius: BorderRadius.circular(height * 0.31),
      ),
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontFamily: 'Inter',
          fontWeight: FontWeight.w500,
          fontSize: height * 0.5,
          height: 1,
          letterSpacing: 0,
          color: color,
        ),
      ),
    );
  }
}

/// Previous, play/pause and next: buttons 21% of the row (64..96dp), 9%
/// apart (22..40dp), glyphs 73% of a button (PlayerControls.kt).
class TransportRow extends ConsumerStatefulWidget {
  const TransportRow({super.key, required this.width, this.horizontalPadding = 32});

  final double width;
  final double horizontalPadding;

  @override
  ConsumerState<TransportRow> createState() => _TransportRowState();
}

class _TransportRowState extends ConsumerState<TransportRow> with TickerProviderStateMixin {
  late final SkipCycle _prev = SkipCycle(this);
  late final SkipCycle _next = SkipCycle(this);

  @override
  void dispose() {
    _prev.dispose();
    _next.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.width - widget.horizontalPadding * 2;
    final button = (row * 0.21).clamp(64.0, 96.0);
    final gap = (row * 0.09).clamp(22.0, 40.0);
    final icon = button * 0.73;
    final playing = ref.watch(playerNowProvider.select((n) => n.playing));
    final actions = ref.read(playerActionsProvider);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        PressScale(
          semanticLabel: 'Previous',
          onTap: () {
            _prev.step();
            actions.previous();
          },
          child: SizedBox.square(
            dimension: button,
            child: Center(child: SkipGlyph(cycle: _prev, width: skipGlyphWidth(icon), backwards: true)),
          ),
        ),
        SizedBox(width: gap),
        PressScale(
          semanticLabel: playing ? 'Pause' : 'Play',
          onTap: () => actions.toggle(),
          child: SizedBox.square(
            dimension: button,
            child: Center(child: PlayPauseGlyph(playing: playing, height: playGlyphHeight(icon))),
          ),
        ),
        SizedBox(width: gap),
        PressScale(
          semanticLabel: 'Next',
          onTap: () {
            _next.step();
            actions.next();
          },
          child: SizedBox.square(
            dimension: button,
            child: Center(child: SkipGlyph(cycle: _next, width: skipGlyphWidth(icon))),
          ),
        ),
      ],
    );
  }
}

class _ToolsRow extends ConsumerWidget {
  const _ToolsRow({required this.onOpenLyrics, this.onOpenQueue, this.inset = 32});

  final VoidCallback onOpenLyrics;

  /// Shows a queue button too, when the up-next card is left out.
  final VoidCallback? onOpenQueue;
  final double inset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shuffle = ref.watch(playerNowProvider.select((n) => n.shuffle));
    final repeat = ref.watch(playerNowProvider.select((n) => n.repeat));
    final actions = ref.read(playerActionsProvider);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Row(
        children: [
          PlayerActionButton(
            icon: Icons.shuffle_rounded,
            label: shuffle ? 'Shuffle on' : 'Shuffle off',
            active: shuffle,
            onTap: () => actions.setShuffle(!shuffle),
          ),
          const Spacer(),
          PlayerActionButton(icon: Icons.lyrics_rounded, label: 'Lyrics', onTap: onOpenLyrics),
          const Spacer(),
          if (onOpenQueue != null) ...[
            PlayerActionButton(icon: Icons.queue_music_rounded, label: 'Queue', onTap: onOpenQueue!),
            const Spacer(),
          ],
          PlayerActionButton(
            icon: repeat == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
            label: switch (repeat) {
              LoopMode.one => 'Repeat one',
              LoopMode.all => 'Repeat all',
              LoopMode.off => 'Repeat off',
            },
            active: repeat != LoopMode.off,
            onTap: () => actions.cycleRepeat(),
          ),
        ],
      ),
    );
  }
}

/// The "next song" card at the bottom (PlayerBottomCardStack.kt): 54dp
/// visible, corner 28, its body running on past the screen's edge, a fainter
/// card peeking 9dp over it. Tap opens the queue.
class UpNextCard extends ConsumerWidget {
  const UpNextCard({super.key, required this.onTap, required this.bottomInset, this.inset = 26});

  final VoidCallback onTap;
  final double bottomInset;

  /// The card's side margins.
  final double inset;

  static const cardHeight = 54.0;
  static const peek = 9.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = ref.watch(playerNowProvider.select((n) => neighboursOf(n).next));
    final subtitle = next?.artistsText;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final thumb = next?.thumbnail;
    return Semantics(
      button: true,
      label: 'Queue',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: peek + cardHeight + bottomInset,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: CustomPaint(
              painter: const _CardStackPainter(),
              child: Padding(
                padding: const EdgeInsets.only(top: peek),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    height: cardHeight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(28 * 0.3),
                            child: SizedBox.square(
                              dimension: 28,
                              child: thumb == null || thumb.isEmpty
                                  ? ColoredBox(
                                      color: const Color(0x1AFFFFFF),
                                      child: next == null ? null : Center(child: InitialPlaceholder(next.title, size: 28)),
                                    )
                                  : Image(
                                      image: ResizeImage(
                                        CachedNetworkImageProvider(thumbnailAt(thumb, 144)),
                                        width: (28 * dpr).round(),
                                      ),
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true,
                                      errorBuilder: (_, _, _) => ColoredBox(
                                        color: const Color(0x1AFFFFFF),
                                        child: Center(child: InitialPlaceholder(next?.title ?? '', size: 28)),
                                      ),
                                    ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ShaderMask(
                              blendMode: BlendMode.dstIn,
                              shaderCallback: (r) => const LinearGradient(
                                colors: [Colors.white, Colors.white, Colors.transparent],
                                stops: [0, 0.85, 1],
                              ).createShader(r),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Next Song',
                                      style: octoText(11, 11, color: Colors.white.withValues(alpha: 0.5))),
                                  const SizedBox(height: 3),
                                  Text(
                                    next == null
                                        ? 'End of queue'
                                        : [next.title, if (subtitle != null && subtitle.isNotEmpty) subtitle].join(' - '),
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.clip,
                                    style: octoText(14, 15,
                                        color: next == null ? Colors.white.withValues(alpha: 0.55) : Colors.white),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Icon(Icons.queue_music_rounded, size: 20, color: Colors.white.withValues(alpha: 0.6)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The classic deck look: front fill 11% and outline 20%, the card behind at
/// 6% and 10%, scaled 0.94 and inset 10dp, both running past the bottom.
class _CardStackPainter extends CustomPainter {
  const _CardStackPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const corner = 28.0;
    const bleed = 100.0;
    const back = 0.94;
    final backRect = Rect.fromLTWH(10, 0, size.width - 20, size.height + bleed);
    final backR = RRect.fromRectAndRadius(backRect, const Radius.circular(corner * back));
    canvas.drawRRect(backR, Paint()..color = Colors.white.withValues(alpha: 0.06));
    canvas.drawRRect(
      backR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = back
        ..color = Colors.white.withValues(alpha: 0.10),
    );
    final front = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, UpNextCard.peek, size.width, size.height + bleed),
      const Radius.circular(corner),
    );
    canvas.drawRRect(front, Paint()..color = Colors.white.withValues(alpha: 0.11));
    canvas.drawRRect(
      front,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.20),
    );
  }

  @override
  bool shouldRepaint(_CardStackPainter old) => false;
}
