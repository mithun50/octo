/// The movies home: Movies mode's first tab and the Watch tab in Everything mode, in the
/// structure of the music home (ui-reference.md section 7): the header (logo, mode island,
/// profile), a hero built from several providers, then Continue watching, your providers (red
/// dot on the ones not working), Trending, Latest, Live TV and Sports, a row per provider,
/// Anime, Genres, your watchlist, and the providers that are not working with a short note.
///
/// Every installed provider loads its first [WatchHomeController.homeRows] rows on its own
/// controller, so a broken provider only takes itself off the page (vega-app@9ccc0c8
/// `getHomepagedata.ts` isolation, per provider instead of per row).
///
/// [HomeMoviesSection] puts Continue watching, "Movies and shows" and Live TV and Sports on
/// the music home in Everything mode.
library;

import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/shell/app_tabs.dart';
import '../../core/brand/octo_intro.dart';
import '../../core/brand/octo_mark.dart';
import '../../core/design/page_route.dart';
import '../../core/design/press.dart';
import '../../core/design/responsive.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../library/library_store.dart';
import '../../watch/models.dart';
import '../../watch/provider_kinds.dart';
import '../../watch/watch_providers.dart';
import '../home/profile_avatar.dart';
import 'details_page.dart';
import 'provider_health.dart';
import 'see_all_page.dart';
import 'video_player_page.dart';
import 'watch_common.dart';
import 'watch_hero.dart';
import 'watch_history.dart';
import 'watch_home.dart';
import 'watch_page.dart';
import 'watch_taste.dart';
import 'watch_widgets.dart';

final _trendingTitle = RegExp(r'trend|popular|featured|\btop\b|\bhot\b', caseSensitive: false);
final _latestTitle = RegExp(r'latest|recent|\bnew\b|added|updated', caseSensitive: false);

/// A post and the provider it came from.
@immutable
class ProviderPost {
  const ProviderPost(this.provider, this.post);

  final InstalledProvider provider;
  final Post post;

  String get key => '${provider.id}|${post.link}';
}

/// One horizontal row of the movies home.
@immutable
class MoviesShelf {
  const MoviesShelf({
    required this.title,
    required this.posts,
    this.strapline,
    this.provider,
    this.catalog,
    this.ranked = false,
  });

  /// Drawn as a numbered Top 10 row.
  final bool ranked;

  final String title;
  final String? strapline;
  final List<ProviderPost> posts;

  /// The provider whose page the title opens, when there is one.
  final InstalledProvider? provider;

  /// The row a single-provider shelf shows.
  final Catalog? catalog;
}

/// What the movies home shows, built from every provider's [WatchHomeController].
@immutable
class MoviesHomeModel {
  const MoviesHomeModel({
    this.hero = const [],
    this.heroLabels = const [],
    this.trending,
    this.latest,
    this.live,
    this.anime,
    this.providerShelves = const [],
    this.loadingShelves = const [],
    this.genres = const [],
    this.failing = const [],
    this.loading = false,
  });

  final List<ProviderPost> hero;

  /// "Latest on VMovies", one per [hero] post.
  final List<String> heroLabels;
  final MoviesShelf? trending;
  final MoviesShelf? latest;
  final MoviesShelf? live;
  final MoviesShelf? anime;

  /// A row for each general provider, the one its other shelves did not use.
  final List<MoviesShelf> providerShelves;

  /// Providers still loading with nothing to show yet, for bones.
  final List<InstalledProvider> loadingShelves;
  final List<(InstalledProvider, Catalog)> genres;
  final List<InstalledProvider> failing;

  /// Some provider is still loading.
  final bool loading;

  bool get hasPosts => hero.isNotEmpty;
}

/// Mixes [lists] one post from each in turn, without repeats, up to [max].
List<ProviderPost> interleavePosts(List<List<ProviderPost>> lists, {int max = 24}) {
  final out = <ProviderPost>[];
  final seen = <String>{};
  for (var i = 0; out.length < max; i++) {
    var more = false;
    for (final list in lists) {
      if (i >= list.length) continue;
      more = true;
      if (seen.add(list[i].key)) out.add(list[i]);
      if (out.length >= max) break;
    }
    if (!more) break;
  }
  return out;
}

