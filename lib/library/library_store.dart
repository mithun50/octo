import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../music/models.dart';

/// JSON for a [SongItem], so the library can keep songs without a database yet.
Map<String, dynamic> songToJson(SongItem s) => {
      'id': s.id,
      'title': s.title,
      'artists': [
        for (final a in s.artists) {'name': a.name, 'id': ?a.id},
      ],
      if (s.album != null) 'album': {'name': s.album!.name, 'id': s.album!.id},
      'dur': ?s.durationSec,
      'thumb': ?s.thumbnail,
      if (s.explicit) 'explicit': true,
      if (s.isVideo) 'video': true,
    };

SongItem songFromJson(Map<String, dynamic> j) => SongItem(
      id: j['id'] as String,
      title: j['title'] as String? ?? '',
      artists: [
        for (final a in (j['artists'] as List? ?? const []))
          ArtistRef((a as Map)['name'] as String? ?? '', a['id'] as String?),
      ],
      album: j['album'] is Map
          ? AlbumRef((j['album'] as Map)['name'] as String? ?? '', (j['album'] as Map)['id'] as String? ?? '')
          : null,
      durationSec: j['dur'] as int?,
      thumbnail: j['thumb'] as String?,
      explicit: j['explicit'] == true,
      isVideo: j['video'] == true,
    );

/// One listen: a song played for at least 30 s (or to the end).
@immutable
class ListenEvent {
  const ListenEvent(this.song, this.at, this.playedMs);
  final SongItem song;
  final DateTime at;
  final int playedMs;

  Map<String, dynamic> toJson() => {'song': songToJson(song), 'at': at.millisecondsSinceEpoch, 'ms': playedMs};
  static ListenEvent fromJson(Map<String, dynamic> j) => ListenEvent(
        songFromJson((j['song'] as Map).cast<String, dynamic>()),
        DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
        j['ms'] as int? ?? 0,
      );
}

/// A song dropped in its first seconds. Recommendations leave it out for two weeks.
@immutable
class SkipEvent {
  const SkipEvent(this.songId, this.artists, this.at);
  final String songId;
  final List<String> artists;
  final DateTime at;

  Map<String, dynamic> toJson() => {'id': songId, 'artists': artists, 'at': at.millisecondsSinceEpoch};
  static SkipEvent fromJson(Map<String, dynamic> j) => SkipEvent(
        j['id'] as String,
        [for (final a in (j['artists'] as List? ?? const [])) if (a is String) a],
        DateTime.fromMillisecondsSinceEpoch(j['at'] as int? ?? 0),
      );
}

/// An artist the user follows, or picked during onboarding.
@immutable
class FollowedArtist {
  const FollowedArtist(this.id, this.name, this.thumbnail, this.at);
  final String id;
  final String name;
  final String? thumbnail;
  final DateTime at;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'thumb': ?thumbnail, 'at': at.millisecondsSinceEpoch};
  static FollowedArtist fromJson(Map<String, dynamic> j) => FollowedArtist(
        j['id'] as String,
        j['name'] as String? ?? '',
        j['thumb'] as String?,
        DateTime.fromMillisecondsSinceEpoch(j['at'] as int? ?? 0),
      );
}

/// A movie or show saved from a provider.
@immutable
class WatchlistEntry {
  const WatchlistEntry({required this.author, required this.provider, required this.link, required this.title, required this.image, required this.at});
  final String author, provider, link, title, image;
  final DateTime at;

  String get key => '$author|$provider|$link';
  Map<String, dynamic> toJson() =>
      {'author': author, 'provider': provider, 'link': link, 'title': title, 'image': image, 'at': at.millisecondsSinceEpoch};
  static WatchlistEntry fromJson(Map<String, dynamic> j) => WatchlistEntry(
        author: j['author'] as String,
        provider: j['provider'] as String,
        link: j['link'] as String,
        title: j['title'] as String? ?? '',
        image: j['image'] as String? ?? '',
        at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int? ?? 0),
      );
}

/// A playlist kept on the device: imported from another service, by link or file.
@immutable
class LibraryPlaylist {
  const LibraryPlaylist({
    required this.id,
    required this.name,
    required this.songs,
    required this.at,
    this.cover,
    this.source,
    this.url,
  });

  final String id;
  final String name;
  final List<SongItem> songs;
  final DateTime at;

  /// The playlist's own cover on its service; the first song's cover stands in without one.
  final String? cover;

  /// The key of the service it came from (`ImportSource.key`), null for a plain file.
  final String? source;

  /// The share link it was read from. Importing the same link again replaces the playlist.
  final String? url;

  String? get artwork => cover ?? (songs.isEmpty ? null : songs.first.thumbnail);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'songs': [for (final s in songs) songToJson(s)],
        'at': at.millisecondsSinceEpoch,
        'cover': ?cover,
        'source': ?source,
        'url': ?url,
      };

  static LibraryPlaylist fromJson(Map<String, dynamic> j) => LibraryPlaylist(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        songs: [
          for (final s in (j['songs'] as List? ?? const []))
            if (s is Map && s['id'] is String) songFromJson(s.cast<String, dynamic>()),
        ],
        at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int? ?? 0),
        cover: j['cover'] as String?,
        source: j['source'] as String?,
        url: j['url'] as String?,
      );
}

