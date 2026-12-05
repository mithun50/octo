import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/lyrics/lyrics_models.dart';
import 'package:octo/music/lyrics/lyrics_providers.dart';
import 'package:octo/music/lyrics/lyrics_service.dart';

Lyrics _l(LyricsSync sync, String provider) => Lyrics(
      lines: const [LyricLine(startMs: 0, text: 'words')],
      sync: sync,
      provider: provider,
    );

class _FakeProvider extends LyricsProvider {
  _FakeProvider(this.name, this.answer, {this.delay = Duration.zero});

  @override
  final String name;
  final FutureOr<Lyrics?> Function() answer;
  final Duration delay;
  int calls = 0;

  @override
  Future<Lyrics?> fetch(LyricsQuery query) async {
    calls++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return answer();
  }
}

class _FakeHttp implements LyricsHttp {
  _FakeHttp(this.routes);

  final Object? Function(Uri uri) routes;
  final requests = <Uri>[];

  @override
  Future<Object?> getJson(Uri uri, {Map<String, String> headers = const {}}) async {
    requests.add(uri);
    return routes(uri);
  }
}

const _query = LyricsQuery(videoId: 'vid1', title: 'Paper Boats (Official Video)', artist: 'The Band & Friend', durationSec: 200);

void main() {
  group('pickBestLyrics', () {
    test('word beats line beats plain, whatever the order', () {
      final best = pickBestLyrics([_l(LyricsSync.plain, 'A'), _l(LyricsSync.line, 'B'), _l(LyricsSync.word, 'C')]);
      expect(best!.provider, 'C');
    });

    test('same sync: the earlier provider wins', () {
      final best = pickBestLyrics([null, _l(LyricsSync.line, 'B'), _l(LyricsSync.line, 'C'), _l(LyricsSync.plain, 'D')]);
      expect(best!.provider, 'B');
    });

    test('empty lyrics never win', () {
      const empty = Lyrics(lines: [LyricLine(startMs: 0, text: ' ')], sync: LyricsSync.word, provider: 'E');
      expect(pickBestLyrics([empty, _l(LyricsSync.plain, 'P')])!.provider, 'P');
      expect(pickBestLyrics([null, empty]), isNull);
    });
  });

  group('decideLyrics', () {
    test('a word result wins at once when everyone before it has settled', () {
      final (done, l) = decideLyrics([
        const LyricsSettled(null),
        LyricsSettled(_l(LyricsSync.word, 'B')),
        const LyricsPending(),
      ]);
      expect(done, isTrue);
      expect(l!.provider, 'B');
    });

    test('a word result waits for a higher priority provider still running', () {
      final (done, _) = decideLyrics([const LyricsPending(), LyricsSettled(_l(LyricsSync.word, 'B'))]);
      expect(done, isFalse);
    });

    test('without a word result it waits for all, then ranks', () {
      expect(decideLyrics([LyricsSettled(_l(LyricsSync.line, 'A')), const LyricsPending()]).$1, isFalse);
      final (done, l) = decideLyrics([LyricsSettled(_l(LyricsSync.plain, 'A')), LyricsSettled(_l(LyricsSync.line, 'B'))]);
      expect(done, isTrue);
      expect(l!.provider, 'B');
    });
  });

  group('LyricsService', () {
    test('runs providers in parallel and returns the best', () async {
      final a = _FakeProvider('A', () => _l(LyricsSync.plain, 'A'), delay: const Duration(milliseconds: 30));
      final b = _FakeProvider('B', () => _l(LyricsSync.line, 'B'), delay: const Duration(milliseconds: 30));
      final service = LyricsService([a, b]);
      final watch = Stopwatch()..start();
      final l = await service.lyricsFor(_query);
      expect(l!.provider, 'B');
      expect(watch.elapsedMilliseconds, lessThan(55), reason: 'both ran at the same time');
    });

    test('a slow provider times out and a failing one is ignored', () async {
      final slow = _FakeProvider('Slow', () => _l(LyricsSync.word, 'Slow'), delay: const Duration(seconds: 2));
      final broken = _FakeProvider('Broken', () => throw StateError('boom'));
      final ok = _FakeProvider('OK', () => _l(LyricsSync.line, 'OK'));
      final service = LyricsService([slow, broken, ok], timeout: const Duration(milliseconds: 50));
      expect((await service.lyricsFor(_query))!.provider, 'OK');
    });

    test('caches per song, including not found, and shares an in-flight lookup', () async {
      final p = _FakeProvider('P', () => null, delay: const Duration(milliseconds: 10));
      final service = LyricsService([p]);
      final results = await Future.wait([service.lyricsFor(_query), service.lyricsFor(_query)]);
      expect(results, [null, null]);
      expect(await service.lyricsFor(_query), isNull);
      expect(p.calls, 1);
      expect(service.hasCached('vid1'), isTrue);
      service.evict('vid1');
      await service.lyricsFor(_query);
      expect(p.calls, 2);
    });

    test('a lookup that failed is not remembered as "no lyrics": the next one asks again', () async {
      var offline = true;
      final p = _FakeProvider('P', () {
        if (offline) throw StateError('no connection');
        return _l(LyricsSync.line, 'P');
      });
      final service = LyricsService([p]);
      expect(await service.lyricsFor(_query), isNull);
      expect(service.hasCached('vid1'), isFalse);
      expect(service.lookupFailed('vid1'), isTrue);

      offline = false;
      expect((await service.lyricsFor(_query))!.provider, 'P');
      expect(p.calls, 2);
      expect(service.lookupFailed('vid1'), isFalse);
    });

    test('a timeout counts as a failure, an empty answer as not found', () async {
      final slow = _FakeProvider('Slow', () => null, delay: const Duration(milliseconds: 200));
      final timedOut = LyricsService([slow], timeout: const Duration(milliseconds: 20));
      expect(await timedOut.lyricsFor(_query), isNull);
      expect(timedOut.hasCached('vid1'), isFalse);

      final empty = LyricsService([_FakeProvider('E', () => null)]);
      expect(await empty.lyricsFor(_query), isNull);
      expect(empty.hasCached('vid1'), isTrue);
      expect(empty.lookupFailed('vid1'), isFalse);
    });
  });

  group('providers', () {
    test('LRCLIB cleans the query and takes the closest synced match within 5 s', () async {
      final http = _FakeHttp((uri) => [
            {'trackName': 'Paper Boats', 'duration': 230.0, 'syncedLyrics': '[00:01.00]too long'},
            {'trackName': 'Paper Boats', 'duration': 201.5, 'plainLyrics': 'plain only'},
            {'trackName': 'Paper Boats', 'duration': 203.0, 'syncedLyrics': '[00:01.00]right one'},
            {'trackName': 'Paper Boats', 'duration': 200.0, 'instrumental': true},
          ]);
      final l = await LrclibLyricsProvider(http).fetch(_query);
      expect(l!.sync, LyricsSync.line);
      expect(l.lines.single.text, 'right one');
      expect(http.requests.single.queryParameters, {'track_name': 'Paper Boats', 'artist_name': 'The Band'});
    });

    test('LRCLIB falls back to q= and to plain lyrics', () async {
      final http = _FakeHttp((uri) => uri.queryParameters.containsKey('q')
          ? [
              {'duration': 199, 'plainLyrics': 'line one\nline two'},
            ]
          : <Object>[]);
      final l = await LrclibLyricsProvider(http).fetch(_query);
      expect(l!.sync, LyricsSync.plain);
      expect(http.requests.last.queryParameters['q'], 'The Band Paper Boats');
    });

    test('pickLrclibTrack without a duration takes the first usable result', () {
      final r = pickLrclibTrack([
        {'plainLyrics': ''},
        {'plainLyrics': 'x'},
      ], null, 5);
      expect(r!['plainLyrics'], 'x');
    });

    test('BetterLyrics reads ttml and treats 401 (null body) as not found', () async {
      final http = _FakeHttp((uri) => {
            'ttml': '<tt><body><p begin="1" end="2"><span begin="1" end="2">Hi</span></p></body></tt>',
          });
      final l = await BetterLyricsProvider(http).fetch(_query);
      expect(l!.sync, LyricsSync.word);
      final uri = http.requests.single;
      expect(uri.host, 'lyrics-api.boidu.dev');
      expect(uri.queryParameters, {'s': 'Paper Boats', 'a': 'The Band', 'd': '200'});
      expect(await BetterLyricsProvider(_FakeHttp((_) => null)).fetch(_query), isNull);
    });

    test('SimpMusic picks the track within 10 s and prefers rich sync', () async {
      final http = _FakeHttp((uri) => {
            'type': 'success',
            'data': [
              {'durationSeconds': 250, 'syncedLyrics': '[00:01.00]far'},
              {
                'durationSeconds': 206,
                'syncedLyrics': '[00:01.00]line',
                'richSyncLyrics': '[00:01.00]<00:01.00>rich<00:02.00>',
              },
            ],
          });
      final l = await SimpMusicLyricsProvider(http).fetch(_query);
      expect(l!.sync, LyricsSync.word);
      expect(http.requests.single.toString(), 'https://api-lyrics.simpmusic.org/v1/vid1');
    });

    test('SimpMusic tries the fallback host when the first does not answer', () async {
      final http = _FakeHttp((uri) => uri.host == 'api-lyrics.simpmusic.org'
          ? null
          : {
              'type': 'success',
              'data': [
                {'durationSeconds': 200, 'plainLyric': 'plain words'},
              ],
            });
      final l = await SimpMusicLyricsProvider(http).fetch(_query);
      expect(l!.sync, LyricsSync.plain);
      expect(http.requests, hasLength(2));
    });

    test('YouTube Music reads the lyrics tab as plain text', () async {
      final yt = YouTubeMusicLyricsProvider.withCalls(
        browse: (id) async => ('MPLYt_x', 'params'),
        readLyrics: (id, params) async => 'one\ntwo',
      );
      final l = await yt.fetch(_query);
      expect(l!.sync, LyricsSync.plain);
      expect(l.lines.map((e) => e.text), ['one', 'two']);
      final none = YouTubeMusicLyricsProvider.withCalls(browse: (id) async => (null, null), readLyrics: (a, b) async => 'x');
      expect(await none.fetch(_query), isNull);
    });

    test('title and artist cleanup', () {
      expect(cleanLyricsTitle('Song [Lyric Video]'), 'Song');
      expect(cleanLyricsTitle('Song (feat. Someone)'), 'Song');
      expect(cleanLyricsTitle('Song | Live at X'), 'Song');
      expect(cleanLyricsTitle('(Official Video)'), '(Official Video)');
      expect(cleanLyricsArtist('A, B & C'), 'A');
    });
  });
}
