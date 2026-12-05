import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/host/rate_limiter.dart';
import 'package:octo/watch/watch_errors.dart';

void main() {
  test('at most 12 requests in flight per host; the next waits for a release', () async {
    final limiter = DomainRateLimiter();
    final releases = [for (var i = 0; i < 12; i++) await limiter.acquire('example.com')];
    expect(limiter.snapshot('example.com').active, 12);

    var started = false;
    final waiting = limiter.acquire('EXAMPLE.com').then((release) {
      started = true;
      return release;
    });
    await pumpEventQueue();
    expect(started, isFalse);
    expect(limiter.snapshot('example.com').queued, 1);

    releases.first();
    final release = await waiting;
    expect(started, isTrue);
    release();
    for (final r in releases.skip(1)) {
      r();
    }
    expect(limiter.totalActive, 0);
  });

  test('at most 48 in flight across hosts', () async {
    final limiter = DomainRateLimiter();
    final releases = [
      for (var i = 0; i < 48; i++) await limiter.acquire('h${i % 6}.example'),
    ];
    expect(limiter.totalActive, 48);
    var started = false;
    final waiting = limiter.acquire('other.example').then((r) {
      started = true;
      return r;
    });
    await pumpEventQueue();
    expect(started, isFalse);
    releases.first();
    (await waiting)();
    for (final r in releases.skip(1)) {
      r();
    }
  });

  test('the token bucket limits bursts', () async {
    final limiter = DomainRateLimiter(
      options: const RateLimitOptions(requestsPerSecond: 20, burst: 3, maxConcurrentPerHost: 100),
    );
    for (var i = 0; i < 3; i++) {
      (await limiter.acquire('example.com'))();
    }
    final watch = Stopwatch()..start();
    (await limiter.acquire('example.com'))();
    expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(40), reason: 'waited for a token');
  });

  test('rejects beyond 64 queued per host and after the wait limit', () async {
    final limiter = DomainRateLimiter(
      options: const RateLimitOptions(
        maxConcurrentPerHost: 1,
        maxQueuedPerHost: 2,
        maxQueueWait: Duration(milliseconds: 60),
      ),
    );
    final release = await limiter.acquire('example.com');
    final a = limiter.acquire('example.com');
    final b = limiter.acquire('example.com');
    final aFails = expectLater(a, throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.rateLimited)));
    final bFails = expectLater(b, throwsA(isA<WatchFailure>().having((f) => f.message, 'message', contains('wait exceeded'))));
    await expectLater(
      limiter.acquire('example.com'),
      throwsA(isA<WatchFailure>().having((f) => f.message, 'message', contains('Too many pending requests'))),
    );
    await aFails;
    await bFails;
    release();
  });
}
