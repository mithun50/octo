import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/innertube/innertube.dart';
import 'package:octo/music/models.dart';
import 'package:octo/music/music_repository.dart';
import 'package:octo/music/resolver/stream_resolver.dart';

Map<String, dynamic> _fmt(int itag, String mime, int bitrate, {bool cipher = false, String? quality}) => {
      'itag': itag,
      'mimeType': mime,
      'bitrate': bitrate,
      if (!cipher) 'url': 'https://example.invalid/$itag',
      if (cipher) 'signatureCipher': 's=abc&url=https://example.invalid/$itag',
      'audioQuality': ?quality,
    };

final _formats = [
  _fmt(249, 'audio/webm; codecs="opus"', 50000, quality: 'AUDIO_QUALITY_LOW'),
  _fmt(250, 'audio/webm; codecs="opus"', 70000, quality: 'AUDIO_QUALITY_LOW'),
  _fmt(140, 'audio/mp4; codecs="mp4a.40.2"', 128000, quality: 'AUDIO_QUALITY_MEDIUM'),
  _fmt(251, 'audio/webm; codecs="opus"', 160000, quality: 'AUDIO_QUALITY_MEDIUM'),
];

void main() {
  group('rankAudioFormats', () {
    int first(AudioQuality q, {bool metered = false}) =>
        rankAudioFormats(_formats, q, metered: metered).first['itag'] as int;

    test('HIGH takes the best stream', () => expect(first(AudioQuality.high), 251));
    test('MEDIUM stays at or under 135k', () => expect(first(AudioQuality.medium), 140));
    test('LOW stays at or under 70k', () => expect(first(AudioQuality.low), 250));
    test('AUTO is MEDIUM on metered networks', () => expect(first(AudioQuality.auto, metered: true), 140));
    test('AUTO is HIGH otherwise', () => expect(first(AudioQuality.auto), 251));

    test('ciphered formats rank after direct ones', () {
      final ranked = rankAudioFormats([
        _fmt(251, 'audio/webm; codecs="opus"', 160000, cipher: true, quality: 'AUDIO_QUALITY_MEDIUM'),
        _fmt(140, 'audio/mp4; codecs="mp4a.40.2"', 128000, quality: 'AUDIO_QUALITY_MEDIUM'),
      ], AudioQuality.high, metered: false);
      expect(ranked.first['itag'], 140);
    });
  });

  group('loudnessDbOf', () {
    // the two shapes YouTube sent for the same song (4NRXx6U8ABQ) on 2026-12-18
    test('Android VR: the difference itself', () {
      expect(loudnessDbOf({'loudnessDb': 3.41, 'perceptualLoudnessDb': -10.59}), 3.41);
    });
    test('visionOS: an absolute level, 3.4 dB above the reference', () {
      expect(
        loudnessDbOf({'perceptualLoudnessDb': -10.59, 'trackAbsoluteLoudnessLkfs': -10.59, 'loudnessTargetLkfs': -14}),
        closeTo(3.41, 0.001),
      );
    });
    test('nothing', () {
      expect(loudnessDbOf(null), isNull);
      expect(loudnessDbOf(const {}), isNull);
    });
  });

  test('resolves a full-length stream from YouTube', () async {
    final it = InnerTube();
    final repo = MusicRepository(it);
    final songs = await repo.search('daft punk get lucky', SearchFilter.songs);
    final song = songs.items.first;
    final resolver = StreamResolver(it);
    final stream = await resolver.resolve(song.id, quality: AudioQuality.high);
    // ignore: avoid_print
    print('resolved ${song.id} via ${stream.client}: ${stream.codecLabel} ${stream.bitrate} bps, '
        'expires ${stream.expiresAt}');
    for (final e in resolver.log) {
      // ignore: avoid_print
      print('  ${e.level} ${e.message}');
    }
    expect(stream.expiresAt.isAfter(DateTime.now()), isTrue);
    expect(stream.url.host, contains('googlevideo'));
  }, tags: ['network'], timeout: const Timeout(Duration(minutes: 2)));
}
