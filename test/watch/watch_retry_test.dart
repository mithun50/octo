import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:octo/watch/watch_retry.dart';

void main() {
  group('WatchRetryPolicy', () {
    test('waits min(1 s * 2^n, cap) like vega-app retryDelay', () {
      expect(
        [for (var i = 0; i < 5; i++) WatchRetryPolicy.home.delayFor(i).inSeconds],
        [1, 2, 4, 8, 16],
      );
      expect(WatchRetryPolicy.home.delayFor(10), const Duration(seconds: 30));
      expect(WatchRetryPolicy.streams.delayFor(0), const Duration(seconds: 1));
      expect(WatchRetryPolicy.streams.delayFor(1), const Duration(seconds: 2));
      expect(WatchRetryPolicy.streams.delayFor(5), const Duration(seconds: 10));
    });

    test('the counts follow the vega-app queries', () {
      // useStream.ts retry: failureCount >= 2 -> false
      expect(WatchRetryPolicy.streams.retries, 2);
      // useContentInfo.ts retry: 1
      expect(WatchRetryPolicy.meta.retries, 1);
      // useEpisodes.ts retry: failureCount >= 2 -> false
      expect(WatchRetryPolicy.episodes.retries, 2);
      // useHomePageData.ts retry: failureCount < 3
      expect(WatchRetryPolicy.home.retries, 3);
    });

    test('shouldRetry stops after the allowed tries', () {
      const error = WatchFailure(WatchFailure.network, 'down');
      expect(WatchRetryPolicy.streams.shouldRetry(error, 0), isTrue);
      expect(WatchRetryPolicy.streams.shouldRetry(error, 1), isTrue);
      expect(WatchRetryPolicy.streams.shouldRetry(error, 2), isFalse);
      expect(WatchRetryPolicy.meta.shouldRetry(error, 1), isFalse);
    });
  });

  group('isRetryableWatchError', () {
    test('transient failures and unknown errors are retried', () {
      for (final code in [
        WatchFailure.network,
        WatchFailure.timeout,
        WatchFailure.providerError,
        WatchFailure.invalidResult,
        WatchFailure.noStreams,
        WatchFailure.sandboxBusy,
        WatchFailure.sandboxUnavailable,
        WatchFailure.rateLimited,
      ]) {
        expect(isRetryableWatchError(WatchFailure(code, 'x')), isTrue, reason: code);
      }
      expect(isRetryableWatchError(StateError('boom')), isTrue);
    });

    test('failures a second try cannot fix are not', () {
      for (final code in [
        WatchFailure.cancelled,
        WatchFailure.blockedUrl,
        WatchFailure.notFound,
        WatchFailure.invalidSource,
        WatchFailure.providerDisabled,
        WatchFailure.wafNotSupported,
      ]) {
        expect(isRetryableWatchError(WatchFailure(code, 'x')), isFalse, reason: code);
      }
    });
  });

  group('withWatchRetry', () {
    late List<Duration> waits;
    Future<void> noWait(Duration d, WatchCancel? _) async => waits.add(d);

    setUp(() => waits = []);

    test('tries again after a failure and returns the first success', () async {
      final tries = <int>[];
      final retries = <int>[];
      final result = await withWatchRetry(
        WatchRetryPolicy.streams,
        (attempt) async {
          tries.add(attempt);
          if (attempt < 2) throw const WatchFailure(WatchFailure.network, 'down');
          return 'ok';
        },
        onRetry: (next, _) => retries.add(next),
        sleep: noWait,
      );
      expect(result, 'ok');
      expect(tries, [0, 1, 2]);
      expect(retries, [1, 2]);
      expect(waits, [const Duration(seconds: 1), const Duration(seconds: 2)]);
    });

    test('gives up with the last error once the tries are used', () async {
      var calls = 0;
      await expectLater(
        withWatchRetry<int>(WatchRetryPolicy.meta, (_) async {
          calls++;
          throw WatchFailure(WatchFailure.providerError, 'fail $calls');
        }, sleep: noWait),
        throwsA(isA<WatchFailure>().having((f) => f.message, 'message', 'fail 2')),
      );
      expect(calls, 2);
    });

    test('does not retry a failure that cannot get better', () async {
      var calls = 0;
      await expectLater(
        withWatchRetry<int>(WatchRetryPolicy.home, (_) async {
          calls++;
          throw const WatchFailure(WatchFailure.notFound, 'No posts module found');
        }, sleep: noWait),
        throwsA(isA<WatchFailure>()),
      );
      expect(calls, 1);
      expect(waits, isEmpty);
    });

    test('a cancel during the wait stops the loop', () async {
      final cancel = WatchCancel();
      var calls = 0;
      final future = withWatchRetry<int>(WatchRetryPolicy.home, (_) async {
        calls++;
        throw const WatchFailure(WatchFailure.network, 'down');
      }, cancel: cancel);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      cancel.cancel();
      await expectLater(
        future,
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.cancelled)),
      );
      expect(calls, 1);
    });
  });

  group('runWithDeadline', () {
    test('fails with a timeout and cancels the call', () async {
      WatchCancel? inner;
      final never = Completer<int>();
      await expectLater(
        runWithDeadline<int>(const Duration(milliseconds: 20), WatchCancel(), (c) {
          inner = c;
          return never.future;
        }, timeoutMessage: 'too slow'),
        throwsA(isA<WatchFailure>()
            .having((f) => f.code, 'code', WatchFailure.timeout)
            .having((f) => f.message, 'message', 'too slow')),
      );
      expect(inner!.isCancelled, isTrue);
    });
  });
}
