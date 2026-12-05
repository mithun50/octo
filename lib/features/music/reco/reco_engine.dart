/// Octo's music recommendations: how much the listener likes each artist and song, how the
/// candidates from YouTube Music are ranked, and the home shelves built from the ranking.
///
/// Pure Dart (no Flutter, no I/O): the providers in reco_providers.dart feed it the library and
/// the fetched candidate pool, and the unit tests feed it synthetic data.
library;

import 'dart:math' as math;

import '../../../music/models.dart';

// ---------------------------------------------------------------------------
// Inputs

/// One listen from the library history.
class RecoListen {
  const RecoListen(this.song, this.at, this.playedMs);

  final SongItem song;
  final DateTime at;
  final int playedMs;
}

/// A song dropped in its first seconds (Mochy's `ListeningSignals.Skip`).
class RecoSkip {
  const RecoSkip(this.songId, this.artists, this.at);

  final String songId;

  /// Artist names of the skipped song.
  final List<String> artists;
  final DateTime at;
}

/// Everything the engine knows about the listener.
class RecoSignals {
  const RecoSignals({
    this.history = const [],
    this.liked = const [],
    this.followed = const [],
    this.skips = const [],
  });

  /// Songs skipped early, any order.
  final List<RecoSkip> skips;

  /// Newest first.
  final List<RecoListen> history;

  /// Newest first.
  final List<SongItem> liked;

  /// Followed artists and the ones picked during onboarding.
  final List<ArtistItem> followed;

  /// Nothing played and nothing liked yet: a fresh install.
  bool get isFresh => history.isEmpty && liked.isEmpty;
}

/// The tuning knobs, in one place so tests can name them.
class RecoWeights {
  const RecoWeights({
    this.halfLife = const Duration(days: 14),
    this.featuredShare = 0.5,
    this.likedArtistBonus = 3,
    this.likedSongBonus = 3,
    this.followedArtistBonus = 5,
    this.radioWeight = 1.0,
    this.artistTopWeight = 0.5,
    this.artistRadioWeight = 0.9,
    this.maxAge = const Duration(days: 90),
    this.skipMemory = const Duration(days: 14),
    this.skipsToAvoidArtist = 3,
    this.familiarShare = 0.25,
    this.homeWeight = 0.45,
    this.affinityBonus = 1.0,
    this.playedDayPenalty = 2.0,
    this.playedWeekPenalty = 0.8,
    this.noveltyBonus = 0.3,
    this.diversityWindow = 5,
    this.maxPerArtistInWindow = 2,
    this.minSeedWeight = 0.25,
  });

  /// Listens lose half their weight every [halfLife].
  final Duration halfLife;

  /// Share of a listen credited to the featured (non-first) artists of a song.
  final double featuredShare;

  /// Added to each artist of a liked song.
  final double likedArtistBonus;

  /// Added to a liked song's own score.
  final double likedSongBonus;

  /// Added to each followed or onboarding artist.
  final double followedArtistBonus;

  final double radioWeight;

  /// The seed artist's own top songs. Lower than the radios: they are songs the listener
  /// mostly knows already.
  final double artistTopWeight;

  /// Other artists' songs from a seed artist's radio (Mochy's "More like").
  final double artistRadioWeight;

  /// Listens older than this add nothing to the scores (Mochy: three months).
  final Duration maxAge;

  /// How long a skipped song stays out of the recommendations (Mochy: two weeks).
  final Duration skipMemory;

  /// An artist skipped this many times within [skipMemory] sits out too.
  final int skipsToAvoidArtist;

  /// At most this share of a row is songs heard within [maxAge]; the rest is new.
  final double familiarShare;
  final double homeWeight;

  /// Multiplies the candidate's best artist affinity, scaled to 0..1.
  final double affinityBonus;

  /// Subtracted when the candidate was played in the last 24 hours.
  final double playedDayPenalty;

  /// Subtracted when the candidate was played in the last 7 days (on top of [playedDayPenalty]
  /// for a song played in the last 24 hours).
  final double playedWeekPenalty;

  /// Added to songs the listener has never played.
  final double noveltyBonus;

  final int diversityWindow;
  final int maxPerArtistInWindow;

