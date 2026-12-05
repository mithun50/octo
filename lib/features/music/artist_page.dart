import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/responsive.dart';
import '../../library/library_store.dart';
import '../../music/models.dart' hide ArtistPage;
import '../../music/models.dart' as m show ArtistPage;
import '../../music/music_providers.dart';
import 'shelf_page.dart';
import 'widgets/accent.dart';
import 'widgets/art.dart';
import 'widgets/artist_circle.dart';
import 'widgets/bones.dart';
import 'widgets/cover_card.dart';
import 'widgets/detail_top_bar.dart';
import 'widgets/inline_error.dart';
import 'widgets/music_actions.dart';
import 'widgets/music_style.dart';
import 'widgets/pills.dart';
import 'widgets/section_header.dart';
import 'widgets/song_row.dart';

/// An artist (Requirement 11.3, f288.png): a full-bleed banner of the artist photo sinking into
/// the page colour, the round photo, the name big and bold, subscribers, Play (the top song's
/// radio) and the follow heart, then Top songs as rows, Albums, Singles, Videos and the related
/// artists as circles.
class ArtistPage extends ConsumerStatefulWidget {
  const ArtistPage({super.key, required this.artistId, this.preview});

  /// The channel id (`UC...`).
  final String artistId;

  /// What the caller already knows (name, photo), shown while the page loads.
  final ArtistItem? preview;

  @override
  ConsumerState<ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends ConsumerState<ArtistPage> with PageAccentMixin {
  final _scroll = ScrollController();
  m.ArtistPage? _page;
  Object? _error;
  bool _loading = true;
  Color? _accent;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
    final thumb = widget.preview?.thumbnail;
    if (thumb != null) _loadColors(thumb);
  }

