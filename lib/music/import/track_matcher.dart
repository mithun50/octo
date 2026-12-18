/// Finds the YouTube Music song for a track of another service.
///
/// Scored out of 100: title 45, artists 30, length 25, minus penalties when
/// one side is a live take, remix, cover and so on and the other is not.
library;

import 'dart:math' as math;

import '../models.dart';
import 'import_models.dart';

/// At or above this a match is taken without asking.
const double autoAcceptScore = 80;

/// Below this nothing is offered.
const double reviewScore = 60;

/// A song further off than this is another recording.
const int maxDurationGapSec = 15;

class TrackMatch {
  const TrackMatch(this.track, this.song, this.score);

  final ImportTrack track;

  /// Null when nothing on YouTube Music is close enough.
  final SongItem? song;
  final double score;

  bool get needsReview => song != null && score < autoAcceptScore;
}

const Map<String, String> _accents = {
  'a': 'àáâãäåāăą', 'ae': 'æ', 'c': 'çćč', 'd': 'ďđð', 'e': 'èéêëēėęě',
  'g': 'ğģ', 'i': 'ìíîïīįı', 'k': 'ķ', 'l': 'ľļł', 'n': 'ñńňņ',
  'o': 'òóôõöøōő', 'oe': 'œ', 'r': 'řŕ', 's': 'śšşș', 'ss': 'ß',
  't': 'ťţț', 'u': 'ùúûüūůűų', 'y': 'ýÿ', 'z': 'źżž',
};
final Map<String, String> _plain = {
  for (final e in _accents.entries)
    for (final c in e.value.split('')) c: e.key,
};
final RegExp _combiningLatin = RegExp('[\u0300-\u036f]');
// marks stay: they carry the vowels of Hindi, Tamil, Arabic...
final RegExp _notWord = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);

/// [text] in lower case without accents and punctuation.
String foldText(String text) {
  final lower = text
      .toLowerCase()
      .replaceAll(_combiningLatin, '')
      .replaceAll('&', ' and ')
      .replaceAll(RegExp("['’]"), '');
  final b = StringBuffer();
  for (final c in lower.split('')) {
    b.write(_plain[c] ?? c);
  }
  final folded = b.toString().replaceAll(_notWord, ' ').trim();
  return folded.isEmpty ? lower.trim() : folded;
}

final RegExp _suffix = RegExp(r'\(([^)]*)\)|\[([^\]]*)\]|\s[-–]\s(.*)$');
final RegExp _featuring = RegExp(r'\s(?:feat|ft)\.?\s.*$', caseSensitive: false);

/// Version words, looked for in brackets and after a dash only, so a song
/// called "Live Forever" is not a live take.
final Map<String, RegExp> _versions = {
  'live': RegExp(r'\b(live|concert)\b'),
  'remix': RegExp(r'\b(remix|rmx|mashup|bootleg)\b'),
  'speed': RegExp(r'\b(sped up|speed up|nightcore|slowed)\b'),
  'cover': RegExp(r'\b(cover|karaoke|tribute|made famous)\b'),
  'instrumental': RegExp(r'\binstrumental\b'),
  'acoustic': RegExp(r'\b(acoustic|unplugged)\b'),
  'demo': RegExp(r'\bdemo\b'),
  'edit': RegExp(r'\b(edit|extended|club mix)\b'),
};
const Set<String> _mildVersions = {'acoustic', 'demo', 'edit'};

/// A title without its bracketed and dashed parts, and the versions they name.
({String title, Set<String> versions}) splitTitle(String raw) {
  final extras = foldText(
    _suffix.allMatches(raw).map((m) => m.group(1) ?? m.group(2) ?? m.group(3) ?? '').join(' '),
  );
  var base = raw.replaceAll(_suffix, ' ').trim();
  if (base.isEmpty) base = raw;
  base = base.replaceFirst(_featuring, '');
  return (
    title: foldText(base),
    versions: {
      for (final e in _versions.entries)
        if (e.value.hasMatch(extras)) e.key,
    },
  );
}

