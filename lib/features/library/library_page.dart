import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/shell/octo_shell.dart';
import '../../core/design/page_route.dart';
import '../../core/design/press.dart';
import '../../core/design/responsive.dart';
import '../../core/design/widgets.dart';
import '../../library/library_store.dart';
import '../../music/models.dart' hide ArtistPage;
import '../music/collection_page.dart';
import '../music/reco/reco_engine.dart' show normalizeName;
import '../music/widgets/art.dart';
import '../music/widgets/artist_circle.dart';
import '../music/widgets/music_actions.dart';
import '../music/widgets/music_style.dart';
import '../music/widgets/pills.dart';
import '../music/widgets/section_header.dart';
import '../music/widgets/song_row.dart';
import 'import_page.dart';

/// The Library tab (Requirement 14, f289.png): the title, a search over the library, chips All,
/// Liked, History and Artists, count cards, the liked songs, history grouped by day and the
/// followed artists. The Liked card opens the Liked songs page.
class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

const _chips = ['All', 'Liked', 'History', 'Artists', 'Playlists'];
const _historyChip = 2;
const _artistsChip = 3;
const _playlistsChip = 4;

class _LibraryPageState extends ConsumerState<LibraryPage> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  int _chip = 0;

  @override
  void initState() {
    super.initState();
    TabScrollRegistry.controllers[3] = _scroll;
    _search.addListener(_onSearch);
  }

  @override
  void dispose() {
    if (identical(TabScrollRegistry.controllers[3], _scroll)) TabScrollRegistry.controllers.remove(3);
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _lastQuery = '';

  void _onSearch() {
    final q = _search.text.trim();
    if (q == _lastQuery) return;
    setState(() => _lastQuery = q);
  }

  void _openLiked() => pushPage<void>(context, const CollectionPage.liked());

  void _openImport() => pushPage<void>(context, const ImportPage());

  Future<void> _confirmClearHistory() async {
    final clear = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (context) => AlertDialog(
        backgroundColor: MusicColors.menu,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          'Clear listening history?',
          style: mText(19, 24, weight: FontWeight.w700, color: Colors.white),
        ),
        content: Text(
          'Recently played and your recommendations start over. Liked songs and artists stay.',
          style: mText(14, 20, weight: FontWeight.w500, color: MusicColors.secondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Clear')),
        ],
      ),
    );
    if (clear == true) ref.read(libraryProvider.notifier).clearHistory();
  }

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider);
    final query = _lastQuery;
    return OctoTabPage(
      title: 'Library',
      controller: _scroll,
      maxContentWidth: OctoLayout.contentMaxWidth,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: OctoSearchField(hint: 'Search anything in your library', controller: _search),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 18)),
        SliverToBoxAdapter(
          child: OctoChips(labels: _chips, selected: _chip, onSelected: (i) => setState(() => _chip = i)),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 22)),
        if (query.isNotEmpty)
          ..._searchResults(library, query)
        else
          ...switch (_chip) {
            1 => _likedSlivers(library),
            _playlistsChip => _playlistSlivers(library),
            _historyChip => _historySlivers(library),
            _artistsChip => _artistSlivers(library),
            _ => _allSlivers(library),
          },
      ],
    );
  }

  List<Widget> _allSlivers(LibraryState library) {
    final distinctPlayed = library.recentSongs;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
          child: Text(
            'ALL MUSIC',
            style: mText(13, 16, weight: FontWeight.w700, tracking: 0.03, color: Colors.white),
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverLayoutBuilder(builder: (context, constraints) {
          // two cards across on phones, all four in a row on wider screens; never shorter than
          // their text at the user's text scale
          final columns = constraints.crossAxisExtent >= 600 ? 4 : 2;
          final cell = (constraints.crossAxisExtent - 10 * (columns - 1)) / columns;
          final scaler = MediaQuery.textScalerOf(context);
          final textHeight = 11 + scaler.scale(19) + scaler.scale(36) + 8;
          return SliverGrid.count(
            crossAxisCount: columns,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: cell / math.max(cell / 1.9, textHeight),
            children: [
              _CountCard(
                label: 'Liked songs',
                count: library.liked.length,
                covers: [for (final s in library.liked.take(2)) s.thumbnail],
                liked: true,
                onTap: _openLiked,
              ),
              _CountCard(
                label: 'History',
                count: library.history.length,
                covers: [for (final s in distinctPlayed.take(2)) s.thumbnail],
                onTap: () => setState(() => _chip = _historyChip),
              ),
              _CountCard(
                label: 'Artists',
                count: library.artists.length,
                covers: [for (final a in library.artists.take(2)) a.thumbnail],
                round: true,
                onTap: () => setState(() => _chip = _artistsChip),
              ),
              _CountCard(
                label: 'Watchlist',
                count: library.watchlist.length,
                covers: [for (final w in library.watchlist.take(2)) w.image],
              ),
            ],
          );
        }),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 30),
          child: SectionHeader(
            title: 'Playlists',
            inset: 24,
            onTap: library.playlists.isEmpty ? null : () => setState(() => _chip = _playlistsChip),
          ),
        ),
      ),
      SliverList.list(
        children: [
          for (final p in library.playlists.take(4)) _PlaylistRow(playlist: p),
          _ImportRow(onTap: _openImport),
        ],
      ),
      if (library.liked.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 30),
            child: SectionHeader(title: 'Liked songs', inset: 24, onTap: _openLiked),
          ),
        ),
        SliverList.builder(
          itemCount: library.liked.length.clamp(0, 5),
          itemBuilder: (context, i) =>
              SongRow(song: library.liked[i], swipe: true, onTap: () => playSongs(context, library.liked, i)),
        ),
      ],
      if (distinctPlayed.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 30),
            child: SectionHeader(title: 'Recently played', inset: 24, onTap: () => setState(() => _chip = _historyChip)),
          ),
        ),
        SliverList.builder(
          itemCount: distinctPlayed.length.clamp(0, 5),
          itemBuilder: (context, i) =>
              SongRow(song: distinctPlayed[i], swipe: true, onTap: () => playSongs(context, distinctPlayed, i)),
        ),
      ],
      if (library.artists.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 30),
            child: SectionHeader(title: 'Your artists', inset: 24, onTap: () => setState(() => _chip = _artistsChip)),
          ),
        ),
        SliverToBoxAdapter(child: _ArtistStrip(artists: library.artists)),
      ],
      if (library.liked.isEmpty && library.history.isEmpty && library.artists.isEmpty)
        const SliverToBoxAdapter(child: _Empty(text: 'Songs you like and play, and artists you follow, collect here.')),
    ];
  }

  List<Widget> _likedSlivers(LibraryState library) {
    final liked = library.liked;
    if (liked.isEmpty) {
      return const [
        SliverToBoxAdapter(child: _Empty(text: 'No liked songs yet. Swipe a song to the left to like it.')),
      ];
    }
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Row(
            children: [
              LightPill(label: 'Play', icon: Icons.play_arrow_rounded, onTap: () => playSongs(context, liked, 0)),
              const SizedBox(width: 9),
              CircleAction(
                icon: Icons.shuffle_rounded,
                semanticLabel: 'Shuffle',
                onTap: () => shufflePlay(context, liked),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${liked.length} ${liked.length == 1 ? 'song' : 'songs'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: mText(13, 16, weight: FontWeight.w500, color: MusicColors.secondary),
                ),
              ),
            ],
          ),
        ),
      ),
      SliverList.builder(
        itemCount: liked.length,
        itemBuilder: (context, i) => SongRow(song: liked[i], swipe: true, onTap: () => playSongs(context, liked, i)),
      ),
    ];
  }

  List<Widget> _playlistSlivers(LibraryState library) {
    return [
      SliverList.list(
        children: [
          _ImportRow(onTap: _openImport),
          for (final p in library.playlists) _PlaylistRow(playlist: p),
        ],
      ),
      if (library.playlists.isEmpty)
        const SliverToBoxAdapter(
          child: _Empty(text: 'Playlists you import from Spotify, Apple Music, Deezer or YouTube Music show up here.'),
        ),
    ];
  }

  List<Widget> _historySlivers(LibraryState library) {
    final history = library.history;
    if (history.isEmpty) {
      return const [SliverToBoxAdapter(child: _Empty(text: 'Songs you play for 30 seconds or more show up here.'))];
    }
    final groups = groupHistoryByDay(history, DateTime.now());
    final rows = <WidgetBuilder>[];
    rows.add(
      (context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 12, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${history.length} ${history.length == 1 ? 'play' : 'plays'}',
                style: mText(13, 16, weight: FontWeight.w500, color: MusicColors.secondary),
              ),
            ),
            TextButton(onPressed: _confirmClearHistory, child: const Text('Clear')),
          ],
        ),
      ),
    );
    for (final g in groups) {
      final songs = [for (final e in g.events) e.song];
      rows.add(
        (context) => Padding(
          padding: const EdgeInsets.only(top: 14),
          child: SectionHeader(title: g.label, inset: 24),
        ),
      );
      for (var i = 0; i < songs.length; i++) {
        rows.add((context) => SongRow(song: songs[i], onTap: () => playSongs(context, songs, i)));
      }
    }
    return [SliverList.builder(itemCount: rows.length, itemBuilder: (context, i) => rows[i](context))];
  }

  List<Widget> _artistSlivers(LibraryState library) {
    final artists = library.artists;
    if (artists.isEmpty) {
      return const [SliverToBoxAdapter(child: _Empty(text: "Follow artists from their page and they'll be here."))];
    }
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverLayoutBuilder(builder: (context, constraints) {
          // three across on phones, more as the column widens; the name always fits under
          final width = constraints.crossAxisExtent;
          final columns = OctoLayout.columnsFor(width, minExtent: 104, spacing: 12, min: 3);
          final cell = (width - 12 * (columns - 1)) / columns;
          final extent = math.max(cell / 0.78, ArtistCircle.heightFor(context, cell));
          return SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 16,
              crossAxisSpacing: 12,
              mainAxisExtent: extent,
            ),
            delegate: SliverChildBuilderDelegate(childCount: artists.length, (context, i) {
              final a = artists[i];
              return LayoutBuilder(
                builder: (context, c) => ArtistCircle(
                  artist: ArtistItem(id: a.id, title: a.name, thumbnail: a.thumbnail),
                  size: c.maxWidth,
                ),
              );
            }),
          );
        }),
      ),
    ];
  }

  List<Widget> _searchResults(LibraryState library, String query) {
    final q = normalizeName(query);
    bool hit(String text) => normalizeName(text).contains(q);
    final seen = <String>{};
    final songs = <SongItem>[
      for (final s in [...library.liked, ...library.recentSongs])
        if ((hit(s.title) || hit(s.artistsText) || hit(s.album?.name ?? '')) && seen.add(s.id)) s,
    ];
    final artists = [
      for (final a in library.artists)
        if (hit(a.name)) a,
    ];
    final playlists = [
      for (final p in library.playlists)
        if (hit(p.name)) p,
    ];
    if (songs.isEmpty && artists.isEmpty && playlists.isEmpty) return [_Empty(text: 'Nothing in your library matches "$query".').sliver()];
    return [
      if (artists.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SectionHeader(title: 'Artists', inset: 24)),
        SliverToBoxAdapter(child: _ArtistStrip(artists: artists)),
        const SliverToBoxAdapter(child: SizedBox(height: 20)),
      ],
      if (playlists.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SectionHeader(title: 'Playlists', inset: 24)),
        SliverList.list(children: [for (final p in playlists) _PlaylistRow(playlist: p)]),
        const SliverToBoxAdapter(child: SizedBox(height: 20)),
      ],
      if (songs.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SectionHeader(title: 'Songs', inset: 24)),
        SliverList.builder(
          itemCount: songs.length,
          itemBuilder: (context, i) => SongRow(song: songs[i], onTap: () => playSongs(context, songs, i)),
        ),
      ],
    ];
  }
}

