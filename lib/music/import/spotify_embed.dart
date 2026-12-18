/// Reads public Spotify playlists, albums and tracks from the embed player
/// page (`open.spotify.com/embed/...`), the one websites show in a frame. It
/// needs no account or key.
///
/// The page is not a documented API: it hands out at most the first 100
/// tracks, without albums, and Spotify may change it. Everything that knows
/// its shape is in this file.
library;

import 'dart:convert';

import 'package:dio/dio.dart';

import '../innertube/http.dart';
import '../innertube/json_path.dart';
import 'import_link.dart';
import 'import_models.dart';

class SpotifyEmbed {
  SpotifyEmbed({Dio? dio})
    : _dio =
          dio ??
          createMusicDio(
            connectTimeout: const Duration(seconds: 8),
            receiveTimeout: const Duration(seconds: 12),
          );

  final Dio _dio;

  /// A desktop browser's name gets a page without the song count.
  static const String userAgent = 'Octo (Android)';

  static const String changedMessage =
      "Spotify's page looks different than before, so Octo can't read it. "
      'Importing a CSV file still works.';

  static final RegExp _nextData = RegExp(
    r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>',
    dotAll: true,
  );
  static final RegExp _songCount = RegExp(
    r'<meta[^>]*music:song_count[^>]*content="(\d+)"',
  );

  Future<ImportSource> load(ImportLink link) async {
    final type = switch (link.kind) {
      ImportLinkKind.spotifyPlaylist => 'playlist',
      ImportLinkKind.spotifyAlbum => 'album',
      ImportLinkKind.spotifyTrack => 'track',
      _ => throw ArgumentError.value(link, 'link', 'not a Spotify item'),
    };
    final source = parse(
      await _get('https://open.spotify.com/embed/$type/${link.id}'),
    );
    if (link.kind == ImportLinkKind.spotifyTrack || source.tracks.length < 100) {
      return source;
    }
    // Exactly the limit: ask the public page how many there really are.
    int? total;
    try {
      total = parseSongCount(
        await _get('https://open.spotify.com/$type/${link.id}'),
      );
    } on Exception {
      total = null;
    }
    return ImportSource(
      name: source.name,
      author: source.author,
      cover: source.cover,
      tracks: source.tracks,
      total: total,
    );
  }

  /// Opens a `spotify.link` address and returns the link behind it.
  Future<ImportLink> expand(String url) async {
    final body = await _get(url);
    final link = ImportLink.parse(body);
    if (link == null || link.kind == ImportLinkKind.spotifyShort) {
      throw const ImportException(
        "Couldn't open that short link. Open it in a browser and paste the "
        'open.spotify.com address instead.',
      );
    }
    return link;
  }

  Future<String> _get(String url) async {
    try {
      final resp = await _dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: const {'User-Agent': userAgent, 'Accept': 'text/html'},
        ),
      );
      return resp.data ?? '';
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 429) {
        throw const ImportException(
          'Spotify is limiting requests from this network. Try again in a few minutes.',
        );
      }
      if (status != null) {
        throw const ImportException(
          "Spotify wouldn't open that link. Check that it is public.",
        );
      }
      rethrow;
    }
  }

  static int? parseSongCount(String html) =>
      int.tryParse(_songCount.firstMatch(html)?.group(1) ?? '');

  static ImportSource parse(String html) {
    final Object? json;
    try {
      json = jsonDecode(_nextData.firstMatch(html)?.group(1) ?? '');
    } on FormatException {
      throw const ImportException(changedMessage);
    }
    final props = jMap(json, const ['props', 'pageProps']);
    // A missing or private playlist is an HTTP 200 with the status inside.
    if (jInt(props, const ['status']) != null) {
      throw const ImportException(
        "Spotify can't show that link. Make the playlist public first "
        '(three dots, then "Add to profile" or "Make public").',
      );
    }
    final entity = jMap(props, const ['state', 'data', 'entity']);
    final name = jStr(entity, const ['name']);
    if (entity == null || name == null) {
      throw const ImportException(changedMessage);
    }

    if (entity['type'] == 'track') {
      final artists = [
        for (final a in jMaps(entity, const ['artists'])) ?jStr(a, const ['name']),
      ];
      return ImportSource(
        name: name,
        author: artists.join(', '),
        cover: _cover(entity),
        tracks: [
          ImportTrack(
            title: name,
            artists: artists,
            durationSec: _seconds(entity),
            explicit: entity['isExplicit'] == true,
          ),
        ],
      );
    }

    if (entity['trackList'] is! List) throw const ImportException(changedMessage);
    return ImportSource(
      name: name,
      author: jStr(entity, const ['subtitle']),
      cover: _cover(entity),
      tracks: [
        for (final t in jMaps(entity, const ['trackList']))
          // podcasts can sit in playlists too
          if (t['entityType'] == null || t['entityType'] == 'track')
            if (jStr(t, const ['title']) case final String title when title.isNotEmpty)
              ImportTrack(
                title: title,
                // joined by a comma and a no-break space, which keeps
                // "Tyler, The Creator" in one piece
                artists: [
                  for (final a in (jStr(t, const ['subtitle']) ?? '').split(',\u00a0'))
                    if (a.trim().isNotEmpty) a.trim(),
                ],
                durationSec: _seconds(t),
                explicit: t['isExplicit'] == true,
              ),
      ],
    );
  }

  static int? _seconds(Map<String, dynamic> item) {
    final ms = jInt(item, const ['duration']);
    return ms == null || ms <= 0 ? null : (ms / 1000).round();
  }

  static String? _cover(Map<String, dynamic> entity) =>
      jStr(entity, const ['coverArt', 'sources', 0, 'url']) ??
      jStr(entity, const ['visualIdentity', 'image', 0, 'url']);
}
