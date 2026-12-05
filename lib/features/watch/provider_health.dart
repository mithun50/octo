/// Which installed providers work in this session, as their homes find out: a provider whose
/// catalog failed, or whose every row failed after the retries, is failing; one whose rows
/// brought posts is working. Nothing is saved: a new session starts with every provider
/// unknown, so a site that came back is tried again.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../watch/models.dart';

enum ProviderStatus {
  /// Not loaded yet in this session.
  unknown,

  /// At least one row brought posts.
  working,

  /// Every row came back empty, or the catalog has no rows: nothing to show, but nothing broke.
  empty,

  /// The catalog failed, or every row failed after the retries.
  failing,
}

@immutable
class ProviderHealthEntry {
  const ProviderHealthEntry(this.status, {this.error, this.at});

  final ProviderStatus status;

  /// What failed, for [ProviderStatus.failing].
  final Object? error;
  final DateTime? at;
}

/// The session's provider statuses by provider id (`author/value`).
class ProviderHealth extends ChangeNotifier {
  final _entries = <String, ProviderHealthEntry>{};

  ProviderHealthEntry entryOf(InstalledProvider p) => _entries[p.id] ?? const ProviderHealthEntry(ProviderStatus.unknown);

  ProviderStatus statusOf(InstalledProvider p) => entryOf(p).status;

  bool isFailing(InstalledProvider p) => statusOf(p) == ProviderStatus.failing;

  /// The error that made [p] fail, or null.
  Object? errorOf(InstalledProvider p) => isFailing(p) ? entryOf(p).error : null;

  void report(InstalledProvider p, ProviderStatus status, {Object? error}) {
    final before = _entries[p.id];
    if (before != null && before.status == status && identical(before.error, error)) return;
    _entries[p.id] = ProviderHealthEntry(status, error: error, at: DateTime.now());
    notifyListeners();
  }

  /// The indexes in [providers] of the failing ones, for `OctoChips.flagged`.
  Set<int> flaggedIn(List<InstalledProvider> providers) => {
        for (var i = 0; i < providers.length; i++)
          if (isFailing(providers[i])) i,
      };

  /// The provider to offer instead of [current]: the next one after it in [providers] that is
  /// not failing, preferring one of the same [sameKind] group. Null when there is none.
  InstalledProvider? nextWorking(
    List<InstalledProvider> providers,
    InstalledProvider current, {
    bool Function(InstalledProvider p)? sameKind,
  }) {
    final start = providers.indexWhere((p) => p.id == current.id);
    final ordered = [
      for (var i = 1; i <= providers.length; i++) providers[(start + i) % providers.length],
    ].where((p) => p.id != current.id && !isFailing(p)).toList();
    if (ordered.isEmpty) return null;
    if (sameKind != null) {
      for (final p in ordered) {
        if (sameKind(p)) return p;
      }
    }
    return ordered.first;
  }
}

/// The session's [ProviderHealth]. Homes report to it; chips and error cards read it.
final providerHealthProvider = Provider<ProviderHealth>((ref) {
  final health = ProviderHealth();
  ref.onDispose(health.dispose);
  return health;
});
