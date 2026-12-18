import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/page_route.dart';
import '../../core/design/responsive.dart';
import '../../library/library_store.dart';
import '../../music/models.dart' hide ArtistPage;
import '../../music/music_providers.dart';
import 'artist_page.dart';
import 'widgets/accent.dart';
import 'widgets/art.dart';
import 'widgets/bones.dart';
import 'widgets/detail_top_bar.dart';
import 'widgets/inline_error.dart';
import 'widgets/music_actions.dart';
import 'widgets/music_style.dart';
import 'widgets/pills.dart';
import 'widgets/song_row.dart';

enum CollectionKind { album, playlist, liked, local }

/// An album, a playlist, or the Liked songs (Requirement 11.1, 11.2, 11.4, 11.5): a large cover
/// over a gradient from black to the cover's accent, title, creator, counts, Play / Shuffle /
/// Radio, then the tracks. Playlists load every page by continuation and stop at a repeated
/// token. Rows swipe right to queue and left to like.
class CollectionPage extends ConsumerStatefulWidget {
  const CollectionPage.album({super.key, required String browseId, AlbumItem? preview})
      : kind = CollectionKind.album,
        id = browseId,
        albumPreview = preview,
        playlistPreview = null;

  const CollectionPage.playlist({super.key, required String playlistId, PlaylistItem? preview})
      : kind = CollectionKind.playlist,
        id = playlistId,
        playlistPreview = preview,
        albumPreview = null;

  /// The library's liked songs, newest first.
  const CollectionPage.liked({super.key})
      : kind = CollectionKind.liked,
        id = 'liked',
        albumPreview = null,
        playlistPreview = null;

  /// A playlist kept on this phone ([LibraryState.playlists]).
  const CollectionPage.local({super.key, required String playlistId})
      : kind = CollectionKind.local,
        id = playlistId,
        albumPreview = null,
        playlistPreview = null;

  final CollectionKind kind;
  final String id;
  final AlbumItem? albumPreview;
  final PlaylistItem? playlistPreview;

  /// Playlist pages read at most (100 songs each).
  static const int maxPlaylistPages = 100;

  /// The Liked page's accent: the bottom of its cover.
  static const Color likedAccent = Color(0xFF8C3B3E);

  @override
  ConsumerState<CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends ConsumerState<CollectionPage> with PageAccentMixin {
  final _scroll = ScrollController();

  String _title = '';
  String? _creator;
  String? _creatorId;
  String? _cover;
  String? _year;
  String? _countText;
  String? _description;
  List<SongItem> _songs = const [];

  bool _loading = true;
  Object? _error;
  String? _continuation;
  bool _loadingMore = false;
  Object? _moreError;
  Color? _accent;
  int _generation = 0;

  bool get _isAlbum => widget.kind == CollectionKind.album;
  bool get _isLiked => widget.kind == CollectionKind.liked;
  bool get _isLocal => widget.kind == CollectionKind.local;

  @override
  void initState() {
    super.initState();
    final album = widget.albumPreview;
    final playlist = widget.playlistPreview;
    if (album != null) _applyAlbum(album);
    if (playlist != null) _applyPlaylist(playlist);
    if (_isLiked) {
      _title = 'Liked songs';
      _loading = false;
      _accent = CollectionPage.likedAccent;
      setPageAccent(CollectionPage.likedAccent);
    } else if (_isLocal) {
      _loading = false;
      final local = ref.read(libraryProvider).playlists.where((p) => p.id == widget.id).firstOrNull;
      if (local != null) {
        _title = local.name;
        _creator = local.author;
        _cover = local.thumbnail;
        _songs = local.songs;
        // the accent needs the page in the tree
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _loadColors(_cover);
        });
      }
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _generation++;
    _scroll.dispose();
    super.dispose();
  }

  void _applyAlbum(AlbumItem a) {
    _title = a.title;
    _cover = a.thumbnail ?? _cover;
    _year = a.year ?? _year;
    final artists = a.artists.map((x) => x.name).where((n) => n.isNotEmpty).toList();
    if (artists.isNotEmpty) _creator = artists.join(', ');
    _creatorId = a.artists.where((x) => x.id != null && x.id!.isNotEmpty).firstOrNull?.id ?? _creatorId;
  }