/// The whole local library. Immutable; [LibraryStore] publishes a new one on every change.
@immutable
class LibraryState {
  const LibraryState({
    this.liked = const [],
    this.history = const [],
    this.artists = const [],
    this.watchlist = const [],
    this.searches = const [],
    this.skips = const [],
    this.playlists = const [],
  });

  /// Imported playlists, newest first.
  final List<LibraryPlaylist> playlists;

  /// Early skips, newest first, at most [LibraryStore.maxSkips].
  final List<SkipEvent> skips;

  /// Newest first.
  final List<SongItem> liked;

  /// Newest first, at most [LibraryStore.maxHistory].
  final List<ListenEvent> history;
  final List<FollowedArtist> artists;
  final List<WatchlistEntry> watchlist;

  /// Music search history, newest first.
  final List<String> searches;

  bool isLiked(String id) => liked.any((s) => s.id == id);
  bool follows(String artistId) => artists.any((a) => a.id == artistId);
  bool inWatchlist(String key) => watchlist.any((w) => w.key == key);

  LibraryPlaylist? playlist(String id) {
    for (final p in playlists) {
      if (p.id == id) return p;
    }
    return null;
  }

  int get totalListenMs => history.fold(0, (sum, e) => sum + e.playedMs);

  /// Distinct songs in the order they were last played.
  List<SongItem> get recentSongs {
    final seen = <String>{};
    return [for (final e in history) if (seen.add(e.song.id)) e.song];
  }

  LibraryState copyWith({
    List<SongItem>? liked,
    List<ListenEvent>? history,
    List<FollowedArtist>? artists,
    List<WatchlistEntry>? watchlist,
    List<String>? searches,
    List<SkipEvent>? skips,
    List<LibraryPlaylist>? playlists,
  }) =>
      LibraryState(
        liked: liked ?? this.liked,
        history: history ?? this.history,
        artists: artists ?? this.artists,
        watchlist: watchlist ?? this.watchlist,
        searches: searches ?? this.searches,
        skips: skips ?? this.skips,
        playlists: playlists ?? this.playlists,
      );

  Map<String, dynamic> toJson() => {
        'v': 1,
        'liked': [for (final s in liked) songToJson(s)],
        'history': [for (final e in history) e.toJson()],
        'artists': [for (final a in artists) a.toJson()],
        'watchlist': [for (final w in watchlist) w.toJson()],
        'searches': searches,
        'skips': [for (final s in skips) s.toJson()],
        'playlists': [for (final p in playlists) p.toJson()],
      };

  static LibraryState fromJson(Map<String, dynamic> j) {
    List<T> list<T>(String key, T Function(Map<String, dynamic>) f) {
      final out = <T>[];
      for (final e in (j[key] as List? ?? const [])) {
        try {
          out.add(f((e as Map).cast<String, dynamic>()));
        } catch (_) {
          // one damaged entry never loses the rest of the library
        }
      }
      return out;
    }

    return LibraryState(
      liked: list('liked', songFromJson),
      history: list('history', ListenEvent.fromJson),
      artists: list('artists', FollowedArtist.fromJson),
      watchlist: list('watchlist', WatchlistEntry.fromJson),
      searches: [for (final s in (j['searches'] as List? ?? const [])) if (s is String) s],
      skips: list('skips', SkipEvent.fromJson),
      playlists: list('playlists', LibraryPlaylist.fromJson),
    );
  }
}

/// Persists the library as one JSON file in app support storage, written at most every 400 ms.
class LibraryStore extends Notifier<LibraryState> {
  static const maxHistory = 2000;
  static const maxSearches = 30;

  /// Set by tests to keep everything in memory.
  static bool inMemory = false;

  static const maxSkips = 200;

  File? _file;
  Timer? _saveTimer;

  /// False until the file has been read (or found missing or unreadable). Nothing is written
  /// before that, so a slow or failed load can never replace the library with an empty one.
  bool _loaded = false;
  bool _dirty = false;
  Future<void> _writing = Future.value();

  @override
  LibraryState build() {
    if (!inMemory) _load();
    ref.onDispose(() {
      // a change waiting for its 400 ms is written now
      if (_saveTimer?.isActive ?? false) {
        _saveTimer!.cancel();
        _save();
      }
    });
    return const LibraryState();
  }