/// One day of history.
class HistoryDay {
  const HistoryDay(this.label, this.events);

  final String label;
  final List<ListenEvent> events;
}

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// [history] (newest first) grouped by local day: "Today", "Yesterday", the weekday within the
/// last week, then "3 Nov" (with the year when it is not this year).
List<HistoryDay> groupHistoryByDay(List<ListenEvent> history, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final groups = <HistoryDay>[];
  DateTime? day;
  List<ListenEvent>? current;
  for (final e in history) {
    final local = e.at.toLocal();
    final d = DateTime(local.year, local.month, local.day);
    if (day == null || d != day) {
      day = d;
      current = [];
      final ago = today.difference(d).inDays;
      final label = switch (ago) {
        0 => 'Today',
        1 => 'Yesterday',
        < 7 && >= 0 => _weekdays[d.weekday - 1],
        _ => d.year == now.year ? '${d.day} ${_months[d.month - 1]}' : '${d.day} ${_months[d.month - 1]} ${d.year}',
      };
      groups.add(HistoryDay(label, current));
    }
    current!.add(e);
  }
  return groups;
}

/// Mochy's library category card (LibraryCategoryCard): label, a big grey count, two covers fanned
/// into the bottom-right corner.
class _CountCard extends StatelessWidget {
  const _CountCard({
    required this.label,
    required this.count,
    required this.covers,
    this.onTap,
    this.liked = false,
    this.round = false,
  });