  /// Seeds weigh at least this much, so a weak seed still counts a little.
  final double minSeedWeight;
}

// ---------------------------------------------------------------------------
// Keys and normalisation

final RegExp _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final RegExp _brackets = RegExp(r'\s*[\(\[\{][^\)\]\}]*[\)\]\}]');
final RegExp _featTail = RegExp(r'\s+(feat\.?|ft\.?|featuring)\s.*$', caseSensitive: false);

/// Lower case, letters and digits only.
String normalizeName(String text) => text.toLowerCase().replaceAll(_notWord, '');

/// A song title without "(Official Video)", "[Lyrics]", "(feat. X)" and the like.
String normalizeTitle(String title) {
  final stripped = title.replaceAll(_brackets, '').replaceAll(_featTail, '');
  final key = normalizeName(stripped);
  return key.isEmpty ? normalizeName(title) : key;
}

/// The key artists are matched on: the normalised name, so a credit with and without a channel
/// id is the same artist. Falls back to the id for a credit without a usable name.
String artistKeyOf(ArtistRef artist) {
  final name = normalizeName(artist.name);
  if (name.isNotEmpty) return name;
  return 'id:${artist.id ?? ''}';
}

/// The key of a song's first artist, or one unique to the song when it has no artist.
String primaryArtistKey(SongItem song) =>
    song.artists.isEmpty ? 'song:${song.id}' : artistKeyOf(song.artists.first);

/// Same song, different upload: "Song (Official Video)" by "Artist" and "Song" by "ARTIST".
String songTitleKey(SongItem song) => '${normalizeTitle(song.title)}|${primaryArtistKey(song)}';

/// 1 now, 0.5 after one [halfLife], 0.25 after two.
double recencyDecay(Duration age, Duration halfLife) {
  if (age.isNegative) return 1;
  return math.pow(0.5, age.inSeconds / halfLife.inSeconds).toDouble();
}

/// A listen's weight from the time played: minutes, between 0.25 and 8.
double playedWeight(int playedMs) => (playedMs / 60000).clamp(0.25, 8.0);

// ---------------------------------------------------------------------------
// Affinity

class ArtistAffinity {
  const ArtistAffinity({
    required this.key,
    required this.name,
    this.id,
    this.thumbnail,
    required this.score,
    this.followed = false,
  });

  final String key;
  final String name;

  /// The channel id, when any credit or follow carried one.
  final String? id;
  final String? thumbnail;
  final double score;
  final bool followed;

  ArtistItem? get asItem => id == null ? null : ArtistItem(id: id!, title: name, thumbnail: thumbnail);

  @override
  String toString() => 'ArtistAffinity($name, ${score.toStringAsFixed(2)})';
}

class SongStats {
  SongStats(this.song);

  SongItem song;

  /// Decayed play weight plus the liked bonus.
  double score = 0;
  int plays = 0;
  int playedMs = 0;
  DateTime? lastPlayed;
  bool liked = false;

  @override
  String toString() => 'SongStats(${song.title}, ${score.toStringAsFixed(2)}, $plays plays)';
}

class _ArtistAcc {
  _ArtistAcc(this.key, this.name);

  final String key;
  String name;
  String? id;
  String? thumbnail;
  double score = 0;
  bool followed = false;
}

/// How much the listener likes each artist and song.
class AffinityModel {
  AffinityModel._(this.artists, this.songs, this._songsByTitle, this.avoidSongs, this.avoidArtists);

  /// Song ids skipped lately. Never recommended.
  final Set<String> avoidSongs;

  /// Keys ([artistKeyOf]) of artists the listener keeps skipping.
  final Set<String> avoidArtists;

  /// Skipped lately, or by an artist the listener keeps skipping.
  bool avoids(SongItem song) =>
      avoidSongs.contains(song.id) || song.artists.any((a) => avoidArtists.contains(artistKeyOf(a)));

  /// Played within [maxAge].
  bool heard(SongItem song, DateTime now, Duration maxAge) {
    final last = statsFor(song)?.lastPlayed;
    return last != null && now.difference(last) <= maxAge;
  }

  /// By [artistKeyOf].
  final Map<String, ArtistAffinity> artists;

