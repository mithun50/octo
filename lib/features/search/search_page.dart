import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/shell/octo_shell.dart';
import '../../core/design/press.dart';
import '../../core/design/responsive.dart';
import '../../core/design/theme.dart';
import '../../core/design/widgets.dart';
import '../../core/settings/app_settings.dart';
import '../../library/library_store.dart';
import '../../music/innertube/parsers.dart' show defaultTopResultTitle;
import '../../music/models.dart' hide SearchPage, ArtistPage;
import '../../music/models.dart' as m show SearchPage;
import '../../music/music_providers.dart';
import '../music/widgets/art.dart';
import '../music/widgets/bones.dart';
import '../music/widgets/inline_error.dart';
import '../music/widgets/music_actions.dart';
import '../music/widgets/music_style.dart';
import '../music/widgets/section_header.dart';
import '../music/widgets/song_row.dart';

/// Builds the Watch half's results for a submitted query ('' before the first one).
typedef WatchResultsBuilder = Widget Function(BuildContext context, String query);

/// The Search tab (Requirement 10): a Music / Watch switch over one field. The app mode decides
/// what it offers: Music mode only the music half, Movies mode only the Watch half, Everything
/// both with the switch.
///
/// Music: suggestions while typing (250 ms debounce), the search history and moods while the
/// field is empty, then the summary (top result card and shelves) with filter chips; a filter
/// lists its results and loads more by continuation at the end.
///
/// Watch: [watchResultsBuilder] gets the submitted query and the space under the field; without
/// one a placeholder shows.
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, this.watchResultsBuilder});

  final WatchResultsBuilder? watchResultsBuilder;

  static const Duration debounce = Duration(milliseconds: 250);

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

const _filters = <(String, SearchFilter?)>[
  ('All', null),
  ('Songs', SearchFilter.songs),
  ('Videos', SearchFilter.videos),
  ('Albums', SearchFilter.albums),
  ('Artists', SearchFilter.artists),
  ('Community playlists', SearchFilter.communityPlaylists),
  ('Featured playlists', SearchFilter.featuredPlaylists),
];

const _moods = <(String, Color, Color)>[
  ('Chill', Color(0xFF2E6F73), Color(0xFF173A3D)),
  ('Focus', Color(0xFF4B4FA6), Color(0xFF23264F)),
  ('Workout', Color(0xFFB4442F), Color(0xFF55201A)),
  ('Party', Color(0xFFA63A87), Color(0xFF4D1B3F)),
  ('Sleep', Color(0xFF34466E), Color(0xFF161E33)),
  ('Romance', Color(0xFFB03A55), Color(0xFF521B28)),
  ('Feel good', Color(0xFFB98A2C), Color(0xFF574115)),
  ('Commute', Color(0xFF4F7A3A), Color(0xFF243A1B)),
];

class _SearchPageState extends ConsumerState<SearchPage> {
  final _scroll = ScrollController();
  final _focus = FocusNode();
  final _music = TextEditingController();
  final _watch = TextEditingController();
  int _half = 0;
  AppMode _mode = AppSettings.mode.value;

  String _lastText = '';
  Timer? _debounce;
  List<String> _suggestions = const [];
  int _suggestGen = 0;

  String? _query;
  int _filter = 0;

  SearchSummary? _summary;
  Object? _summaryError;
  bool _summaryLoading = false;

  List<YTItem> _items = const [];
  String? _continuation;
  bool _filteredLoading = false;
  Object? _filteredError;
  bool _loadingMore = false;
  Object? _moreError;
  final _seenTokens = <String>{};
  int _searchGen = 0;

  /// The summary has its own counter: choosing a filter while it loads must not drop it.
  int _summaryGen = 0;

  String _watchQuery = '';

