// Live lookups against the real lyrics servers. Skipped by default; run with
// `flutter test --run-skipped --tags network test/music/lyrics`.
@Tags(['network'])
@Skip('network: run with flutter test --run-skipped --tags network test/music/lyrics')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/lyrics/lyrics_models.dart';
import 'package:octo/music/lyrics/lyrics_providers.dart';

void main() {
  const query = LyricsQuery(
    videoId: '4NRXx6U8ABQ',
    title: 'Blinding Lights',
    artist: 'The Weeknd',
    album: 'After Hours',
    durationSec: 200,
  );

  test('LRCLIB finds line synced lyrics for a famous song', () async {
    final http = DioLyricsHttp();
    addTearDown(http.close);
    final l = await LrclibLyricsProvider(http).fetch(query);
    expect(l, isNotNull);
    expect(l!.sync, LyricsSync.line);
    expect(l.lines.length, greaterThan(10));
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('BetterLyrics finds word synced lyrics for a famous (cached) song', () async {
    final http = DioLyricsHttp();
    addTearDown(http.close);
    final l = await BetterLyricsProvider(http).fetch(query);
    expect(l, isNotNull);
    expect(l!.sync, LyricsSync.word);
  }, timeout: const Timeout(Duration(seconds: 40)));
}
