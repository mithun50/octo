/// Fetches the recommendation candidates for a set of seeds.
library;

import '../../../music/models.dart';
import '../../../music/music_repository.dart';
import 'reco_cache.dart';
import 'reco_engine.dart';

/// Every source failed; [error] is the first failure (for the offline message).
class RecoSourcesFailed implements Exception {
  const RecoSourcesFailed(this.error);

  final Object error;

  @override
  String toString() => 'RecoSourcesFailed($error)';
}

/// Radios of the seed songs, artist pages of the seed artists and the YouTube home, each through
/// [cache]. One failing source is skipped; when all of them fail, [RecoSourcesFailed] is thrown.
Future<RecoPool> fetchRecoPool({
  required MusicRepository repo,
  required RecoCache cache,
  required RecoSeeds seeds,
  Future<HomePage>? home,
}) async {
  final errors = <Object>[];

  Future<T?> guard<T>(Future<T> f) async {
    try {
      return await f;
    } catch (e) {
      errors.add(e);
      return null;
    }
  }

  final radioFutures = {
    for (final s in seeds.songs)
      s.song.id: guard(cache.get<NextResult>('radio:${s.song.id}', () => repo.next(s.song.id))),
  };
  final artistFutures = {
    for (final a in seeds.artists)
      a.artist.key: guard(cache.get<ArtistPage>('artist:${a.artist.id}', () => repo.artist(a.artist.id!))),
  };
  // "More like": the radio of each seed artist's top song, once the artist page is in
  final artistRadioFutures = {
    for (final a in seeds.artists)
      a.artist.key: artistFutures[a.artist.key]!.then((page) async {
        if (page == null) return null;
        final top = artistTopSongs(page);
        if (top.isEmpty) return null;
        final id = top.first.id;
        return guard(Future.sync(() => cache.get<NextResult>('radio:$id', () async => repo.next(id))));
      }),
  };
  final homeFuture = home == null ? null : guard(home);

  final radios = <String, List<SongItem>>{};
  for (final e in radioFutures.entries) {
    final r = await e.value;
    if (r != null) radios[e.key] = r.items;
  }
  final pages = <String, ArtistPage>{};
  for (final e in artistFutures.entries) {
    final p = await e.value;
    if (p != null) pages[e.key] = p;
  }
  final artistRadios = <String, List<SongItem>>{};
  for (final e in artistRadioFutures.entries) {
    final r = await e.value;
    if (r != null) artistRadios[e.key] = r.items;
  }
  final homePage = homeFuture == null ? null : await homeFuture;

  final pool = RecoPool(radios: radios, artistPages: pages, artistRadios: artistRadios, home: homePage);
  final asked = radioFutures.length + artistFutures.length + (homeFuture == null ? 0 : 1);
  if (asked > 0 && pool.isEmpty && errors.isNotEmpty) throw RecoSourcesFailed(errors.first);
  return pool;
}
