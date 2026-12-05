// Records live InnerTube responses into test/music/fixtures/.
//
// Not part of the normal test run. To re-record everything:
//   $env:OCTO_RECORD_FIXTURES = '1'
//   flutter test test/music/tool/record_fixtures_test.dart --plain-name "record InnerTube fixtures"
//
// It runs under `flutter test` rather than `dart run` because the InnerTube
// client imports native_dio_adapter, which depends on Flutter.
@Tags(['network', 'record'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/innertube/innertube.dart';
import 'package:octo/music/innertube/parsers.dart';
import 'package:octo/music/models.dart';

const _dir = 'test/music/fixtures';

bool get _enabled => Platform.environment['OCTO_RECORD_FIXTURES'] == '1';

void _save(String name, Object json) {
  final f = File('$_dir/$name');
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(jsonEncode(json));
  // ignore: avoid_print
  print('saved $name (${f.lengthSync()} bytes)');
}

/// Depth-first search for maps matching [test].
Iterable<Map<String, dynamic>> _maps(Object? node) sync* {
  if (node is Map<String, dynamic>) {
    yield node;
    for (final v in node.values) {
      yield* _maps(v);
    }
  } else if (node is List) {
    for (final v in node) {
      yield* _maps(v);
    }
  }
}

String? _pageType(Map<String, dynamic> browseEndpoint) {
  final cfg = browseEndpoint['browseEndpointContextSupportedConfigs'];
  if (cfg is! Map) return null;
  final music = cfg['browseEndpointContextMusicConfig'];
  return music is Map ? music['pageType'] as String? : null;
}

List<String> _browseIds(Object? json, String pageType, {String? prefix}) {
  final out = <String>[];
  for (final m in _maps(json)) {
    final be = m['browseEndpoint'];
    if (be is Map<String, dynamic> && _pageType(be) == pageType) {
      final id = be['browseId'] as String?;
      if (id != null &&
          (prefix == null || id.startsWith(prefix)) &&
          !out.contains(id)) {
        out.add(id);
      }
    }
  }
  return out;
}

String? _firstContinuation(Object? json) {
  for (final m in _maps(json)) {
    final ncd = m['nextContinuationData'] ?? m['nextRadioContinuationData'];
    if (ncd is Map && ncd['continuation'] is String) {
      return ncd['continuation'] as String;
    }
    final cir = m['continuationItemRenderer'];
    if (cir is Map) {
      final token =
          ((cir['continuationEndpoint'] as Map?)?['continuationCommand']
              as Map?)?['token'];
      if (token is String) return token;
    }
  }
  return null;
}

/// Records playlist.json and playlist_continuation.json from the first of
/// [browseIds] (`VL...`) whose songs shelf has a continuation, that is a
/// playlist with more than one page of songs. The section list's own
/// continuation (related shelves) does not count.
Future<void> _recordPlaylist(InnerTube it, List<String> browseIds) async {
  Map<String, dynamic>? first;
  for (final browseId in browseIds.take(8)) {
    final page = await it.browse(browseId: browseId);
    first ??= page;
    final id = browseId.substring(2);
    final continuation = parsePlaylist(page, id).continuation;
    if (continuation != null) {
      _save('playlist.json', page);
      _save(
        'playlist_continuation.json',
        await it.browse(continuation: continuation),
      );
      return;
    }
  }
  if (first != null) _save('playlist.json', first);
  // ignore: avoid_print
  print('no playlist with a songs continuation among $browseIds');
}

void main() {
  test(
    'record InnerTube fixtures',
    () async {
      final it = InnerTube();
      addTearDown(it.close);

      final sw = await it.dio.get<String>(
        'https://music.youtube.com/sw.js_data',
      );
      File('$_dir/sw_js_data.txt')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(sw.data!);
      it.visitorData = InnerTube.parseSwJsData(sw.data!);

      final home = await it.browse(browseId: 'FEmusic_home');
      _save('home.json', home);
      final homeCont = _firstContinuation(home);
      if (homeCont != null) {
        _save(
          'home_continuation.json',
          await it.browse(continuation: homeCont),
        );
      }

      _save('suggestions.json', await it.suggestions('daft p'));

      const q = 'daft punk';
      _save('search_summary.json', await it.search(query: q));

      final songs = await it.search(
        query: q,
        params: SearchFilter.songs.params,
      );
      _save('search_songs.json', songs);
      final songsCont = _firstContinuation(songs);
      if (songsCont != null) {
        _save(
          'search_songs_continuation.json',
          await it.search(continuation: songsCont),
        );
      }
      _save(
        'search_videos.json',
        await it.search(query: q, params: SearchFilter.videos.params),
      );
      final albums = await it.search(
        query: q,
        params: SearchFilter.albums.params,
      );
      _save('search_albums.json', albums);
      final artists = await it.search(
        query: q,
        params: SearchFilter.artists.params,
      );
      _save('search_artists.json', artists);
      final playlists = await it.search(
        query: q,
        params: SearchFilter.featuredPlaylists.params,
      );
      _save('search_playlists.json', playlists);

      final albumId = _browseIds(
        albums,
        'MUSIC_PAGE_TYPE_ALBUM',
        prefix: 'MPRE',
      ).first;
      _save('album.json', await it.browse(browseId: albumId));

      final artistId = _browseIds(
        artists,
        'MUSIC_PAGE_TYPE_ARTIST',
        prefix: 'UC',
      ).first;
      _save('artist.json', await it.browse(browseId: artistId));

      // Prefer a playlist long enough to have a songs continuation.
      final playlistIds = _browseIds(
        playlists,
        'MUSIC_PAGE_TYPE_PLAYLIST',
        prefix: 'VL',
      );
      await _recordPlaylist(it, playlistIds);

      String? videoId;
      for (final m in _maps(songs)) {
        final pid = m['playlistItemData'];
        if (pid is Map && pid['videoId'] is String) {
          videoId = pid['videoId'] as String;
          break;
        }
      }
      final next = await it.next(
        videoId: videoId,
        playlistId: 'RDAMVM$videoId',
      );
      _save('next.json', next);
      final nextCont = _firstContinuation(next);
      if (nextCont != null) {
        _save(
          'next_continuation.json',
          await it.next(
            videoId: videoId,
            playlistId: 'RDAMVM$videoId',
            continuation: nextCont,
          ),
        );
      }

      final lyricsIds = _browseIds(next, 'MUSIC_PAGE_TYPE_TRACK_LYRICS');
      if (lyricsIds.isNotEmpty) {
        Map<String, dynamic>? lyricsEndpoint;
        for (final m in _maps(next)) {
          final be = m['browseEndpoint'];
          if (be is Map<String, dynamic> && be['browseId'] == lyricsIds.first) {
            lyricsEndpoint = be;
            break;
          }
        }
        _save(
          'lyrics.json',
          await it.browse(
            browseId: lyricsIds.first,
            params: lyricsEndpoint?['params'] as String?,
          ),
        );
      }
    },
    skip: _enabled ? false : 'set OCTO_RECORD_FIXTURES=1 to re-record',
    timeout: const Timeout(Duration(minutes: 3)),
  );

  // Re-records only the playlist fixtures:
  //   flutter test test/music/tool/record_fixtures_test.dart --plain-name "record playlist fixtures"
  test(
    'record playlist fixtures',
    () async {
      final it = InnerTube();
      addTearDown(it.close);
      await it.ensureVisitorData();
      final playlists = await it.search(
        query: 'daft punk',
        params: SearchFilter.featuredPlaylists.params,
      );
      await _recordPlaylist(
        it,
        _browseIds(playlists, 'MUSIC_PAGE_TYPE_PLAYLIST', prefix: 'VL'),
      );
    },
    skip: _enabled ? false : 'set OCTO_RECORD_FIXTURES=1 to re-record',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