/// 0 to 1: twice the longest common subsequence over both lengths.
double _ratio(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  var previous = List<int>.filled(b.length + 1, 0);
  for (var i = 0; i < a.length; i++) {
    final row = List<int>.filled(b.length + 1, 0);
    for (var j = 0; j < b.length; j++) {
      row[j + 1] = a.codeUnitAt(i) == b.codeUnitAt(j)
          ? previous[j] + 1
          : math.max(previous[j + 1], row[j]);
    }
    previous = row;
  }
  return 2 * previous.last / (a.length + b.length);
}

String _sortedWords(String s) => (s.split(' ')..sort()).join(' ');

double textSimilarity(String a, String b) =>
    math.max(_ratio(a, b), _ratio(_sortedWords(a), _sortedWords(b)));

bool _sameArtist(String a, String b) {
  bool within(String inner, String outer) =>
      inner.length > 3 && ' $outer '.contains(' $inner ');
  return textSimilarity(a, b) >= 0.85 || within(a, b) || within(b, a);
}

/// How well [song] fits [track], or null when it is certainly another song.
double? scoreMatch(ImportTrack track, SongItem song) {
  final wanted = splitTitle(track.title);
  final found = splitTitle(song.title);
  final title = math.max(
    textSimilarity(wanted.title, found.title),
    // "River Deep - Mountain High": the dash is part of the name
    textSimilarity(foldText(track.title), foldText(song.title)),
  );
  if (title < 0.7) return null;
  // "Gone" and "One" share most letters; without a word in common only a
  // spelling difference ("Colour", "Color") passes
  final shared = wanted.title.split(' ').toSet().intersection(found.title.split(' ').toSet());
  if (shared.isEmpty && title < 0.9) return null;

  final theirs = [for (final a in song.artists) foldText(a.name)];
  final ours = [for (final a in track.artists) foldText(a)];
  final double artist;
  if (ours.isEmpty) {
    artist = 0.5;
  } else {
    bool credited(String a) => theirs.any((t) => _sameArtist(a, t));
    final coverage = ours.where(credited).length / ours.length;
    artist = credited(ours.first) ? 0.7 + 0.3 * coverage : 0.6 * coverage;
  }
  // the gate that keeps karaoke versions out: right title and length, wrong people
  if (artist < 0.3) return null;

  var length = 0.5;
  final a = track.durationSec, b = song.durationSec;
  if (a != null && b != null) {
    final gap = (a - b).abs();
    if (gap > maxDurationGapSec) return null;
    length = gap <= 2 ? 1 : 1 - (gap - 2) / (maxDurationGapSec - 2);
  }

  var score = 45 * title + 30 * artist + 25 * length;
  final differing = wanted.versions
      .union(found.versions)
      .difference(wanted.versions.intersection(found.versions));
  for (final v in differing) {
    score -= _mildVersions.contains(v) ? 10 : 25;
  }
  if (track.explicit != null && track.explicit != song.explicit) score -= 4;
  return score;
}

/// The best of [candidates] for [track]. Equal scores go to the song from the
/// same album, then to the official audio over a video, then to YouTube's order.
TrackMatch bestMatch(ImportTrack track, Iterable<SongItem> candidates) {
  final album = track.album == null ? null : splitTitle(track.album!).title;
  SongItem? best;
  var bestScore = double.negativeInfinity;
  var bestTie = -1;
  for (final song in candidates) {
    final score = scoreMatch(track, song);
    if (score == null || score < reviewScore) continue;
    final tie =
        (album != null && song.album != null && splitTitle(song.album!.name).title == album ? 2 : 0) +
        (song.isVideo ? 0 : 1);
    if (score > bestScore || (score == bestScore && tie > bestTie)) {
      best = song;
      bestScore = score;
      bestTie = tie;
    }
  }
  return TrackMatch(track, best, best == null ? 0 : bestScore);
}
