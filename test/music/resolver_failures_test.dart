import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/innertube/innertube.dart';
import 'package:octo/music/resolver/stream_resolver.dart';

import 'fixture_transport.dart';

Map<String, dynamic> _ok() => {
      'playabilityStatus': {'status': 'OK'},
      'streamingData': {
        'expiresInSeconds': '21540',
        'adaptiveFormats': [
          {
            'itag': 251,
            'mimeType': 'audio/webm; codecs="opus"',
            'bitrate': 160000,
            'audioQuality': 'AUDIO_QUALITY_MEDIUM',
            'contentLength': '3000000',
            'url': 'https://rr1.googlevideo.com/videoplayback?id=1',
          },
        ],
      },
    };

Map<String, dynamic> _status(String status, [String? reason]) => {
      'playabilityStatus': {'status': status, 'reason': ?reason},
    };

/// The clients the resolver asked, in order, by the name in each player request body.
List<String> _askedClients(FixtureTransport t) => [
      for (final r in t.requests)
        if (r.uri.path.endsWith('player'))
          ((r.data as Map)['context'] as Map)['client']['clientName'] as String,
    ];

({StreamResolver resolver, FixtureTransport api, FixtureTransport probe}) _setup(
  List<Object> player, {
  List<Object> probe = const [206],
}) {
  final api = FixtureTransport({
    'sw.js_data': ['sw_js_data.txt'],
    'visitor_id': [
      {
        'responseContext': {'visitorData': 'CgtOwnVisitor'},
      },
    ],
    'player': player,
  });
  final probeT = FixtureTransport({'videoplayback': probe});
  final it = InnerTube(dio: api.dio, retryDelay: Duration.zero);
  return (resolver: StreamResolver(it, probeDio: probeT.dio), api: api, probe: probeT);
}

void main() {
  test('asks visionOS first, then the fallback clients in Mochy order', () async {
    final s = _setup([_status('UNPLAYABLE', 'Video unavailable')]);
    await expectLater(s.resolver.resolve('vid'), throwsA(isA<Unavailable>()));
    expect(_askedClients(s.api), [
      StreamResolver.mainClient.clientName,
      for (final c in StreamResolver.fallbackClients) c.clientName,
    ]);
    expect(_askedClients(s.api).first, 'VISIONOS');
  });

  test('no client answered at all: a network failure', () async {
    final s = _setup([DioExceptionType.connectionError]);
    await expectLater(s.resolver.resolve('vid'), throwsA(isA<NetworkFailure>()));
  });

  test('YouTube answered but every stream probe lost the connection: a network failure', () async {
    final s = _setup([_ok()], probe: [DioExceptionType.connectionError]);
    await expectLater(s.resolver.resolve('vid'), throwsA(isA<NetworkFailure>()));
  });

  test('broken answers are not mistaken for a lost connection', () async {
    final s = _setup(['sw_js_data.txt']);
    await expectLater(s.resolver.resolve('vid'), throwsA(isA<Unavailable>()));
  });

  test('429 stops the walk at once', () async {
    final s = _setup([429]);
    await expectLater(s.resolver.resolve('vid'), throwsA(isA<RateLimited>()));
    expect(s.api.count('player'), 1);
  });

  test('premium-only and age gates have their own classes', () async {
    final premium = _setup([_status('UNPLAYABLE', 'This video is only available to Music Premium members')]);
    await expectLater(premium.resolver.resolve('vid'), throwsA(isA<PremiumOnly>()));
    final age = _setup([_status('AGE_CHECK_REQUIRED', 'Sign in to confirm your age')]);
    await expectLater(age.resolver.resolve('vid'), throwsA(isA<Restricted>()));
  });

  test('a validated stream is cached until invalidate drops it', () async {
    final s = _setup([_ok()]);
    final first = await s.resolver.resolve('vid');
    expect(first.client, StreamResolver.mainClient.label);
    await s.resolver.resolve('vid');
    expect(s.api.count('player'), 1);
    s.resolver.invalidate('vid');
    await s.resolver.resolve('vid');
    expect(s.api.count('player'), 2);
  });

  test('note() adds a line to the playback log', () {
    final s = _setup([_ok()]);
    s.resolver.note('WARNING', 'Player error on vid');
    expect(s.resolver.log.last.level, 'WARNING');
    expect(s.resolver.log.last.message, 'Player error on vid');
  });
}
