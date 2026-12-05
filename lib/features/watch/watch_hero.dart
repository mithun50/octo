import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/design/motion.dart';
import '../../core/design/responsive.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../watch/models.dart';
import 'watch_widgets.dart';

/// The Watch home hero in the look of Mochy's HeroCarousel.kt: full-bleed pages 0.6 of the
/// screen tall with the poster art, the row's name, the title and a "Watch" pill. Pages
/// advance every 5.5 s with a 1150 ms slide; between slides nothing is drawn. With [scroll] the
/// hero drifts down and darkens as the page scrolls, as Mochy's does, so its text fades out
/// before it reaches the header.
class WatchHero extends StatefulWidget {
  const WatchHero({
    super.key,
    required this.posts,
    required this.label,
    required this.onOpen,
    this.labels,
    this.scroll,
    this.isSaved,
    this.onToggleSaved,
  });

  /// Whether a post is on the watchlist, and the "My list" button's action. Without both the
  /// hero shows only Play.
  final bool Function(Post post)? isSaved;
  final ValueChanged<Post>? onToggleSaved;

  final List<Post> posts;

  /// The row the posts come from, shown above the title.
  final String label;

  /// A label per post ("Trending on VMovies"), used instead of [label] when given.
  final List<String>? labels;
  final ValueChanged<Post> onOpen;
  final ScrollController? scroll;

  /// The hero's height on a screen of [size]: 0.6 of it (320 to 720) in portrait. Phones on
  /// their side cap it at half the height (at least 260, room for its text) so the rows show;
  /// tablets and desktop windows get a billboard 0.68 of the height, with the next row's title
  /// still in view under it.
  static double heightFor(Size size) {
    final portrait = (size.height * 0.6).clamp(320.0, 720.0);
    if (size.width <= size.height) return portrait;
    if (isBillboard(size)) return (size.height * 0.68).clamp(360.0, 820.0);
    return math.min(portrait, OctoLayout.heroHeight(size, minLandscape: 260));
  }

  /// Landscape and big enough for the wide billboard: large title, art fading in from the left.
  static bool isBillboard(Size size) => size.width > size.height && size.width >= 900 && size.height >= 560;

  /// The hero text stops growing at this width on big screens.
  static const textMaxWidth = 560.0;

  @override
  State<WatchHero> createState() => _WatchHeroState();
}

class _WatchHeroState extends State<WatchHero> {
  final _pages = PageController();
  Timer? _timer;
  int _page = 0;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
  }

  void _schedule() {
    _timer?.cancel();
    if (widget.posts.length < 2 || !OctoMotion.enabled.value) return;
    _timer = Timer(OctoMotion.ms(5500), () {
      if (!mounted || !_pages.hasClients) return;
      if (!_visible) {
        _schedule();
        return;
      }
      final next = (_page + 1) % widget.posts.length;
      _pages.animateToPage(next, duration: OctoMotion.ms(1150), curve: OctoCurves.heroSlide);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final height = WatchHero.heightFor(MediaQuery.sizeOf(context));
    final pages = RepaintBoundary(
      child: SizedBox(
        height: height,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is ScrollStartNotification && n.dragDetails != null) _timer?.cancel();
            if (n is ScrollEndNotification) _schedule();
            return false;
          },
          child: PageView.builder(
            controller: _pages,
            itemCount: widget.posts.length,
            onPageChanged: (i) {
              _page = i;
              _schedule();
            },
            itemBuilder: (context, i) => AnimatedBuilder(
              animation: _pages,
              builder: (context, _) {
                double delta = 0;
                if (_pages.hasClients && _pages.position.haveDimensions) {
                  delta = (_pages.page ?? 0) - i;
                }
                final labels = widget.labels;
                final post = widget.posts[i];
                final toggle = widget.onToggleSaved;
                final saved = widget.isSaved;
                return _HeroPage(
                  post: post,
                  label: labels != null && i < labels.length ? labels[i] : widget.label,
                  parallax: delta.clamp(-1.0, 1.0),
                  onOpen: () => widget.onOpen(post),
                  saved: saved == null ? null : saved(post),
                  onToggleSaved: toggle == null || saved == null
                      ? null
                      : () {
                          toggle(post);
                          setState(() {});
                        },
                  page: i,
                  pages: widget.posts.length,
                );
              },
            ),
          ),
        ),
      ),
    );
    final scroll = widget.scroll;
    if (scroll == null) return pages;
    return SizedBox(
      height: height,
      child: AnimatedBuilder(
        animation: scroll,
        builder: (context, child) {
          final offset = scroll.hasClients && scroll.positions.length == 1 ? scroll.offset.clamp(0.0, height) : 0.0;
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
        child: pages,
      ),
    );
  }
}