/// The loaded rows of [c] that brought posts, in catalog order.
List<(Catalog, List<Post>)> _loadedRows(WatchHomeController c) => [
      for (final row in c.activeRows)
        if (c.row(row) case Loaded(:final value) when value.isNotEmpty) (row, value),
    ];

List<ProviderPost> _tag(InstalledProvider p, List<Post> posts, [int max = 1 << 20]) =>
    [for (final post in posts.take(max)) ProviderPost(p, post)];

/// Builds the movies home from [providers], reading each one's controller with [controllerOf].
MoviesHomeModel buildMoviesHome(
  List<InstalledProvider> providers,
  WatchHomeController Function(InstalledProvider p) controllerOf,
  ProviderHealth health,
) {
  final trending = <List<ProviderPost>>[];
  final latest = <List<ProviderPost>>[];
  final heroGeneral = <List<ProviderPost>>[];
  final heroAnime = <List<ProviderPost>>[];
  final heroLabelOf = HashMap<String, String>();
  final live = <List<ProviderPost>>[];
  final anime = <List<ProviderPost>>[];
  final providerShelves = <MoviesShelf>[];
  final loadingShelves = <InstalledProvider>[];
  final genres = <(InstalledProvider, Catalog)>[];
  final genreTitles = <String>{};
  final failing = <InstalledProvider>[];
  InstalledProvider? firstLive;
  InstalledProvider? firstAnime;
  var loading = false;

  for (final p in providers) {
    final c = controllerOf(p);
    final rows = _loadedRows(c);
    final kind = providerKindOf(p);
    if (health.isFailing(p)) failing.add(p);
    if (c.isLoading && rows.isEmpty) {
      loading = true;
      if (kind == ProviderKind.general && !health.isFailing(p)) loadingShelves.add(p);
    }
    if (rows.isEmpty) continue;
    switch (kind) {
      case ProviderKind.live:
        // every loaded row, mixed: DurbinLive's first two are its sports events and its TV
        // channels
        firstLive ??= p;
        live.add(interleavePosts([for (final r in rows) _tag(p, r.$2)], max: 12));
      case ProviderKind.anime:
        firstAnime ??= p;
        anime.add(_tag(p, rows.first.$2, 10));
        heroAnime.add(_tag(p, rows.first.$2, 2));
        for (final post in rows.first.$2.take(2)) {
          heroLabelOf['${p.id}|${post.link}'] = '${rows.first.$1.title} on ${p.displayName}';
        }
      case ProviderKind.general:
        final used = <Catalog>{};
        final hot = rows.where((r) => _trendingTitle.hasMatch(r.$1.title)).firstOrNull;
        if (hot != null) {
          used.add(hot.$1);
          trending.add(_tag(p, hot.$2, 8));
        }
        final fresh = rows.where((r) => !used.contains(r.$1) && _latestTitle.hasMatch(r.$1.title)).firstOrNull;
        if (fresh != null) {
          used.add(fresh.$1);
          latest.add(_tag(p, fresh.$2, 8));
        }
        final heroRow = hot ?? fresh ?? rows.first;
        heroGeneral.add(_tag(p, heroRow.$2, 2));
        for (final post in heroRow.$2.take(2)) {
          heroLabelOf['${p.id}|${post.link}'] = '${heroRow.$1.title} on ${p.displayName}';
        }
        final rest = rows.where((r) => !used.contains(r.$1)).firstOrNull;
        if (rest != null) {
          providerShelves.add(MoviesShelf(
            title: p.displayName,
            strapline: rest.$1.title,
            posts: _tag(p, rest.$2),
            provider: p,
            catalog: rest.$1,
          ));
        }
        for (final g in c.genres) {
          if (genres.length < 18 && genreTitles.add(g.title.trim().toLowerCase())) genres.add((p, g));
        }
    }
  }

  // general providers lead the hero, anime follows, live channels only when nothing else has
  // posts (their pictures are channel logos)
  var hero = interleavePosts([...heroGeneral, ...heroAnime], max: 8);
  if (hero.isEmpty) hero = interleavePosts(live, max: 4);
  final withImages = [for (final h in hero) if (isWebUrl(h.post.image)) h];
  if (withImages.length >= 3) hero = withImages;
  final heroLabels = [
    for (final h in hero) heroLabelOf[h.key] ?? (isLiveProvider(h.provider) ? 'Live on ${h.provider.displayName}' : h.provider.displayName),
  ];

  MoviesShelf? mixed(String title, List<List<ProviderPost>> lists, {InstalledProvider? provider, bool ranked = false}) {
    final posts = interleavePosts(lists);
    if (posts.isEmpty) return null;
    final names = {for (final l in lists) if (l.isNotEmpty) l.first.provider.displayName}.toList();
    final strap = names.length <= 2 ? names.join(' and ') : '${names.take(2).join(', ')} and ${names.length - 2} more';
    return MoviesShelf(
      title: title,
      strapline: strap,
      posts: posts,
      provider: provider,
      ranked: ranked && posts.length >= TopTenRow.minPosts,
    );
  }

  return MoviesHomeModel(
    hero: hero,
    heroLabels: heroLabels,
    trending: mixed('Trending', trending, ranked: true),
    latest: mixed('Latest', latest),
    live: mixed('Live TV and Sports', live, provider: firstLive),
    anime: mixed('Anime', anime, provider: firstAnime),
    providerShelves: providerShelves,
    loadingShelves: loadingShelves.take(3).toList(),
    genres: genres,
    failing: failing,
    loading: loading,
  );
}