  /// By song id.
  final Map<String, SongStats> songs;
  final Map<String, SongStats> _songsByTitle;

  late final List<ArtistAffinity> rankedArtists = [...artists.values]
    ..sort((a, b) => b.score.compareTo(a.score));

  late final List<SongStats> rankedSongs = [...songs.values]..sort((a, b) => b.score.compareTo(a.score));

  late final double maxArtistScore = rankedArtists.isEmpty ? 0 : rankedArtists.first.score;
  late final double maxSongScore = rankedSongs.isEmpty ? 0 : rankedSongs.first.score;

  ArtistAffinity? artist(ArtistRef ref) => artists[artistKeyOf(ref)];

  /// The best affinity among the song's artists, 0 when none is known.
  double artistScoreFor(SongItem song) {
    var best = 0.0;
    for (final a in song.artists) {
      final s = artists[artistKeyOf(a)]?.score ?? 0;
      if (s > best) best = s;
    }
    return best;
  }

  /// The listener's stats for [song], matched by id, then by title and artist.
  SongStats? statsFor(SongItem song) => songs[song.id] ?? _songsByTitle[songTitleKey(song)];
}

/// Artist scores: every listen counts its played minutes, halved every 14 days (the first artist
/// gets it all, featured artists [RecoWeights.featuredShare]); each liked song adds 3 to each of
/// its artists; each followed or onboarding artist adds 5. Song scores: the same decayed listens
/// plus 3 when liked.
AffinityModel buildAffinity(RecoSignals signals, DateTime now, [RecoWeights w = const RecoWeights()]) {
  final artists = <String, _ArtistAcc>{};
  final songs = <String, SongStats>{};
  final byTitle = <String, SongStats>{};

  _ArtistAcc artistAcc(ArtistRef ref) {
    final key = artistKeyOf(ref);
    final acc = artists.putIfAbsent(key, () => _ArtistAcc(key, ref.name));
    if (acc.id == null && ref.id != null && ref.id!.isNotEmpty) acc.id = ref.id;
    if (acc.name.isEmpty) acc.name = ref.name;
    return acc;
  }

  SongStats songStats(SongItem song) {
    final existing = songs[song.id];
    if (existing != null) return existing;
    final stats = SongStats(song);
    songs[song.id] = stats;
    byTitle.putIfAbsent(songTitleKey(song), () => stats);
    return stats;
  }

  for (final e in signals.history) {
    final age = now.difference(e.at);
    // an old listen still counts as a play (Forgotten favorites), but says nothing about taste now
    final weight = age > w.maxAge ? 0.0 : recencyDecay(age, w.halfLife) * playedWeight(e.playedMs);
    for (var i = 0; i < e.song.artists.length; i++) {
      artistAcc(e.song.artists[i]).score += i == 0 ? weight : weight * w.featuredShare;
    }
    final stats = songStats(e.song);
    stats.score += weight;
    stats.plays++;
    stats.playedMs += e.playedMs;
    final last = stats.lastPlayed;
    if (last == null || e.at.isAfter(last)) stats.lastPlayed = e.at;
  }

  for (final song in signals.liked) {
    for (final a in song.artists) {
      artistAcc(a).score += w.likedArtistBonus;
    }
    final stats = songStats(song);
    if (!stats.liked) {
      stats.liked = true;
      stats.score += w.likedSongBonus;
    }
  }

  for (final a in signals.followed) {
    final acc = artistAcc(ArtistRef(a.title, a.id));
    acc.score += w.followedArtistBonus;
    acc.followed = true;
    acc.id = a.id;
    acc.thumbnail ??= a.thumbnail;
  }

  // skips: a song dropped early stays out for a while, and so does an artist skipped again
  // and again. Likes and follows win over skips.
  final avoidSongs = <String>{};
  final skipCounts = <String, int>{};
  for (final s in signals.skips) {
    final age = now.difference(s.at);
    if (age.isNegative || age > w.skipMemory) continue;
    avoidSongs.add(s.songId);
    for (final name in s.artists.toSet()) {
      final key = normalizeName(name);
      if (key.isNotEmpty) skipCounts[key] = (skipCounts[key] ?? 0) + 1;
    }
  }
  for (final song in signals.liked) {
    avoidSongs.remove(song.id);
  }
  final avoidArtists = <String>{
    for (final e in skipCounts.entries)
      if (e.value >= w.skipsToAvoidArtist && artists[e.key]?.followed != true) e.key,
  };

  return AffinityModel._(
    {
      for (final a in artists.values)
        a.key: ArtistAffinity(
          key: a.key,
          name: a.name,
          id: a.id,
          thumbnail: a.thumbnail,
          score: a.score,
          followed: a.followed,
        ),
    },
    songs,
    byTitle,
    avoidSongs,
    avoidArtists,
  );
}

