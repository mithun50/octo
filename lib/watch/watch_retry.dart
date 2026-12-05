// Logic follows vega-app@9ccc0c8 src/lib/client.ts and the retry options of src/lib/hooks/useStream.ts, useContentInfo.ts, useEpisodes.ts and useHomePageData.ts (Apache-2.0).
/// Retry and deadline rules for Watch provider calls.
///
/// vega-app runs provider calls through TanStack Query. Each query names how
/// many times a failed call is tried again and how long to wait: attempt `n`
/// (0-based) waits `min(1 s * 2^n, cap)`. [WatchRetryPolicy] holds those
/// numbers per call and [withWatchRetry] applies them.
///
/// Octo knows more about its failures than vega-app does (typed
/// [WatchFailure] codes), so failures that a second try cannot fix are never
/// retried: a cancelled call, a refused URL, a missing module or source, a
/// disabled provider and a browser check Octo cannot show (vega-app's client
/// also skips "WAF" errors).
library;

import 'dart:async';
import 'dart:math' as math;

import 'watch_errors.dart';

/// How often and how fast a failed Watch call is tried again.
class WatchRetryPolicy {
  const WatchRetryPolicy({
    required this.retries,
    this.maxDelay = const Duration(seconds: 30),
  });

  /// Tries after the first one.
  final int retries;

  /// The longest wait between two tries.
  final Duration maxDelay;

  static const Duration baseDelay = Duration(seconds: 1);

  /// `getStream`: 2 more tries after 1 s and 2 s (useStream.ts:526-532).
  static const streams = WatchRetryPolicy(
    retries: 2,
    maxDelay: Duration(seconds: 10),
  );

  /// `getMeta`: 1 more try after 1 s (useContentInfo.ts:35, client.ts:25).
  static const meta = WatchRetryPolicy(retries: 1);

  /// `getEpisodes`: 2 more tries after 1 s and 2 s (useEpisodes.ts:49-56).
  static const episodes = WatchRetryPolicy(retries: 2);

  /// The home (catalog, or every row failing): 3 more tries after 1, 2 and
  /// 4 s (useHomePageData.ts:32-38).
  static const home = WatchRetryPolicy(retries: 3);

  /// The wait before try number `failures + 1`, where [failures] counts the
  /// failed tries so far minus one (0 after the first failure).
  Duration delayFor(int failures) {
    final ms = baseDelay.inMilliseconds * math.pow(2, failures.clamp(0, 20));
    return Duration(milliseconds: math.min(ms.toInt(), maxDelay.inMilliseconds));
  }

  /// Whether to try again after [failures] + 1 failed tries ended in [error].
  bool shouldRetry(Object error, int failures) =>
      failures < retries && isRetryableWatchError(error);
}

/// Failure codes a second try cannot fix.
const _permanent = {
  WatchFailure.cancelled,
  WatchFailure.blockedUrl,
  WatchFailure.notFound,
  WatchFailure.invalidSource,
  WatchFailure.providerDisabled,
  WatchFailure.wafNotSupported,
};

/// False for cancellations and the [WatchFailure] codes a retry cannot fix;
/// true for everything else (network, timeouts, provider errors, bad
/// results, an empty stream list, a busy sandbox).
bool isRetryableWatchError(Object error) =>
    error is! WatchFailure || !_permanent.contains(error.code);

/// Runs [call] and, while [policy] allows, runs it again after a failure.
///
/// [call] gets the number of the try (0 for the first). [onRetry] is told
/// before each wait, with the number of the next try and the error. A
/// [cancel] that fires stops the waiting and the loop with a `cancelled`
/// failure. [sleep] replaces the wait in tests.
Future<T> withWatchRetry<T>(
  WatchRetryPolicy policy,
  Future<T> Function(int attempt) call, {
  WatchCancel? cancel,
  void Function(int nextAttempt, Object error)? onRetry,
  Future<void> Function(Duration delay, WatchCancel? cancel)? sleep,
}) async {
  for (var failures = 0; ; failures++) {
    cancel?.throwIfCancelled();
    try {
      return await call(failures);
    } on Object catch (error) {
      if ((cancel?.isCancelled ?? false) || !policy.shouldRetry(error, failures)) {
        rethrow;
      }
      onRetry?.call(failures + 1, error);
      await (sleep ?? cancellableDelay)(policy.delayFor(failures), cancel);
    }
  }
}

/// Waits [delay], or less when [cancel] fires; then throws `cancelled` if it
/// fired.
Future<void> cancellableDelay(Duration delay, WatchCancel? cancel) async {
  if (cancel == null) {
    await Future<void>.delayed(delay);
    return;
  }
  cancel.throwIfCancelled();
  final done = Completer<void>();
  final timer = Timer(delay, () {
    if (!done.isCompleted) done.complete();
  });
  final unlink = cancel.onCancel(() {
    timer.cancel();
    if (!done.isCompleted) done.complete();
  });
  try {
    await done.future;
  } finally {
    unlink();
  }
  cancel.throwIfCancelled();
}

/// Runs [call] with its own [WatchCancel], which fires when [parent] fires or when [deadline]
/// passes; a passed deadline fails with a `timeout` [WatchFailure] saying [timeoutMessage].
Future<T> runWithDeadline<T>(
  Duration deadline,
  WatchCancel parent,
  Future<T> Function(WatchCancel cancel) call, {
  required String timeoutMessage,
}) async {
  final cancel = WatchCancel();
  final unlink = parent.onCancel(cancel.cancel);
  try {
    return await call(cancel).timeout(deadline, onTimeout: () {
      cancel.cancel();
      throw WatchFailure(WatchFailure.timeout, timeoutMessage);
    });
  } finally {
    unlink();
  }
}