/// Opens [item]'s details page on the current tab.
void openProviderPost(BuildContext context, ProviderPost item) => pushPage(
      context,
      DetailsPage(provider: item.provider, link: item.post.link, title: item.post.title, image: item.post.image),
    );

/// Shows the Watch tab: the shell's Watch branch when there is one, else a pushed Watch page.
void openWatchTab(BuildContext context) {
  final shell = StatefulNavigationShell.maybeOf(context);
  if (shell != null) {
    shell.goBranch(OctoBranch.watch);
    return;
  }
  pushPage(context, const WatchPage());
}

/// The installed provider [entry] came from, or null when it is no longer installed.
InstalledProvider? _providerOf(List<InstalledProvider> providers, String author, String value) {
  for (final p in providers) {
    if (p.author == author && p.value == value) return p;
  }
  return null;
}

class MoviesHome extends ConsumerStatefulWidget {
  const MoviesHome({super.key, required this.providers, required this.scroll, required this.onOpenManager});

  final List<InstalledProvider> providers;
  final ScrollController scroll;
  final VoidCallback onOpenManager;

  /// The logo's slot in the header, as `OctoIntro.targetKey` is on the music home.
  static const logoKey = ValueKey('movies-home-logo');

  @override
  ConsumerState<MoviesHome> createState() => _MoviesHomeState();
}

class _MoviesHomeState extends ConsumerState<MoviesHome> {
  Future<void> _refresh(List<WatchHomeController> controllers) async {
    ref.invalidate(continueWatchingProvider);
    await Future.wait([for (final c in controllers) c.load(refresh: true)]);
  }