  @override
  void dispose() {
    _generation++;
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref.read(musicRepositoryProvider).artist(widget.artistId);
      if (!mounted || gen != _generation) return;
      setState(() {
        _page = page;
        _loading = false;
      });
      final thumb = page.artist.thumbnail;
      if (_accent == null && thumb != null) _loadColors(thumb);
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  Future<void> _loadColors(String url) async {
    final colors = await ref.read(artworkColorsLoaderProvider)(thumbnailAt(url, 120));
    if (!mounted) return;
    setState(() => _accent = colors.accent);
    setPageAccent(colors.accent);
  }

  ArtistItem get _artist {
    final p = _page?.artist;
    final pre = widget.preview;
    return ArtistItem(
      id: widget.artistId,
      title: (p?.title.isNotEmpty ?? false) ? p!.title : (pre?.title ?? ''),
      thumbnail: p?.thumbnail ?? pre?.thumbnail,
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bannerHeight = OctoLayout.heroHeight(media.size);
    final accent = _accent;
    final bg = accent == null ? Colors.black : pageTint(accent);
    final artist = _artist;
    final page = _page;
    final topSongs = page == null ? const <SongItem>[] : _topSongs(page);
    final following = ref.watch(libraryProvider.select((s) => s.follows(widget.artistId)));
    final rows = page == null ? const <_Shelf>[] : _shelves(page, topSongs);

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          // the page colour under the banner's foot, sinking into black further down; it moves
          // with the content (a transform, no repaint of the list)
          AnimatedBuilder(
            animation: _scroll,
            builder: (context, child) {
              final offset = _scroll.hasClients && _scroll.positions.length == 1 ? _scroll.offset : 0.0;
              return Transform.translate(offset: Offset(0, -offset), child: child);
            },
            child: IgnorePointer(
              child: SizedBox(
                height: bannerHeight + media.size.height * 1.4,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, bannerHeight / (bannerHeight + media.size.height * 1.4), 1],
                      colors: [bg, bg, Colors.black],
                    ),
                  ),
                ),
              ),
            ),
          ),
          CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(
                child: _ArtistHeader(
                  artist: artist,
                  subscribers: page?.subscribers,
                  bannerHeight: bannerHeight,
                  background: bg,
                  following: following,
                  onPlay: topSongs.isEmpty ? null : () => playRadio(context, topSongs.first),
                  onFollow: artist.title.isEmpty
                      ? null
                      : () {
                          final store = ref.read(libraryProvider.notifier);
                          following ? store.unfollow(widget.artistId) : store.follow(artist);
                        },
                ),
              ),
              if (_loading && page == null)
                const SliverToBoxAdapter(
                  child: Padding(padding: EdgeInsets.only(top: 28), child: RowBones(rows: 5, inset: MusicSizes.inset)),
                )
              else if (_error != null && page == null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 28),
                    child: InlineError(error: _error!, what: 'this artist', onRetry: _load),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, i) => Padding(
                    padding: const EdgeInsets.only(top: 30),
                    child: rows[i].build(context),
                  ),
                ),
              if (page?.description != null && page!.description!.trim().isNotEmpty)
                SliverToBoxAdapter(child: _About(name: artist.title, text: page.description!)),
              SliverToBoxAdapter(child: SizedBox(height: MusicSizes.bottomPadding(context))),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: DetailTopBar(
              scroll: _scroll,
              title: artist.title,
              background: bg,
              trigger: bannerHeight * 0.62,
            ),
          ),
        ],
      ),
    );
  }

  static List<SongItem> _topSongs(m.ArtistPage page) {
    for (final s in page.sections) {
      final songs = s.items.whereType<SongItem>().where((x) => !x.isVideo).toList();
      if (songs.isNotEmpty) return songs;
    }
    return const [];
  }

  /// One entry per section: the first song section as rows, video sections as wide frames,
  /// artist sections as circles, the rest as cards.
  List<_Shelf> _shelves(m.ArtistPage page, List<SongItem> topSongs) {
    final out = <_Shelf>[];
    final topSection = _sectionOf(page, topSongs);
    for (final section in page.sections) {
      final items = section.items;
      if (items.isEmpty) continue;
      final title = section.title.isEmpty ? 'More' : section.title;
      void openAll() => pushShelf(context, title: title, items: items);
      if (topSection != null && identical(section, topSection)) {
        out.add(_Shelf((context) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(title: title, onTap: openAll),
                for (var i = 0; i < topSongs.length && i < 5; i++)
                  SongRow(
                    song: topSongs[i],
                    inset: MusicSizes.inset,
                    onTap: () => playSongs(context, topSongs, i),
                  ),
              ],
            )));
        continue;
      }
      if (items.every((i) => i is ArtistItem)) {
        final artists = items.cast<ArtistItem>().where((a) => a.id != widget.artistId).toList();
        if (artists.isEmpty) continue;
        out.add(_Shelf((context) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [SectionHeader(title: title, onTap: openAll), ArtistRow(artists: artists)],
            )));
        continue;
      }
      final videos = items.whereType<SongItem>().where((s) => s.isVideo).toList();
      if (videos.length == items.length) {
        out.add(_Shelf((context) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [SectionHeader(title: title, onTap: openAll), _VideoRow(videos: videos)],
            )));
        continue;
      }
      final songs = songsOf(items);
      out.add(_Shelf((context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(title: title, onTap: openAll),
              CardRow(
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final item = items[i];
                  return CoverCard.item(
                    item,
                    onTap: () => openItem(
                      context,
                      item,
                      queue: item is SongItem ? songs : null,
                      index: item is SongItem ? songIndexIn(songs, item) : 0,
                    ),
                  );
                },
              ),
            ],
          )));
    }
    return out;
  }

  static HomeSection? _sectionOf(m.ArtistPage page, List<SongItem> songs) {
    if (songs.isEmpty) return null;
    for (final s in page.sections) {
      if (s.items.contains(songs.first)) return s;
    }
    return null;
  }
}

class _Shelf {
  const _Shelf(this.build);

  final WidgetBuilder build;
}

