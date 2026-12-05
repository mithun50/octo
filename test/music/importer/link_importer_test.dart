import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/importer/import_models.dart';
import 'package:octo/music/importer/link_importer.dart';

import '../../features/music/music_test_support.dart';

String spotifyPage(Map<String, dynamic>? entity) => '<html><script id="__NEXT_DATA__" type="application/json">'
    '${jsonEncode({
          'props': {
            'pageProps': {
              'state': {
                'data': {'entity': entity},
              },
            },
          },
        })}</script></html>';

Map<String, dynamic> spotifyEntity(int tracks) => {
      'name': 'Road Trip',
      'coverArt': {
        'sources': [
          {'url': 'https://i.scdn.co/image/small', 'width': 64},
          {'url': 'https://i.scdn.co/image/big', 'width': 640},
        ],
      },
      'trackList': [
        for (var i = 0; i < tracks; i++)
          {'uri': 'spotify:track:$i', 'title': 'Song $i', 'subtitle': 'Artist A, Artist B', 'duration': 200000 + i},
      ],
    };

String applePage() => '<script type="application/json" id="serialized-server-data">${jsonEncode({
      'data': [
        {
          'data': {
            'sections': [
              {
                'itemKind': 'containerDetailHeaderLockup',
                'items': [
                  {
                    'title': 'Hits',
                    'trackCount': 3,
                    'subtitleLinks': [
                      {'title': 'Curator'},
                    ],
                    'artwork': {
                      'dictionary': {'url': 'https://is1.mzstatic.com/a/{w}x{h}{c}.{f}'},
                    },
                  },
                ],
              },
              {
                'itemKind': 'trackLockup',
                'items': [
                  {
                    'title': 'One',
                    'artistName': 'Singer',
                    'duration': 180000,
                    'tertiaryLinks': [
                      {'title': 'First Album'},
                    ],
                  },
                  {
                    'title': 'Two',
                    'subtitleLinks': [
                      {'title': 'X'},
                      {'title': 'Y'},
                    ],
                  },
                ],
              },
            ],
          },
        },
      ],
    })}</script>';

