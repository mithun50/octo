import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/design/motion.dart';
import '../../core/design/responsive.dart';
import '../../music/models.dart';
import '../music/reco/reco_engine.dart';
import '../music/widgets/art.dart';
import '../music/widgets/bones.dart';
import '../music/widgets/music_style.dart';
import '../music/widgets/pills.dart';

/// Mochy's home hero (HeroCarousel.kt): full-bleed pages 0.6 of the screen tall, one per top
/// recommendation, advancing every 5.5 s with a 1150 ms slide. The cover is drawn at full size
/// behind Mochy's scrim, the label says why ("Because you listen to [artist]"), and the pill
/// plays a song or opens an album, playlist or artist.
///
/// It holds still while dragged, while scrolled away, and while its tab is hidden; the scroll
/// away is a transform and a black veil, never an opacity layer over the art.
class HeroCarousel extends StatefulWidget {
  const HeroCarousel({super.key, required this.items, required this.scroll, required this.onOpen});

  final List<HeroPick> items;
  final ScrollController scroll;
  final ValueChanged<HeroPick> onOpen;

  /// 0.6 of the screen on phones; capped on landscape screens so the rows under it show.
  static double heightOf(BuildContext context) => OctoLayout.heroHeight(MediaQuery.sizeOf(context));

  /// The text's distance from the hero's foot: Mochy's 64, less on a short (landscape) hero so
  /// the text stays clear of the header row.
  static double textBottom(double height) => (height * 0.117).clamp(24.0, 64.0);

  /// The hero text stops growing at this width on big screens.
  static const textMaxWidth = 560.0;