  void _refreshStale(List<WatchHomeController> controllers) {
    final stale = [for (final c in controllers) if (c.catalog is Loaded && c.isStale && !c.isLoading) c];
    if (stale.isEmpty) return;
    // a home older than 5 minutes refreshes when it is shown again
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in stale) {
        if (c.isStale && !c.isLoading) c.load(refresh: true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // the providers watched most lead the hero, the mixed rows and the provider rows
    final taste = ref.watch(watchTasteProvider);
    final providers = taste.orderProviders(widget.providers, DateTime.now());
    final controllers = {for (final p in providers) p.id: ref.watch(watchHomeProvider(p))};
    final health = ref.watch(providerHealthProvider);
    final cont = ref.watch(continueWatchingProvider).value ?? const <ContinueItem>[];
    final watchlist = ref.watch(libraryProvider.select((s) => s.watchlist));
    final padding = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final heroHeight = WatchHero.heightFor(size);
    return Stack(
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([...controllers.values, health]),
          builder: (context, _) {
            _refreshStale(controllers.values.toList());
            final model = buildMoviesHome(providers, (p) => controllers[p.id]!, health);
            final sections = _sections(context, model, cont, watchlist, health, taste);
            return RefreshIndicator(
              onRefresh: () => _refresh(controllers.values.toList()),
              edgeOffset: padding.top + 56,
              color: Colors.white,
              backgroundColor: OctoColors.field,
              child: CustomScrollView(
                controller: widget.scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(child: _hero(context, model)),
                  const SliverToBoxAdapter(
                    child: InstallProgressCard(padding: EdgeInsets.fromLTRB(20, 14, 20, 6)),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 14)),
                  SliverList.builder(
                    itemCount: sections.length,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.only(bottom: OctoSizes.homeSectionGap),
                      child: sections[i](context),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SizedBox(height: padding.bottom + OctoSizes.navTotal + OctoSizes.miniPillHeight + 24),
                  ),
                ],
              ),
            );
          },
        ),
        // a dark band behind the header that deepens as the page scrolls, so hero text and
        // rows never show through the logo, the island and the avatar
        HeaderScrim(controller: widget.scroll, fadeDistance: heroHeight * 0.4),
        Positioned(
          left: 24,
          right: 20,
          top: padding.top + 12,
          child: Row(
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: OctoIntro.done,
                builder: (context, done, _) => SizedBox(
                  key: MoviesHome.logoKey,
                  width: 34 * 951 / 809,
                  height: 34,
                  child: done ? const OctoMark(size: 34) : null,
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

  Widget _hero(BuildContext context, MoviesHomeModel model) {
    if (model.hero.isNotEmpty) {
      final byPost = LinkedHashMap<Post, InstalledProvider>.identity();
      for (final h in model.hero) {
        byPost[h.post] = h.provider;
      }
      return WatchHero(
        key: ValueKey('movies-hero-${model.hero.map((h) => h.key).join(',')}'),
        posts: [for (final h in model.hero) h.post],
        labels: model.heroLabels,
        label: '',
        scroll: widget.scroll,
        onOpen: (post) {
          final p = byPost[post];
          if (p != null) openProviderPost(context, ProviderPost(p, post));
        },
        isSaved: (post) {
          final p = byPost[post];
          return p != null && ref.read(libraryProvider).inWatchlist('${p.author}|${p.value}|${post.link}');
        },
        onToggleSaved: (post) {
          final p = byPost[post];
          if (p == null) return;
          ref.read(libraryProvider.notifier).toggleWatchlist(WatchlistEntry(
                author: p.author,
                provider: p.value,
                link: post.link,
                title: post.title,
                image: post.image,
                at: DateTime.now(),
              ));
        },
      );
    }
    final height = WatchHero.heightFor(MediaQuery.sizeOf(context));
    if (model.loading) return _HeroBones(height: height);
    return _QuietHero(height: height, failing: model.failing.isNotEmpty);
  }

  List<WidgetBuilder> _sections(
    BuildContext context,
    MoviesHomeModel model,
    List<ContinueItem> cont,
    List<WatchlistEntry> watchlist,
    ProviderHealth health,
    WatchTaste taste,
  ) {
    final providers = widget.providers;
    final out = <WidgetBuilder>[];
    final resumable = [
      for (final item in cont)
        if (_providerOf(providers, item.entry.author, item.entry.provider) case final p?) (p, item),
    ];
    if (resumable.isNotEmpty) {
      out.add((context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const WatchSectionHeader('Continue watching'),
              ContinueWatchingRow(items: resumable, onPlayed: () => ref.invalidate(continueWatchingProvider)),
            ],
          ));
    }
    Widget providersRow(BuildContext context) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WatchSectionHeader(
              'Your providers',
              trailing: WatchIconButton(
                icon: Icons.extension_rounded,
                label: 'Providers',
                size: 36,
                color: OctoColors.fieldButton,
                onTap: widget.onOpenManager,
              ),
            ),
            OctoChips(
              labels: [for (final p in providers) p.displayName],
              selected: -1,
              flagged: health.flaggedIn(providers),
              onSelected: (i) => ProviderHomePage.open(context, providers[i]),
            ),
          ],
        );
    void shelf(MoviesShelf? s) {
      if (s == null) return;
      out.add((context) => ShelfView(
            shelf: s,
            onTitle: s.provider == null ? null : () => ProviderHomePage.open(context, s.provider!),
          ));
    }

    // like a streaming app, the page leads with things to watch; the providers follow
    shelf(model.trending);
    // rows picked for this user: the genres they open and play most
    final seen = {for (final item in cont) item.entry.infoLink ?? item.entry.link};
    for (final pick in taste.picks(model.genres, DateTime.now())) {
      out.add((context) => _TasteShelf(pick: pick, hide: seen));
    }
    shelf(model.latest);
    out.add(providersRow);
    shelf(model.live);
    model.providerShelves.forEach(shelf);
    for (final p in model.loadingShelves) {
      out.add((context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              WatchSectionHeader(p.displayName, strapline: 'Loading'),
              const PosterBonesRow(),
            ],
          ));
    }
    shelf(model.anime);
    if (model.genres.isNotEmpty) {
      final genres = model.genres;
      out.add((context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const WatchSectionHeader('Genres'),
              SizedBox(
                height: 48,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: OctoSizes.homeContentInset - 12),
                  itemCount: genres.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => Center(
                    child: WatchPillButton(
                      label: genres[i].$2.title,
                      dark: true,
                      onTap: () => pushPage(context, SeeAllPage(provider: genres[i].$1, catalog: genres[i].$2)),
                    ),
                  ),
                ),
              ),
            ],
          ));
    }
    final saved = [
      for (final w in watchlist)
        if (_providerOf(providers, w.author, w.provider) case final p?) ProviderPost(p, Post(title: w.title, link: w.link, image: w.image)),
    ];
    if (saved.isNotEmpty) {
      out.add((context) => ShelfView(shelf: MoviesShelf(title: 'Your watchlist', posts: saved)));
    }
    if (model.failing.isNotEmpty) {
      out.add((context) => _NotWorking(providers: model.failing, health: health));
    }
    return out;
  }
}

