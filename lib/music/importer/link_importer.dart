/// Reads a public playlist or album from a share link, without signing in.
///
/// A port of mochy:importer/LinkImporter.kt. Private playlists cannot be reached this way;
/// those go through a CSV file.
library;

import 'dart:convert';

import 'package:dio/dio.dart';

import '../models.dart';
import '../music_repository.dart';
import 'import_models.dart';

/// The answer to one page request.
class LinkResponse {
  const LinkResponse(this.status, this.body, this.url);

  final int status;
  final String body;

  /// The address after redirects.
  final String url;
}

typedef LinkGet = Future<LinkResponse> Function(String url);

const _userAgent =
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36';

/// A [LinkGet] over [dio]. Every status is returned; only a transport error throws.
LinkGet dioLinkGet(Dio dio) => (url) async {
      final r = await dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: true,
          maxRedirects: 8,
          validateStatus: (_) => true,
          headers: const {'User-Agent': _userAgent, 'Accept-Language': 'en-US,en;q=0.9'},
        ),
      );
      return LinkResponse(r.statusCode ?? 0, r.data ?? '', r.realUri.toString());
    };

class LinkImporter {
  LinkImporter(this._get, this._repo);

  final LinkGet _get;
  final MusicRepository _repo;

  /// Spotify shares at most this many songs of a playlist through its embed page.
  static const int spotifyEmbedLimit = 100;

  /// Deezer and YouTube pages read at most.
  static const int maxPages = 100;

  static final _spotify = RegExp(
    r'(?:open\.spotify\.com/(?:intl-[a-zA-Z-]+/)?(?:embed/)?|spotify:)(playlist|album)[/:]([A-Za-z0-9]{22})',
  );
  static final _apple = RegExp(r'music\.apple\.com/[a-z]{2}/(playlist|album)/(?:[^/?#]+/)?(pl\.[A-Za-z0-9-]+|\d+)');
  static final _deezer = RegExp(r'deezer\.com/(?:[a-z]{2}/)?(playlist|album)/(\d+)');
  static final _ytList = RegExp(r'[?&]list=([A-Za-z0-9_-]+)');
  static final _ytBrowse = RegExp(r'music\.youtube\.com/(?:browse|playlist)/((?:VL|MPREb_)?[A-Za-z0-9_-]+)');
  static final _url = RegExp(r'https?://\S+');
  static const _shortHosts = ['spotify.link', 'spotify.app.link', 'deezer.page.link', 'link.deezer.com'];

  /// The service a pasted link belongs to, or null when it is not one Octo reads.
  static ImportSource? detect(String link) {
    final text = link.trim();
    if (text.contains('spotify')) return ImportSource.spotify;
    if (text.contains('music.apple.com')) return ImportSource.appleMusic;
    if (text.contains('deezer')) return ImportSource.deezer;
    if (text.contains('youtube.com') || text.contains('youtu.be')) return ImportSource.youtubeMusic;
    return null;
  }

  /// Share sheets paste "Check out this playlist! https://..."; this takes just the address.
  static String? extractUrl(String text) {
    final t = text.trim();
    if (t.startsWith('spotify:')) return t;
    final m = _url.firstMatch(t)?.group(0);
    return m?.replaceFirst(RegExp('[.,)"\']+\$'), '');
  }

  Future<ParsedImport> fetch(String link) async {
    final text = extractUrl(link);
    if (text == null) throw const ImportException("That doesn't look like a link.");
    final resolved = _shortHosts.any(text.contains) ? await _resolveShortLink(text) : text;
    return switch (detect(resolved) ?? detect(text)) {
      ImportSource.spotify => _fetchSpotify(resolved),
      ImportSource.appleMusic => _fetchApple(resolved),
      ImportSource.deezer => _fetchDeezer(resolved),
      ImportSource.youtubeMusic => _fetchYouTube(resolved),
      _ => throw const ImportException('Paste a Spotify, Apple Music, Deezer or YouTube Music link.'),
    };
  }

