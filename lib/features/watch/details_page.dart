import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/design/artwork_color.dart';
import '../../core/design/chrome_glass.dart';
import '../../core/design/press.dart';
import '../../core/design/responsive.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../library/library_store.dart';
import '../../playback/video_progress_store.dart';
import '../../watch/models.dart';
import '../../watch/provider_kinds.dart';
import '../../watch/stream_rules.dart';
import '../../watch/watch_errors.dart';
import '../../watch/watch_providers.dart';
import '../../watch/watch_retry.dart';
import 'video_player_page.dart';
import 'watch_common.dart';
import 'watch_taste.dart';
import 'watch_widgets.dart';

/// Watched at or past this share of the duration (Requirement 23.4); the same share at which
/// playback starts over instead of resuming ([maxResumeFraction]).
const double watchedFraction = maxResumeFraction;

/// Entries kept for [ttl] and at most [capacity] of them, oldest dropped first.
class _TtlCache<T> {
  _TtlCache(this.ttl, {this.capacity = 40});

  final Duration ttl;
  final int capacity;
  final _entries = <String, (DateTime, T)>{};

  T? get(String key) {
    final hit = _entries[key];
    if (hit == null) return null;
    if (DateTime.now().difference(hit.$1) >= ttl) {
      _entries.remove(key);
      return null;
    }
    return hit.$2;
  }

  void put(String key, T value) {
    _entries.remove(key);
    _entries[key] = (DateTime.now(), value);
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }
}

/// Details for 5 minutes (Requirement 23.6); episodes for the app session.
final _infoCache = _TtlCache<Info>(const Duration(minutes: 5));
final _episodeCache = _TtlCache<List<EpisodeLink>>(const Duration(hours: 12), capacity: 60);

/// Something the player can open: a movie's direct link or an episode.
class _Playable {
  const _Playable({required this.title, required this.link, required this.type, this.image, this.description});

  final String title;
  final String link;
  final String type;
  final String? image;
  final String? description;
}

/// A movie or show from a provider (Requirement 23): backdrop, poster, title or logo, year,
/// rating, tags, synopsis, cast, Play and Watchlist; link groups for movies, seasons and
/// episodes for series. The page's accent washes the chrome glass while it is open.
class DetailsPage extends ConsumerStatefulWidget {
  const DetailsPage({super.key, required this.provider, required this.link, this.title = '', this.image = ''});

  final InstalledProvider provider;

  /// The post's link, passed to `getMeta`.
  final String link;

  /// The post's title and image, shown until the details arrive.
  final String title;
  final String image;

  @override
  ConsumerState<DetailsPage> createState() => _DetailsPageState();
}

class _DetailsPageState extends ConsumerState<DetailsPage> {
  final _cancel = WatchCancel();
  Load<Info> _info = const Loading();
  int _group = 0;
  final _episodes = <int, Load<List<EpisodeLink>>>{};
  VideoProgressStore? _progress;
  Color? _accentBefore;
  bool _accentApplied = false;
  Color? _accent;
  bool _synopsisOpen = false;

  /// Qualities the user hides (vega-app's Excluded Qualities).
  Set<String> _excluded = const {};

  /// The details' link groups without the hidden qualities; group indexes refer to this list.
  List<LinkGroup> _links = const [];

  String get _key => '${widget.provider.id}|${widget.link}';