// ---------------------------------------------------------------------------
// Seeds

class SongSeed {
  const SongSeed(this.stats, this.weight);

  final SongStats stats;

  /// 0..1, the song's score against the top song's.
  final double weight;

  SongItem get song => stats.song;
}

class ArtistSeed {
  const ArtistSeed(this.artist, this.weight);

  final ArtistAffinity artist;

  /// 0..1, the artist's score against the top artist's.
  final double weight;
}

class RecoSeeds {
  const RecoSeeds({this.songs = const [], this.artists = const []});

  static const RecoSeeds none = RecoSeeds();

  /// Their radios are fetched.
  final List<SongSeed> songs;

  /// Their artist pages are fetched. Only artists with a channel id.
  final List<ArtistSeed> artists;
}

/// Song seeds: the strongest songs, one per artist, without anything skipped lately. Artist
/// seeds: the strongest artists with a channel id.
///
/// With [random], the seeds are sampled from the top [songPool] songs and [artistPool] artists
/// with odds that follow the scores (Efraimidis-Spirakis, as Mochy's `weightedSample`), so a
/// refresh does not grow every row from the same few songs. Without it, the top ones are taken.
RecoSeeds pickSeeds(
  AffinityModel affinity, {
  int songCount = 3,
  int artistCount = 4,
  int songPool = 14,
  int artistPool = 8,
  math.Random? random,
  RecoWeights w = const RecoWeights(),
}) {
  double weightOf(double score, double max) =>
      max <= 0 ? w.minSeedWeight : (score / max).clamp(w.minSeedWeight, 1.0);

  List<T> choose<T>(List<T> candidates, int count, double Function(T) scoreOf) {
    if (random == null || candidates.length <= count) return candidates.take(count).toList();
    final keyed = [
      for (final c in candidates)
        (c, math.log(math.max(random.nextDouble(), 1e-9)) / math.max(scoreOf(c), 1e-6)),
    ]..sort((x, y) => y.$2.compareTo(x.$2));
    final chosen = {for (final k in keyed.take(count)) k.$1};
    // strongest first, whatever the draw
    return [for (final c in candidates) if (chosen.contains(c)) c];
  }

  final seenArtists = <String>{};
  final songs = [
    for (final s in affinity.rankedSongs)
      if (s.score > 0 && !affinity.avoids(s.song) && seenArtists.add(primaryArtistKey(s.song))) s,
  ].take(songPool).toList();
  final artists = affinity.rankedArtists
      .where((a) => a.id != null && a.score > 0 && !affinity.avoidArtists.contains(a.key))
      .take(artistPool)
      .toList();

  return RecoSeeds(
    songs: [
      for (final s in choose(songs, songCount, (SongStats s) => s.score))
        SongSeed(s, weightOf(s.score, affinity.maxSongScore)),
    ],
    artists: [
      for (final a in choose(artists, artistCount, (ArtistAffinity a) => a.score))
        ArtistSeed(a, weightOf(a.score, affinity.maxArtistScore)),
    ],
  );
}

// ---------------------------------------------------------------------------
// Candidates and ranking

enum RecoSource { radio, artistRadio, artistTop, home }

/// What was fetched for the seeds.
class RecoPool {
  const RecoPool({
    this.radios = const {},
    this.artistPages = const {},
    this.artistRadios = const {},
    this.home,
  });

  /// Seed artist key to the radio of that artist's top song.
  final Map<String, List<SongItem>> artistRadios;

  /// Seed song id to its radio (`next(videoId)` items).
  final Map<String, List<SongItem>> radios;

