/// Finds the YouTube Music song for a track from another service.
///
/// A port of mochy:importer/TrackMatcher.kt: a search for "title first-artist", every result
/// scored on title, artist, length and album. A song beats a music video unless no song is
/// close. One matcher per import, so a track that repeats is searched once.
library;

import 'dart:math' as math;

import '../models.dart';
import 'import_models.dart';

/// Runs one filtered search and returns the songs it found.
typedef SongSearch = Future<List<SongItem>> Function(String query, SearchFilter filter);

class TrackMatcher {
  TrackMatcher(this._search, {this.retryDelay = const Duration(milliseconds: 800)});

  final SongSearch _search;
  final Duration retryDelay;
  final Map<String, Future<SongItem?>> _cache = {};

  static const double songAccept = 0.62;
  static const double videoAccept = 0.7;
  static const double songFallbackAccept = 0.5;
  static const double minTitle = 0.45;

  /// Within this many seconds of the source's length a result is taken to be the same recording.
  static const double closeSeconds = 3;
  static const double versionPenalty = 0.3;

  /// How many results of a search are scored.
  static const int resultsScored = 10;

  Future<SongItem?> match(ImportedTrack track) {
    final known = track.song;
    if (known != null) return Future.value(known);
    final id = track.videoId;
    if (id != null) {
      final seconds = track.durationMs == null ? null : track.durationMs! ~/ 1000;
      return Future.value(SongItem(
        id: id,
        title: track.title,
        artists: [for (final a in splitArtists(track.artist)) ArtistRef(a)],
        durationSec: seconds != null && seconds > 0 ? seconds : null,
        thumbnail: track.thumbnail ?? 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
      ));
    }
    final bucket = track.durationMs == null ? null : track.durationMs! ~/ 5000;
    final key = '${normalizeTitle(track.title)}|${normalizeText(track.artist)}|$bucket';
    return _cache[key] ??= _findBest(track);
  }

  Future<SongItem?> _findBest(ImportedTrack track) async {
    final query = searchQuery(track);
    if (query.isEmpty) return null;

    final songs = [for (final s in await _find(query, SearchFilter.songs)) (s, score(track, s))];
    final song = _pick(track, songs, songAccept);
    if (song != null) return song;

    // some tracks only exist as uploads or videos
    final videos = [for (final s in await _find(query, SearchFilter.videos)) (s, score(track, s))];
    final video = _pick(track, videos, videoAccept);
    if (video != null) return video;

    return _pick(track, songs, songFallbackAccept);
  }

  /// The best result at or above [accept]. Results within a few seconds of the track's length
  /// are looked at first: live, sped-up and extended takes run a different length.
  SongItem? _pick(ImportedTrack track, List<(SongItem, double)> scored, double accept) {
    (SongItem, double)? best(Iterable<(SongItem, double)> list) {
      (SongItem, double)? top;
      for (final e in list) {
        if (top == null || e.$2 > top.$2) top = e;
      }
      return top;
    }

    final ms = track.durationMs;
    if (ms != null && ms > 0) {
      final seconds = ms / 1000;
      final close = best(scored.where((e) {
        final d = e.$1.durationSec;
        return d != null && (d - seconds).abs() <= closeSeconds;
      }));
      if (close != null && close.$2 >= accept) return close.$1;
    }
    final top = best(scored);
    return top != null && top.$2 >= accept ? top.$1 : null;
  }

  static String searchQuery(ImportedTrack track) {
    final artists = splitArtists(track.artist);
    return '${cleanTitleForSearch(track.title)} ${artists.isEmpty ? '' : artists.first}'.trim();
  }