  void _applyPlaylist(PlaylistItem p) {
    if (p.title.isNotEmpty) _title = p.title;
    _cover = p.thumbnail ?? _cover;
    _creator = p.author ?? _creator;
    _countText = p.songCountText ?? _countText;
  }

  Future<void> _load() async {
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = ref.read(musicRepositoryProvider);
    try {
      if (_isAlbum) {
        final page = await repo.album(widget.id);
        if (!mounted || gen != _generation) return;
        setState(() {
          _applyAlbum(page.album);
          _songs = page.songs;
          _description = page.description;
          _loading = false;
        });
      } else {
        final page = await repo.playlist(widget.id);
        if (!mounted || gen != _generation) return;
        setState(() {
          _applyPlaylist(page.playlist);
          _songs = page.songs;
          _continuation = page.continuation;
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _error = e;
      });
      return;
    }
    _loadColors(_cover);
    if (!_isAlbum) await _loadRest(gen);
  }

  /// Reads the playlist's remaining pages, stopping at a repeated token (Requirement 11.4).
  Future<void> _loadRest(int gen) async {
    final repo = ref.read(musicRepositoryProvider);
    final seen = <String>{};
    var pages = 0;
    while (mounted && gen == _generation) {
      final token = _continuation;
      if (token == null) return;
      if (!seen.add(token) || pages >= CollectionPage.maxPlaylistPages) {
        setState(() => _continuation = null);
        return;
      }
      setState(() {
        _loadingMore = true;
        _moreError = null;
      });
      try {
        final next = await repo.playlist(widget.id, continuation: token);
        if (!mounted || gen != _generation) return;
        final entries = {for (final s in _songs) ?s.setVideoId};
        setState(() {
          _songs = [
            ..._songs,
            for (final s in next.songs)
              if (s.setVideoId == null || !entries.contains(s.setVideoId)) s,
          ];
          _continuation = next.continuation;
          _loadingMore = false;
        });
        pages++;
      } catch (e) {
        if (!mounted || gen != _generation) return;
        setState(() {
          _loadingMore = false;
          _moreError = e;
        });
        return;
      }
    }
  }

  Future<void> _loadColors(String? url) async {
    if (url == null) return;
    final colors = await ref.read(artworkColorsLoaderProvider)(thumbnailAt(url, 120));
    if (!mounted) return;
    setState(() => _accent = colors.accent);
    setPageAccent(colors.accent);
  }

  Future<void> _confirmDelete() async {
    final delete = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (context) => AlertDialog(
        backgroundColor: MusicColors.menu,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text('Delete this playlist?', style: mText(19, 24, weight: FontWeight.w700, color: Colors.white)),
        content: Text(
          '"$_title" is removed from this phone. Liked songs stay.',
          style: mText(14, 20, weight: FontWeight.w500, color: MusicColors.secondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Delete')),
        ],
      ),
    );
    if (delete != true || !mounted) return;
    ref.read(libraryProvider.notifier).removePlaylist(widget.id);
    Navigator.of(context).pop();
  }

  String _stats(List<SongItem> songs) {
    final total = songs.fold<int>(0, (sum, s) => sum + (s.durationSec ?? 0));
    final count = songs.isEmpty && _countText != null ? _countText : '${songs.length} ${songs.length == 1 ? 'song' : 'songs'}';
    final minutes = total > 0 ? '${(total / 60).round()} min' : null;
    return switch (widget.kind) {
      CollectionKind.album => joinParts(['Album', _year, if (songs.isNotEmpty || _countText != null) count, minutes]),
      CollectionKind.playlist => joinParts(['Playlist', if (_loading) _countText else count, if (!_loading && _continuation == null) minutes]),
      CollectionKind.liked => joinParts([count, minutes]),
      CollectionKind.local => joinParts(['Playlist', count, minutes]),
    };
  }

  @override
  Widget build(BuildContext context) {
    final songs = _isLiked ? ref.watch(libraryProvider.select((s) => s.liked)) : _songs;
    final accent = _accent;
    final bg = accent == null ? Colors.black : pageTint(accent, darken: 0.55);
    final what = switch (widget.kind) {
      CollectionKind.album => 'this album',
      CollectionKind.playlist || CollectionKind.local => 'this playlist',
      CollectionKind.liked => 'your liked songs',
    };

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(
                child: _Header(
                  cover: _isLiked
                      ? null
                      : _cover,
                  liked: _isLiked,
                  title: _title,
                  creator: _creator,
                  onCreator: _creatorId == null
                      ? null
                      : () => pushPage<void>(
                            context,
                            ArtistPage(artistId: _creatorId!, preview: ArtistItem(id: _creatorId!, title: _creator ?? '')),
                          ),
                  stats: _stats(songs),
                  accent: accent,
                  onPlay: songs.isEmpty ? null : () => playSongs(context, songs, 0),
                  onShuffle: songs.isEmpty ? null : () => shufflePlay(context, songs),
                  onDelete: _isLocal ? _confirmDelete : null,
                  onRadio: _isLiked || songs.isEmpty ? null : () => playRadio(context, songs.first),
                ),
              ),
              // the songs stop growing at a comfortable width and sit centred on wide screens
              SliverContentWidth(
                sliver: SliverMainAxisGroup(
                  slivers: [
                  if (_description != null && _description!.trim().isNotEmpty)
                    SliverToBoxAdapter(child: _Description(text: _description!)),
                  if (_loading && songs.isEmpty)
                    const SliverToBoxAdapter(child: RowBones(rows: 7, inset: 24))
                  else if (_error != null && songs.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: InlineError(error: _error!, what: what, onRetry: _load),
                      ),
                    )
                  else if (songs.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                        child: Text(
                          _isLiked ? 'No liked songs yet. Swipe a song to the left to like it.' : 'Nothing in here yet.',
                          style: mText(15, 21, weight: FontWeight.w500, color: MusicColors.secondary),
                        ),
                      ),
                    )
                  else
                    SliverList.builder(
                      itemCount: songs.length,
                      itemBuilder: (context, i) => SongRow(
                        key: ValueKey('${songs[i].setVideoId ?? songs[i].id}#$i'),
                        song: songs[i],
                        number: _isAlbum ? i + 1 : null,
                        swipe: true,
                        onTap: () => playSongs(context, songs, i),
                      ),
                    ),
                  if (_loadingMore) const SliverToBoxAdapter(child: RowBones(rows: 2, inset: 24)),
                  if (_moreError != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: InlineError(
                          error: _moreError!,
                          what: 'the rest of this playlist',
                          onRetry: () => _loadRest(_generation),
                        ),
                      ),
                    ),
                  if (!_loading && songs.isNotEmpty && _continuation == null && !_loadingMore)
                    SliverToBoxAdapter(child: _EndOfLine(songs: songs)),
                  ],
                ),
              ),
              SliverToBoxAdapter(child: SizedBox(height: MusicSizes.bottomPadding(context))),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: DetailTopBar(scroll: _scroll, title: _title, background: bg),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.cover,
    required this.liked,
    required this.title,
    required this.creator,
    required this.onCreator,
    required this.stats,
    required this.accent,
    required this.onPlay,
    required this.onShuffle,
    required this.onRadio,
    this.onDelete,
  });

  final String? cover;
  final bool liked;
  final String title;
  final String? creator;
  final VoidCallback? onCreator;
  final String stats;
  final Color? accent;
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;
  final VoidCallback? onRadio;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // landscape and wide screens put the cover beside the title, so the songs show sooner
    final wide = OctoLayout.isWide(media.size);
    final size = wide ? math.min(media.size.height * 0.45, 240.0) : math.min(media.size.width * 0.62, 280.0);
    final a = accent == null ? const Color(0xFF2A2A2A) : Color.lerp(accent, Colors.black, 0.3)!;
    const actions = 44.0;
    final art = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(MusicSizes.cardRadius),
        boxShadow: const [BoxShadow(color: Color(0x73000000), blurRadius: 30, offset: Offset(0, 14))],
      ),
      child: liked
          ? LikedArt(size: size, radius: MusicSizes.cardRadius)
          : Art.square(url: cover, size: size, radius: MusicSizes.cardRadius),
    );
    final info = <Widget>[
      Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: mText(26, 30, weight: FontWeight.w700, tracking: -0.06, color: Colors.white),
      ),
      if (creator != null && creator!.isNotEmpty) ...[
        const SizedBox(height: 4),
        GestureDetector(
          onTap: onCreator,
          child: Text(
            creator!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: mText(15, 18, weight: FontWeight.w700, tracking: -0.04, color: const Color(0xE0FFFFFF)),
          ),
        ),
      ],
      if (stats.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(stats, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.stats),
      ],
      const SizedBox(height: 16),
      // wraps the last action onto a second line on narrow screens with large text
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          LightPill(label: 'Play', icon: Icons.play_arrow_rounded, onTap: onPlay, height: actions),
          CircleAction(icon: Icons.shuffle_rounded, semanticLabel: 'Shuffle', onTap: onShuffle, size: actions),
          if (onRadio != null)
            CircleAction(icon: Icons.sensors_rounded, semanticLabel: 'Radio', onTap: onRadio, size: actions),
          if (onDelete != null)
            CircleAction(
              icon: Icons.delete_outline_rounded,
              semanticLabel: 'Delete playlist',
              onTap: onDelete,
              size: actions,
            ),
        ],
      ),
    ];
    return DecoratedBox(
      // ui-reference.md section 8: black 25% into the accent at 70% by 0.85, melting into the list
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.85, 1],
          colors: [Colors.black.withValues(alpha: 0.25), a.withValues(alpha: 0.7), a.withValues(alpha: 0)],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, media.padding.top + 64, 24, 28),
        child: ContentWidth(
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    art,
                    const SizedBox(width: 24),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: info)),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Center(child: art), const SizedBox(height: 22), ...info],
                ),
        ),
      ),
    );
  }
}
class _Description extends StatefulWidget {
  const _Description({required this.text});

