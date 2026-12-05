// Logic follows vega-app@9ccc0c8 src/lib/getHomepagedata.ts and src/lib/hooks/useHomePageData.ts (Apache-2.0).
/// The Watch home's data: one [WatchHomeController] per installed provider, kept for five
/// minutes after no page shows it any more (design.md section 18).
///
/// As in vega-app, a failed row never takes the others down: each row keeps its own error
/// and Retry. The catalog call and a home where no row brought anything are tried again 3
/// times after 1, 2 and 4 s; after that the page says the provider isn't working (vega-app's
/// "Failed to load any content categories").
///
/// The movies home shows every provider at once, so a controller starts with only its first
/// [WatchHomeController.homeRows] rows; the provider's own page asks for the rest with
/// [WatchHomeController.showAllRows]. Every home shares one pool of 2 `getPosts` calls, the
/// sandbox's own concurrency, so a dozen providers queue here instead of timing out in the
/// sandbox queue.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../watch/models.dart';
import '../../watch/watch_errors.dart';
import '../../watch/watch_providers.dart';
import '../../watch/watch_repository.dart';
import '../../watch/watch_retry.dart';
import 'provider_health.dart';
import 'watch_common.dart';

/// Loads a provider's home: the catalog rows, each row's first page through a pool of 2
/// `getPosts` calls (Requirement 21.3), and the genres.
class WatchHomeController extends ChangeNotifier {
  WatchHomeController(
    this._repo,
    this.provider, {
    DateTime Function()? clock,
    Future<void> Function(Duration delay, WatchCancel? cancel)? sleep,
    CallPool? pool,
    this._rowLimit,
    this.onHealth,
  })  : _clock = clock ?? DateTime.now,
        _sleep = sleep ?? cancellableDelay,
        _pool = pool ?? CallPool(2);

  /// How long a loaded home counts as fresh, and how long an unwatched one is kept.
  static const ttl = Duration(minutes: 5);

  /// Posts from the first row shown in the hero.
  static const heroSize = 6;

  /// Rows a controller made for the movies home loads until [showAllRows].
  static const homeRows = 2;

  final WatchRepository _repo;
  final InstalledProvider provider;
  final DateTime Function() _clock;
  final Future<void> Function(Duration delay, WatchCancel? cancel) _sleep;
  final CallPool _pool;

  /// Told what this home found out about its provider (see [ProviderHealth]).
  final void Function(InstalledProvider provider, ProviderStatus status, Object? error)? onHealth;
  int? _rowLimit;
  WatchCancel _cancel = WatchCancel();
  Future<void>? _loading;
  DateTime? _loadedAt;
  bool _disposed = false;

  Load<List<Catalog>> _catalog = const Loading();
  List<Catalog> _genres = const [];
  final Map<Catalog, Load<List<Post>>> _rows = {};

  Load<List<Catalog>> get catalog => _catalog;
  List<Catalog> get genres => _genres;
  Load<List<Post>> row(Catalog c) => _rows[c] ?? const Loading();

  bool get isLoading => _loading != null;

  /// True while only the first [homeRows] rows load.
  bool get isLimited => _rowLimit != null;

  /// The rows that load: every catalog row, or the first [homeRows] until [showAllRows].
  List<Catalog> get activeRows {
    final rows = _catalog;
    if (rows is! Loaded<List<Catalog>>) return const [];
    final limit = _rowLimit;
    return limit == null ? rows.value : rows.value.take(limit).toList();
  }

  /// True once every try finished and no row brought a post: the page shows one error for the
  /// whole home instead of the rows (vega-app getHomepagedata.ts:93-96).
  bool get nothingLoaded {
    final rows = activeRows;
    if (_loading != null || rows.isEmpty) return false;
    return rows.every((c) => switch (_rows[c]) {
          Loaded(:final value) => value.isEmpty,
          Failed() => true,
          _ => false,
        });
  }

  /// True when at least one row brought posts.
  bool get hasPosts => _anyPosts(activeRows);

  /// The first row error, for the whole-home message; null when every row came back empty.
  Object? get firstRowError {
    for (final c in activeRows) {
      if (_rows[c] case Failed(:final error)) return error;
    }
    return null;
  }

  /// What stops the home from showing anything once loading finished: the catalog's error, or
  /// the first row error when no row brought a post. Null while loading or when it works.
  Object? get blockingError {
    final rows = _catalog;
    if (rows is Failed<List<Catalog>>) return rows.error;
    return nothingLoaded ? firstRowError : null;
  }

  /// True when the home never finished loading or finished more than [ttl] ago.
  bool get isStale {
    final at = _loadedAt;
    return at == null || _clock().difference(at) >= ttl;
  }

  /// The hero's posts: the first [heroSize] of the first row, once it loaded.
  List<Post> get heroPosts {
    final rows = _catalog;
    if (rows is! Loaded<List<Catalog>> || rows.value.isEmpty) return const [];
    final first = row(rows.value.first);
    return first is Loaded<List<Post>> ? first.value.take(heroSize).toList() : const [];
  }

  /// Loads the home. With [refresh] the calls still running are cancelled and everything loads
  /// again; rows that already loaded stay on screen until their new page arrives.
  Future<void> load({bool refresh = false}) {
    final running = _loading;
    if (!refresh && running != null) return running;
    if (refresh) {
      _cancel.cancel();
      _cancel = WatchCancel();
    }
    final cancel = _cancel;
    final future = _load(cancel);
    _loading = future;
    future.whenComplete(() {
      if (identical(_cancel, cancel)) {
        _loading = null;
        // nothingLoaded and isLoading change here
        _notify();
      }
    });
    return future;
  }

