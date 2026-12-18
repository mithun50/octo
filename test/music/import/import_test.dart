import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/import/csv_import.dart';
import 'package:octo/music/import/import_link.dart';
import 'package:octo/music/import/import_models.dart';
import 'package:octo/music/import/playlist_importer.dart';
import 'package:octo/music/import/spotify_embed.dart';
import 'package:octo/music/import/track_matcher.dart';
import 'package:octo/music/innertube/innertube.dart';
import 'package:octo/music/models.dart';
import 'package:octo/music/music_repository.dart';

import '../fixture_loader.dart';
import '../fixture_transport.dart';

SongItem _song(String title, List<String> artists, int? sec, {bool explicit = false, String id = 'x', String? album}) =>
    SongItem(
      id: id,
      title: title,
      artists: [for (final a in artists) ArtistRef(a)],
      durationSec: sec,
      explicit: explicit,
      album: album == null ? null : AlbumRef(album, 'MPRE'),
    );

/// Answers every search from [answer].
class _Repo extends MusicRepository {
  _Repo(this.answer) : super(InnerTube(dio: Dio()));
  final List<SongItem> Function(String query) answer;
  int searches = 0;

  @override
  Future<SearchPage> search(String query, SearchFilter filter, {String? continuation}) async {
    searches++;
    return SearchPage(items: answer(query));
  }
}