  Future<void> _load() async {
    File? file;
    try {
      final dir = await getApplicationSupportDirectory();
      file = File('${dir.path}${Platform.pathSeparator}library.json');
      _file = file;
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) throw const FormatException('library.json is not an object');
        final loaded = LibraryState.fromJson(decoded.cast<String, dynamic>());
        // anything recorded before the file finished loading is kept on top
        final now = state;
        state = loaded.copyWith(
          liked: [...now.liked, ...loaded.liked.where((s) => !now.isLiked(s.id))],
          history: [...now.history, ...loaded.history],
          artists: [...now.artists, ...loaded.artists.where((a) => !now.follows(a.id))],
          watchlist: [...now.watchlist, ...loaded.watchlist.where((w) => !now.inWatchlist(w.key))],
          searches: [...now.searches, ...loaded.searches.where((s) => !now.searches.contains(s))],
          skips: [...now.skips, ...loaded.skips],
          playlists: [...now.playlists, ...loaded.playlists.where((p) => now.playlist(p.id) == null)],
        );
      }
    } catch (e) {
      debugPrint('library load failed: $e');
      // keep the unreadable file beside the new one instead of writing over it
      try {
        if (file != null && await file.exists()) await file.copy('${file.path}.bak');
      } catch (_) {}
    }
    _loaded = true;
    if (_dirty) _save();
  }

  void _changed(LibraryState next) {
    state = next;
    if (inMemory) return;
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _save);
  }

  /// One write at a time: each waits for the one before, then writes the newest state.
  Future<void> _save() {
    final file = _file;
    if (file == null || !_loaded) return Future.value();
    _dirty = false;
    final text = jsonEncode(state.toJson());
    return _writing = _writing.then((_) async {
      try {
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(file.path);
      } catch (e) {
        debugPrint('library save failed: $e');
      }
    });
  }

  void toggleLike(SongItem song) {
    final liked = state.isLiked(song.id)
        ? state.liked.where((s) => s.id != song.id).toList()
        : [song, ...state.liked];
    _changed(state.copyWith(liked: liked));
  }

  /// Adds [songs] to the liked songs, in their order, on top. Songs already liked stay put.
  /// Returns how many were new.
  int likeAll(List<SongItem> songs) {
    final seen = {for (final s in state.liked) s.id};
    final fresh = [for (final s in songs) if (seen.add(s.id)) s];
    if (fresh.isNotEmpty) _changed(state.copyWith(liked: [...fresh, ...state.liked]));
    return fresh.length;
  }

  /// Saves [playlist] on top. One read from the same link before is replaced, keeping its id.
  /// With [keepOld] (an import that was stopped or had failed searches) the songs the old one
  /// had and the new one lacks are kept after the new ones, so a partial run never shrinks it.
  LibraryPlaylist savePlaylist(LibraryPlaylist playlist, {bool keepOld = false}) {
    final url = playlist.url;
    LibraryPlaylist? old;
    if (url != null) {
      for (final p in state.playlists) {
        if (p.url == url) old = p;
      }
    }
    final saved = old == null
        ? playlist
        : LibraryPlaylist(
            id: old.id,
            name: playlist.name,
            songs: keepOld ? _merged(playlist.songs, old.songs) : playlist.songs,
            at: playlist.at,
            cover: playlist.cover,
            source: playlist.source,
            url: url,
          );
    _changed(state.copyWith(playlists: [saved, ...state.playlists.where((p) => p.id != saved.id)]));
    return saved;
  }

  static List<SongItem> _merged(List<SongItem> fresh, List<SongItem> old) {
    final seen = {for (final s in fresh) s.id};
    return [...fresh, for (final s in old) if (seen.add(s.id)) s];
  }

  void deletePlaylist(String id) => _changed(state.copyWith(playlists: state.playlists.where((p) => p.id != id).toList()));

  void recordListen(SongItem song, int playedMs) {
    final history = [ListenEvent(song, DateTime.now(), playedMs), ...state.history];
    _changed(state.copyWith(history: history.length > maxHistory ? history.sublist(0, maxHistory) : history));
  }

  /// [song] was dropped in its first seconds.
  void recordSkip(SongItem song) {
    final skips = [SkipEvent(song.id, [for (final a in song.artists) a.name], DateTime.now()), ...state.skips];
    _changed(state.copyWith(skips: skips.length > maxSkips ? skips.sublist(0, maxSkips) : skips));
  }

  void clearHistory() => _changed(state.copyWith(history: const []));

  void follow(ArtistItem artist) {
    if (state.follows(artist.id)) return;
    _changed(state.copyWith(artists: [FollowedArtist(artist.id, artist.title, artist.thumbnail, DateTime.now()), ...state.artists]));
  }

  void unfollow(String artistId) => _changed(state.copyWith(artists: state.artists.where((a) => a.id != artistId).toList()));

  void setArtists(List<ArtistItem> artists) => _changed(state.copyWith(artists: [
        for (final a in artists) FollowedArtist(a.id, a.title, a.thumbnail, DateTime.now()),
      ]));

  void toggleWatchlist(WatchlistEntry entry) {
    final list = state.inWatchlist(entry.key)
        ? state.watchlist.where((w) => w.key != entry.key).toList()
        : [entry, ...state.watchlist];
    _changed(state.copyWith(watchlist: list));
  }

  void addSearch(String query) {
    final q = query.trim();
    if (q.isEmpty) return;
    final list = [q, ...state.searches.where((s) => s.toLowerCase() != q.toLowerCase())];
    _changed(state.copyWith(searches: list.take(maxSearches).toList()));
  }

  void removeSearch(String query) => _changed(state.copyWith(searches: state.searches.where((s) => s != query).toList()));
}

final libraryProvider = NotifierProvider<LibraryStore, LibraryState>(LibraryStore.new);