  /// Loads every row from now on, for the provider's own page. The rows past the first
  /// [homeRows] start loading at once when the catalog is in.
  Future<void> showAllRows() async {
    if (_rowLimit == null) return;
    _rowLimit = null;
    _notify();
    final rows = activeRows;
    if (rows.isEmpty || _catalog is! Loaded) return;
    final cancel = _cancel;
    await Future.wait([for (final c in rows) if (_rows[c] == null) _loadRow(c, cancel)]);
    if (!cancel.isCancelled && !_disposed && _loading == null) _reportHealth();
  }

  Future<void> _load(WatchCancel cancel) async {
    if (_catalog is! Loaded) {
      _catalog = const Loading();
      _notify();
    }
    final List<Catalog> catalog;
    try {
      catalog = await withWatchRetry(
        WatchRetryPolicy.home,
        (_) => _repo.catalog(provider),
        cancel: cancel,
        sleep: _sleep,
      );
    } on Object catch (e) {
      if (cancel.isCancelled || _disposed) return;
      if (_catalog is! Loaded) {
        _catalog = Failed(e);
        _health(ProviderStatus.failing, e);
      } else {
        // the rows on screen stay; without a new stamp the page would refresh again at once,
        // and again after every failure
        _loadedAt = _clock();
      }
      _notify();
      return;
    }
    if (cancel.isCancelled || _disposed) return;
    _catalog = Loaded(catalog);
    _rows.removeWhere((c, _) => !catalog.contains(c));
    _notify();
    unawaited(_loadGenres(cancel));
    if (catalog.isEmpty) {
      _health(ProviderStatus.empty, null);
      _loadedAt = _clock();
      return;
    }
    await Future.wait([for (final c in activeRows) _loadRow(c, cancel)]);
    // no row brought anything: try the whole set again, as vega-app retries the home query
    for (var round = 0; !_anyPosts(activeRows); round++) {
      if (cancel.isCancelled || _disposed || round >= WatchRetryPolicy.home.retries) break;
      try {
        await _sleep(WatchRetryPolicy.home.delayFor(round), cancel);
      } on WatchFailure {
        return;
      }
      if (cancel.isCancelled || _disposed) return;
      await Future.wait([for (final c in activeRows) _loadRow(c, cancel, again: true)]);
    }
    if (!cancel.isCancelled && !_disposed) {
      _loadedAt = _clock();
      _reportHealth();
    }
  }

  /// Tells [onHealth] how the finished load went.
  void _reportHealth() {
    if (_anyPosts(activeRows)) {
      _health(ProviderStatus.working, null);
      return;
    }
    final error = firstRowError;
    _health(error == null ? ProviderStatus.empty : ProviderStatus.failing, error);
  }

  void _health(ProviderStatus status, Object? error) {
    if (!_disposed) onHealth?.call(provider, status, error);
  }

  bool _anyPosts(List<Catalog> rows) => rows.any(
        (c) => switch (_rows[c]) {
          Loaded(:final value) => value.isNotEmpty,
          _ => false,
        },
      );

  Future<void> _loadGenres(WatchCancel cancel) async {
    try {
      final genres = await _repo.genres(provider);
      if (cancel.isCancelled || _disposed) return;
      _genres = genres.where((g) => g.title.trim().isNotEmpty).toList();
      _notify();
    } on Object {
      // genres are optional; a provider without them simply shows none
    }
  }

  Future<void> _loadRow(Catalog c, WatchCancel cancel, {bool again = false}) async {
    if (again || _rows[c] is! Loaded) {
      _rows[c] = const Loading();
      _notify();
    }
    try {
      final posts = await _pool.run(() => _repo.posts(provider, c.filter, 1, cancel: cancel), cancel: cancel);
      if (cancel.isCancelled || _disposed) return;
      final unique = uniquePosts(posts, provider.value);
      _rows[c] = Loaded(unique);
      // one row with posts is enough to call the provider working, before the others finish
      if (unique.isNotEmpty) _health(ProviderStatus.working, null);
    } on Object catch (e) {
      if (cancel.isCancelled || _disposed || isCancelledError(e)) return;
      if (_rows[c] is! Loaded) _rows[c] = Failed(e);
    }
    _notify();
  }

  /// Loads one failed row again.
  Future<void> retryRow(Catalog c) {
    _rows[c] = const Loading();
    _notify();
    return _loadRow(c, _cancel);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel.cancel();
    super.dispose();
  }
}

/// The one pool every home's `getPosts` calls wait in (see the library comment).
final watchHomePoolProvider = Provider<CallPool>((ref) => CallPool(2));

/// The home of one installed provider. Kept alive while watched and for
/// [WatchHomeController.ttl] after the last listener left; disposing it cancels its calls.
/// It starts with the first [WatchHomeController.homeRows] rows.
final watchHomeProvider = Provider.autoDispose.family<WatchHomeController, InstalledProvider>((ref, provider) {
  final health = ref.watch(providerHealthProvider);
  final controller = WatchHomeController(
    ref.watch(watchRepositoryProvider),
    provider,
    pool: ref.watch(watchHomePoolProvider),
    rowLimit: WatchHomeController.homeRows,
    onHealth: (p, status, error) => health.report(p, status, error: error),
  );
  final link = ref.keepAlive();
  Timer? expiry;
  ref.onCancel(() {
    expiry?.cancel();
    expiry = Timer(WatchHomeController.ttl, link.close);
  });
  ref.onResume(() => expiry?.cancel());
  ref.onDispose(() {
    expiry?.cancel();
    controller.dispose();
  });
  controller.load();
  return controller;
});