void main() {
  group('ImportLink', () {
    const id = '37i9dQZF1DXcBWIGoYBM5M';
    test('reads every shape of Spotify link', () {
      for (final text in [
        'https://open.spotify.com/playlist/$id',
        'https://open.spotify.com/playlist/$id?si=abc&pt=1',
        'https://open.spotify.com/intl-de/playlist/$id',
        'https://open.spotify.com/user/someone/playlist/$id',
        'https://open.spotify.com/embed/playlist/$id',
        'spotify:playlist:$id',
        'Listen to this: https://open.spotify.com/playlist/$id?si=1 nice',
      ]) {
        expect(ImportLink.parse(text), const ImportLink(ImportLinkKind.spotifyPlaylist, id), reason: text);
      }
      expect(ImportLink.parse('https://open.spotify.com/album/$id')?.kind, ImportLinkKind.spotifyAlbum);
      expect(ImportLink.parse('https://open.spotify.com/track/$id')?.kind, ImportLinkKind.spotifyTrack);
    });

    test('knows Liked Songs, short links and YouTube playlists', () {
      expect(ImportLink.parse('https://open.spotify.com/collection/tracks')?.kind, ImportLinkKind.spotifyLiked);
      expect(ImportLink.parse('https://spotify.link/AbC123'),
          const ImportLink(ImportLinkKind.spotifyShort, 'https://spotify.link/AbC123'));
      expect(ImportLink.parse('https://music.youtube.com/playlist?list=PLabc_-1&si=x'),
          const ImportLink(ImportLinkKind.youTubePlaylist, 'PLabc_-1'));
      expect(ImportLink.parse('https://www.youtube.com/watch?v=1&list=PLabc')?.id, 'PLabc');
    });

    test('anything else is not a link', () {
      for (final text in ['', 'hello', 'https://example.com/playlist/$id', 'https://open.spotify.com/playlist/short']) {
        expect(ImportLink.parse(text), isNull, reason: text);
      }
    });
  });

  group('SpotifyEmbed', () {
    test('reads a playlist', () {
      final s = SpotifyEmbed.parse(loadFixtureText('spotify_playlist.txt'));
      expect(s.name, 'Today’s Top Hits');
      expect(s.author, 'Spotify');
      expect(s.cover, startsWith('https://i.scdn.co/'));
      expect(s.tracks, hasLength(6));
      expect(s.tracks.first.title, 'Stop The Wedding!');
      expect(s.tracks.first.durationSec, 199);
      expect(s.tracks[2].artists, ['KAROL G', 'Judeline', 'rusowsky']);
    });

    test('reads a single track', () {
      final s = SpotifyEmbed.parse(loadFixtureText('spotify_track.txt'));
      expect(s.tracks.single.title, 'Cut To The Feeling');
      expect(s.tracks.single.artists, ['Carly Rae Jepsen']);
      expect(s.tracks.single.durationSec, 208);
      expect(s.cover, isNotNull);
    });

    test('a private or missing playlist, and a page that changed, say so', () {
      expect(() => SpotifyEmbed.parse(loadFixtureText('spotify_not_found.txt')),
          throwsA(isA<ImportException>().having((e) => e.message, 'message', contains('public'))));
      for (final html in ['', '<html></html>', '<script id="__NEXT_DATA__">{"props":{}}</script>']) {
        expect(() => SpotifyEmbed.parse(html),
            throwsA(isA<ImportException>().having((e) => e.message, 'message', SpotifyEmbed.changedMessage)));
      }
    });

    test('reads the real song count', () {
      expect(SpotifyEmbed.parseSongCount('<meta name="music:song_count" content="150"/>'), 150);
      expect(SpotifyEmbed.parseSongCount('<html>'), isNull);
    });
  });

  group('CSV', () {
    test('reads Exportify files: quotes, commas, line breaks, BOM', () {
      final s = parseCsvPlaylist(
        '\ufeff"Track URI","Track Name","Album Name","Artist Name(s)","Duration (ms)","Explicit"\r\n'
        '"spotify:track:1","Hello, ""World""","Al\nbum","A;B, The C","200400","true"\r\n'
        '\r\n'
        '"spotify:track:2","Two","","D","","false"\r\n',
        name: 'Liked',
      );
      expect(s.tracks, hasLength(2));
      expect(s.tracks[0].title, 'Hello, "World"');
      expect(s.tracks[0].artists, ['A', 'B, The C']);
      expect(s.tracks[0].durationSec, 200);
      expect(s.tracks[0].explicit, isTrue);
      expect(s.tracks[1].album, isNull);
      expect(s.tracks[1].durationSec, isNull);
    });

    test('other column names and semicolons', () {
      final s = parseCsvPlaylist('Title;Artist\nOne;Two\n', name: 'x');
      expect(s.tracks.single.artists, ['Two']);
    });

    test('a file that is not a playlist is refused', () {
      for (final text in ['', 'a,b\n1,2', 'Track Name,Artist Name\n']) {
        expect(() => parseCsvPlaylist(text, name: 'x'), throwsA(isA<ImportException>()), reason: text);
      }
    });
  });

  group('matching', () {
    const track = ImportTrack(title: 'One Dance', artists: ['Drake', 'Wizkid', 'Kyla'], durationSec: 174, explicit: false);

    test('takes the right song over a karaoke version and a live take', () {
      final m = bestMatch(track, [
        _song('One Dance', ['Karaoke Hits Band'], 174, id: 'karaoke'),
        _song('One Dance (Live)', ['Drake'], 174, id: 'live'),
        _song('One Dance (feat. Wizkid & Kyla)', ['Drake'], 174, id: 'right'),
      ]);
      expect(m.song?.id, 'right');
      expect(m.needsReview, isFalse);
    });

    test('only wrong versions: nothing rather than a karaoke cover', () {
      expect(bestMatch(track, [_song('One Dance', ['Karaoke Hits Band'], 174)]).song, isNull);
      expect(bestMatch(track, [_song('One Dance', ['Drake'], 300)]).song, isNull);
      expect(bestMatch(track, const []).song, isNull);
    });

    test('a remix in place of the original is only offered for review or dropped', () {
      final m = bestMatch(track, [_song('One Dance (Remix)', ['Drake', 'Wizkid', 'Kyla'], 174)]);
      expect(m.score, lessThan(autoAcceptScore));
    });

    test('accents, punctuation, remaster notes and & do not matter', () {
      expect(
        scoreMatch(
          const ImportTrack(title: 'Déjà Vu - Remastered 2011', artists: ['Beyoncé', 'Simon & Garfunkel'], durationSec: 200),
          _song("Deja Vu", ['Beyonce', 'Simon and Garfunkel'], 201),
        ),
        100,
      );
    });

    test('a title word is not a version', () {
      expect(splitTitle('Live Forever').versions, isEmpty);
      expect(splitTitle('Wonderwall (Live at Wembley)').versions, {'live'});
      expect(splitTitle('Clarity - Acoustic').versions, {'acoustic'});
    });

    test('Hindi titles keep their vowels', () {
      expect(foldText('तुम ही हो'), 'तुम ही हो');
      expect(
        scoreMatch(const ImportTrack(title: 'तुम ही हो', artists: ['Arijit Singh'], durationSec: 262),
            _song('तुम ही हो', ['Arijit Singh'], 262)),
        100,
      );
      expect(
        scoreMatch(const ImportTrack(title: 'Tum Hi Ho (From "Aashiqui 2")', artists: ['Mithoon', 'Arijit Singh'], durationSec: 262),
            _song('Tum Hi Ho', ['Arijit Singh'], 262)),
        greaterThanOrEqualTo(autoAcceptScore - 5),
      );
    });

    test('a dash inside the name', () {
      const t = ImportTrack(title: 'River Deep - Mountain High', artists: ['Ike & Tina Turner'], durationSec: 218);
      expect(scoreMatch(t, _song('River Deep, Mountain High', ['Ike & Tina Turner'], 218)), greaterThan(autoAcceptScore));
    });

    test('short titles that only look alike are different songs', () {
      ImportTrack t(String title) => ImportTrack(title: title, artists: const ['A'], durationSec: 100);
      expect(scoreMatch(t('Gone'), _song('One', ['A'], 100)), isNull);
      expect(scoreMatch(t('Colour'), _song('Color', ['A'], 100)), isNotNull);
    });

    test('the same album breaks a tie', () {
      const t = ImportTrack(title: 'Song', artists: ['A'], album: 'Right', durationSec: 100);
      final m = bestMatch(t, [
        _song('Song', ['A'], 100, id: '1', album: 'Best Of'),
        _song('Song', ['A'], 100, id: '2', album: 'Right'),
      ]);
      expect(m.song?.id, '2');
    });
  });

  group('PlaylistImporter', () {
    const tracks = [
      ImportTrack(title: 'One', artists: ['A'], durationSec: 100),
      ImportTrack(title: 'Two', artists: ['A'], durationSec: 100),
      ImportTrack(title: 'Three', artists: ['A'], durationSec: 100),
    ];

    test('a dropped connection stops it, and it carries on from there', () async {
      var online = false;
      final repo = _Repo((q) {
        if (!online && !q.contains('One')) {
          throw DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError);
        }
        return [for (final t in tracks) _song(t.title, ['A'], 100, id: t.title)];
      });
      final importer = PlaylistImporter(repo, spotify: SpotifyEmbed(dio: Dio()));
      final results = <int, TrackMatch>{};
      await expectLater(importer.matchAll(tracks, results), throwsA(isA<DioException>()));
      expect(results.keys, [0], reason: 'lost requests are not "not found"');

      online = true;
      await importer.matchAll(tracks, results);
      expect([for (var i = 0; i < 3; i++) results[i]!.song!.id], ['One', 'Two', 'Three']);
    });

    test('Liked Songs and unknown text explain themselves', () async {
      final importer = PlaylistImporter(_Repo((_) => const []), spotify: SpotifyEmbed(dio: Dio()));
      await expectLater(importer.read('https://open.spotify.com/collection/tracks'),
          throwsA(isA<ImportException>().having((e) => e.message, 'message', PlaylistImporter.likedHelp)));
      await expectLater(importer.read('hi'), throwsA(isA<ImportException>()));
    });

    test('a short link is opened first', () async {
      final t = FixtureTransport({
        '/AbC': [
          'spotify_short.txt',
        ],
        '/37i9dQZF1DXcBWIGoYBM5M': ['spotify_playlist.txt'],
      });
      final importer = PlaylistImporter(_Repo((_) => const []), spotify: SpotifyEmbed(dio: t.dio));
      final s = await importer.read('https://spotify.link/AbC');
      expect(s.tracks, hasLength(6));
      expect(t.paths, ['/AbC', '/embed/playlist/37i9dQZF1DXcBWIGoYBM5M']);
    });
  });

  test('imports a real Spotify playlist', () async {
    final importer = PlaylistImporter(MusicRepository(InnerTube()));
    final source = await importer.read('https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M');
    final results = <int, TrackMatch>{};
    final watch = Stopwatch()..start();
    await importer.matchAll(source.tracks, results);
    final sure = results.values.where((m) => m.song != null && !m.needsReview).length;
    // ignore: avoid_print
    print('${source.name}: ${source.tracks.length} tracks, $sure sure in ${watch.elapsed.inSeconds} s');
    for (final m in results.values.where((m) => m.song == null || m.needsReview)) {
      // ignore: avoid_print
      print('  ${m.score.round()} ${m.track} => ${m.song}');
    }
    expect(sure / source.tracks.length, greaterThan(0.8));
    final long = await importer.read('https://open.spotify.com/playlist/5Rrf7mqN8uus2AaQQQNdc1');
    // ignore: avoid_print
    print('${long.name}: ${long.tracks.length} of ${long.total}');
  }, tags: ['network'], timeout: const Timeout(Duration(minutes: 3)));
}