  @override
  void initState() {
    super.initState();
    TabScrollRegistry.controllers[2] = _scroll;
    searchFocusRequest.addListener(_focusField);
    AppSettings.mode.addListener(_onMode);
    _half = _halfFor(_mode, _half);
    _music.addListener(_onMusicText);
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    if (identical(TabScrollRegistry.controllers[2], _scroll)) TabScrollRegistry.controllers.remove(2);
    searchFocusRequest.removeListener(_focusField);
    AppSettings.mode.removeListener(_onMode);
    _debounce?.cancel();
    _music.dispose();
    _watch.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _focusField() => _focus.requestFocus();

  /// The half [mode] allows: Music mode the music half, Movies mode the Watch half, Everything
  /// whichever was picked ([current]).
  static int _halfFor(AppMode mode, int current) => switch (mode) {
        AppMode.music => 0,
        AppMode.movies => 1,
        AppMode.everything => current,
      };

  void _onMode() {
    final mode = AppSettings.mode.value;
    if (!mounted || mode == _mode) return;
    // switching back to Everything keeps the half the last mode showed
    setState(() {
      _mode = mode;
      _half = _halfFor(mode, _half);
    });
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  void _onMusicText() {
    final text = _music.text;
    if (text == _lastText) return;
    _lastText = text;
    _debounce?.cancel();
    // an answer for the text before this edit is stale
    _suggestGen++;
    final q = text.trim();
    setState(() {
      if (_query != null && q != _query) _query = null;
      if (q.isEmpty) _suggestions = const [];
    });
    if (q.isEmpty || q == _query) return;
    _debounce = Timer(SearchPage.debounce, () => _fetchSuggestions(q));
  }

  Future<void> _fetchSuggestions(String q) async {
    final gen = ++_suggestGen;
    try {
      final list = await ref.read(musicRepositoryProvider).suggestions(q);
      if (!mounted || gen != _suggestGen || _query != null) return;
      setState(() => _suggestions = list);
    } catch (_) {
      if (!mounted || gen != _suggestGen) return;
      setState(() => _suggestions = const []);
    }
  }

  void _submit(String text) {
    final q = text.trim();
    if (q.isEmpty) return;
    _debounce?.cancel();
    _suggestGen++;
    _lastText = q;
    _music.value = TextEditingValue(text: q, selection: TextSelection.collapsed(offset: q.length));
    ref.read(libraryProvider.notifier).addSearch(q);
    _focus.unfocus();
    setState(() {
      _query = q;
      _filter = 0;
      _suggestions = const [];
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _runSummary();
  }

  Future<void> _runSummary() async {
    final q = _query;
    if (q == null) return;
    // a new query: whatever a filter of the old one still has in flight is stale
    _searchGen++;
    final gen = ++_summaryGen;
    setState(() {
      _summaryLoading = true;
      _summaryError = null;
      _summary = null;
    });
    try {
      final summary = await ref.read(musicRepositoryProvider).searchSummary(q);
      if (!mounted || gen != _summaryGen) return;
      setState(() {
        _summary = summary;
        _summaryLoading = false;
      });
    } catch (e) {
      if (!mounted || gen != _summaryGen) return;
      setState(() {
        _summaryError = e;
        _summaryLoading = false;
      });
    }
  }

  void _selectFilter(int i) {
    if (i == _filter) return;
    setState(() => _filter = i);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (i == 0) {
      if (_summary == null && !_summaryLoading) _runSummary();
    } else {
      _runFiltered();
    }
  }

  Future<void> _runFiltered() async {
    final q = _query;
    final filter = _filters[_filter].$2;
    if (q == null || filter == null) return;
    final gen = ++_searchGen;
    _seenTokens.clear();
    setState(() {
      _items = const [];
      _continuation = null;
      _filteredLoading = true;
      _filteredError = null;
      _loadingMore = false;
      _moreError = null;
    });
    try {
      final page = await ref.read(musicRepositoryProvider).search(q, filter);
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _items = page.items;
        _continuation = page.continuation;
        _filteredLoading = false;
      });
    } catch (e) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _filteredError = e;
        _filteredLoading = false;
      });
    }
  }

  /// The next page of a filtered search; a token seen twice ends the list.
  Future<void> _loadMore() async {
    final q = _query;
    final filter = _filters[_filter].$2;
    final token = _continuation;
    if (q == null || filter == null || token == null || _loadingMore) return;
    if (!_seenTokens.add(token)) {
      setState(() => _continuation = null);
      return;
    }
    final gen = _searchGen;
    setState(() {
      _loadingMore = true;
      _moreError = null;
    });
    try {
      final m.SearchPage page = await ref.read(musicRepositoryProvider).search(q, filter, continuation: token);
      if (!mounted || gen != _searchGen) return;
      final known = {for (final i in _items) i.id};
      setState(() {
        _items = [..._items, ...page.items.where((i) => known.add(i.id))];
        _continuation = page.continuation;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || gen != _searchGen) return;
      _seenTokens.remove(token);
      setState(() {
        _loadingMore = false;
        _moreError = e;
      });
    }
  }

  void _openResult(YTItem item) {
    if (item is SongItem) {
      playRadio(context, item);
    } else {
      openItem(context, item);
    }
  }

  void _switchHalf(int i) {
    if (i == _half) return;
    setState(() => _half = i);
  }

  Widget _controls() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          if (_mode == AppMode.everything) ...[
            OctoSegmented(labels: const ['Music', 'Watch'], selected: _half, onChanged: _switchHalf),
            const SizedBox(height: 14),
          ],
          OctoSearchField(
            focusNode: _focus,
            controller: _half == 0 ? _music : _watch,
            hint: _half == 0 ? 'Songs, albums, artists' : 'Movies and shows from your providers',
            onSubmitted: _half == 0 ? _submit : (q) => setState(() => _watchQuery = q.trim()),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_half == 1) return _watchHalf(context);
    return OctoTabPage(
      title: 'Search',
      controller: _scroll,
      // one column like the library, not rows stretched across a desktop window
      maxContentWidth: OctoLayout.contentMaxWidth,
      slivers: [
        SliverToBoxAdapter(child: _controls()),
        ..._musicSlivers(context),
      ],
    );
  }

  Widget _watchHalf(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final builder = widget.watchResultsBuilder;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(24, padding.top + 24, 20, 18),
          child: Text('Search', style: octoText(34, 40, weight: FontWeight.w700, color: Colors.white)),
        ),
        _controls(),
        const SizedBox(height: 16),
        Expanded(
          child: builder != null
              ? builder(context, _watchQuery)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                  child: Text(
                    'Search movies and shows once a provider is installed.',
                    style: mText(15, 21, weight: FontWeight.w500, color: MusicColors.secondary),
                  ),
                ),
        ),
      ],
    );
  }

  List<Widget> _musicSlivers(BuildContext context) {
    final q = _query;
    if (q == null) {
      final text = _music.text.trim();
      if (text.isNotEmpty) return [_suggestionList(text)];
      return _emptyState(context);
    }
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 12),
          child: OctoChips(labels: [for (final f in _filters) f.$1], selected: _filter, onSelected: _selectFilter),
        ),
      ),
      if (_filter == 0) ..._summarySlivers(q) else ..._filteredSlivers(q),
    ];
  }

  Widget _suggestionList(String text) {
    final rows = [
      if (!_suggestions.any((s) => s.toLowerCase() == text.toLowerCase())) text,
      ..._suggestions,
    ];
    return SliverPadding(
      padding: const EdgeInsets.only(top: 12),
      sliver: SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (context, i) => _SuggestionRow(
          text: rows[i],
          onTap: () => _submit(rows[i]),
          onFill: () {
            _music.value = TextEditingValue(text: rows[i], selection: TextSelection.collapsed(offset: rows[i].length));
            _focus.requestFocus();
          },
        ),
      ),
    );
  }

  List<Widget> _emptyState(BuildContext context) {
    final history = ref.watch(libraryProvider.select((s) => s.searches));
    return [
      if (history.isNotEmpty) ...[
        const SliverToBoxAdapter(
          child: Padding(padding: EdgeInsets.only(top: 22), child: SectionHeader(title: 'Recent searches', inset: 24)),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in history.take(16))
                  _HistoryChip(
                    text: s,
                    onTap: () => _submit(s),
                    onRemove: () => ref.read(libraryProvider.notifier).removeSearch(s),
                  ),
              ],
            ),
          ),
        ),
      ],
      const SliverToBoxAdapter(
        child: Padding(padding: EdgeInsets.only(top: 28), child: SectionHeader(title: 'Moods and genres', inset: 24)),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverGrid.count(
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 2.2,
          children: [
            for (final (label, a, b) in _moods)
              PressBounce(
                pressedScale: 0.95,
                semanticLabel: label,
                onTap: () => _submit('$label music'),
                child: ExcludeSemantics(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [a, b]),
                    ),
                    padding: const EdgeInsets.all(14),
                    alignment: Alignment.bottomLeft,
                    child: Text(label, style: mText(18, 22, weight: FontWeight.w700, color: Colors.white)),
                  ),
                ),
              ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _summarySlivers(String q) {
    if (_summaryLoading) return const [SliverToBoxAdapter(child: RowBones(rows: 7, inset: 24))];
    final error = _summaryError;
    if (error != null) {
      return [SliverToBoxAdapter(child: InlineError(error: error, what: 'results', onRetry: _runSummary))];
    }
    final summary = _summary;
    if (summary == null) return const [];
    if (summary.shelves.isEmpty) return [_noResults(q)];

    final rows = <WidgetBuilder>[];
    for (var s = 0; s < summary.shelves.length; s++) {
      final shelf = summary.shelves[s];
      if (shelf.items.isEmpty) continue;
      final isTop = s == 0 && shelf.title.toLowerCase() == defaultTopResultTitle.toLowerCase();
      if (isTop) {
        rows.add((context) => Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 8),
              child: _TopResultCard(item: shelf.items.first, onTap: () => _openResult(shelf.items.first)),
            ));
        for (final item in shelf.items.skip(1)) {
          rows.add((context) => ItemRow(item: item, onTap: () => _openResult(item)));
        }
        continue;
      }
      final filter = _filterFor(shelf);
      rows.add((context) => Padding(
            padding: const EdgeInsets.only(top: 20),
            child: SectionHeader(
              title: shelf.title,
              inset: 24,
              onTap: filter == null ? null : () => _selectFilter(filter),
            ),
          ));
      for (final item in shelf.items.take(5)) {
        rows.add((context) => ItemRow(item: item, onTap: () => _openResult(item)));
      }
    }
    return [SliverList.builder(itemCount: rows.length, itemBuilder: (context, i) => rows[i](context))];
  }

  /// The chip a summary shelf leads to, by what it holds.
  int? _filterFor(SearchShelf shelf) {
    final items = shelf.items;
    SearchFilter? f;
    if (items.every((i) => i is SongItem && !i.isVideo)) {
      f = SearchFilter.songs;
    } else if (items.every((i) => i is SongItem && i.isVideo)) {
      f = SearchFilter.videos;
    } else if (items.every((i) => i is AlbumItem)) {
      f = SearchFilter.albums;
    } else if (items.every((i) => i is ArtistItem)) {
      f = SearchFilter.artists;
    } else if (items.every((i) => i is PlaylistItem)) {
      f = shelf.title.toLowerCase().contains('featured') ? SearchFilter.featuredPlaylists : SearchFilter.communityPlaylists;
    }
    if (f == null) return null;
    final index = _filters.indexWhere((x) => x.$2 == f);
    return index < 0 ? null : index;
  }

  List<Widget> _filteredSlivers(String q) {
    if (_filteredLoading) return const [SliverToBoxAdapter(child: RowBones(rows: 8, inset: 24))];
    final error = _filteredError;
    if (error != null) {
      return [SliverToBoxAdapter(child: InlineError(error: error, what: 'results', onRetry: _runFiltered))];
    }
    if (_items.isEmpty) return [_noResults(q)];
    final tail = _loadingMore || _moreError != null ? 1 : 0;
    return [
      SliverList.builder(
        itemCount: _items.length + tail,
        itemBuilder: (context, i) {
          if (i >= _items.length) {
            final more = _moreError;
            return more == null
                ? const RowBones(rows: 2, inset: 24)
                : Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: InlineError(error: more, what: 'more', onRetry: _loadMore),
                  );
          }
          if (_continuation != null && !_loadingMore && _moreError == null && i >= _items.length - 4) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _loadMore();
            });
          }
          final item = _items[i];
          return ItemRow(item: item, onTap: () => _openResult(item));
        },
      ),
    ];
  }

  Widget _noResults(String q) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
          child: Text(
            'No results for "$q"',
            style: mText(15, 21, weight: FontWeight.w500, color: MusicColors.secondary),
          ),
        ),
      );
}