  /// Seed artist key ([ArtistAffinity.key]) to the artist page.
  final Map<String, ArtistPage> artistPages;

  /// The YouTube Music home feed.
  final HomePage? home;

  bool get isEmpty => radios.isEmpty && artistPages.isEmpty && artistRadios.isEmpty && home == null;
}

/// Why a song was put forward: the artist the listener likes that led to it.
class RecoReason {
  const RecoReason({required this.artistKey, required this.artistName, this.artistThumbnail});

  final String artistKey;
  final String artistName;
  final String? artistThumbnail;
}

class RecoPick {
  const RecoPick({required this.song, required this.score, this.reason, this.sources = const {}});

  final SongItem song;
  final double score;
  final RecoReason? reason;
  final Set<RecoSource> sources;

  @override
  String toString() => 'RecoPick(${song.title}, ${score.toStringAsFixed(2)})';
}

class _Candidate {
  _Candidate(this.song, this.order);

  SongItem song;
  final int order;

  /// One contribution per (source, seed): the same song twice in one radio counts once.
  final Map<String, double> contributions = {};
  final Map<String, RecoReason?> reasons = {};
  final Set<RecoSource> sources = {};
}

/// Every candidate in [pool], merged by id and by [songTitleKey], scored and sorted.
///
/// score = sum over (source, seed) of sourceWeight x seedWeight
///       + affinityBonus x (best artist affinity / top artist affinity)
///       - 2.0 when played in the last 24 h
///       - 0.8 when played in the last 7 days
///       + noveltyBonus when never played.
///
/// Not diversified: see [diversify].
List<RecoPick> scoreCandidates({
  required AffinityModel affinity,
  required RecoSeeds seeds,
  required RecoPool pool,
  required DateTime now,
  RecoWeights w = const RecoWeights(),
}) {
  final candidates = <_Candidate>[];
  final byId = <String, _Candidate>{};
  final byTitle = <String, _Candidate>{};

  void add(SongItem song, RecoSource source, String seedKey, double value, RecoReason? reason) {
    if (song.id.isEmpty || song.title.trim().isEmpty) return;
    // skipped lately, or by an artist the listener keeps skipping
    if (affinity.avoids(song)) return;
    final titleKey = songTitleKey(song);
    final found = byId[song.id] ?? byTitle[titleKey];
    final c = found ?? _Candidate(song, candidates.length);
    if (found == null) {
      candidates.add(c);
    } else if (c.song.isVideo && !song.isVideo) {
      // the audio upload of the same song plays better than its video
      c.song = song;
    }
    byId.putIfAbsent(song.id, () => c);
    byTitle.putIfAbsent(titleKey, () => c);
    final key = '${source.name}:$seedKey';
    final previous = c.contributions[key];
    if (previous == null || value > previous) {
      c.contributions[key] = value;
      c.reasons[key] = reason;
    }
    c.sources.add(source);
  }

  for (final seed in seeds.songs) {
    final items = pool.radios[seed.song.id];
    if (items == null) continue;
    final lead = seed.song.artists.isEmpty ? null : seed.song.artists.first;
    final known = lead == null ? null : affinity.artist(lead);
    final reason = lead == null
        ? null
        : RecoReason(artistKey: artistKeyOf(lead), artistName: lead.name, artistThumbnail: known?.thumbnail);
    for (final s in items) {
      if (s.id == seed.song.id) continue;
      add(s, RecoSource.radio, seed.song.id, w.radioWeight * seed.weight, reason);
    }
  }

  for (final seed in seeds.artists) {
    final page = pool.artistPages[seed.artist.key];
    if (page == null) continue;
    final reason = RecoReason(
      artistKey: seed.artist.key,
      artistName: seed.artist.name,
      artistThumbnail: seed.artist.thumbnail ?? page.artist.thumbnail,
    );
    for (final s in artistTopSongs(page)) {
      add(s, RecoSource.artistTop, seed.artist.key, w.artistTopWeight * seed.weight, reason);
    }
  }

  // "More like <artist>": the artist's radio without the artist
  for (final seed in seeds.artists) {
    final items = pool.artistRadios[seed.artist.key];
    if (items == null) continue;
    final reason = RecoReason(
      artistKey: seed.artist.key,
      artistName: seed.artist.name,
      artistThumbnail: seed.artist.thumbnail ?? pool.artistPages[seed.artist.key]?.artist.thumbnail,
    );
    for (final s in items) {
      if (s.artists.any((a) => artistKeyOf(a) == seed.artist.key)) continue;
      add(s, RecoSource.artistRadio, seed.artist.key, w.artistRadioWeight * seed.weight, reason);
    }
  }

  final home = pool.home;
  if (home != null) {
    for (var i = 0; i < home.sections.length; i++) {
      // earlier sections are YouTube's stronger picks
      final sectionWeight = math.max(0.4, 1 - 0.15 * i);
      for (final item in home.sections[i].items) {
        if (item is SongItem) add(item, RecoSource.home, 'section$i', w.homeWeight * sectionWeight, null);
      }
    }
  }

  final picks = <(RecoPick, int)>[];
  for (final c in candidates) {
    var score = 0.0;
    String? bestKey;
    for (final e in c.contributions.entries) {
      score += e.value;
      if (bestKey == null || e.value > c.contributions[bestKey]!) bestKey = e.key;
    }
    score += candidatePenalty(c.song, affinity, now, w);
    // the strongest artist-led reason, or none for songs only YouTube's home put forward
    RecoReason? reason = bestKey == null ? null : c.reasons[bestKey];
    reason ??= c.reasons.values.firstWhere((r) => r != null, orElse: () => null);
    picks.add((RecoPick(song: c.song, score: score, reason: reason, sources: c.sources), c.order));
  }
  picks.sort((a, b) {
    final byScore = b.$1.score.compareTo(a.$1.score);
    return byScore != 0 ? byScore : a.$2.compareTo(b.$2);
  });
  return [for (final p in picks) p.$1];
}