  final String label;
  final int count;
  final List<String?> covers;
  final VoidCallback? onTap;
  final bool liked;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final shown = covers.whereType<String>().take(2).toList();
    const tile = 46.0;
    return PressBounce(
      pressedScale: 0.96,
      onTap: onTap,
      semanticLabel: '$label, $count',
      child: ExcludeSemantics(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: ColoredBox(
            color: MusicColors.tile,
            child: Stack(
              children: [
                if (liked || shown.isNotEmpty)
                  Positioned(
                    right: -10,
                    bottom: -12,
                    child: SizedBox(
                      width: tile * 1.55,
                      height: tile,
                      child: Stack(
                        children: [
                          if ((liked && shown.isNotEmpty) || shown.length > 1)
                            Positioned(
                              left: 0,
                              child: Transform.rotate(
                                angle: round ? 0 : -9 * 3.14159 / 180,
                                // the back tile is dimmed with a veil, not an opacity layer
                                child: Stack(
                                  children: [
                                    Art.square(
                                      url: liked ? shown[0] : shown[1],
                                      size: tile,
                                      radius: tile * 0.22,
                                      circle: round,
                                    ),
                                    Container(
                                      width: tile,
                                      height: tile,
                                      decoration: BoxDecoration(
                                        color: const Color(0x73121214),
                                        shape: round ? BoxShape.circle : BoxShape.rectangle,
                                        borderRadius: round ? null : BorderRadius.circular(tile * 0.22),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          Positioned(
                            right: 0,
                            child: Transform.rotate(
                              angle: round ? 0 : 7 * 3.14159 / 180,
                              child: liked
                                  ? const LikedArt(size: tile, radius: tile * 0.22)
                                  : Art.square(url: shown[0], size: tile, radius: tile * 0.22, circle: round),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 11, 12, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: mText(15, 19, weight: FontWeight.w700, color: Colors.white),
                      ),
                      Text(
                        '$count',
                        style: mText(34, 36, weight: FontWeight.w700, tracking: -0.03, color: MusicColors.secondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// An imported playlist in the library lists: cover, name, where it came from and its size.
class _PlaylistRow extends StatelessWidget {
  const _PlaylistRow({required this.playlist});

  final LibraryPlaylist playlist;

  @override
  Widget build(BuildContext context) {
    final count = playlist.songs.length;
    final source = switch (playlist.source) {
      'spotify' => 'Spotify',
      'apple_music' => 'Apple Music',
      'deezer' => 'Deezer',
      'youtube_music' => 'YouTube Music',
      _ => null,
    };
    return _LibraryRow(
      leading: Art.square(url: playlist.artwork, size: 52, radius: 10),
      title: playlist.name,
      subtitle: joinParts([source, '$count ${count == 1 ? 'song' : 'songs'}']),
      onTap: () => pushPage<void>(context, CollectionPage.saved(playlistId: playlist.id)),
    );
  }
}

/// Opens the import page.
class _ImportRow extends StatelessWidget {
  const _ImportRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _LibraryRow(
      leading: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(color: MusicColors.tileHigh, borderRadius: BorderRadius.circular(10)),
        alignment: Alignment.center,
        child: const Icon(Icons.add_rounded, size: 26, color: Colors.white),
      ),
      title: 'Import music',
      subtitle: 'From Spotify, Apple Music, Deezer or a file',
      onTap: onTap,
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({required this.leading, required this.title, required this.subtitle, required this.onTap});

  final Widget leading;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.98,
      onTap: onTap,
      semanticLabel: '$title, $subtitle',
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mText(16, 21, weight: FontWeight.w600, color: Colors.white),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mText(13, 17, weight: FontWeight.w500, color: MusicColors.secondary),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: MusicColors.chevron),
            ],
          ),
        ),
      ),
    );
  }
}

class _ArtistStrip extends StatelessWidget {
  const _ArtistStrip({required this.artists});

  final List<FollowedArtist> artists;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: ArtistCircle.heightFor(context, 96),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        itemCount: artists.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, i) {
          final a = artists[i];
          return ArtistCircle(
            artist: ArtistItem(id: a.id, title: a.name, thumbnail: a.thumbnail),
            size: 96,
          );
        },
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.text});

  final String text;

  Widget sliver() => SliverToBoxAdapter(child: this);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
      child: Text(
        text,
        style: mText(15, 21, weight: FontWeight.w500, color: MusicColors.secondary),
      ),
    );
  }
}
