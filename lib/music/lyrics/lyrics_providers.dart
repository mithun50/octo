/// Lyrics providers (design.md section 11.1): BetterLyrics, SimpMusic,
/// LRCLIB and YouTube Music. Each one turns a [LyricsQuery] into [Lyrics] or
/// null, and never throws for "not found".
library;

import 'dart:convert';

import 'package:dio/dio.dart';

import '../music_repository.dart';
import 'lrc_parser.dart';
import 'lyrics_models.dart';
import 'ttml_parser.dart';

/// Says who is asking, so a server owner can reach the project instead of
/// blocking it.
const String lyricsUserAgent = 'Octo (https://github.com/)';

/// The HTTP the providers need: a GET that decodes JSON. Tests pass a fake.
abstract interface class LyricsHttp {
  /// GETs [uri] and returns the decoded JSON body, or null when the server
  /// answers anything but 200. Network failures throw.
  Future<Object?> getJson(Uri uri, {Map<String, String> headers = const {}});
}

/// [LyricsHttp] over dio.
class DioLyricsHttp implements LyricsHttp {
  DioLyricsHttp([Dio? dio])
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
              responseType: ResponseType.plain,
              validateStatus: (_) => true,
            ));

  final Dio _dio;

  @override
  Future<Object?> getJson(Uri uri, {Map<String, String> headers = const {}}) async {
    final res = await _dio.getUri<String>(
      uri,
      options: Options(
        headers: {'User-Agent': lyricsUserAgent, 'Accept': 'application/json', ...headers},
        responseType: ResponseType.plain,
      ),
    );
    if (res.statusCode != 200) return null;
    final body = res.data;
    if (body == null || body.isEmpty) return null;
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  void close() => _dio.close();
}

abstract class LyricsProvider {
  const LyricsProvider();

  /// Shown in the lyrics footer.
  String get name;

  Future<Lyrics?> fetch(LyricsQuery query);
}

final List<RegExp> _titleNoise = [
  RegExp(
    r'\s*\(.*?(official|video|audio|lyrics|lyric|visualizer|hd|hq|4k|remaster|remix|live|acoustic|version|edit|extended|radio|clean|explicit).*?\)',
    caseSensitive: false,
  ),
  RegExp(
    r'\s*\[.*?(official|video|audio|lyrics|lyric|visualizer|hd|hq|4k|remaster|remix|live|acoustic|version|edit|extended|radio|clean|explicit).*?\]',
    caseSensitive: false,
  ),
  RegExp(r'\s*\u3010.*?\u3011'),
  RegExp(r'\s*\|.*$'),
  RegExp(r'\s*-\s*(official|video|audio|lyrics|lyric|visualizer).*$', caseSensitive: false),
  RegExp(r'\s*\((feat|ft)\..*?\)', caseSensitive: false),
  RegExp(r'\s+(feat|ft)\..*$', caseSensitive: false),
];

const List<String> _artistSeparators = [
  ' & ', ' and ', ', ', ' x ', ' feat. ', ' feat ', ' ft. ', ' ft ', ' featuring ', ' with ', //
];

/// A YouTube title without "(Official Video)", "[Lyrics]", "feat. X" and the
/// like, as Mochy's LrcLib.kt cleans it.
String cleanLyricsTitle(String title) {
  var t = title.trim();
  for (final p in _titleNoise) {
    t = t.replaceAll(p, '');
  }
  return t.trim().isEmpty ? title.trim() : t.trim();
}

/// The first of several credited artists (split at the earliest separator).
String cleanLyricsArtist(String artist) {
  final lower = artist.toLowerCase();
  var cut = -1;
  for (final sep in _artistSeparators) {
    final i = lower.indexOf(sep);
    if (i > 0 && (cut < 0 || i < cut)) cut = i;
  }
  return cut > 0 ? artist.substring(0, cut).trim() : artist.trim();
}