  @override
  void initState() {
    super.initState();
    _accentBefore = GlassSettings.accent.value;
    _init();
    VideoProgressStore.open().then((store) {
      if (mounted) setState(() => _progress = store);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _cancel.cancel();
    if (_accentApplied) {
      final before = _accentBefore;
      // not during the tree teardown: the nav pill listens to the accent
      scheduleMicrotask(() => GlassSettings.accent.value = before);
    }
    super.dispose();
  }

  /// Reads the hidden qualities, then shows the cached details or fetches them.
  Future<void> _init() async {
    try {
      _excluded = WatchPrefs.readExcludedQualities(await SharedPreferences.getInstance());
    } on Object {
      // without preferences nothing is hidden
    }
    if (!mounted) return;
    final cached = _infoCache.get(_key);
    if (cached == null) {
      _fetch();
      return;
    }
    setState(() => _info = Loaded(cached));
    _afterInfo(cached);
  }

  /// `getMeta` with one more try after 1 s, as vega-app's `useContentInfo`.
  Future<void> _fetch() async {
    try {
      final repo = ref.read(watchRepositoryProvider);
      final info = await withWatchRetry(
        WatchRetryPolicy.meta,
        (_) => repo.meta(widget.provider, widget.link, cancel: _cancel),
        cancel: _cancel,
      );
      _infoCache.put(_key, info);
      if (!mounted) return;
      setState(() => _info = Loaded(info));
      ref.read(watchTasteProvider.notifier).record(widget.provider, info.tags, WatchTaste.opened);
      _afterInfo(info);
    } on Object catch (e) {
      if (!mounted || isCancelledError(e)) return;
      setState(() => _info = Failed(e));
    }
  }

  void _retry() {
    setState(() => _info = const Loading());
    _fetch();
  }

  void _afterInfo(Info info) {
    _links = linkGroupsWithoutExcluded(info.linkList, _excluded);
    _group = 0;
    _ensureEpisodes(info, 0);
    final url = [info.image, info.poster, widget.image].firstWhere(isWebUrl, orElse: () => null);
    if (url == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      artworkColors(url).then((colors) {
        if (!mounted) return;
        _accentApplied = true;
        GlassSettings.accent.value = colors.accent;
        setState(() => _accent = colors.accent);
      });
    });
  }

  /// Starts `getEpisodes` for group [i] the first time it is needed (Requirement 23.3).
  void _ensureEpisodes(Info info, int i) {
    if (i < 0 || i >= _links.length) return;
    final group = _links[i];
    final url = group.episodesLink?.trim();
    if (group.directLinks.isNotEmpty || url == null || url.isEmpty) return;
    final current = _episodes[i];
    if (current is Loading || current is Loaded) return;
    final cacheKey = '${widget.provider.id}|$url';
    final cached = _episodeCache.get(cacheKey);
    if (cached != null) {
      _episodes[i] = Loaded(cached);
      return;
    }
    _episodes[i] = const Loading();
    _fetchEpisodes(i, url, cacheKey);
  }

  /// `getEpisodes` with two more tries after 1 s and 2 s, as vega-app's `useEpisodes`.
  Future<void> _fetchEpisodes(int i, String url, String cacheKey) async {
    try {
      final repo = ref.read(watchRepositoryProvider);
      final list = await withWatchRetry(
        WatchRetryPolicy.episodes,
        (_) => repo.episodes(widget.provider, url, cancel: _cancel),
        cancel: _cancel,
      );
      _episodeCache.put(cacheKey, list);
      if (!mounted) return;
      setState(() => _episodes[i] = Loaded(list));
    } on Object catch (e) {
      if (!mounted || isCancelledError(e)) return;
      setState(() => _episodes[i] = Failed(e));
    }
  }

  void _selectGroup(Info info, int i) {
    setState(() {
      _group = i;
      _ensureEpisodes(info, i);
    });
  }

  void _retryEpisodes(Info info, int i) {
    setState(() {
      _episodes.remove(i);
      _ensureEpisodes(info, i);
    });
  }

  Load<List<_Playable>> _itemsOf(Info info, int i) {
    final group = _links[i];
    if (group.directLinks.isNotEmpty) {
      return Loaded([
        for (final d in group.directLinks)
          if (d.link.isNotEmpty)
            _Playable(title: d.title, link: d.link, type: d.type ?? info.type, image: d.image, description: d.description),
      ]);
    }
    final url = group.episodesLink;
    if (url == null || url.trim().isEmpty) return const Loaded([]);
    return switch (_episodes[i]) {
      Loaded(:final value) => Loaded([
          for (final e in value)
            if (e.link.isNotEmpty)
              _Playable(title: e.title, link: e.link, type: info.type, image: e.image, description: e.description),
        ]),
      Failed(:final error) => Failed(error),
      _ => const Loading(),
    };
  }

  double _fraction(String link) => _progress?.read(link)?.fraction ?? 0;

  /// What Play opens: a movie's first link; for a series, the selected season's episode in
  /// progress, else its first unwatched one, else its first.
  _Playable? _playTarget(Info info) {
    if (_links.isEmpty) return null;
    if (isSeriesInfo(info)) {
      final items = _itemsOf(info, _group.clamp(0, _links.length - 1));
      if (items is! Loaded<List<_Playable>> || items.value.isEmpty) return null;
      for (final item in items.value) {
        final f = _fraction(item.link);
        if (f > 0 && f < watchedFraction) return item;
      }
      for (final item in items.value) {
        if (_fraction(item.link) < watchedFraction) return item;
      }
      return items.value.first;
    }
    for (var i = 0; i < _links.length; i++) {
      final items = _itemsOf(info, i);
      if (items is Loaded<List<_Playable>> && items.value.isNotEmpty) return items.value.first;
    }
    return null;
  }

  Future<void> _play(Info info, _Playable item, {String? subtitle}) async {
    final poster = [info.poster, info.image, widget.image].firstWhere(isWebUrl, orElse: () => null);
    ref.read(watchTasteProvider.notifier).record(widget.provider, info.tags, WatchTaste.played);
    await VideoPlayerPage.open(
      context,
      provider: widget.provider,
      link: item.link,
      type: item.type,
      title: info.title,
      subtitle: subtitle ?? item.title,
      image: poster ?? '',
      infoLink: widget.link,
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final state = _info;
    final info = state is Loaded<Info> ? state.value : null;
    final headerHeight = detailsHeaderHeight(size);
    return Material(
      color: OctoColors.background,
      child: Stack(
        children: [
          CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: _Header(
                  height: headerHeight,
                  backdrop: (info != null && isWebUrl(info.image)) ? info.image : widget.image,
                  poster: info?.poster ?? (info != null && isWebUrl(info.image) ? info.image : widget.image),
                  title: (info?.title.isNotEmpty ?? false) ? info!.title : widget.title,
                  logo: info?.logo,
                  meta: info == null ? const [] : _metaParts(info),
                  rating: info?.rating,
                  accent: _accent,
                ),
              ),
              // the details read at a comfortable width, centred on wide screens
              SliverContentWidth(
                sliver: SliverMainAxisGroup(
                  slivers: switch (state) {
                    Loading() => [const SliverToBoxAdapter(child: _LoadingBody())],
                    Failed(:final title, :final message) => [
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "Couldn't load the details",
                                  style: octoText(17, 22, weight: FontWeight.w700, color: Colors.white),
                                ),
                                const SizedBox(height: 12),
                                WatchErrorRow(title: title, message: message, onRetry: _retry, inset: 0),
                              ],
                            ),
                          ),
                        ),
                      ],
                    Loaded(:final value) => _body(value),
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(height: padding.bottom + OctoSizes.navTotal + OctoSizes.miniPillHeight + 24),
              ),
            ],
          ),
          Positioned(
            left: 8,
            top: padding.top + 2,
            child: WatchIconButton(
              icon: Icons.chevron_left_rounded,
              label: 'Back',
              size: 36,
              color: const Color(0x4D000000),
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    );
  }

