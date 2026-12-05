import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/importer/import_models.dart';
import 'package:octo/music/importer/track_matcher.dart';
import 'package:octo/music/models.dart';

SongItem song(String id, String title, String artist, {int? sec, bool video = false, String? album}) => SongItem(
      id: id,
      title: title,
      artists: [ArtistRef(artist)],
      durationSec: sec,
      isVideo: video,
      album: album == null ? null : AlbumRef(album, 'MPREb_$id'),
    );

void main() {
  group('text', () {
    test('normalizeText folds case, accents and punctuation', () {
      expect(TrackMatcher.normalizeText('Beyoncé - Déjà Vu!'), 'beyonce deja vu');
      expect(TrackMatcher.normalizeText('  AC/DC  '), 'ac dc');
    });

    test('titles lose remaster, feat and video notes', () {
      expect(TrackMatcher.cleanTitleForSearch('Heroes - 2017 Remaster'), 'Heroes');
      expect(TrackMatcher.cleanTitleForSearch('Stay (feat. Justin Bieber)'), 'Stay');
      expect(TrackMatcher.cleanTitleForSearch('Blinding Lights (Official Video)'), 'Blinding Lights');
      expect(TrackMatcher.cleanTitleForSearch('(Remastered)'), '(Remastered)');
    });

    test('artists split on the usual separators', () {
      expect(TrackMatcher.splitArtists('A, B & C feat. D'), ['A', 'B', 'C', 'D']);
      expect(TrackMatcher.splitArtists('Simon and Garfunkel'), ['Simon', 'Garfunkel']);
    });

    test('similarity', () {
      expect(TrackMatcher.similarity('blinding lights', 'blinding lights'), 1);
      expect(TrackMatcher.similarity('lights blinding', 'blinding lights'), 1);
      expect(TrackMatcher.similarity('song', 'song pt 1'), closeTo(0.8, 0.01));
      expect(TrackMatcher.similarity('yesterday', 'tomorrow never knows'), lessThan(0.45));
      expect(TrackMatcher.similarity('', 'a'), 0);
    });

    test('the search query is the clean title and the first artist', () {
      const t = ImportedTrack(title: 'Stay (with Justin Bieber)', artist: 'The Kid LAROI, Justin Bieber');
      expect(TrackMatcher.searchQuery(t), 'Stay The Kid LAROI');
    });
  });

  group('score', () {
    const track = ImportedTrack(title: 'Blinding Lights', artist: 'The Weeknd', album: 'After Hours', durationMs: 200000);

    test('the same recording scores about 1, another song 0', () {
      expect(
        TrackMatcher.score(track, song('a', 'Blinding Lights', 'The Weeknd', sec: 201, album: 'After Hours')),
        closeTo(1.1, 0.001),
      );
      expect(TrackMatcher.score(track, song('b', 'Save Your Tears', 'The Weeknd', sec: 200)), 0);
    });

    test('a remix or live take the source did not ask for is pushed down', () {
      final plain = TrackMatcher.score(track, song('a', 'Blinding Lights', 'The Weeknd', sec: 200));
      final remix = TrackMatcher.score(track, song('r', 'Blinding Lights (Remix)', 'The Weeknd', sec: 200));
      final live = TrackMatcher.score(
        track,
        song('l', 'Blinding Lights', 'The Weeknd', sec: 200, album: 'Live at SoFi Stadium'),
      );
      // the title is only contained (0.8, so 0.1 less), and the version word costs 0.3
      expect(remix, closeTo(plain - 0.4, 0.001));
      expect(live, closeTo(plain - 0.3, 0.001));
    });

    test('a video titled "artist - title" still counts the artist', () {
      final s = TrackMatcher.score(
        track,
        song('v', 'The Weeknd - Blinding Lights (Official Video)', 'TheWeekndVEVO', sec: 200, video: true),
      );
      expect(s, greaterThan(TrackMatcher.videoAccept));
    });

    test('a very different length counts against a result', () {
      final near = TrackMatcher.score(track, song('a', 'Blinding Lights', 'The Weeknd', sec: 203));
      final far = TrackMatcher.score(track, song('a', 'Blinding Lights', 'The Weeknd', sec: 400));
      expect(near - far, closeTo(0.5, 0.001));
    });
  });

  group('match', () {
    test('a known video id needs no search', () async {
      final m = TrackMatcher((_, _) async => fail('searched'));
      final s = await m.match(const ImportedTrack(title: 'T', artist: 'A & B', videoId: 'abcdefghijk', durationMs: 61000));
      expect(s!.id, 'abcdefghijk');
      expect(s.durationSec, 61);
      expect([for (final a in s.artists) a.name], ['A', 'B']);
      expect(s.thumbnail, 'https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg');
    });

    test('prefers the song whose length is close, over a better-titled long take', () async {
      final m = TrackMatcher((q, f) async => f == SearchFilter.songs
          ? [
              song('ext', 'Blinding Lights', 'The Weeknd', sec: 260, album: 'After Hours'),
              song('ok', 'Blinding Lights', 'The Weeknd', sec: 201),
            ]
          : []);
      final s = await m.match(const ImportedTrack(title: 'Blinding Lights', artist: 'The Weeknd', durationMs: 200000));
      expect(s!.id, 'ok');
    });

    test('falls back to a video when no song is close', () async {
      final filters = <SearchFilter>[];
      final m = TrackMatcher((q, f) async {
        filters.add(f);
        return f == SearchFilter.songs
            ? [song('x', 'Something Else', 'Nobody', sec: 100)]
            : [song('v', 'Rare Demo', 'Small Band', sec: 150, video: true)];
      });
      final s = await m.match(const ImportedTrack(title: 'Rare Demo', artist: 'Small Band', durationMs: 150000));
      expect(s!.id, 'v');
      expect(filters, [SearchFilter.songs, SearchFilter.videos]);
    });

    test('nothing close is no match, and a repeat is searched once', () async {
      var searches = 0;
      final m = TrackMatcher((q, f) async {
        searches++;
        return [song('x', 'Something Else', 'Nobody', sec: 100)];
      });
      const t = ImportedTrack(title: 'Unknown Track', artist: 'Ghost');
      expect(await m.match(t), isNull);
      expect(await m.match(t), isNull);
      expect(searches, 2); // songs and videos, once each
    });

    test('a failing search is retried once, then gives up without throwing', () async {
      var calls = 0;
      final m = TrackMatcher((q, f) async {
        calls++;
        throw Exception('offline');
      }, retryDelay: Duration.zero);
      expect(await m.match(const ImportedTrack(title: 'A', artist: 'B')), isNull);
      expect(calls, 4);
    });
  });
}