  @override
  State<HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<HeroCarousel> {
  static const _origin = 10000;
  final _pages = PageController(initialPage: _origin);
  int _page = _origin;
  Timer? _timer;
  bool _dragging = false;

  int get _count => widget.items.length;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(HeroCarousel old) {
    super.didUpdateWidget(old);
    if (old.items.length != widget.items.length) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (_count < 2) return;
    _timer = Timer(OctoMotion.enabled.value ? const Duration(milliseconds: 5500) : const Duration(seconds: 8), _advance);
  }

  void _advance() {
    if (!mounted) return;
    final visible = TickerMode.valuesOf(context).enabled;
    final height = HeroCarousel.heightOf(context);
    final scrolled = widget.scroll.hasClients &&
        widget.scroll.positions.length == 1 &&
        widget.scroll.offset > height * 0.08;
    if (visible && !scrolled && !_dragging && _pages.hasClients) {
      _pages.animateToPage(_page + 1, duration: OctoMotion.ms(1150), curve: OctoCurves.heroSlide);
    }
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final height = HeroCarousel.heightOf(context);
    final count = _count;
    return SizedBox(
      height: height,
      child: AnimatedBuilder(
        animation: widget.scroll,
        builder: (context, child) {
          final c = widget.scroll;
          final offset = c.hasClients && c.positions.length == 1 ? c.offset.clamp(0.0, height) : 0.0;
          final p = offset / height;
          return Transform.translate(
            offset: Offset(0, offset * 0.45),
            child: Stack(
              fit: StackFit.expand,
              children: [
                child!,
                if (p > 0.01)
                  IgnorePointer(child: ColoredBox(color: Color.fromRGBO(0, 0, 0, (p * 0.85).clamp(0.0, 1.0)))),
              ],
            ),
          );
        },
        child: RepaintBoundary(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n is ScrollStartNotification && n.dragDetails != null) {
                _dragging = true;
                _timer?.cancel();
              }
              if (n is ScrollEndNotification) {
                _dragging = false;
                _schedule();
              }
              return false;
            },
            child: PageView.builder(
              controller: _pages,
              itemCount: count < 2 ? count : null,
              onPageChanged: (i) => _page = i,
              itemBuilder: (context, i) {
                final index = count < 2 ? i : (i - _origin) % count;
                final pick = widget.items[index];
                return AnimatedBuilder(
                  animation: _pages,
                  builder: (context, _) {
                    var delta = 0.0;
                    if (_pages.hasClients && _pages.position.haveDimensions) {
                      delta = ((_pages.page ?? _page.toDouble()) - i).clamp(-1.0, 1.0);
                    }
                    return _HeroPage(pick: pick, height: height, drift: delta, onOpen: () => widget.onOpen(pick));
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroPage extends StatelessWidget {
  const _HeroPage({required this.pick, required this.height, required this.drift, required this.onOpen});

  final HeroPick pick;
  final double height;

  /// This page's offset from the centre, -1..1.
  final double drift;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final d = drift;
    final item = pick.item;
    final textFade = (1 - d.abs() * 1.9).clamp(0.0, 1.0);
    final title = item is SongItem && item.artistsText.isNotEmpty && pick.subject != item.artistsText
        ? '${item.title} - ${item.artistsText}'
        : item.title;
    final isSong = item is SongItem;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // the art drifts and grows a little as it slides away (PageWipe.kt pageMediaDrift)
          Transform.translate(
            offset: Offset(d * width * 0.18, 0),
            child: Transform.scale(
              scale: 1 + 0.12 * d.abs(),
              child: Art(url: item.thumbnail, width: width, height: height),
            ),
          ),
          const _HeroScrim(),
          Positioned(
            left: MusicSizes.inset,
            right: MusicSizes.inset,
            bottom: HeroCarousel.textBottom(height),
            child: Align(
              alignment: Alignment.bottomLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: HeroCarousel.textMaxWidth),
                child: Opacity(
                  opacity: textFade,
                  child: Transform.translate(
                    offset: Offset(d * width * 0.6, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _LabelLine(pick: pick),
                        const SizedBox(height: 2),
                        Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: MusicText.title),
                        const SizedBox(height: 11),
                        isSong
                            ? LightPill(label: 'Play', icon: Icons.play_arrow_rounded, onTap: onOpen)
                            : LightPill(label: 'View', trailingIcon: Icons.arrow_forward_rounded, onTap: onOpen),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Because you listen to [photo] Artist".
class _LabelLine extends StatelessWidget {
  const _LabelLine({required this.pick});

  final HeroPick pick;

  @override
  Widget build(BuildContext context) {
    final thumb = pick.subjectThumbnail;
    final subject = pick.subject;
    final label = Text(pick.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.label);
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          if (subject == null)
            Flexible(child: label)
          else
            // the label keeps its width on phones; on narrow screens it leaves the artist a third
            ConstrainedBox(constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.66), child: label),
          if (thumb != null) ...[
            const SizedBox(width: 6),
            Art.square(url: thumb, size: 18, radius: 5, circle: pick.roundSubject),
          ],
          if (subject != null) ...[
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                subject,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MusicText.label.copyWith(color: const Color(0xE0FFFFFF)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Mochy's one-pass hero scrim: a 36% dim folded into the top and bottom fades.
class _HeroScrim extends StatelessWidget {
  const _HeroScrim();

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0, 0.22, 0.463, 0.533, 0.741, 0.989, 1],
            colors: [
              Color(0xE8000000),
              Color(0xBC000000),
              Color(0x5C000000),
              Color(0x5C000000),
              Color(0xBC000000),
              Color(0xFF000000),
              Color(0xFF000000),
            ],
          ),
        ),
      ),
    );
  }
}

/// The hero while nothing has arrived: Mochy's label, title and pill bones over a faint glow.
class HeroBones extends StatelessWidget {
  const HeroBones({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: HeroCarousel.heightOf(context),
      child: const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x1FD9D9D9), Color(0x00000000)],
          ),
        ),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: EdgeInsets.only(left: MusicSizes.inset, bottom: 64),
            child: BonesHost(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Bone(width: 72, height: 14),
                  SizedBox(height: 8),
                  Bone(width: 220, height: 22),
                  SizedBox(height: 13),
                  Bone(width: 93, height: 33),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Nothing to put forward at all (offline on a fresh install): a quiet card, never a hole.
class QuietHero extends StatelessWidget {
  const QuietHero({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: HeroCarousel.heightOf(context),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x0FFFFFFF), Color(0x00000000)],
          ),
        ),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(MusicSizes.inset, 0, MusicSizes.inset, 64),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Nothing here yet', style: MusicText.label),
                Text('Play something and it shows up here', style: MusicText.title),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