/// The part of a candidate's score that does not depend on where it came from: the artist
/// affinity bonus, the recent-play penalties and the novelty bonus.
double candidatePenalty(SongItem song, AffinityModel affinity, DateTime now, [RecoWeights w = const RecoWeights()]) {
  var score = 0.0;
  if (affinity.maxArtistScore > 0) {
    score += w.affinityBonus * (affinity.artistScoreFor(song) / affinity.maxArtistScore);
  }
  final stats = affinity.statsFor(song);
  final last = stats?.lastPlayed;
  if (last == null) {
    score += w.noveltyBonus;
  } else {
    final ago = now.difference(last);
    if (ago < const Duration(hours: 24)) score -= w.playedDayPenalty;
    if (ago < const Duration(days: 7)) score -= w.playedWeekPenalty;
  }
  return score;
}

/// Reorders [ranked] so no artist has more than [maxPerWindow] songs in any [window] consecutive
/// songs, keeping the order otherwise. Songs that cannot be placed without breaking that (the
/// tail of a single artist) are dropped.
List<T> diversify<T>(
  List<T> ranked,
  String Function(T item) artistOf, {
  int window = 5,
  int maxPerWindow = 2,
}) {
  final pending = List.of(ranked);
  final out = <T>[];
  while (pending.isNotEmpty) {
    final from = math.max(0, out.length - (window - 1));
    final recent = out.sublist(from);
    final index = pending.indexWhere((p) {
      final key = artistOf(p);
      var count = 0;
      for (final r in recent) {
        if (artistOf(r) == key) count++;
      }
      return count < maxPerWindow;
    });
    // nothing left fits: every remaining song is by an artist already at the limit
    if (index < 0) break;
    out.add(pending.removeAt(index));
  }
  return out;
}

/// The first [count] of [ranked] with at most `count * familiarShare` (at least one) songs the
/// listener has heard; the rest is new to them. Heard songs past the limit are only used when
/// there is nothing new left (Mochy's `pick`).
List<T> mostlyNew<T>(List<T> ranked, int count, bool Function(T) heard, {double familiarShare = 0.25}) {
  final limit = math.max(1, (count * familiarShare).floor());
  final out = <T>[];
  final held = <T>[];
  var familiar = 0;
  for (final item in ranked) {
    if (out.length >= count) break;
    if (!heard(item)) {
      out.add(item);
    } else if (familiar < limit) {
      familiar++;
      out.add(item);
    } else {
      held.add(item);
    }
  }
  for (final item in held) {
    if (out.length >= count) break;
    out.add(item);
  }
  return out;
}

