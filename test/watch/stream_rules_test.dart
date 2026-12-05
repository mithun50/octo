import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/stream_rules.dart';

VideoStream _s(String server, {String? quality, List<SubtitleTrack> subtitles = const []}) =>
    VideoStream(server: server, link: 'https://cdn.example/$server.m3u8', type: 'm3u8', quality: quality, subtitles: subtitles);

SubtitleTrack _sub(String uri, {String title = '', String language = '', String type = ''}) =>
    SubtitleTrack(title: title, language: language, type: type, uri: uri);

void main() {
  group('qualityLabel', () {
    test('a bare number gets a p, labels are trimmed and lowercased', () {
      expect(qualityLabel('720'), '720p');
      expect(qualityLabel(' 720p '), '720p');
      expect(qualityLabel('4K'), '4k');
      expect(qualityLabel(''), isNull);
      expect(qualityLabel(null), isNull);
    });
  });

  group('withoutExcludedQualities', () {
    final streams = [_s('A', quality: '1080'), _s('B', quality: '720'), _s('C'), _s('D', quality: '480p')];

    test('drops the hidden qualities and keeps provider order', () {
      expect(
        withoutExcludedQualities(streams, {'720p', '480p'}).map((s) => s.server),
        ['A', 'C'],
      );
    });

    test('nothing hidden keeps the list as it is', () {
      expect(withoutExcludedQualities(streams, const {}), same(streams));
    });

    test('keeps every stream when all would be hidden (useStream.ts:486-487)', () {
      final low = [_s('A', quality: '360'), _s('B', quality: '480')];
      expect(withoutExcludedQualities(low, {'360p', '480p'}), same(low));
    });
  });

  group('linkGroupsWithoutExcluded', () {
    const groups = [
      LinkGroup(title: '1080p', quality: '1080'),
      LinkGroup(title: '720p', quality: '720p'),
      LinkGroup(title: 'Extras'),
    ];

    test('drops hidden qualities, keeps groups without one', () {
      expect(linkGroupsWithoutExcluded(groups, {'720p'}).map((g) => g.title), ['1080p', 'Extras']);
    });

    test('keeps all groups when none would be left', () {
      const only = [LinkGroup(title: '720p', quality: '720')];
      expect(linkGroupsWithoutExcluded(only, {'720p'}), same(only));
    });
  });

  group('subtitlesOf', () {
    test('merges every server, trims, keeps http(s) and the first copy of each URI', () {
      final tracks = subtitlesOf([
        _s('A', subtitles: [
          _sub(' https://subs.example/en.vtt ', language: 'en'),
          _sub('file:///sdcard/x.srt', language: 'de'),
        ]),
        _s('B', subtitles: [
          _sub('https://subs.example/en.vtt', language: 'en', title: 'copy'),
          _sub('https://subs.example/fr.srt', language: 'fr'),
          _sub('', language: 'xx'),
          _sub('content://media/1', language: 'yy'),
        ]),
      ]);
      expect(tracks.map((t) => t.uri), ['https://subs.example/en.vtt', 'https://subs.example/fr.srt']);
      expect(tracks.first.title, '', reason: 'the first copy wins');
    });
  });

  group('subtitleFormatOf', () {
    test('uses the MIME type, then the extension', () {
      expect(subtitleFormatOf(_sub('https://a/x', type: 'text/vtt')), SubtitleFormat.webVtt);
      expect(subtitleFormatOf(_sub('https://a/x', type: 'application/x-subrip')), SubtitleFormat.subRip);
      expect(subtitleFormatOf(_sub('https://a/x', type: 'application/ttml+xml')), SubtitleFormat.unsupported);
      expect(subtitleFormatOf(_sub('https://a/x.vtt?t=1')), SubtitleFormat.webVtt);
      expect(subtitleFormatOf(_sub('https://a/x.SRT')), SubtitleFormat.subRip);
      expect(subtitleFormatOf(_sub('https://a/x.ttml')), SubtitleFormat.unsupported);
    });

    test('falls back to the content, and is unknown without it', () {
      final bare = _sub('https://a/sub');
      expect(subtitleFormatOf(bare), isNull);
      expect(subtitleFormatOf(bare, content: '\uFEFFWEBVTT\n\n00:01.000 --> 00:02.000\nHi'), SubtitleFormat.webVtt);
      expect(subtitleFormatOf(bare, content: '<tt xmlns="http://www.w3.org/ns/ttml">'), SubtitleFormat.unsupported);
      expect(subtitleFormatOf(bare, content: '1\n00:00:01,000 --> 00:00:02,000\nHi'), SubtitleFormat.subRip);
    });
  });

  group('remembered subtitle', () {
    final tracks = [_sub('https://a/1', title: 'English', language: 'en'), _sub('https://a/2', title: 'Hindi')];

    test('turns on the track whose language or title matches, ignoring case', () {
      expect(rememberedSubtitleIndex(tracks, 'EN'), 0);
      expect(rememberedSubtitleIndex(tracks, 'hindi'), 1);
    });

    test('stays off when nothing is remembered or nothing matches', () {
      expect(rememberedSubtitleIndex(tracks, null), isNull);
      expect(rememberedSubtitleIndex(tracks, ''), isNull);
      expect(rememberedSubtitleIndex(tracks, 'fr'), isNull);
    });

    test('remembers the language, else the title', () {
      expect(subtitleMemoryOf(tracks[0]), 'en');
      expect(subtitleMemoryOf(tracks[1]), 'Hindi');
    });

    test('labels', () {
      expect(subtitleLabel(tracks[0], 0), 'English (en)');
      expect(subtitleLabel(tracks[1], 1), 'Hindi');
      expect(subtitleLabel(_sub('https://a/3', language: 'fr'), 2), 'fr');
      expect(subtitleLabel(_sub('https://a/4'), 3), 'Track 4');
    });
  });
}