  List<String> _metaParts(Info info) {
    final type = info.type.trim().toLowerCase();
    return [
      if (type == 'movie') 'Movie' else if (isSeriesInfo(info)) 'Series',
      ?yearOf(info),
    ];
  }

  List<Widget> _body(Info info) {
    final target = _playTarget(info);
    final series = isSeriesInfo(info);
    final resume = target != null && _progress?.resumePositionFor(target.link) != null;
    final key = '${widget.provider.author}|${widget.provider.value}|${widget.link}';
    final saved = ref.watch(libraryProvider.select((s) => s.inWatchlist(key)));
    final synopsis = info.synopsis.trim();
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: WatchPillButton(
                      label: isLiveProvider(widget.provider) ? 'Watch live' : (resume ? 'Resume' : 'Play'),
                      icon: Icons.play_arrow_rounded,
                      height: 44,
                      filled: true,
                      onTap: target == null ? null : () => _play(info, target),
                    ),
                  ),
                  const SizedBox(width: 6),
                  WatchIconButton(
                    icon: saved ? Icons.bookmark_added_rounded : Icons.bookmark_add_outlined,
                    label: saved ? 'Remove from watchlist' : 'Add to watchlist',
                    size: 44,
                    color: OctoColors.fieldButton,
                    onTap: () => ref.read(libraryProvider.notifier).toggleWatchlist(
                          WatchlistEntry(
                            author: widget.provider.author,
                            provider: widget.provider.value,
                            link: widget.link,
                            title: info.title.isEmpty ? widget.title : info.title,
                            image: info.poster ?? (info.image.isEmpty ? widget.image : info.image),
                            at: DateTime.now(),
                          ),
                        ),
                  ),
                ],
              ),
              if (synopsis.isNotEmpty) ...[
                const SizedBox(height: 18),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _synopsisOpen = !_synopsisOpen),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        synopsis,
                        maxLines: _synopsisOpen ? null : 3,
                        overflow: _synopsisOpen ? TextOverflow.visible : TextOverflow.ellipsis,
                        style: octoText(14, 20, color: const Color(0xCCFFFFFF)),
                      ),
                      if (synopsis.length > 140)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            _synopsisOpen ? 'less' : 'more',
                            style: octoText(13, 18, weight: FontWeight.w700, color: Colors.white),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              if (info.tags.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [for (final tag in info.tags.take(12)) _Tag(tag)],
                ),
              ],
              if (info.cast.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text('Cast', style: octoText(13, 18, color: const Color(0x8CFFFFFF))),
                const SizedBox(height: 2),
                Text(
                  info.cast.take(12).join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: octoText(14, 20, color: const Color(0xCCFFFFFF)),
                ),
              ],
              const SizedBox(height: 26),
              Text(
                series ? 'Seasons' : 'Watch',
                style: octoText(19, 24, color: const Color(0xB0FFFFFF)),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
      if (_links.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text('The provider listed nothing to play', style: octoText(14, 20, color: const Color(0x99FFFFFF))),
          ),
        )
      else if (series)
        ..._seasonSlivers(info)
      else
        SliverList.builder(
          itemCount: _links.length,
          itemBuilder: (context, i) => _MovieGroupTile(
            group: _links[i],
            items: _itemsOf(info, i),
            fraction: _fraction,
            onLoad: () => setState(() => _ensureEpisodes(info, i)),
            onRetry: () => _retryEpisodes(info, i),
            onPlay: (item) => _play(info, item, subtitle: _groupLabel(_links[i])),
          ),
        ),
    ];
  }

  List<Widget> _seasonSlivers(Info info) {
    final group = _group.clamp(0, _links.length - 1);
    final items = _itemsOf(info, group);
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: OctoChips(
            labels: [for (final g in _links) _groupLabel(g)],
            selected: group,
            onSelected: (i) => _selectGroup(info, i),
          ),
        ),
      ),
      switch (items) {
        Loading() => const SliverToBoxAdapter(child: _EpisodeBones()),
        Failed(:final title, :final message) => SliverToBoxAdapter(
            child: WatchErrorRow(title: title, message: message, onRetry: () => _retryEpisodes(info, group), inset: 20),
          ),
        Loaded(:final value) when value.isEmpty => SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Text('No episodes yet', style: octoText(14, 20, color: const Color(0x99FFFFFF))),
            ),
          ),
        Loaded(:final value) => SliverList.builder(
            itemCount: value.length,
            itemBuilder: (context, i) => _EpisodeRow(
              item: value[i],
              number: i + 1,
              fraction: _fraction(value[i].link),
              onTap: () => _play(info, value[i]),
            ),
          ),
      },
    ];
  }
}

