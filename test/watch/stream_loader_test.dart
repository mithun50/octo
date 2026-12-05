import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/stream_loader.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:octo/watch/watch_retry.dart';

import '../features/watch/fake_watch_repository.dart';

VideoStream _s(String server, {String? quality}) =>
    VideoStream(server: server, link: 'https://cdn.example/$server.m3u8', type: 'm3u8', quality: quality);

void main() {
  late FakeWatchRepository repo;
  late List<Duration> waits;
  final provider = fakeProvider('demo', displayName: 'Demo');

  Future<void> noWait(Duration d, WatchCancel? _) async => waits.add(d);

  setUp(() {
    repo = FakeWatchRepository();
    waits = [];
  });

  test('returns every server in provider order without the hidden qualities', () async {
    repo.onStreams = (_, _) async => [_s('A', quality: '1080'), _s('B', quality: '720'), _s('C', quality: '480')];
    final streams = await loadStreams(
      repo,
      provider,
      'ep-1',
      'series',
      cancel: WatchCancel(),
      excludedQualities: {'720p'},
      sleep: noWait,
    );
    expect(streams.map((s) => s.server), ['A', 'C']);
    expect(repo.calls, ['streams demo ep-1 series']);
  });

  test('a failing getStream is tried 2 more times after 1 s and 2 s', () async {
    var calls = 0;
    repo.onStreams = (_, _) async {
      calls++;
      if (calls < 3) throw const WatchFailure(WatchFailure.providerError, 'Request failed with status code 500');
      return [_s('A')];
    };
    final retries = <int>[];
    final streams = await loadStreams(
      repo,
      provider,
      'ep-1',
      'series',
      cancel: WatchCancel(),
      onRetry: (attempt, _) => retries.add(attempt),
      sleep: noWait,
    );
    expect(streams.single.server, 'A');
    expect(calls, 3);
    expect(retries, [1, 2]);
    expect(waits, [const Duration(seconds: 1), const Duration(seconds: 2)]);
  });

  test('an empty list counts as a failure and ends in "no streams"', () async {
    repo.onStreams = (_, _) async => const [];
    await expectLater(
      loadStreams(repo, provider, 'ep-1', 'movie', cancel: WatchCancel(), sleep: noWait),
      throwsA(isA<WatchFailure>()
          .having((f) => f.code, 'code', WatchFailure.noStreams)
          .having((f) => f.message, 'message', 'Demo returned no servers for this title')),
    );
    expect(repo.count('streams'), 1 + WatchRetryPolicy.streams.retries);
  });

  test('a missing stream module is not retried', () async {
    repo.onStreams = (_, _) async => throw const WatchFailure(WatchFailure.notFound, 'No stream module found for provider demo');
    await expectLater(
      loadStreams(repo, provider, 'ep-1', 'movie', cancel: WatchCancel(), sleep: noWait),
      throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.notFound)),
    );
    expect(repo.count('streams'), 1);
  });

  test('each try has its own deadline', () async {
    repo.onStreams = (_, _) => Completer<List<VideoStream>>().future;
    await expectLater(
      loadStreams(
        repo,
        provider,
        'ep-1',
        'movie',
        cancel: WatchCancel(),
        timeout: const Duration(milliseconds: 20),
        sleep: noWait,
      ),
      throwsA(isA<WatchFailure>()
          .having((f) => f.code, 'code', WatchFailure.timeout)
          .having((f) => f.message, 'message', 'Demo did not return servers within 0 s')),
    );
    expect(repo.count('streams'), 3);
    expect(streamFetchTimeout, const Duration(seconds: 45));
  });
}
