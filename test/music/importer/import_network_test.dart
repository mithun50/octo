// Talks to Spotify, Apple Music, Deezer and YouTube Music. Run with:
//   flutter test test/music/importer --tags network
// and leave it out with --exclude-tags network.
@Tags(['network'])
library;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/importer/import_models.dart';
import 'package:octo/music/importer/link_importer.dart';
import 'package:octo/music/importer/track_matcher.dart';
import 'package:octo/music/innertube/innertube.dart';
import 'package:octo/music/models.dart';
import 'package:octo/music/music_repository.dart';

void main() {
  late Dio dio;
  late MusicRepository repo;
  late LinkImporter importer;

  setUpAll(() {
    dio = Dio();
    repo = MusicRepository(InnerTube());
    importer = LinkImporter(dioLinkGet(dio), repo);
  });
  tearDownAll(() => dio.close());

  void check(ParsedImport parsed, ImportSource source) {
    expect(parsed.source, source);
    final p = parsed.playlists.single;
    // ignore: avoid_print
    print('${source.label}: "${p.name}", ${p.tracks.length} songs, cover ${p.cover != null}, first ${p.tracks.first}');
    expect(p.name, isNotEmpty);
    expect(p.tracks.length, greaterThan(5));
    expect(p.tracks.first.title, isNotEmpty);
    expect(p.tracks.first.artist, isNotEmpty);
  }

  test('Spotify playlist link', () async {
    check(await importer.fetch('https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=x'), ImportSource.spotify);
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('Apple Music playlist link', () async {
    check(
      await importer.fetch('https://music.apple.com/us/playlist/todays-hits/pl.f4d106fed2bd41149aaacabb233eb5eb'),
      ImportSource.appleMusic,
    );
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('Deezer playlist link', () async {
    check(await importer.fetch('https://www.deezer.com/playlist/3155776842'), ImportSource.deezer);
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('the first Spotify tracks are found on YouTube Music', () async {
    final parsed = await importer.fetch('https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M');
    final matcher = TrackMatcher(
      (q, f) async => (await repo.search(q, f)).items.whereType<SongItem>().toList(),
    );
    var found = 0;
    final tracks = parsed.playlists.single.tracks.take(10).toList();
    for (final t in tracks) {
      final s = await matcher.match(t);
      // ignore: avoid_print
      print('${t.title} / ${t.artist} (${(t.durationMs ?? 0) ~/ 1000}s) -> '
          '${s == null ? 'NOT FOUND' : '${s.title} / ${s.artistsText} (${s.durationSec}s) ${s.id}'}');
      if (s != null) found++;
    }
    expect(found, greaterThanOrEqualTo(8));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