/// Ranked and diversified recommendations.
List<RecoPick> rankRecommendations({
  required AffinityModel affinity,
  required RecoSeeds seeds,
  required RecoPool pool,
  required DateTime now,
  RecoWeights w = const RecoWeights(),
}) =>
    diversify(
      scoreCandidates(affinity: affinity, seeds: seeds, pool: pool, now: now, w: w),
      (RecoPick p) => primaryArtistKey(p.song),
      window: w.diversityWindow,
      maxPerWindow: w.maxPerArtistInWindow,
    );

/// The songs of an artist page's first song section (its top songs).
List<SongItem> artistTopSongs(ArtistPage page) {
  for (final s in page.sections) {
    final songs = s.items.whereType<SongItem>().where((x) => !x.isVideo).toList();
    if (songs.isNotEmpty) return songs;
  }
  for (final s in page.sections) {
    final songs = s.items.whereType<SongItem>().toList();
    if (songs.isNotEmpty) return songs;
  }
  return const [];
}

// ---------------------------------------------------------------------------
// Shelves

/// One page of the home hero.
class HeroPick {
  const HeroPick({
    required this.item,
    required this.label,
    this.subject,
    this.subjectThumbnail,
    this.roundSubject = false,
  });

  final YTItem item;

  /// "Because you listen to", or a YouTube section title.
  final String label;

  /// The artist after the label.
  final String? subject;
  final String? subjectThumbnail;
  final bool roundSubject;
}

/// "Because you like `artist`".
class ArtistShelf {
  const ArtistShelf({required this.title, required this.artist, required this.items});

  final String title;
  final ArtistAffinity artist;

  /// Songs first, then the artist's albums, then related artists.
  final List<YTItem> items;
}

/// The shelves that need the network.
class RecoShelves {
  const RecoShelves({
    this.fresh = false,
    this.hero = const [],
    this.quickPicks = const [],
    this.becauseYouLike = const [],
    this.mixedForYou = const [],
  });

  /// Built for a fresh install: only the hero (from YouTube's home) is filled.
  final bool fresh;
  final List<HeroPick> hero;
  final List<SongItem> quickPicks;
  final List<ArtistShelf> becauseYouLike;
  final List<SongItem> mixedForYou;
}

/// The shelves built from the library alone.
class LocalShelves {
  const LocalShelves({
    this.recentlyPlayed = const [],
    this.liked = const [],
    this.yourArtists = const [],
    this.forgottenFavorites = const [],
  });

  /// Distinct songs, last played first.
  final List<SongItem> recentlyPlayed;

  /// For the Liked card that leads Recently played.
  final List<SongItem> liked;
  final List<ArtistItem> yourArtists;
  final List<SongItem> forgottenFavorites;

  bool get isEmpty => recentlyPlayed.isEmpty && liked.isEmpty && yourArtists.isEmpty && forgottenFavorites.isEmpty;
}

const int quickPicksCount = 16;
const int heroCount = 5;
const int mixedForYouCount = 20;
const String heroReasonLabel = 'Because you listen to';

/// The hero from YouTube's home: the first section with pictures.
List<HeroPick> heroFromHome(HomePage? home) {
  if (home == null) return const [];
  for (final section in home.sections) {
    final items = section.items.where((i) => i.thumbnail != null).take(heroCount).toList();
    if (items.isEmpty) continue;
    return [for (final i in items) HeroPick(item: i, label: section.title)];
  }
  return const [];
}