/// "Because you watch Action": the first page of a liked genre from the provider that lists
/// it, without what is already being watched. Shows bones while it loads and nothing at all
/// when it fails or comes back empty: a suggestion that cannot load is not worth an error.
class _TasteShelf extends ConsumerWidget {
  const _TasteShelf({required this.pick, required this.hide});

  final TastePick pick;

  /// Links already in Continue watching.
  final Set<String> hide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final posts = ref.watch(tastePostsProvider(pick));
    final header = WatchSectionHeader(
      'Because you watch ${pick.genre}',
      strapline: pick.provider.displayName,
      onTap: () => pushPage(context, SeeAllPage(provider: pick.provider, catalog: pick.catalog)),
    );
    return posts.when(
      loading: () => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [header, const PosterBonesRow()],
      ),
      error: (_, _) => const SizedBox.shrink(),
      data: (list) {
        final items = [
          for (final p in list)
            if (!hide.contains(p.link)) ProviderPost(pick.provider, p),
        ];
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            ProviderPosterRow(items: items, onOpen: (item) => openProviderPost(context, item)),
          ],
        );
      },
    );
  }
}

/// A shelf: its header (the title opens [onTitle]) and its posters, each opening its details.
class ShelfView extends StatelessWidget {
  const ShelfView({super.key, required this.shelf, this.onTitle});

  final MoviesShelf shelf;
  final VoidCallback? onTitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WatchSectionHeader(shelf.title, strapline: shelf.strapline, onTap: onTitle),
        if (shelf.ranked)
          TopTenRow(items: shelf.posts, onOpen: (item) => openProviderPost(context, item))
        else
          ProviderPosterRow(items: shelf.posts, onOpen: (item) => openProviderPost(context, item)),
      ],
    );
  }
}

/// [PosterRow] for posts of several providers.
class ProviderPosterRow extends StatelessWidget {
  const ProviderPosterRow({super.key, required this.items, required this.onOpen});

  final List<ProviderPost> items;
  final ValueChanged<ProviderPost> onOpen;

  @override
  Widget build(BuildContext context) {
    final size = posterSize(items.isEmpty ? null : items.first.post.aspectRatio, scale: posterScaleOf(context));
    return SizedBox(
      height: size.imageHeight + 8 + posterTitleHeight(context),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: OctoSizes.homeContentInset - 12),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) => PosterCard(
          post: items[i].post,
          width: size.width,
          imageHeight: size.imageHeight,
          onTap: () => onOpen(items[i]),
        ),
      ),
    );
  }
}

