// Logic follows vega-app@9ccc0c8 src/lib/hooks/useStream.ts (Apache-2.0).
/// Fetching the servers for one movie or episode, as vega-app's `useStream`
/// does: one `getStream` call that returns every server, a 45 s deadline per
/// try, 2 more tries after 1 s and 2 s, the excluded qualities hidden (never
/// all of them), and an empty list treated as a failure ("No streams
/// available") so it is tried again too.
library;

import 'models.dart';
import 'stream_rules.dart';
import 'watch_errors.dart';
import 'watch_repository.dart';
import 'watch_retry.dart';

/// How long one `getStream` try may take (useStream.ts:469-471).
const streamFetchTimeout = Duration(seconds: 45);

/// The playable servers for [link], in provider order.
///
/// [onRetry] is told before each further try, with its number (1 or 2) and
/// the error of the try before. Throws the last [WatchFailure] when every
/// try failed; `no_streams` when the provider kept returning nothing.
Future<List<VideoStream>> loadStreams(
  WatchRepository repo,
  InstalledProvider provider,
  String link,
  String type, {
  required WatchCancel cancel,
  Set<String> excludedQualities = const {},
  Duration timeout = streamFetchTimeout,
  WatchRetryPolicy policy = WatchRetryPolicy.streams,
  void Function(int nextAttempt, Object error)? onRetry,
  Future<void> Function(Duration delay, WatchCancel? cancel)? sleep,
}) => withWatchRetry(policy, cancel: cancel, onRetry: onRetry, sleep: sleep, (_) async {
  final streams = await runWithDeadline(
    timeout,
    cancel,
    (c) => repo.streams(provider, link, type, cancel: c),
    timeoutMessage:
        '${provider.displayName} did not return servers within ${timeout.inSeconds} s',
  );
  if (streams.isEmpty) {
    throw WatchFailure(
      WatchFailure.noStreams,
      '${provider.displayName} returned no servers for this title',
    );
  }
  return withoutExcludedQualities(streams, excludedQualities);
});
