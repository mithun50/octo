/// Per-host limits for provider HTTP requests (Requirement 19.7).
///
/// Follows the behaviour of vega-app@9ccc0c8 `src/lib/sandbox/rateLimiter.ts`:
/// a token bucket per host (20 per second, burst 30), at most 12 requests in
/// flight per host and 48 in total, a wait of at most 20 s for capacity and at
/// most 64 waiting requests per host. Requests wait for capacity instead of
/// failing at once.
///
/// vega-app groups hosts by registrable domain with a public suffix list.
/// Octo has no bundled list yet, so the key is the exact lowercase host.
library;

import 'dart:async';
import 'dart:collection';

import '../watch_errors.dart';

class RateLimitOptions {
  const RateLimitOptions({
    this.requestsPerSecond = 20,
    this.burst = 30,
    this.maxConcurrentPerHost = 12,
    this.maxConcurrentTotal = 48,
    this.maxQueueWait = const Duration(seconds: 20),
    this.maxQueuedPerHost = 64,
  });

  final double requestsPerSecond;
  final double burst;
  final int maxConcurrentPerHost;
  final int maxConcurrentTotal;
  final Duration maxQueueWait;
  final int maxQueuedPerHost;
}

class _Waiter {
  _Waiter(this.completer);
  final Completer<void> completer;
  Timer? timer;
}

class _HostState {
  _HostState(this.tokens, this.lastRefill);
  double tokens;
  int lastRefill;
  int active = 0;
  final queue = Queue<_Waiter>();
}

class DomainRateLimiter {
  DomainRateLimiter({
    this.options = const RateLimitOptions(),
    int Function()? nowMs,
  }) : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final RateLimitOptions options;
  final int Function() _nowMs;
  final _hosts = <String, _HostState>{};
  int _totalActive = 0;
  Timer? _pumpTimer;

  int get totalActive => _totalActive;

  _HostState _state(String key) => _hosts.putIfAbsent(
    key,
    () => _HostState(options.burst, _nowMs()),
  );

  void _refill(_HostState state) {
    final now = _nowMs();
    final elapsed = now - state.lastRefill;
    if (elapsed <= 0) return;
    state.tokens = (state.tokens + elapsed / 1000 * options.requestsPerSecond)
        .clamp(0, options.burst)
        .toDouble();
    state.lastRefill = now;
  }

  bool _canStart(_HostState state) =>
      state.tokens >= 1 &&
      state.active < options.maxConcurrentPerHost &&
      _totalActive < options.maxConcurrentTotal;

  void _reserve(_HostState state) {
    state.tokens = (state.tokens - 1).clamp(0, options.burst).toDouble();
    state.active++;
    _totalActive++;
  }

  void _pump() {
    for (final state in _hosts.values) {
      _refill(state);
      while (state.queue.isNotEmpty && _canStart(state)) {
        final waiter = state.queue.removeFirst();
        waiter.timer?.cancel();
        // Reserve before waking so one pump cannot wake every waiter.
        _reserve(state);
        waiter.completer.complete();
      }
    }
    _schedulePump();
  }

  void _schedulePump() {
    if (_pumpTimer != null) return;
    if (!_hosts.values.any((s) => s.queue.isNotEmpty)) return;
    final delayMs = (1000 / options.requestsPerSecond).ceil();
    _pumpTimer = Timer(Duration(milliseconds: delayMs < 50 ? 50 : delayMs), () {
      _pumpTimer = null;
      _pump();
    });
  }

  /// Waits for a slot for [host]. Call the returned function exactly once
  /// when the request settles.
  Future<void Function()> acquire(String host) async {
    final key = host.toLowerCase();
    final state = _state(key);
    _refill(state);
    if (_canStart(state)) {
      _reserve(state);
    } else {
      if (state.queue.length >= options.maxQueuedPerHost) {
        throw WatchFailure(
          WatchFailure.rateLimited,
          'Too many pending requests for $key',
        );
      }
      final waiter = _Waiter(Completer<void>());
      waiter.timer = Timer(options.maxQueueWait, () {
        if (state.queue.remove(waiter) && !waiter.completer.isCompleted) {
          waiter.completer.completeError(
            WatchFailure(
              WatchFailure.rateLimited,
              'Rate limit wait exceeded for $key',
            ),
          );
        }
      });
      state.queue.add(waiter);
      _schedulePump();
      await waiter.completer.future;
    }
    var released = false;
    return () {
      if (released) return;
      released = true;
      state.active = state.active > 0 ? state.active - 1 : 0;
      _totalActive = _totalActive > 0 ? _totalActive - 1 : 0;
      // Capacity may be free at once (concurrency) or later (tokens).
      _pump();
    };
  }

  /// Test and diagnostics helper.
  ({double tokens, int active, int queued}) snapshot(String host) {
    final state = _hosts[host.toLowerCase()];
    return (
      tokens: state?.tokens ?? options.burst,
      active: state?.active ?? 0,
      queued: state?.queue.length ?? 0,
    );
  }
}