  /// Short links redirect to the real page; some pass through a page that holds the address.
  Future<String> _resolveShortLink(String url) async {
    final r = await _request(url);
    if ([_spotify, _deezer, _ytList].any((re) => re.hasMatch(r.url))) return r.url;
    final s = _spotify.firstMatch(r.body);
    if (s != null) return 'https://open.spotify.com/${s.group(1)}/${s.group(2)}';
    final d = _deezer.firstMatch(r.body);
    if (d != null) return 'https://www.deezer.com/${d.group(1)}/${d.group(2)}';
    return r.url;
  }

  Future<LinkResponse> _request(String url) async {
    try {
      return await _get(url);
    } on Exception {
      throw const ImportException("Couldn't reach the server. Check your connection.");
    }
  }

  Future<String> _getOk(String url, String what) async {
    final r = await _request(url);
    if (r.status >= 200 && r.status < 300) return r.body;
    if (r.status == 404) throw ImportException("$what couldn't find that. Is it public?");
    if (r.status == 429) throw ImportException('$what is limiting requests. Try again in a minute.');
    throw ImportException('$what answered with an error (${r.status}).');
  }

  // Spotify: the embed player page carries the track list for visitors who are not signed in.

  Future<ParsedImport> _fetchSpotify(String url) async {
    final m = _spotify.firstMatch(url);
    if (m == null) throw const ImportException('Paste a Spotify playlist or album link.');
    final type = m.group(1)!;
    final id = m.group(2)!;
    final html = await _getOk('https://open.spotify.com/embed/$type/$id', 'Spotify');
    return parseSpotifyEmbed(html, type, url: 'https://open.spotify.com/$type/$id');
  }