class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({required this.text, required this.onTap, required this.onFill});

  final String text;
  final VoidCallback onTap;
  final VoidCallback onFill;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.98,
      onTap: onTap,
      semanticLabel: text,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.only(left: 24, right: 12),
          child: Row(
            children: [
              const Icon(Icons.search_rounded, size: 20, color: MusicColors.secondary),
              const SizedBox(width: 14),
              Expanded(
                child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: mText(15, 20, color: Colors.white)),
              ),
              PressBounce(
                pressedScale: 0.85,
                onTap: onFill,
                semanticLabel: 'Fill in $text',
                child: const SizedBox(
                  width: 40,
                  height: 40,
                  child: Icon(Icons.north_west_rounded, size: 18, color: MusicColors.secondary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryChip extends StatelessWidget {
  const _HistoryChip({required this.text, required this.onTap, required this.onRemove});

  final String text;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.94,
      onTap: onTap,
      semanticLabel: text,
      child: Container(
        height: 36,
        padding: const EdgeInsets.only(left: 12, right: 4),
        decoration: BoxDecoration(color: MusicColors.tile, borderRadius: BorderRadius.circular(18)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.history_rounded, size: 16, color: MusicColors.secondary),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: mText(14, 18, color: Colors.white)),
            ),
            PressBounce(
              pressedScale: 0.8,
              onTap: onRemove,
              semanticLabel: 'Remove $text',
              child: const SizedBox(
                width: 28,
                height: 36,
                child: Icon(Icons.close_rounded, size: 15, color: MusicColors.secondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The summary's top result (OnlineSearchResult.kt): a 108dp picture (round for artists), the
/// title and what it is, and a white play button for songs.
class _TopResultCard extends StatelessWidget {
  const _TopResultCard({required this.item, required this.onTap});

  final YTItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final it = item;
    final circle = it is ArtistItem;
    final detail = switch (it) {
      SongItem s => joinParts([
          s.isVideo ? 'Video' : 'Song',
          s.artistsText,
          if (s.durationSec != null) formatDuration(s.durationSec!),
        ]),
      AlbumItem a => joinParts(['Album', a.artists.map((x) => x.name).join(', '), a.year]),
      PlaylistItem p => joinParts(['Playlist', p.author, p.songCountText]),
      ArtistItem _ => 'Artist',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: PressBounce(
        pressedScale: 0.97,
        onTap: onTap,
        semanticLabel: '${it.title}, $detail',
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: MusicColors.tile,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0x0DFFFFFF)),
          ),
          child: Row(
            children: [
              Art.square(
                url: it.thumbnail,
                size: 108,
                radius: 8,
                circle: circle,
                placeholder: circle ? InitialPlaceholder(it.title, size: 108) : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      it.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: mText(17, 21, weight: FontWeight.w700, color: Colors.white),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: mText(12, 16, weight: FontWeight.w500, color: MusicColors.secondary),
                    ),
                  ],
                ),
              ),
              if (it is SongItem) ...[
                const SizedBox(width: 8),
                PressBounce(
                  pressedScale: 0.88,
                  onTap: () => playRadio(context, it),
                  semanticLabel: 'Play ${it.title}',
                  child: Container(
                    width: 46,
                    height: 46,
                    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                    child: const Icon(Icons.play_arrow_rounded, size: 26, color: Colors.black),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
