/// An in-memory cache of recommendation sources (radios, artist pages, the home feed).
library;

class _Entry {
  _Entry(this.future, this.at);

  final Future<Object?> future;
  DateTime at;
  bool pending = true;
}

/// Keeps each fetched source for [ttl] (30 minutes), shares one request between callers while
/// it is in flight, and forgets failures at once so the next call tries again.
class RecoCache {
  RecoCache({DateTime Function()? clock, this.ttl = const Duration(minutes: 30)})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Duration ttl;
  final _entries = <String, _Entry>{};

  /// The cached value for [key], or the result of [fetch] (then cached).
  Future<T> get<T>(String key, Future<T> Function() fetch) {
    final hit = _entries[key];
    if (hit != null && (hit.pending || _clock().difference(hit.at) < ttl)) {
      return hit.future as Future<T>;
    }
    final future = fetch();
    final entry = _Entry(future, _clock());
    _entries[key] = entry;
    future.then<void>(
      (_) {
        entry.pending = false;
        entry.at = _clock();
      },
      onError: (Object _) {
        if (identical(_entries[key], entry)) _entries.remove(key);
      },
    );
    return future;
  }

  bool contains(String key) => _entries.containsKey(key);

  void remove(String key) => _entries.remove(key);

  /// Pull-to-refresh: everything is fetched again.
  void clear() => _entries.clear();
}
