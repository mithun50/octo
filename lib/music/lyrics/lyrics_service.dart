/// Finds a song's lyrics across every provider at once (design.md 11.1).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models.dart';
import '../music_providers.dart';
import 'lyrics_models.dart';
import 'lyrics_providers.dart';

/// The best of [results], which are listed in provider priority order: word
/// timing over line timing over plain text, then the earlier provider. Empty
/// results never win.
Lyrics? pickBestLyrics(List<Lyrics?> results) {
  Lyrics? best;
  for (final r in results) {
    if (r == null || r.isEmpty) continue;
    if (best == null || r.sync.rank > best.sync.rank) best = r;
  }
  return best;
}

/// One provider's state while a lookup runs.
sealed class LyricsOutcome {
  const LyricsOutcome();
}

class LyricsPending extends LyricsOutcome {
  const LyricsPending();
}

class LyricsSettled extends LyricsOutcome {
  const LyricsSettled(this.lyrics);
  final Lyrics? lyrics;
}

/// Whether a lookup can finish now, and with what. [outcomes] are in
/// priority order. A word-timed result wins as soon as every provider before
/// it has settled without one; otherwise the lookup waits for everyone and
/// then takes [pickBestLyrics]. Returns `(done, lyrics)`.
(bool, Lyrics?) decideLyrics(List<LyricsOutcome> outcomes) {
  for (final o in outcomes) {
    if (o is LyricsPending) break;
    final l = (o as LyricsSettled).lyrics;
    if (l != null && !l.isEmpty && l.sync == LyricsSync.word) return (true, l);
  }
  if (outcomes.any((o) => o is LyricsPending)) return (false, null);
  return (true, pickBestLyrics([for (final o in outcomes) (o as LyricsSettled).lyrics]));
}

class LyricsService {
  LyricsService(this.providers, {this.timeout = const Duration(seconds: 15)});

  /// In priority order.
  final List<LyricsProvider> providers;
  final Duration timeout;

  final Map<String, Lyrics?> _cache = {};
  final Map<String, Future<Lyrics?>> _inflight = {};
  final Set<String> _failed = {};

  /// Whether a lookup for [videoId] has finished before (found or not).
  bool hasCached(String videoId) => _cache.containsKey(videoId);

  /// The cached result for [videoId], null when not found or never looked up.
  Lyrics? cached(String videoId) => _cache[videoId];

  /// Forgets [videoId], so the next lookup asks the providers again.
  void evict(String videoId) => _cache.remove(videoId);

  /// Whether the last lookup for [videoId] found nothing because providers
  /// failed or timed out (not cached, so the next lookup asks again).
  bool lookupFailed(String videoId) => _failed.contains(videoId);

  /// The song's lyrics, or null when no provider has them. Never throws.
  /// Results, including "not found", are cached per video id for the
  /// session; a lookup that found nothing because a provider failed or
  /// timed out is not (Mochy LyricsHelper.kt:104-110 does not save "no
  /// connection" as the answer either).
  Future<Lyrics?> lyricsFor(LyricsQuery query) {
    final id = query.videoId;
    if (_cache.containsKey(id)) return Future.value(_cache[id]);
    return _inflight[id] ??= _run(query).then((r) {
      _inflight.remove(id);
      if (r.lyrics == null && r.failed) {
        _failed.add(id);
      } else {
        _failed.remove(id);
        _cache[id] = r.lyrics;
      }
      return r.lyrics;
    });
  }

  Future<({Lyrics? lyrics, bool failed})> _run(LyricsQuery query) {
    if (providers.isEmpty) return Future.value((lyrics: null, failed: false));
    final outcomes = List<LyricsOutcome>.filled(providers.length, const LyricsPending());
    final done = Completer<({Lyrics? lyrics, bool failed})>();
    var failed = false;
    void check() {
      if (done.isCompleted) return;
      final (finished, lyrics) = decideLyrics(outcomes);
      if (finished) done.complete((lyrics: lyrics, failed: failed));
    }

    for (var i = 0; i < providers.length; i++) {
      final index = i;
      Future<Lyrics?> attempt;
      try {
        attempt = providers[i].fetch(query).timeout(timeout);
      } catch (_) {
        attempt = Future.error(StateError('provider threw'));
      }
      attempt.then<Lyrics?>((l) => l, onError: (Object _) {
        failed = true;
        return null;
      }).then((l) {
        outcomes[index] = LyricsSettled(l);
        check();
      });
    }
    return done.future;
  }
}

/// The lookup's query for [song].
LyricsQuery lyricsQueryFor(SongItem song) => LyricsQuery(
      videoId: song.id,
      title: song.title,
      artist: song.artistsText,
      album: song.album?.name,
      durationSec: song.durationSec,
    );

final lyricsHttpProvider = Provider<LyricsHttp>((ref) {
  final http = DioLyricsHttp();
  ref.onDispose(http.close);
  return http;
});

/// Default order: BetterLyrics, SimpMusic, LRCLIB, YouTube Music.
final lyricsServiceProvider = Provider<LyricsService>((ref) {
  final http = ref.watch(lyricsHttpProvider);
  return LyricsService([
    BetterLyricsProvider(http),
    SimpMusicLyricsProvider(http),
    LrclibLyricsProvider(http),
    YouTubeMusicLyricsProvider(ref.watch(musicRepositoryProvider)),
  ]);
});

/// A song's lyrics. Null data means no provider had any.
final lyricsProvider = FutureProvider.autoDispose.family<Lyrics?, LyricsQuery>(
  (ref, query) => ref.watch(lyricsServiceProvider).lyricsFor(query),
);