  final String text;

  @override
  State<_Description> createState() => _DescriptionState();
}

class _DescriptionState extends State<_Description> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _open = !_open),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
        child: Text(
          widget.text,
          maxLines: _open ? null : 2,
          overflow: _open ? TextOverflow.visible : TextOverflow.ellipsis,
          style: mText(13, 18, weight: FontWeight.w500, tracking: -0.01, color: const Color(0xBDFFFFFF)),
        ),
      ),
    );
  }
}

/// Mochy's receipt footer: N SONGS . END OF LINE . N MINUTES between two rules.
class _EndOfLine extends StatelessWidget {
  const _EndOfLine({required this.songs});

  final List<SongItem> songs;

  @override
  Widget build(BuildContext context) {
    final seconds = songs.fold<int>(0, (sum, s) => sum + (s.durationSec ?? 0));
    final minutes = (seconds + 30) ~/ 60;
    const small = TextStyle(fontFamily: 'monospace', fontSize: 8.5, letterSpacing: 0.34, color: Color(0x99FFFFFF));
    const center = TextStyle(fontFamily: 'monospace', fontSize: 10, letterSpacing: 4.2, color: Color(0xC7FFFFFF));
    Widget rule() => Container(height: 0.75, color: const Color(0x3DFFFFFF));
    return Padding(
      padding: const EdgeInsets.fromLTRB(MusicSizes.inset, 18, MusicSizes.inset, 6),
      child: Column(
        children: [
          rule(),
          SizedBox(
            height: 25,
            child: Row(
              children: [
                Expanded(child: Text('${songs.length} ${songs.length == 1 ? 'SONG' : 'SONGS'}', style: small)),
                const Text('END OF LINE', style: center),
                Expanded(
                  child: Text(
                    '$minutes ${minutes == 1 ? 'MINUTE' : 'MINUTES'}',
                    textAlign: TextAlign.end,
                    style: small,
                  ),
                ),
              ],
            ),
          ),
          rule(),
        ],
      ),
    );
  }
}
