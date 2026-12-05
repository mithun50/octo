import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/shell/octo_shell.dart';
import '../../core/brand/octo_intro.dart';
import '../../core/brand/octo_mark.dart';
import '../../core/design/page_route.dart';
import '../../core/design/widgets.dart';
import '../../core/settings/app_settings.dart';
import '../../music/models.dart' hide ArtistPage;
import '../../playback/playback_providers.dart';
import '../music/artist_page.dart';
import '../music/collection_page.dart';
import '../music/reco/reco_engine.dart';
import '../music/reco/reco_providers.dart';
import '../music/shelf_page.dart';
import '../music/widgets/art.dart';
import '../music/widgets/artist_circle.dart';
import '../music/widgets/bones.dart';
import '../music/widgets/cover_card.dart';
import '../music/widgets/inline_error.dart';
import '../music/widgets/music_actions.dart';
import '../music/widgets/music_style.dart';
import '../music/widgets/section_header.dart';
import '../music/widgets/track_columns.dart';
import '../watch/movies_home.dart';
import 'hero_carousel.dart';
import 'home_feed.dart';
import 'profile_avatar.dart';

/// The music home (Requirement 9, ui-reference.md section 7): the hero, YouTube's mood chips,
/// then Recently played, Quick picks, Because you like, Your artists, Mixed for you, Forgotten
/// favorites, and YouTube Music's own sections, paged in as the end comes into view.
/// Pull down to refresh the recommendations.
///
/// In Everything mode the movies come in too ([HomeMoviesSection]): Continue watching and
/// "Movies and shows" after the first two music rows, Live TV and Sports two rows later. Music
/// mode shows none of them.
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    TabScrollRegistry.controllers[0] = _scroll;
    AppSettings.mode.addListener(_onMode);
  }

  void _onMode() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    AppSettings.mode.removeListener(_onMode);
    if (identical(TabScrollRegistry.controllers[0], _scroll)) TabScrollRegistry.controllers.remove(0);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final done = refreshRecommendations(ref);
    ref.invalidate(homeFeedProvider);
    await done;
    try {
      await ref.read(homeFeedProvider.future);
    } catch (_) {
      // shown inline with a retry button
    }
  }

  void _openHero(HeroPick pick) {
    final item = pick.item;
    if (item is SongItem) {
      playRadio(context, item);
    } else {
      openItem(context, item);
    }
  }

  void _loadMoreSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(homeFeedProvider.notifier).loadMore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final playing = ref.watch(nowPlayingStreamProvider.select((v) => v.value?.playing ?? false));
    final reco = ref.watch(recoShelvesProvider);
    final local = ref.watch(localShelvesProvider);
    final feed = ref.watch(homeFeedProvider);
    final chip = ref.watch(homeChipProvider);
    final ytHome = ref.watch(ytHomeProvider);
    final shelves = reco.value;
    final feedValue = feed.value;

    var heroItems = shelves?.hero ?? const <HeroPick>[];
    if (heroItems.isEmpty) heroItems = heroFromHome(ytHome.value);
    final Widget hero;
    if (heroItems.isNotEmpty) {
      hero = HeroCarousel(items: heroItems, scroll: _scroll, onOpen: _openHero);
    } else if (reco.isLoading || ytHome.isLoading) {
      hero = const HeroBones();
    } else {
      hero = const QuietHero();
    }

    final chips = feedValue?.chips ?? ytHome.value?.chips ?? const <HomeChip>[];
    final rows = <WidgetBuilder>[];

    // one offline banner for both halves; other failures get their own retry
    final recoError = shelves == null && reco.hasError ? reco.error : null;
    final feedError = feedValue == null && feed.hasError ? feed.error : null;
    final offline = (recoError != null && isOfflineError(recoError)) || (feedError != null && isOfflineError(feedError));
    if (offline) {
      rows.add((context) => InlineError(error: recoError ?? feedError!, onRetry: _refresh, inset: MusicSizes.inset - 12));
    }

    if (chip == null) {
      _personalRows(rows, local: local, shelves: shelves);
      if (shelves == null && reco.isLoading && local.recentlyPlayed.isNotEmpty) {
        rows.add((context) => const SectionBones());
      }
      if (recoError != null && !offline) {
        rows.add((context) => InlineError(
              error: recoError,
              what: 'your recommendations',
              inset: MusicSizes.inset - 12,
              onRetry: () => ref.invalidate(recoShelvesProvider),
            ));
      }
    }

    final sections = feedValue?.sections ?? const <HomeSection>[];
    final feedRows = <WidgetBuilder>{};
    for (final section in sections) {
      if (section.items.isEmpty) continue;
      Widget row(BuildContext context) => _FeedSection(section: section);
      feedRows.add(row);
      rows.add(row);
    }
    if (feedValue == null && feed.isLoading) {
      rows.add((context) => const SectionBones());
      rows.add((context) => const SectionBones());
    }
    if (feedError != null && !offline) {
      rows.add((context) => InlineError(
            error: feedError,
            what: 'YouTube Music',
            inset: MusicSizes.inset - 12,
            onRetry: () {
              ref.invalidate(ytHomeProvider);
              ref.invalidate(homeFeedProvider);
            },
          ));
    }
    if (feedValue != null && feedValue.loadingMore) rows.add((context) => const SectionBones());
    if (feedValue != null && feedValue.moreError != null) {
      rows.add((context) => InlineError(
            error: feedValue.moreError!,
            what: 'more',
            inset: MusicSizes.inset - 12,
            onRetry: () => ref.read(homeFeedProvider.notifier).loadMore(),
          ));
    }
    // Everything mode: the movie shelves join after the first music rows; each draws its own
    // gap, and nothing at all when it has nothing to show
    final bare = <WidgetBuilder>{};
    if (AppSettings.mode.value == AppMode.everything) {
      WidgetBuilder movies(HomeMoviesKind kind) {
        Widget row(BuildContext context) => HomeMoviesSection(kind: kind, gap: MusicSizes.sectionGap);
        bare.add(row);
        return row;
      }

      final at = math.min(2, rows.length);
      rows.insertAll(at, [movies(HomeMoviesKind.continueWatching), movies(HomeMoviesKind.moviesAndShows)]);
      rows.insert(math.min(at + 4, rows.length), movies(HomeMoviesKind.live));
    }
    final firstFeed = rows.indexWhere(feedRows.contains);
    final firstFeedRow = firstFeed < 0 ? rows.length : firstFeed;
    final lastFeedRow = firstFeed < 0 ? rows.length - 1 : rows.lastIndexWhere(feedRows.contains);
    final canLoadMore = feedValue != null &&
        feedValue.continuation != null &&
        !feedValue.loadingMore &&
        feedValue.moreError == null;

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _refresh,
          color: Colors.white,
          backgroundColor: const Color(0xFF1C1C1E),
          edgeOffset: padding.top + 40,
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(child: hero),
              if (chips.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 26),
                    child: OctoChips(
                      labels: [for (final c in chips) c.title],
                      selected: chip == null ? -1 : chips.indexWhere((c) => c.title == chip.title),
                      onSelected: (i) => ref.read(homeChipProvider.notifier).toggle(chips[i]),
                    ),
                  ),
                ),
              SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  if (canLoadMore && i >= firstFeedRow && i >= lastFeedRow - 1) _loadMoreSoon();
                  if (bare.contains(rows[i])) return rows[i](context);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: MusicSizes.sectionGap),
                    child: rows[i](context),
                  );
                },
              ),
              SliverToBoxAdapter(child: SizedBox(height: MusicSizes.bottomPadding(context))),
            ],
          ),
        ),
        // top glow so the header reads over the hero
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: padding.top + 150,
          child: const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x8C000000), Color(0x00000000)],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 24,
          right: 20,
          top: padding.top + 12,
          child: Row(
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: OctoIntro.done,
                builder: (context, done, _) => SizedBox(
                  key: OctoIntro.targetKey,
                  width: 34 * 951 / 809,
                  height: 34,
                  child: done ? OctoMark(size: 34, playing: playing) : null,
                ),
              ),
              const Spacer(),
              const ProfileAvatar(),
            ],
          ),
        ),
      ],
    );
  }

  void _personalRows(List<WidgetBuilder> rows, {required LocalShelves local, required RecoShelves? shelves}) {
    final recent = local.recentlyPlayed;
    if (recent.isNotEmpty || local.liked.isNotEmpty) {
      final likedCount = local.liked.length;
      final hasLiked = likedCount > 0;
      rows.add((context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: 'Recently played',
                onTap: recent.isEmpty ? null : () => pushShelf(context, title: 'Recently played', items: recent),
              ),
              CardRow(
                itemCount: recent.length + (hasLiked ? 1 : 0),
                itemBuilder: (context, i) {
                  if (hasLiked && i == 0) {
                    return CoverCard(
                      title: 'Liked',
                      subtitle: '$likedCount ${likedCount == 1 ? 'song' : 'songs'}',
                      cover: const LikedArt(size: MusicSizes.card, radius: MusicSizes.cardRadius),
                      onTap: () => pushPage<void>(context, const CollectionPage.liked()),
                    );
                  }
                  final index = i - (hasLiked ? 1 : 0);
                  final song = recent[index];
                  return CoverCard.item(song, onTap: () => playSongs(context, recent, index));
                },
              ),
            ],
          ));
    }

    if (shelves != null && shelves.quickPicks.isNotEmpty) {
      final picks = shelves.quickPicks;
      rows.add((context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(title: 'Quick picks', onTap: () => pushShelf(context, title: 'Quick picks', items: picks)),
              TrackColumns(songs: picks, onTap: (i) => playSongs(context, picks, i)),
            ],
          ));
    }

    for (final shelf in shelves?.becauseYouLike ?? const <ArtistShelf>[]) {
      final songs = songsOf(shelf.items);
      final artist = shelf.artist.asItem;
      rows.add((context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: shelf.title,
                leading: artist == null
                    ? null
                    : Art.square(
                        url: artist.thumbnail,
                        size: 30,
                        circle: true,
                        placeholder: InitialPlaceholder(artist.title, size: 30),
                      ),
                onTap: artist == null ? null : () => pushPage<void>(context, ArtistPage(artistId: artist.id, preview: artist)),
              ),
              CardRow(
                itemCount: shelf.items.length,
                itemBuilder: (context, i) {
                  final item = shelf.items[i];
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
          ));
    }

    if (local.yourArtists.isNotEmpty) {
      final artists = local.yourArtists;
      rows.add((context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(title: 'Your artists'),
              ArtistRow(artists: artists, size: MusicSizes.card * 0.8),
            ],
          ));
    }

    if (shelves != null && shelves.mixedForYou.isNotEmpty) {
      final mixed = shelves.mixedForYou;
      rows.add((context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(title: 'Mixed for you', onTap: () => pushShelf(context, title: 'Mixed for you', items: mixed)),
              CardRow(
                itemCount: mixed.length,
                itemBuilder: (context, i) => CoverCard.item(mixed[i], onTap: () => playSongs(context, mixed, i)),
              ),
            ],
          ));
    }

    if (local.forgottenFavorites.isNotEmpty) {
      final forgotten = local.forgottenFavorites;
      rows.add((context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: 'Forgotten favorites',
                onTap: () => pushShelf(context, title: 'Forgotten favorites', items: forgotten),
              ),
              TrackColumns(songs: forgotten, onTap: (i) => playSongs(context, forgotten, i)),
            ],
          ));
    }
  }
}

/// One of YouTube Music's own home sections: song lists as track columns, anything else as
/// cards (artists round).
class _FeedSection extends StatelessWidget {
  const _FeedSection({required this.section});

  final HomeSection section;

  @override
  Widget build(BuildContext context) {
    final items = section.items;
    final songs = songsOf(items);
    final asColumns = songs.length == items.length && songs.length >= 4 && songs.every((s) => !s.isVideo);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: section.title,
          strapline: section.label,
          onTap: () => pushShelf(context, title: section.title, items: items, strapline: section.label),
        ),
        if (asColumns)
          TrackColumns(songs: songs, onTap: (i) => playSongs(context, songs, i))
        else
          CardRow(
            itemCount: items.length,
            itemBuilder: (context, i) {
              final item = items[i];
              if (item is ArtistItem) return ArtistCircle(artist: item, size: MusicSizes.card);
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
    );
  }
}