class _ArtistHeader extends StatelessWidget {
  const _ArtistHeader({
    required this.artist,
    required this.subscribers,
    required this.bannerHeight,
    required this.background,
    required this.following,
    required this.onPlay,
    required this.onFollow,
  });

  final ArtistItem artist;
  final String? subscribers;
  final double bannerHeight;
  final Color background;
  final bool following;
  final VoidCallback? onPlay;
  final VoidCallback? onFollow;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final bg = background;
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: bannerHeight,
          child: RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Art(url: artist.thumbnail, width: width, height: bannerHeight, fadeIn: false),
                // a little dim for the white text, darker under the status bar, and the foot
                // sinking into the page colour (ArtistDesign.kt BannerScrims)
                const ColoredBox(color: Color(0x24000000)),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, 0.3],
                      colors: [Color(0x80000000), Color(0x00000000)],
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, 0.42, 0.71, 0.896, 1],
                      colors: [
                        bg.withValues(alpha: 0),
                        bg.withValues(alpha: 0),
                        bg.withValues(alpha: 0.55),
                        bg.withValues(alpha: 0.92),
                        bg,
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(MusicSizes.inset - 3, bannerHeight * 0.45, MusicSizes.inset, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Art.square(
                url: artist.thumbnail,
                size: 96,
                circle: true,
                placeholder: InitialPlaceholder(artist.title, size: 96),
              ),
              const SizedBox(height: 14),
              Text(
                artist.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: mText(36, 40, weight: FontWeight.w800, tracking: -0.06, color: Colors.white),
              ),
              if (subscribers != null && subscribers!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subscribers!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mText(12, 15, tracking: -0.02, color: const Color(0xB3FFFFFF)),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  LightPill(label: 'Play', icon: Icons.play_arrow_rounded, onTap: onPlay),
                  const SizedBox(width: 9),
                  CircleAction(
                    icon: following ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    semanticLabel: following ? 'Following' : 'Follow',
                    onTap: onFollow,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Wide video frames (HomeVideoCard), the next one peeking in.
class _VideoRow extends StatelessWidget {
  const _VideoRow({required this.videos});

  final List<SongItem> videos;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = (width * 0.78).clamp(200.0, 340.0);
    final cardHeight = cardWidth * 9 / 16;
    final scaler = MediaQuery.textScalerOf(context);
    return SizedBox(
      height: cardHeight + 44 + (scaler.scale(17) + scaler.scale(15) - 32).ceilToDouble(),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: MusicSizes.inset),
        itemCount: videos.length,
        separatorBuilder: (_, _) => const SizedBox(width: MusicSizes.cardSpacing),
        itemBuilder: (context, i) {
          final v = videos[i];
          return GestureDetector(
            onTap: () => playSongs(context, videos, i),
            child: SizedBox(
              width: cardWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Art(url: v.thumbnail, width: cardWidth, height: cardHeight, radius: 18, fallbackName: v.title),
                  const SizedBox(height: 8),
                  Text(v.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.cardTitle),
                  Text(
                    joinParts([v.artistsText, if (v.durationSec != null) formatDuration(v.durationSec!)]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MusicText.cardSubtitle,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The bio at the foot of the page: six lines, tap for the rest.
class _About extends StatefulWidget {
  const _About({required this.name, required this.text});

  final String name;
  final String text;

  @override
  State<_About> createState() => _AboutState();
}

class _AboutState extends State<_About> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _open = !_open),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(MusicSizes.inset, 34, MusicSizes.inset, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            // a comfortable line length on wide screens
            constraints: const BoxConstraints(maxWidth: OctoLayout.contentMaxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'About ${widget.name}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: mText(21, 25, weight: FontWeight.w700, tracking: -0.04, color: Colors.white),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.text,
                  maxLines: _open ? null : 6,
                  overflow: _open ? TextOverflow.visible : TextOverflow.ellipsis,
                  style: mText(13, 18, weight: FontWeight.w500, tracking: -0.01, color: const Color(0xD1FFFFFF)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