  Future<List<SongItem>> _find(String query, SearchFilter filter) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return (await _search(query, filter)).take(resultsScored).toList();
      } on Exception {
        if (attempt == 0) await Future<void>.delayed(retryDelay);
      }
    }
    return const [];
  }

  /// How well [candidate] fits [track]: about 1 for the same recording, 0 for another song.
  static double score(ImportedTrack track, SongItem candidate) {
    final targetTitle = normalizeTitle(track.title);
    final candidateTitle = normalizeTitle(candidate.title);
    var titleScore = similarity(targetTitle, candidateTitle);

    final targetArtists = [
      for (final a in splitArtists(track.artist))
        if (normalizeText(a).isNotEmpty) normalizeText(a),
    ];
    final candidateArtists = [
      for (final a in candidate.artists)
        if (normalizeText(a.name).isNotEmpty) normalizeText(a.name),
    ];
    var artistScore = 0.5;
    if (targetArtists.isNotEmpty) {
      artistScore = 0;
      for (final t in targetArtists) {
        for (final c in candidateArtists) {
          artistScore = math.max(artistScore, similarity(t, c));
        }
      }
    }

    // videos are often titled "artist - title (official video)"
    if (artistScore < 0.6 && targetArtists.any(candidateTitle.contains)) {
      artistScore = 0.8;
      var without = candidateTitle;
      for (final a in targetArtists) {
        without = without.replaceAll(a, ' ');
      }
      titleScore = math.max(titleScore, similarity(targetTitle, without.replaceAll(_spaces, ' ').trim()));
    }

    // a remix, live or stage take the source did not ask for is a different song. Whole words
    // on the raw titles: cleaning drops live markers, and "live" is inside "alive".
    final rawTarget = ' ${normalizeText(track.title)} ';
    final rawCandidate = ' ${normalizeText(candidate.title)} ';
    var mismatches = 0;
    for (final word in _versionWords) {
      if (rawCandidate.contains(' $word ') != rawTarget.contains(' $word ')) mismatches++;
    }

    if (titleScore < minTitle) return 0;
    return titleScore * 0.5 +
        artistScore * 0.25 +
        _durationScore(track.durationMs, candidate.durationSec) * 0.25 +
        _albumScore(track.album, candidate.album?.name) +
        _uploadScore(candidate) -
        mismatches * versionPenalty;
  }

  /// A small lift for the same album, and a penalty for a live or tour album the source is not
  /// on: live albums often title their tracks plainly, so the title alone cannot tell.
  static double _albumScore(String? sourceAlbum, String? candidateAlbum) {
    if (candidateAlbum == null || candidateAlbum.trim().isEmpty) return 0;
    final candidate = ' ${normalizeText(candidateAlbum)} ';
    final source = ' ${normalizeText(sourceAlbum ?? '')} ';
    if (_liveAlbumWords.any((w) => candidate.contains(' $w ') && !source.contains(' $w '))) return -versionPenalty;
    if (sourceAlbum == null || sourceAlbum.trim().isEmpty) return 0;
    return similarity(source.trim(), candidate.trim()) >= 0.8 ? 0.05 : 0;
  }

  /// The artist's own audio is the album version; a video often is not.
  static double _uploadScore(SongItem candidate) => candidate.isVideo ? 0 : 0.05;

  static double _durationScore(int? sourceMs, int? candidateSeconds) {
    if (sourceMs == null || sourceMs <= 0 || candidateSeconds == null || candidateSeconds <= 0) return 0.5;
    final diff = (sourceMs / 1000 - candidateSeconds).abs();
    if (diff <= closeSeconds) return 1;
    if (diff <= 8) return 0.6;
    if (diff <= 20) return 0.1;
    if (diff <= 60) return -0.3;
    return -1;
  }

  static const _versionWords = [
    'remix', 'live', 'instrumental', 'inst', 'acoustic', 'karaoke', 'cover', 'sped up', 'slowed',
    'nightcore', 'reverb', '8d', 'stage', 'dance practice', 'practice', 'performance', 'fancam',
    'concert', 'rehearsal', 'reaction', '1 hour', 'hour', 'loop', 'extended',
    'japanese', 'korean', 'english', 'chinese',
  ];
  static const _liveAlbumWords = ['live', 'tour', 'concert', 'unplugged', 'session', 'sessions'];

  static final _noiseInBrackets = RegExp(
    r'[(\[][^)\]]*\b(feat|ft|with|remaster|remastered|version|edit|mono|stereo|deluxe|explicit|clean|bonus|from|official|audio|video|lyrics?|visuali[sz]er|hd|hq|4k)\b[^)\]]*[)\]]',
    caseSensitive: false,
  );
  static final _dashSuffix = RegExp(
    '\\s[-\u2013\u2014]\\s.*(remaster|version|edit|mono|stereo|mix\\b|from |live at|bonus).*\$',
    caseSensitive: false,
  );
  static final _featTail = RegExp(r'\s(feat\.?|ft\.?|featuring)\s.*$', caseSensitive: false);
  static final _artistSplit = RegExp(
    r'\s*(,|&|;|/|\sx\s|\sand\s|\sfeat\.?\s|\sft\.?\s|\sfeaturing\s|\swith\s)\s*',
    caseSensitive: false,
  );
  static final _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
  static final _marks = RegExp(r'\p{M}+', unicode: true);
  static final _spaces = RegExp(r'\s+');

  static List<String> splitArtists(String artist) => [
        for (final a in artist.replaceAll('\u00A0', ' ').split(_artistSplit))
          if (a.trim().isNotEmpty) a.trim(),
      ];

  static String cleanTitleForSearch(String title) {
    final cleaned = title
        .replaceAll(_noiseInBrackets, ' ')
        .replaceAll(_dashSuffix, '')
        .replaceAll(_featTail, '')
        .replaceAll(_spaces, ' ')
        .trim();
    return cleaned.isEmpty ? title : cleaned;
  }

  static String normalizeTitle(String title) => normalizeText(cleanTitleForSearch(title));

  /// Lower case, accents folded, everything that is not a letter or digit turned into one space.
  static String normalizeText(String text) {
    final lower = text.toLowerCase();
    final folded = StringBuffer();
    for (final rune in lower.runes) {
      folded.write(_fold[rune] ?? String.fromCharCode(rune));
    }
    return folded.toString().replaceAll(_marks, '').replaceAll(_nonWord, ' ').trim();
  }

  /// The best of token overlap and character edit distance, so both reordered words and scripts
  /// without spaces score fairly.
  static double similarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 1;
    final tokensA = a.split(' ').toSet();
    final tokensB = b.split(' ').toSet();
    final shared = tokensA.intersection(tokensB).length;
    final jaccard = shared / (tokensA.length + tokensB.length - shared);
    final compactA = a.replaceAll(' ', '');
    final compactB = b.replaceAll(' ', '');
    final longest = math.max(compactA.length, compactB.length);
    final edit = longest == 0 ? 0.0 : 1 - _levenshtein(compactA, compactB) / longest;
    // one title holding the other ("song" and "song pt. 1") is close but not the same
    final contained = compactA.length >= 3 &&
        compactB.length >= 3 &&
        (compactA.contains(compactB) || compactB.contains(compactA));
    return math.max(jaccard, math.max(edit, contained ? 0.8 : 0.0));
  }

  static int _levenshtein(String a, String b) {
    if (a.length > 200 || b.length > 200) return (a.length - b.length).abs();
    var prev = List<int>.generate(b.length + 1, (i) => i);
    var curr = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = math.min(math.min(curr[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[b.length];
  }

  /// Dart has no Unicode normaliser, so the accented Latin letters titles use are folded by
  /// hand. Other scripts are compared as written.
  static final Map<int, String> _fold = () {
    const groups = {
      'a': 'àáâãäåāăą',
      'c': 'çćĉċč',
      'd': 'ďđ',
      'e': 'èéêëēĕėęě',
      'g': 'ĝğġģ',
      'h': 'ĥħ',
      'i': 'ìíîïĩīĭįı',
      'j': 'ĵ',
      'k': 'ķ',
      'l': 'ĺļľŀł',
      'n': 'ñńņňŉ',
      'o': 'òóôõöøōŏő',
      'r': 'ŕŗř',
      's': 'śŝşšș',
      't': 'ţťŧț',
      'u': 'ùúûüũūŭůűų',
      'w': 'ŵ',
      'y': 'ýÿŷ',
      'z': 'źżž',
      'ae': 'æ',
      'oe': 'œ',
      'ss': 'ß',
    };
    return {
      for (final e in groups.entries)
        for (final rune in e.value.runes) rune: e.key,
    };
  }();
}