/// Quick picks (top 16), "Because you like" for the top 2 artists, "Mixed for you" (the next 20)
/// and the hero (the top 5). A fresh install gets only the hero, from YouTube's home.
RecoShelves buildRecoShelves({
  required RecoSignals signals,
  required AffinityModel affinity,
  required RecoSeeds seeds,
  required RecoPool pool,
  required DateTime now,
  RecoWeights w = const RecoWeights(),
}) {
  if (signals.isFresh) return RecoShelves(fresh: true, hero: heroFromHome(pool.home));

  final ranked = rankRecommendations(affinity: affinity, seeds: seeds, pool: pool, now: now, w: w);
  final quick = mostlyNew(
    ranked,
    quickPicksCount,
    (RecoPick p) => affinity.heard(p.song, now, w.maxAge),
    familiarShare: w.familiarShare,
  );
  final used = <String>{for (final p in quick) p.song.id};
  final rest = [
    for (final p in ranked)
      if (!used.contains(p.song.id)) p,
  ];

  final because = <ArtistShelf>[];
  for (final seed in seeds.artists.take(2)) {
    final artist = seed.artist;
    final page = pool.artistPages[artist.key];
    final songs = <SongItem>[
      for (final p in rest)
        if (p.reason?.artistKey == artist.key && !used.contains(p.song.id)) p.song,
    ].take(8).toList();
    if (page != null && songs.length < 4) {
      for (final s in artistTopSongs(page)) {
        if (songs.length >= 8) break;
        if (!used.contains(s.id) && songs.every((x) => x.id != s.id)) songs.add(s);
      }
    }
    final albums = <YTItem>[];
    final related = <YTItem>[];
    if (page != null) {
      for (final section in page.sections) {
        for (final item in section.items) {
          if (item is AlbumItem && albums.length < 4) albums.add(item);
          if (item is ArtistItem && item.id != artist.id && related.length < 6) related.add(item);
        }
      }
    }
    final items = <YTItem>[...songs, ...albums, ...related];
    if (items.length < 3) continue;
    used.addAll(songs.map((s) => s.id));
    because.add(ArtistShelf(title: 'Because you like ${artist.name}', artist: artist, items: items));
  }

  final mixed = [
    for (final p in rest)
      if (!used.contains(p.song.id)) p.song,
  ].take(mixedForYouCount).toList();

  var hero = [
    for (final p in quick.take(heroCount))
      HeroPick(
        item: p.song,
        label: p.reason == null ? 'Picked for you' : heroReasonLabel,
        subject: p.reason?.artistName,
        subjectThumbnail: p.reason?.artistThumbnail,
        roundSubject: true,
      ),
  ];
  if (hero.isEmpty) hero = heroFromHome(pool.home);

  return RecoShelves(
    hero: hero,
    quickPicks: [for (final p in quick) p.song],
    becauseYouLike: because,
    mixedForYou: mixed,
  );
}

/// Recently played (distinct, newest first), Your artists (followed first, then the most played
/// artists with a channel id; only followed ones on a fresh install) and Forgotten favorites
/// (liked or played a lot, but not in the last 30 days).
LocalShelves buildLocalShelves({
  required RecoSignals signals,
  required AffinityModel affinity,
  required DateTime now,
  int recentCount = 20,
  int artistCount = 12,
  int forgottenCount = 16,
}) {
  final seen = <String>{};
  final recent = <SongItem>[
    for (final e in signals.history)
      if (seen.add(e.song.id)) e.song,
  ].take(recentCount).toList();

  final artists = <ArtistItem>[...signals.followed];
  final ids = {for (final a in artists) a.id};
  if (!signals.isFresh) {
    for (final a in affinity.rankedArtists) {
      if (artists.length >= artistCount) break;
      final item = a.asItem;
      if (item == null || a.score <= 0 || !ids.add(item.id)) continue;
      artists.add(item);
    }
  }

  const heavyMs = 10 * 60 * 1000;
  final cutoff = now.subtract(const Duration(days: 30));
  final forgotten = affinity.songs.values
      .where((s) => (s.liked || s.plays >= 3 || s.playedMs >= heavyMs) && s.lastPlayed != null && s.lastPlayed!.isBefore(cutoff))
      .toList()
    ..sort((a, b) {
      int weight(SongStats s) => s.playedMs + (s.liked ? heavyMs : 0);
      return weight(b).compareTo(weight(a));
    });

  return LocalShelves(
    recentlyPlayed: recent,
    liked: signals.liked,
    yourArtists: artists.take(artistCount).toList(),
    forgottenFavorites: [for (final s in forgotten.take(forgottenCount)) s.song],
  );
}
