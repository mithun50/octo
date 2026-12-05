/// Riverpod wiring for the recommendations (plain providers, no codegen).
///
/// - [recoShelvesProvider]: the shelves that need the network (Quick picks, Because you like,
///   Mixed for you, the hero), as an `AsyncValue`. Built from a snapshot of the library, so the
///   home does not reshuffle under the listener's finger; pull-to-refresh rebuilds it
///   ([refreshRecommendations]).
/// - [localShelvesProvider]: Recently played, Your artists and Forgotten favorites, live from the
///   library.
/// - [ytHomeProvider]: the YouTube Music home's first page, shared with the home feed.
library;

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../library/library_store.dart';
import '../../../music/models.dart';
import '../../../music/music_providers.dart';
import 'reco_cache.dart';
import 'reco_engine.dart';
import 'reco_sources.dart';

/// Failures surface at once with a retry button instead of being retried in the background.
Duration? noProviderRetry(int retryCount, Object error) => null;

/// The engine's idea of now. Tests override it.
final recoClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Draws the seeds, so a refresh grows the rows from other favourites. Tests override it with
/// null for the plain top seeds.
final recoRandomProvider = Provider<math.Random?>((ref) => math.Random());

/// Fetched sources, kept 30 minutes.
final recoCacheProvider = Provider<RecoCache>((ref) => RecoCache(clock: ref.watch(recoClockProvider)));

/// The library as the engine sees it.
RecoSignals recoSignalsOf(LibraryState library) => RecoSignals(
      history: [for (final e in library.history) RecoListen(e.song, e.at, e.playedMs)],
      liked: library.liked,
      skips: [for (final s in library.skips) RecoSkip(s.songId, s.artists, s.at)],
      followed: [
        for (final a in library.artists) ArtistItem(id: a.id, title: a.name, thumbnail: a.thumbnail),
      ],
    );

/// The YouTube Music home feed's first page (no chip), cached with the other sources.
final ytHomeProvider = FutureProvider<HomePage>(
  (ref) {
    final repo = ref.watch(musicRepositoryProvider);
    return ref.watch(recoCacheProvider).get<HomePage>('home', () => repo.home());
  },
  retry: noProviderRetry,
);

/// The recommendation shelves. Recomputed when the library goes from empty to not (the first
/// listen or like) and on [refreshRecommendations].
final recoShelvesProvider = FutureProvider<RecoShelves>(
  (ref) async {
    ref.watch(libraryProvider.select((s) => s.history.isEmpty && s.liked.isEmpty));
    final repo = ref.watch(musicRepositoryProvider);
    final cache = ref.watch(recoCacheProvider);
    final home = ref.watch(ytHomeProvider.future);
    final now = ref.read(recoClockProvider)();
    final signals = recoSignalsOf(ref.read(libraryProvider));
    final affinity = buildAffinity(signals, now);
    final seeds = signals.isFresh ? RecoSeeds.none : pickSeeds(affinity, random: ref.read(recoRandomProvider));
    final pool = await fetchRecoPool(repo: repo, cache: cache, seeds: seeds, home: home);
    return buildRecoShelves(signals: signals, affinity: affinity, seeds: seeds, pool: pool, now: now);
  },
  retry: noProviderRetry,
);

/// The shelves that need no network, live from the library.
final localShelvesProvider = Provider<LocalShelves>((ref) {
  final library = ref.watch(libraryProvider);
  final now = ref.read(recoClockProvider)();
  final signals = recoSignalsOf(library);
  return buildLocalShelves(signals: signals, affinity: buildAffinity(signals, now), now: now);
});

/// Pull-to-refresh: drops the cached sources and rebuilds the recommendations and the home
/// feed's first page. Completes when the recommendations are in (or failed).
Future<void> refreshRecommendations(WidgetRef ref) async {
  ref.read(recoCacheProvider).clear();
  ref.invalidate(ytHomeProvider);
  ref.invalidate(recoShelvesProvider);
  try {
    await ref.read(recoShelvesProvider.future);
  } catch (_) {
    // the page shows the error with a retry button
  }
}