double? _num(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v : null;

/// LRCLIB: `GET /api/search?track_name=&artist_name=`, closest duration
/// within 5 s, synced lyrics before plain.
class LrclibLyricsProvider extends LyricsProvider {
  const LrclibLyricsProvider(this.http, {this.maxDurationDiffSec = 5});

  final LyricsHttp http;
  final double maxDurationDiffSec;

  @override
  String get name => 'LRCLIB';

  static final Uri _base = Uri.parse('https://lrclib.net/api/search');

  Future<List<Map<String, Object?>>> _search(Map<String, String> params) async {
    final body = await http.getJson(_base.replace(queryParameters: params));
    if (body is! List) return const [];
    return [
      for (final e in body)
        if (e is Map) e.cast<String, Object?>(),
    ];
  }

  @override
  Future<Lyrics?> fetch(LyricsQuery query) async {
    final title = cleanLyricsTitle(query.title);
    final artist = cleanLyricsArtist(query.artist);
    var results = await _search({'track_name': title, if (artist.isNotEmpty) 'artist_name': artist});
    if (pickLrclibTrack(results, query.durationSec, maxDurationDiffSec) == null) {
      results = await _search({'q': artist.isEmpty ? title : '$artist $title'});
    }
    final best = pickLrclibTrack(results, query.durationSec, maxDurationDiffSec);
    if (best == null) return null;
    return lyricsFromText(_str(best['syncedLyrics']) ?? _str(best['plainLyrics']), name);
  }
}

/// The LRCLIB result to use: the closest duration within [maxDiffSec] (any
/// result when the song's duration is unknown), preferring one with synced
/// lyrics among those that qualify. Instrumentals and empty results never win.
Map<String, Object?>? pickLrclibTrack(List<Map<String, Object?>> results, int? durationSec, double maxDiffSec) {
  Map<String, Object?>? best;
  var bestScore = double.infinity;
  for (final r in results) {
    if (r['instrumental'] == true) continue;
    final synced = _str(r['syncedLyrics']) != null;
    if (!synced && _str(r['plainLyrics']) == null) continue;
    var diff = 0.0;
    if (durationSec != null && durationSec > 0) {
      final d = _num(r['duration']);
      if (d == null) continue;
      diff = (d - durationSec).abs();
      if (diff > maxDiffSec) continue;
    }
    // synced lyrics beat plain ones; then the closer duration
    final score = (synced ? 0 : 1000) + diff;
    if (score < bestScore) {
      bestScore = score;
      best = r;
    }
  }
  return best;
}

/// BetterLyrics: `GET /getLyrics?s=&a=&d=&al=` returns `{ttml}` with word
/// timing. The server answers 401 for songs it has not cached unless given an
/// API key, which Octo does not have; those count as "not found".
class BetterLyricsProvider extends LyricsProvider {
  const BetterLyricsProvider(this.http);

  final LyricsHttp http;

  @override
  String get name => 'BetterLyrics';

  @override
  Future<Lyrics?> fetch(LyricsQuery query) async {
    final uri = Uri.https('lyrics-api.boidu.dev', '/getLyrics', {
      's': cleanLyricsTitle(query.title),
      'a': cleanLyricsArtist(query.artist),
      if (query.durationSec != null && query.durationSec! > 0) 'd': '${query.durationSec}',
      if (query.album != null && query.album!.trim().isNotEmpty) 'al': query.album!,
    });
    final body = await http.getJson(uri);
    if (body is! Map) return null;
    return lyricsFromTtml(_str(body['ttml']), name);
  }
}

/// SimpMusic: `GET /v1/{videoId}` returns `{type, data: [...]}`; the track
/// must be within 10 s of the song. Rich (word) sync first, then synced, then
/// plain.
class SimpMusicLyricsProvider extends LyricsProvider {
  const SimpMusicLyricsProvider(this.http, {this.maxDurationDiffSec = 10});

  final LyricsHttp http;
  final double maxDurationDiffSec;

  @override
  String get name => 'SimpMusic';

  static const _bases = ['https://api-lyrics.simpmusic.org/v1/', 'https://musicfy-yt-music-server.onrender.com/v1/'];

  @override
  Future<Lyrics?> fetch(LyricsQuery query) async {
    for (final base in _bases) {
      Object? body;
      try {
        body = await http.getJson(Uri.parse('$base${Uri.encodeComponent(query.videoId)}'));
      } on Object {
        body = null;
      }
      if (body is! Map) continue;
      final data = body['data'];
      if (data is! List) return null;
      final track = pickSimpMusicTrack(
        [
          for (final e in data)
            if (e is Map) e.cast<String, Object?>(),
        ],
        query.durationSec,
        maxDurationDiffSec,
      );
      if (track == null) return null;
      return lyricsFromText(
        _str(track['richSyncLyrics']) ??
            _str(track['syncedLyrics']) ??
            _str(track['plainLyric']) ??
            _str(track['plainLyrics']),
        name,
      );
    }
    return null;
  }
}

/// The closest SimpMusic track within [maxDiffSec] (the first one when the
/// duration is unknown).
Map<String, Object?>? pickSimpMusicTrack(List<Map<String, Object?>> data, int? durationSec, double maxDiffSec) {
  Map<String, Object?>? best;
  var bestDiff = double.infinity;
  for (final t in data) {
    final hasText = _str(t['richSyncLyrics']) ?? _str(t['syncedLyrics']) ?? _str(t['plainLyric']) ?? _str(t['plainLyrics']);
    if (hasText == null) continue;
    if (durationSec == null || durationSec <= 0) return t;
    final d = _num(t['durationSeconds']) ?? _num(t['duration']);
    if (d == null) continue;
    final diff = (d - durationSec).abs();
    if (diff <= maxDiffSec && diff < bestDiff) {
      bestDiff = diff;
      best = t;
    }
  }
  return best;
}

/// YouTube Music's own lyrics tab: plain text, the last resort.
class YouTubeMusicLyricsProvider extends LyricsProvider {
  YouTubeMusicLyricsProvider(MusicRepository repo)
      : browse = ((videoId) async {
          final next = await repo.next(videoId);
          return (next.lyricsBrowseId, next.lyricsParams);
        }),
        readLyrics = ((browseId, params) => repo.lyricsPlain(browseId, params: params));

  /// For tests: [browse] finds the lyrics tab, [readLyrics] reads it.
  YouTubeMusicLyricsProvider.withCalls({required this.browse, required this.readLyrics});

  /// The song's lyrics tab: `(browseId, params)`, null id when it has none.
  final Future<(String?, String?)> Function(String videoId) browse;
  final Future<String?> Function(String browseId, String? params) readLyrics;

  @override
  String get name => 'YouTube Music';

  @override
  Future<Lyrics?> fetch(LyricsQuery query) async {
    final (browseId, params) = await browse(query.videoId);
    if (browseId == null) return null;
    final text = await readLyrics(browseId, params);
    if (text == null || text.trim().isEmpty) return null;
    final lines = plainLines(text.trim());
    return Lyrics(lines: lines, sync: LyricsSync.plain, provider: name);
  }
}