/// The details header: 0.62 of the screen (380 to 640) in portrait; landscape screens cap it at
/// half the height (at least 260, room for the poster under the back button) so the play button
/// and the text show without scrolling.
double detailsHeaderHeight(Size size) {
  final portrait = (size.height * 0.62).clamp(380.0, 640.0);
  if (size.width <= size.height) return portrait;
  return math.min(portrait, OctoLayout.heroHeight(size, fraction: 0.62, minLandscape: 260));
}

String _groupLabel(LinkGroup g) {
  final title = g.title.trim();
  final quality = g.quality?.trim() ?? '';
  if (quality.isEmpty || title.toLowerCase().contains(quality.toLowerCase())) {
    return title.isEmpty ? (quality.isEmpty ? 'Links' : quality) : title;
  }
  return title.isEmpty ? quality : '$title $quality';
}

class _Header extends StatelessWidget {
  const _Header({
    required this.height,
    required this.backdrop,
    required this.poster,
    required this.title,
    required this.logo,
    required this.meta,
    required this.rating,
    required this.accent,
  });

  final double height;
  final String backdrop;
  final String poster;
  final String title;
  final String? logo;
  final List<String> meta;
  final String? rating;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    // the poster and title line up with the centred body on wide screens
    final side = 20 + OctoLayout.centerInset(width);
    final tint = accent == null ? const Color(0xE6000000) : Color.lerp(Colors.black, accent, 0.22)!.withValues(alpha: 0.95);
    final titleText = Align(
      alignment: Alignment.bottomLeft,
      child: Text(
        title,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: octoText(26, 30, weight: FontWeight.w700, color: Colors.white),
      ),
    );
    final hasLogo = isWebUrl(logo);
    final ratingText = rating?.trim();
    return RepaintBoundary(
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            WatchImage(url: backdrop, cacheWidth: width, alignment: Alignment.topCenter),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, 0.25, 0.6, 0.86, 1],
                  colors: [const Color(0x66000000), const Color(0x14000000), const Color(0x8C000000), tint, Colors.black],
                ),
              ),
            ),
            Positioned(
              left: side,
              right: side,
              bottom: 0,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(posterRadius),
                    child: SizedBox(width: 104, height: 156, child: WatchImage(url: poster, cacheWidth: 104)),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasLogo)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260, maxHeight: 90),
                            child: SizedBox(
                              height: 90,
                              child: WatchImage(
                                url: logo,
                                cacheWidth: 260,
                                fit: BoxFit.contain,
                                alignment: Alignment.bottomLeft,
                                fadeIn: const Duration(milliseconds: 350),
                                placeholder: titleText,
                              ),
                            ),
                          )
                        else
                          titleText,
                        if (meta.isNotEmpty || (ratingText != null && ratingText.isNotEmpty)) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 10,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              for (final part in meta)
                                Text(part, style: octoText(13, 18, color: const Color(0xB3FFFFFF))),
                              if (ratingText != null && ratingText.isNotEmpty)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.star_rounded, size: 15, color: Color(0xFFFFC94D)),
                                    const SizedBox(width: 3),
                                    Text(ratingText, style: octoText(13, 18, color: const Color(0xB3FFFFFF))),
                                  ],
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: OctoColors.field, borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: octoText(12, 16, color: const Color(0xCCFFFFFF))),
    );
  }
}