/// The first ten posts with their rank drawn large behind each poster's left edge, the way
/// streaming apps show what is most watched.
class TopTenRow extends StatelessWidget {
  const TopTenRow({super.key, required this.items, required this.onOpen});

  final List<ProviderPost> items;
  final ValueChanged<ProviderPost> onOpen;

  /// A shorter list is drawn as a plain row.
  static const minPosts = 5;
  static const count = 10;

  @override
  Widget build(BuildContext context) {
    final size = posterSize(null, scale: posterScaleOf(context));
    final shown = items.take(count).toList();
    final digit = size.imageHeight * 0.52;
    return SizedBox(
      height: size.imageHeight + 8 + posterTitleHeight(context),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: OctoSizes.homeContentInset - 12),
        itemCount: shown.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          // two digits need more room than one
          final lead = digit * (i >= 9 ? 0.86 : 0.46);
          return SizedBox(
            width: lead + size.width,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  height: size.imageHeight,
                  width: lead + size.width * 0.3,
                  child: ExcludeSemantics(
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: Text(
                        '${i + 1}',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: digit,
                          height: 0.86,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -digit * 0.08,
                          foreground: Paint()
                            ..style = PaintingStyle.stroke
                            ..strokeWidth = 2.5
                            ..color = const Color(0x8CFFFFFF),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: lead,
                  top: 0,
                  child: PosterCard(
                    post: shown[i].post,
                    width: size.width,
                    imageHeight: size.imageHeight,
                    onTap: () => onOpen(shown[i]),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Continue watching cards: the poster, a progress bar and the episode. A tap plays the item
/// again from where it stopped.
class ContinueWatchingRow extends StatelessWidget {
  const ContinueWatchingRow({super.key, required this.items, this.onPlayed});

  final List<(InstalledProvider, ContinueItem)> items;

  /// Runs after the player closes, to read the new positions.
  final VoidCallback? onPlayed;

  @override
  Widget build(BuildContext context) {
    final size = posterSize(null, scale: posterScaleOf(context));
    final textHeight = posterTitleHeight(context);
    return SizedBox(
      height: size.imageHeight + 8 + 3 + textHeight + MediaQuery.textScalerOf(context).scale(16) + 4,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: OctoSizes.homeContentInset - 12),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final (provider, item) = items[i];
          final entry = item.entry;
          final sub = entry.subtitle?.trim();
          return PressBounce(
            pressedScale: 0.95,
            semanticLabel: 'Continue ${entry.title}',
            onTap: () async {
              await VideoPlayerPage.open(
                context,
                provider: provider,
                link: entry.link,
                type: entry.type,
                title: entry.title,
                subtitle: entry.subtitle,
                image: entry.image,
                infoLink: entry.infoLink,
              );
              onPlayed?.call();
            },
            child: SizedBox(
              width: size.width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: size.width,
                    height: size.imageHeight,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(posterRadius),
                      child: WatchImage(url: entry.image, cacheWidth: size.width),
                    ),
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: SizedBox(
                      height: 3,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const ColoredBox(color: Color(0x3DFFFFFF)),
                          FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: item.fraction.clamp(0.02, 1.0),
                            child: const ColoredBox(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: octoText(13, 17, color: Colors.white)),
                  Text(
                    sub == null || sub.isEmpty ? provider.displayName : sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: octoText(12, 16, color: const Color(0x99FFFFFF)),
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

/// The providers that failed this session, each with what went wrong in a few words. A tap
/// opens the provider's page, where its card offers Retry, another provider and a new site
/// address.
class _NotWorking extends StatelessWidget {
  const _NotWorking({required this.providers, required this.health});

  final List<InstalledProvider> providers;
  final ProviderHealth health;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const WatchSectionHeader('Not working right now'),
        ContentWidth(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: OctoCard(
              radius: 24,
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  for (final p in providers)
                    PressBounce(
                      pressedScale: 0.97,
                      semanticLabel: '${p.displayName}, not working',
                      onTap: () => ProviderHomePage.open(context, p),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
                        child: Row(
                          children: [
                            ProviderIcon(url: p.icon, name: p.displayName, size: 36),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    p.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: octoText(15, 20, weight: FontWeight.w700, color: Colors.white),
                                  ),
                                  Text(
                                    describeProviderFailure(p.displayName, health.errorOf(p)).reason,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: octoText(13, 18, color: const Color(0x99FFFFFF)),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded, size: 22, color: Color(0x8CFFFFFF)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The hero while the first rows load: Mochy's label, title and pill bones over a faint glow.
class _HeroBones extends StatelessWidget {
  const _HeroBones({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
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
            padding: EdgeInsets.only(left: OctoSizes.homeContentInset, bottom: 40),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Bone(width: 110, height: 14, radius: 7),
                SizedBox(height: 10),
                Bone(width: 220, height: 26, radius: 10),
                SizedBox(height: 16),
                Bone(width: 96, height: 33, radius: 17),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Nothing to put forward: every provider finished with nothing, or failed. A quiet card,
/// never a hole.
class _QuietHero extends StatelessWidget {
  const _QuietHero({required this.height, required this.failing});

  final double height;
  final bool failing;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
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
            padding: const EdgeInsets.fromLTRB(OctoSizes.homeContentInset, 0, OctoSizes.homeContentInset, 40),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: WatchHero.textMaxWidth),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Watch', style: octoText(15, 20, color: const Color(0xB3FFFFFF))),
                  const SizedBox(height: 4),
                  Text(
                    failing ? "Your providers aren't answering right now" : 'Your providers have nothing to show yet',
                    style: octoText(26, 32, weight: FontWeight.w700, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The music home's movie shelves (Everything mode)

/// Which movie shelf [HomeMoviesSection] shows.
enum HomeMoviesKind { continueWatching, moviesAndShows, live }

/// A movie shelf on the music home in Everything mode: Continue watching, "Movies and shows"
/// (the movies home's rows mixed) or Live TV and Sports. It draws nothing, not even its gap,
/// when there is nothing to show; its title opens the Watch tab.
class HomeMoviesSection extends ConsumerWidget {
  const HomeMoviesSection({super.key, required this.kind, this.gap = OctoSizes.homeSectionGap});

  final HomeMoviesKind kind;

  /// The space under the shelf.
  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final providers = ref.watch(installedProvidersProvider).value ?? const <InstalledProvider>[];
    if (providers.isEmpty) return const SizedBox.shrink();
    if (kind == HomeMoviesKind.continueWatching) {
      final cont = ref.watch(continueWatchingProvider).value ?? const <ContinueItem>[];
      final items = [
        for (final item in cont)
          if (_providerOf(providers, item.entry.author, item.entry.provider) case final p?) (p, item),
      ];
      if (items.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: EdgeInsets.only(bottom: gap),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WatchSectionHeader('Continue watching', onTap: () => openWatchTab(context)),
            ContinueWatchingRow(items: items, onPlayed: () => ref.invalidate(continueWatchingProvider)),
          ],
        ),
      );
    }
    final live = kind == HomeMoviesKind.live;
    final shown = [for (final p in providers) if (isLiveProvider(p) == live) p];
    if (shown.isEmpty) return const SizedBox.shrink();
    final controllers = {for (final p in shown) p.id: ref.watch(watchHomeProvider(p))};
    final health = ref.watch(providerHealthProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([...controllers.values, health]),
      builder: (context, _) {
        final model = buildMoviesHome(shown, (p) => controllers[p.id]!, health);
        final MoviesShelf? shelf;
        if (live) {
          shelf = model.live;
        } else {
          final lists = [
            for (final s in [model.trending, model.latest, ...model.providerShelves, model.anime]) ?s?.posts,
          ];
          final posts = interleavePosts(lists, max: 20);
          shelf = posts.isEmpty ? null : MoviesShelf(title: 'Movies and shows', strapline: 'From your providers', posts: posts);
        }
        final title = live ? 'Live TV and Sports' : 'Movies and shows';
        if (shelf == null) {
          if (!model.loading) return const SizedBox.shrink();
          return Padding(
            padding: EdgeInsets.only(bottom: gap),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WatchSectionHeader(title, onTap: () => openWatchTab(context)),
                const PosterBonesRow(),
              ],
            ),
          );
        }
        return Padding(
          padding: EdgeInsets.only(bottom: gap),
          child: ShelfView(shelf: shelf, onTitle: () => openWatchTab(context)),
        );
      },
    );
  }
}