  static ParsedImport parseSpotifyEmbed(String html, String type, {String? url}) {
    final data = RegExp(r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>', dotAll: true)
        .firstMatch(html)
        ?.group(1);
    if (data == null) throw const ImportException('Spotify changed its page. Use a CSV file for now.');
    final entity = _at(_decode(data), const ['props', 'pageProps', 'state', 'data', 'entity']);
    if (entity is! Map) throw ImportException("That Spotify $type is private or doesn't exist.");

    final name = _str(entity['name']) ?? _str(entity['title']) ?? 'Spotify $type';
    final tracks = <ImportedTrack>[];
    for (final t in _list(entity['trackList'])) {
      if (t is! Map) continue;
      final title = _str(t['title']);
      if (title == null) continue;
      tracks.add(ImportedTrack(
        title: title,
        artist: (_str(t['subtitle']) ?? '').replaceAll(' ', ' '),
        album: type == 'album' ? name : null,
        durationMs: _int(t['duration']),
      ));
    }
    if (tracks.isEmpty) throw ImportException('That Spotify $type has no songs Octo can read.');

    String? cover;
    var widest = -1;
    for (final s in _list(_at(entity, const ['coverArt', 'sources']))) {
      if (s is! Map) continue;
      final w = _int(s['width']) ?? 0;
      if (w > widest && _str(s['url']) != null) {
        widest = w;
        cover = _str(s['url']);
      }
    }
    return ParsedImport(
      playlists: [ImportedPlaylist(name: name, tracks: tracks, cover: cover, url: url)],
      warnings: [
        if (type == 'playlist' && tracks.length >= spotifyEmbedLimit)
          'Spotify only shares the first $spotifyEmbedLimit songs of a playlist through links. '
              'For the whole playlist, export it to a CSV file and import that.',
      ],
      source: ImportSource.spotify,
    );
  }

  // Apple Music: the web page carries its own data as serialized-server-data.

  Future<ParsedImport> _fetchApple(String url) async {
    final m = _apple.firstMatch(url);
    if (m == null) throw const ImportException('Paste an Apple Music playlist or album link.');
    final hash = url.indexOf('#');
    final page = hash < 0 ? url : url.substring(0, hash);
    return parseApplePage(await _getOk(page, 'Apple Music'), m.group(1)!, url: page);
  }

  static ParsedImport parseApplePage(String html, String type, {String? url}) {
    final data = RegExp(r'<script[^>]*id="serialized-server-data"[^>]*>(.*?)</script>', dotAll: true)
        .firstMatch(html)
        ?.group(1);
    if (data == null) throw const ImportException('Apple Music changed its page. Use a CSV file for now.');
    final root = _decode(data);
    final first = root is Map ? _list(root['data']).firstOrNull : (root is List ? root.firstOrNull : null);
    final page = _at(first, const ['data']);
    if (page is! Map) throw ImportException("That Apple Music $type is private or doesn't exist.");
    final sections = [
      for (final s in _list(page['sections']))
        if (s is Map) s,
    ];

    Map? header;
    for (final s in sections) {
      if (s['itemKind'] == 'containerDetailHeaderLockup') {
        final item = _list(s['items']).firstOrNull;
        if (item is Map) header = item;
        break;
      }
    }
    final name = _str(header?['title']) ?? 'Apple Music $type';
    final albumArtist = _str(_at(_list(header?['subtitleLinks']).firstOrNull, const ['title']));
    final declared = _int(header?['trackCount']);

    final tracks = <ImportedTrack>[];
    for (final s in sections) {
      if (s['itemKind'] != 'trackLockup') continue;
      for (final t in _list(s['items'])) {
        if (t is! Map) continue;
        final title = _str(t['title']);
        if (title == null) continue;
        final linked = [
          for (final l in _list(t['subtitleLinks'])) ?_str(_at(l, const ['title'])),
        ].join(', ');
        tracks.add(ImportedTrack(
          title: title,
          artist: _str(t['artistName']) ?? (linked.isNotEmpty ? linked : albumArtist ?? ''),
          album: type == 'album' ? name : _str(_at(_list(t['tertiaryLinks']).firstOrNull, const ['title'])),
          durationMs: _int(t['duration']),
        ));
      }
    }
    if (tracks.isEmpty) throw ImportException('That Apple Music $type has no songs Octo can read.');

    // a template: {w}x{h}, with {c} and {f} for crop and format
    final cover = _str(_at(header, const ['artwork', 'dictionary', 'url']))
        ?.replaceAll('{w}', '600')
        .replaceAll('{h}', '600')
        .replaceAll('{c}', 'bb')
        .replaceAll('{f}', 'jpg');
    return ParsedImport(
      playlists: [ImportedPlaylist(name: name, tracks: tracks, cover: cover, url: url)],
      warnings: [
        if (declared != null && declared > tracks.length)
          "Apple Music's page only listed ${tracks.length} of $declared songs. "
              'For the whole playlist, export it to a CSV file and import that.',
      ],
      source: ImportSource.appleMusic,
    );
  }

  // Deezer: a public API, no key needed.

  Future<ParsedImport> _fetchDeezer(String url) async {
    final m = _deezer.firstMatch(url);
    if (m == null) throw const ImportException('Paste a Deezer playlist or album link.');
    final type = m.group(1)!;
    final id = m.group(2)!;
    final info = await _deezerJson('https://api.deezer.com/$type/$id');
    final name = _str(info['title']) ?? 'Deezer $type';

    final tracks = <ImportedTrack>[];
    String? next = 'https://api.deezer.com/$type/$id/tracks?limit=100';
    for (var pages = 0; next != null && pages < maxPages; pages++) {
      final page = await _deezerJson(next);
      for (final t in _list(page['data'])) {
        if (t is! Map) continue;
        final title = _str(t['title']);
        if (title == null) continue;
        final seconds = _int(t['duration']);
        tracks.add(ImportedTrack(
          title: title,
          artist: _str(_at(t, const ['artist', 'name'])) ?? '',
          album: type == 'album' ? name : _str(_at(t, const ['album', 'title'])),
          durationMs: seconds == null ? null : seconds * 1000,
        ));
      }
      final n = _str(page['next']);
      next = n != null && n.startsWith('https://api.deezer.com/') ? n : null;
    }
    if (tracks.isEmpty) throw ImportException('That Deezer $type has no songs Octo can read.');
    return ParsedImport(
      playlists: [
        ImportedPlaylist(
          name: name,
          tracks: tracks,
          cover: _str(info['picture_xl']) ?? _str(info['cover_xl']),
          url: 'https://www.deezer.com/$type/$id',
        ),
      ],
      source: ImportSource.deezer,
    );
  }

  Future<Map> _deezerJson(String url) async {
    final Object? obj;
    try {
      obj = jsonDecode(await _getOk(url, 'Deezer'));
    } on FormatException {
      throw const ImportException("Deezer sent something Octo couldn't read.");
    }
    if (obj is! Map) throw const ImportException("Deezer sent something Octo couldn't read.");
    final error = obj['error'];
    if (error != null) {
      final message = _str(_at(error, const ['message']));
      throw ImportException(
        message != null && message.toLowerCase().contains('no data')
            ? "That Deezer playlist is private or doesn't exist."
            : 'Deezer: ${message ?? 'unknown error'}',
      );
    }
    return obj;
  }

  // YouTube and YouTube Music: Octo's own client. The ids are exact, so nothing is matched.

  Future<ParsedImport> _fetchYouTube(String url) {
    final browseId = _ytBrowse.firstMatch(url)?.group(1);
    final listId = _ytList.firstMatch(url)?.group(1);
    if (browseId != null && browseId.startsWith('MPREb_')) return _fetchYouTubeAlbum(browseId);
    if (listId != null) return _fetchYouTubePlaylist(listId);
    if (browseId != null) return _fetchYouTubePlaylist(browseId.startsWith('VL') ? browseId.substring(2) : browseId);
    throw const ImportException('Paste a YouTube playlist or album link.');
  }

  Future<ParsedImport> _fetchYouTubePlaylist(String id) async {
    if (id.startsWith('RD')) {
      throw const ImportException("That's a YouTube mix, which changes every time. Save it as a playlist first.");
    }
    final PlaylistPage first;
    try {
      first = await _repo.playlist(id);
    } on Exception {
      throw const ImportException("Couldn't open that YouTube playlist. Is it public or unlisted?");
    }
    final songs = [...first.songs];
    final seen = <String>{};
    var token = first.continuation;
    for (var pages = 0; token != null && pages < maxPages && seen.add(token); pages++) {
      try {
        final next = await _repo.playlist(id, continuation: token);
        songs.addAll(next.songs);
        token = next.continuation;
      } on Exception {
        break; // what was read so far is still worth importing
      }
    }
    if (songs.isEmpty) throw const ImportException('That YouTube playlist is empty.');
    final title = first.playlist.title.isEmpty ? 'YouTube playlist' : first.playlist.title;
    return ParsedImport(
      playlists: [
        ImportedPlaylist(
          name: title,
          tracks: [for (final s in songs) _fromSong(s)],
          cover: first.playlist.thumbnail,
          url: 'https://music.youtube.com/playlist?list=$id',
        ),
      ],
      source: ImportSource.youtubeMusic,
    );
  }

  Future<ParsedImport> _fetchYouTubeAlbum(String browseId) async {
    final AlbumPage page;
    try {
      page = await _repo.album(browseId);
    } on Exception {
      throw const ImportException("Couldn't open that YouTube Music album.");
    }
    if (page.songs.isEmpty) throw const ImportException('That album has no songs.');
    return ParsedImport(
      playlists: [
        ImportedPlaylist(
          name: page.album.title,
          tracks: [for (final s in page.songs) _fromSong(s)],
          cover: page.album.thumbnail,
          url: 'https://music.youtube.com/browse/$browseId',
        ),
      ],
      source: ImportSource.youtubeMusic,
    );
  }

  static ImportedTrack _fromSong(SongItem s) => ImportedTrack(
        title: s.title,
        artist: [for (final a in s.artists) a.name].join(', '),
        album: s.album?.name,
        durationMs: s.durationSec == null ? null : s.durationSec! * 1000,
        videoId: s.id,
        thumbnail: s.thumbnail,
        song: s,
      );

  static Object? _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  static Object? _at(Object? node, List<String> path) {
    var n = node;
    for (final key in path) {
      if (n is! Map) return null;
      n = n[key];
    }
    return n;
  }

  static List _list(Object? v) => v is List ? v : const [];

  static String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;

  static int? _int(Object? v) => switch (v) {
        final int i => i,
        final double d => d.round(),
        final String s => int.tryParse(s),
        _ => null,
      };
}