class _HeroPage extends StatelessWidget {
  const _HeroPage({
    required this.post,
    required this.label,
    required this.parallax,
    required this.onOpen,
    required this.saved,
    required this.onToggleSaved,
    required this.page,
    required this.pages,
  });

  /// Null hides the "My list" button.
  final bool? saved;
  final VoidCallback? onToggleSaved;
  final int page;
  final int pages;

  final Post post;
  final String label;

  /// This page's offset from the settled position, -1..1; only non-zero while sliding.
  final double parallax;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width;
    final wide = WatchHero.isBillboard(size);
    final button = wide ? 46.0 : 40.0;
    final textFade = (1 - parallax.abs() * 1.6).clamp(0.0, 1.0);
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Transform.translate(
            offset: Offset(parallax * width * 0.32, 0),
            child: Transform.scale(
              scale: 1.04 + 0.05 * parallax.abs(),
              child: WatchImage(url: post.image, cacheWidth: width, alignment: Alignment.topCenter),
            ),
          ),
          // dim towards the bottom so the text reads, then into the page's black
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.45, 0.82, 1],
                colors: [Color(0x5C000000), Color(0x2E000000), Color(0xB3000000), Color(0xFF000000)],
              ),
            ),
          ),
          if (wide)
            // the text column sits on a shade that comes in from the left, as on a TV billboard
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  stops: [0, 0.55],
                  colors: [Color(0xB3000000), Color(0x00000000)],
                ),
              ),
            ),
          if (pages > 1)
            Positioned(
              right: OctoSizes.homeContentInset,
              bottom: wide ? 52 : 18,
              child: ExcludeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < pages; i++)
                      Container(
                        width: i == page ? 14 : 5,
                        height: 5,
                        margin: const EdgeInsets.only(left: 4),
                        decoration: BoxDecoration(
                          color: i == page ? Colors.white : const Color(0x66FFFFFF),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          Positioned(
            left: OctoSizes.homeContentInset,
            right: OctoSizes.homeContentInset,
            bottom: wide ? 48 : 40,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide ? width * 0.46 : WatchHero.textMaxWidth),
                child: Opacity(
                  opacity: textFade,
                  child: Transform.translate(
                    offset: Offset(parallax * width * 0.35, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: octoText(wide ? 16 : 15, 20, color: const Color(0xB3FFFFFF)),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          post.title,
                          maxLines: wide ? 3 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: wide
                              ? octoText(46, 52, weight: FontWeight.w800, color: Colors.white)
                              : octoText(32, 38, weight: FontWeight.w800, color: Colors.white),
                        ),
                        SizedBox(height: wide ? 20 : 16),
                        // each pill as wide as its label; the second wraps under the first when
                        // a small screen with large text has no room beside it
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            IntrinsicWidth(
                              child: WatchPillButton(
                                label: 'Play',
                                icon: Icons.play_arrow_rounded,
                                height: button,
                                filled: true,
                                onTap: onOpen,
                              ),
                            ),
                            if (saved != null)
                              IntrinsicWidth(
                                child: WatchPillButton(
                                  label: 'My list',
                                  icon: saved! ? Icons.check_rounded : Icons.add_rounded,
                                  height: button,
                                  glass: true,
                                  onTap: onToggleSaved,
                                ),
                              ),
                          ],
                        ),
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