class _LoadingBody extends StatelessWidget {
  const _LoadingBody();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [Bone(width: 120, height: 44, radius: 22), SizedBox(width: 12), Bone(width: 44, height: 44, radius: 22)]),
          SizedBox(height: 22),
          Bone(height: 12, radius: 6),
          SizedBox(height: 10),
          Bone(height: 12, radius: 6),
          SizedBox(height: 10),
          Bone(width: 180, height: 12, radius: 6),
        ],
      ),
    );
  }
}

class _EpisodeBones extends StatelessWidget {
  const _EpisodeBones();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < 3; i++)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                Bone(width: 128, height: 72, radius: 12),
                SizedBox(width: 14),
                Expanded(child: Bone(height: 12, radius: 6)),
              ],
            ),
          ),
      ],
    );
  }
}

/// A thin watch-progress bar: white over white 25%.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar(this.fraction);

  final double fraction;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 3,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0x40FFFFFF)),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: fraction.clamp(0.0, 1.0),
            child: const ColoredBox(color: Colors.white),
          ),
        ],
      ),
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({required this.item, required this.number, required this.fraction, required this.onTap});

  final _Playable item;
  final int number;
  final double fraction;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final watched = fraction >= watchedFraction;
    final description = item.description?.trim();
    return PressBounce(
      pressedScale: 0.97,
      semanticLabel: item.title,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 128,
                height: 72,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    WatchImage(
                      url: item.image,
                      cacheWidth: 128,
                      placeholder: ColoredBox(
                        color: OctoColors.field,
                        child: Center(
                          child: Text('$number', style: octoText(22, 26, weight: FontWeight.w700, color: const Color(0x80FFFFFF))),
                        ),
                      ),
                    ),
                    if (fraction > 0) Positioned(left: 0, right: 0, bottom: 0, child: _ProgressBar(fraction)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title.isEmpty ? 'Episode $number' : item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: octoText(15, 20, color: Colors.white),
                  ),
                  if (description != null && description.isNotEmpty)
                    Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: octoText(12, 16, color: const Color(0x8CFFFFFF)),
                    ),
                ],
              ),
            ),
            if (watched) ...[
              const SizedBox(width: 10),
              const Icon(Icons.check_circle_rounded, size: 20, color: Color(0xCCFFFFFF), semanticLabel: 'Watched'),
            ],
          ],
        ),
      ),
    );
  }
}

