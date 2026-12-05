/// The music catalogue: InnerTube calls (WEB_REMIX) turned into models.
///
/// A port of the browse/search/next half of mochy:providers/innertube/.../YouTube.kt.
/// Errors surface as `DioException` (HTTP and transport) or
/// [FormatException] (an answer without the fields a page needs).
library;

import 'innertube/innertube.dart';
import 'innertube/json_path.dart';
import 'innertube/parsers.dart';
import 'models.dart';

class MusicRepository {
  MusicRepository(this._it);

  final InnerTube _it;

  /// How long to wait before asking `sw.js_data` again after it failed.
  static const Duration visitorRetryDelay = Duration(minutes: 1);

  /// Album tracks are paged 100 at a time; YouTube.kt `albumSongs` stops
  /// after 50 requests, which is far more than any album needs.
  static const int maxAlbumPages = 20;

  DateTime? _visitorFailedAt;

  InnerTube get innerTube => _it;

  /// Makes sure the web visitor id is known before a call, so answers are
  /// consistent between calls. A failure is not fatal: the call goes out
  /// without one, and `sw.js_data` is not asked again for a minute.
  Future<void> _ensureVisitor() async {
    final v = _it.visitorData;
    if (v != null && v.isNotEmpty) return;
    final failedAt = _visitorFailedAt;
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < visitorRetryDelay) {
      return;
    }
    try {
      await _it.ensureVisitorData();
      _visitorFailedAt = null;
    } on Exception {
      _visitorFailedAt = DateTime.now();
    }
  }

  /// The home feed (`FEmusic_home`), optionally filtered by a chip's
  /// [params], or its next page when [continuation] is given.
  Future<HomePage> home({String? continuation, String? params}) async {
    await _ensureVisitor();
    if (continuation != null) {
      return parseHomeContinuation(
        await _it.browse(continuation: continuation),
      );
    }
    return parseHome(
      await _it.browse(browseId: 'FEmusic_home', params: params),
    );
  }

  /// The charts page's shelves (`FEmusic_charts`) for the content country.
  /// Params are Mochy's (YouTube.kt `getChartsPage`).
  Future<List<HomeSection>> charts() async {
    await _ensureVisitor();
    return parseCharts(
      await _it.browse(browseId: 'FEmusic_charts', params: 'ggMGCgQIgAQ%3D'),
    );
  }

  /// Query suggestions for what has been typed so far.
  Future<List<String>> suggestions(String query) async {
    if (query.trim().isEmpty) return const [];
    await _ensureVisitor();
    return parseSuggestions(await _it.suggestions(query));
  }

  /// The unfiltered search: top result and one shelf per kind.
  Future<SearchSummary> searchSummary(String query) async {
    await _ensureVisitor();
    return parseSearchSummary(await _it.search(query: query));
  }

  /// A filtered search, or its next page when [continuation] is given.
  Future<SearchPage> search(
    String query,
    SearchFilter filter, {
    String? continuation,
  }) async {
    await _ensureVisitor();
    if (continuation != null) {
      return parseSearchContinuation(
        await _it.search(continuation: continuation),
      );
    }
    return parseSearch(await _it.search(query: query, params: filter.params));
  }

  /// An album by browse id (`MPREb_...`). The tracks come from the album
  /// page itself; when it has none, they are read from the album's
  /// `VL{playlistId}` playlist like YouTube.kt `albumSongs`.
  Future<AlbumPage> album(String browseId) async {
    await _ensureVisitor();
    final page = parseAlbum(await _it.browse(browseId: browseId), browseId);
    final playlistId = page.album.playlistId;
    if (page.songs.isNotEmpty || playlistId == null) return page;
    return AlbumPage(
      album: page.album,
      songs: await _albumSongsFromPlaylist(playlistId, page.album),
      description: page.description,
    );
  }

  Future<List<SongItem>> _albumSongsFromPlaylist(
    String playlistId,
    AlbumItem album,
  ) async {
    final json = await _it.browse(browseId: 'VL$playlistId');
    final shelf = jMap(json, const [
      'contents',
      'twoColumnBrowseResultsRenderer',
      'secondaryContents',
      'sectionListRenderer',
      'contents',
      0,
      'musicPlaylistShelfRenderer',
    ]);
    final songs = albumTracksFrom(jList(shelf, const ['contents']), album);
    var continuation =
        continuationItemToken(jList(shelf, const ['contents'])) ??
        continuationFrom(shelf?['continuations']);
    final seen = <String>{};
    for (var i = 0; i < maxAlbumPages && continuation != null; i++) {
      if (!seen.add(continuation)) break;
      final next = await _it.browse(continuation: continuation);
      final items = jList(next, const [
        'onResponseReceivedActions',
        0,
        'appendContinuationItemsAction',
        'continuationItems',
      ]);
      final page = albumTracksFrom(items, album);
      if (page.isEmpty) break;
      songs.addAll(page);
      continuation =
          continuationItemToken(items) ??
          continuationFrom(
            jList(next, const [
              'continuationContents',
              'musicPlaylistShelfContinuation',
              'continuations',
            ]),
          );
    }
    return songs;
  }

  /// A playlist by id (with or without the `VL` prefix), or the next page of
  /// its songs when [continuation] is given. A continuation page carries no
  /// header, so only [PlaylistItem.id] is filled in then.
  Future<PlaylistPage> playlist(
    String playlistId, {
    String? continuation,
  }) async {
    await _ensureVisitor();
    final id = playlistId.startsWith('VL')
        ? playlistId.substring(2)
        : playlistId;
    if (continuation != null) {
      return parsePlaylistContinuation(
        await _it.browse(continuation: continuation),
        id,
      );
    }
    return parsePlaylist(await _it.browse(browseId: 'VL$id'), id);
  }

  /// An artist page by channel id (`UC...`).
  Future<ArtistPage> artist(String channelId) async {
    await _ensureVisitor();
    return parseArtist(await _it.browse(browseId: channelId), channelId);
  }

  /// The watch queue for [videoId] (a radio when [playlistId] is
  /// `RDAMVM{videoId}`), or its next page when [continuation] is given.
  ///
  /// When the queue ends in an automix preview, the automix is fetched and
  /// appended without the songs already queued, like YouTube.kt `next`.
  Future<NextResult> next(
    String videoId, {
    String? playlistId,
    String? params,
    String? continuation,
  }) async {
    await _ensureVisitor();
    final first = parseNext(
      await _it.next(
        videoId: videoId,
        playlistId: playlistId,
        params: params,
        continuation: continuation,
      ),
    );
    final automix = first.automix;
    if (automix == null || continuation != null) return first.result;

    final NextResult mix;
    try {
      mix = parseNext(
        await _it.next(
          videoId: automix.videoId,
          playlistId: automix.playlistId,
          params: automix.params,
        ),
      ).result;
    } on Exception {
      // The queue itself is fine; only its endless tail is missing.
      return first.result;
    }
    final base = first.result;
    final known = {for (final s in base.items) s.id};
    return NextResult(
      title: base.title,
      items: [
        ...base.items,
        for (final s in mix.items)
          if (!known.contains(s.id)) s,
      ],
      currentIndex: base.currentIndex,
      continuation: mix.continuation,
      lyricsBrowseId: base.lyricsBrowseId,
      lyricsParams: base.lyricsParams,
      relatedBrowseId: base.relatedBrowseId,
    );
  }

  /// YouTube Music's own (unsynced) lyrics from the `next` lyrics tab
  /// ([NextResult.lyricsBrowseId] and [NextResult.lyricsParams]). Null when
  /// the song has none.
  Future<String?> lyricsPlain(String browseId, {String? params}) async {
    await _ensureVisitor();
    return parseLyrics(await _it.browse(browseId: browseId, params: params));
  }
}