void main() {
  test('detect and extractUrl', () {
    expect(LinkImporter.detect('https://open.spotify.com/playlist/x'), ImportSource.spotify);
    expect(LinkImporter.detect('https://music.apple.com/us/playlist/x/pl.1'), ImportSource.appleMusic);
    expect(LinkImporter.detect('https://www.deezer.com/playlist/1'), ImportSource.deezer);
    expect(LinkImporter.detect('https://music.youtube.com/playlist?list=PL1'), ImportSource.youtubeMusic);
    expect(LinkImporter.detect('https://example.com'), isNull);
    expect(
      LinkImporter.extractUrl('Check this out! https://open.spotify.com/playlist/abc?si=1).'),
      'https://open.spotify.com/playlist/abc?si=1',
    );
    expect(LinkImporter.extractUrl('spotify:playlist:abc'), 'spotify:playlist:abc');
    expect(LinkImporter.extractUrl('hello'), isNull);
  });

  test('Spotify embed page', () {
    final parsed = LinkImporter.parseSpotifyEmbed(spotifyPage(spotifyEntity(2)), 'playlist', url: 'u');
    final p = parsed.playlists.single;
    expect(parsed.source, ImportSource.spotify);
    expect(p.name, 'Road Trip');
    expect(p.cover, 'https://i.scdn.co/image/big');
    expect(p.url, 'u');
    expect(p.tracks.first.title, 'Song 0');
    expect(p.tracks.first.artist, 'Artist A, Artist B');
    expect(p.tracks.first.durationMs, 200000);
    expect(p.tracks.first.album, isNull);
    expect(parsed.warnings, isEmpty);
  });

  test('Spotify: 100 songs warns about the link limit, an album names its tracks', () {
    expect(LinkImporter.parseSpotifyEmbed(spotifyPage(spotifyEntity(100)), 'playlist').warnings, hasLength(1));
    final album = LinkImporter.parseSpotifyEmbed(spotifyPage(spotifyEntity(100)), 'album');
    expect(album.warnings, isEmpty);
    expect(album.playlists.single.tracks.first.album, 'Road Trip');
  });

  test('Spotify: private, empty and changed pages say so', () {
    expect(
      () => LinkImporter.parseSpotifyEmbed(spotifyPage(null), 'playlist'),
      throwsA(isA<ImportException>().having((e) => e.message, 'message', contains('private'))),
    );
    expect(() => LinkImporter.parseSpotifyEmbed(spotifyPage(spotifyEntity(0)), 'playlist'), throwsA(isA<ImportException>()));
    expect(
      () => LinkImporter.parseSpotifyEmbed('<html></html>', 'playlist'),
      throwsA(isA<ImportException>().having((e) => e.message, 'message', contains('changed'))),
    );
  });

  test('Apple Music page', () {
    final parsed = LinkImporter.parseApplePage(applePage(), 'playlist');
    final p = parsed.playlists.single;
    expect(p.name, 'Hits');
    expect(p.cover, 'https://is1.mzstatic.com/a/600x600bb.jpg');
    expect(p.tracks[0].artist, 'Singer');
    expect(p.tracks[0].album, 'First Album');
    expect(p.tracks[0].durationMs, 180000);
    expect(p.tracks[1].artist, 'X, Y');
    expect(parsed.warnings.single, contains('2 of 3'));
  });

  group('fetch', () {
    test('Spotify links of every shape ask for the embed page', () async {
      final asked = <String>[];
      final importer = LinkImporter((url) async {
        asked.add(url);
        return LinkResponse(200, spotifyPage(spotifyEntity(1)), url);
      }, FakeMusicRepository());
      const id = '37i9dQZF1DXcBWIGoYBM5M';
      await importer.fetch('look https://open.spotify.com/intl-de/playlist/$id?si=abc');
      await importer.fetch('spotify:album:$id');
      expect(asked, ['https://open.spotify.com/embed/playlist/$id', 'https://open.spotify.com/embed/album/$id']);
    });

    test('a short link is followed to the real page', () async {
      const id = '37i9dQZF1DXcBWIGoYBM5M';
      final asked = <String>[];
      final importer = LinkImporter((url) async {
        asked.add(url);
        if (url.contains('spotify.link')) return LinkResponse(200, '', 'https://open.spotify.com/playlist/$id');
        return LinkResponse(200, spotifyPage(spotifyEntity(1)), url);
      }, FakeMusicRepository());
      final parsed = await importer.fetch('https://spotify.link/AbCd');
      expect(asked.last, 'https://open.spotify.com/embed/playlist/$id');
      expect(parsed.playlists.single.url, 'https://open.spotify.com/playlist/$id');
    });

    test('Deezer reads every page of the public API', () async {
      final importer = LinkImporter((url) async {
        final body = switch (url) {
          'https://api.deezer.com/playlist/42' => {'title': 'Mix', 'picture_xl': 'https://img/xl.jpg'},
          'https://api.deezer.com/playlist/42/tracks?limit=100' => {
              'data': [
                {'title': 'A', 'duration': 180, 'artist': {'name': 'AA'}, 'album': {'title': 'AL'}},
              ],
              'next': 'https://api.deezer.com/playlist/42/tracks?limit=100&index=100',
            },
          _ => {
              'data': [
                {'title': 'B', 'duration': 60, 'artist': {'name': 'BB'}},
              ],
              'next': 'https://evil.example/next',
            },
        };
        return LinkResponse(200, jsonEncode(body), url);
      }, FakeMusicRepository());
      final p = (await importer.fetch('https://www.deezer.com/en/playlist/42')).playlists.single;
      expect(p.name, 'Mix');
      expect(p.cover, 'https://img/xl.jpg');
      expect([for (final t in p.tracks) t.title], ['A', 'B']);
      expect(p.tracks.first.durationMs, 180000);
      expect(p.tracks.first.album, 'AL');
    });

    test('errors are worded for the user', () async {
      Future<String> message(LinkGet get, String link) async {
        try {
          await LinkImporter(get, FakeMusicRepository()).fetch(link);
          return 'no error';
        } on ImportException catch (e) {
          return e.message;
        }
      }

      const link = 'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M';
      expect(await message((u) async => LinkResponse(404, '', u), link), contains('public'));
      expect(await message((u) async => LinkResponse(429, '', u), link), contains('minute'));
      expect(await message((u) async => throw Exception('x'), link), contains('connection'));
      expect(await message((u) async => LinkResponse(200, '', u), 'https://example.com/x'), contains('Paste a Spotify'));
      expect(await message((u) async => LinkResponse(200, '', u), 'not a link'), contains("doesn't look like"));
      expect(
        await message(
          (u) async => LinkResponse(200, '{"error":{"message":"no data"}}', u),
          'https://www.deezer.com/playlist/1',
        ),
        contains('private'),
      );
      expect(
        await message((u) async => LinkResponse(200, '', u), 'https://music.youtube.com/playlist?list=RDAMVM123'),
        contains('mix'),
      );
    });

    test('a YouTube Music playlist keeps its exact songs', () async {
      final repo = FakeMusicRepository()..songsContinuationToken = null;
      final parsed = await LinkImporter((u) async => fail('no page needed'), repo)
          .fetch('https://music.youtube.com/playlist?list=PLabc');
      expect(parsed.source, ImportSource.youtubeMusic);
      final tracks = parsed.playlists.single.tracks;
      expect(tracks, isNotEmpty);
      expect(tracks.every((t) => t.song != null && t.videoId == t.song!.id), isTrue);
    });
  });
}