/// One quality or link group of a movie: tapping plays it when it holds one link, otherwise
/// its links are listed; a group that must be fetched first loads on tap.
class _MovieGroupTile extends StatelessWidget {
  const _MovieGroupTile({
    required this.group,
    required this.items,
    required this.fraction,
    required this.onLoad,
    required this.onRetry,
    required this.onPlay,
  });

  final LinkGroup group;
  final Load<List<_Playable>> items;
  final double Function(String link) fraction;
  final VoidCallback onLoad;
  final VoidCallback onRetry;
  final ValueChanged<_Playable> onPlay;

  @override
  Widget build(BuildContext context) {
    final label = _groupLabel(group);
    final quality = group.quality?.trim();
    final state = items;
    final single = state is Loaded<List<_Playable>> && state.value.length == 1 ? state.value.first : null;
    final needsFetch = state is Loading<List<_Playable>> && group.directLinks.isEmpty;
    final header = Row(
      children: [
        Expanded(
          child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: octoText(15, 20, color: Colors.white)),
        ),
        if (quality != null && quality.isNotEmpty) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0x66FFFFFF)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(quality, style: octoText(11, 16, color: const Color(0xCCFFFFFF))),
          ),
        ],
        const SizedBox(width: 10),
        if (single != null || needsFetch)
          const Icon(Icons.play_circle_fill_rounded, size: 28, color: Colors.white),
      ],
    );
    final Widget content = switch (state) {
      Loaded(:final value) when value.length > 1 => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 6),
            for (final item in value)
              PressBounce(
                pressedScale: 0.97,
                semanticLabel: item.title,
                onTap: () => onPlay(item),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.play_arrow_rounded, size: 20, color: Color(0xCCFFFFFF)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: octoText(14, 20, color: const Color(0xCCFFFFFF))),
                      ),
                      if (fraction(item.link) >= watchedFraction)
                        const Icon(Icons.check_circle_rounded, size: 18, color: Color(0xCCFFFFFF), semanticLabel: 'Watched'),
                    ],
                  ),
                ),
              ),
          ],
        ),
      Failed(:final message) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis, style: octoText(12, 16, color: OctoColors.error))),
                WatchPillButton(label: 'Retry', height: 32, dark: true, onTap: onRetry),
              ],
            ),
          ],
        ),
      _ => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            if (single != null && fraction(single.link) > 0) ...[
              const SizedBox(height: 10),
              ClipRRect(borderRadius: BorderRadius.circular(2), child: _ProgressBar(fraction(single.link))),
            ],
          ],
        ),
    };
    final VoidCallback? onTap = single != null ? () => onPlay(single) : (needsFetch ? onLoad : null);
    final tile = Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
      decoration: BoxDecoration(color: const Color(0xFF141416), borderRadius: BorderRadius.circular(22)),
      child: content,
    );
    if (onTap == null) return tile;
    return PressBounce(pressedScale: 0.97, semanticLabel: 'Play $label', onTap: onTap, child: tile);
  }
}
