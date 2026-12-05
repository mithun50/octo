/// `providerContext.kvStore` (design.md 16.3, Requirement 19.8).
///
/// Ports the kv handlers of vega-app@9ccc0c8 `src/lib/sandbox/providerRpc.ts`.
/// Keys are scoped as `{author}/{value}:{key}` with author and value
/// URL-encoded, so providers of different sources never share data. Values
/// are stored as JSON text.
library;

import 'dart:convert';

import '../watch_errors.dart';
import '../store/watch_store.dart';

class ProviderKvStore {
  ProviderKvStore(this._store);

  /// The store shared by everything that uses [store].
  static ProviderKvStore forStore(WatchStore store) =>
      _shared[store] ??= ProviderKvStore(store);
  static final _shared = Expando<ProviderKvStore>('ProviderKvStore');

  static const maxKeyLength = 256;
  static const maxValueLength = 1000000;

  final WatchStore _store;
  Map<String, String>? _data;
  Future<Map<String, String>>? _loading;
  Future<void> _lastWrite = Future<void>.value();

  static String prefix(String author, String value) =>
      '${Uri.encodeComponent(author)}/${Uri.encodeComponent(value)}:';

  static String scopedKey(String author, String value, String key) =>
      '${prefix(author, value)}$key';

  Future<Map<String, String>> _load() async {
    if (_data != null) return _data!;
    return _loading ??= _store.readKv().then((kv) => _data = Map.of(kv));
  }

  void _save() {
    final snapshot = Map.of(_data!);
    _lastWrite = _lastWrite
        .then((_) => _store.writeKv(snapshot))
        .catchError((Object _) {});
  }

  /// Completes when pending writes have reached the store.
  Future<void> flush() => _lastWrite;

  static String validateKey(Object? key) {
    if (key is! String || key.trim().isEmpty || key.length > maxKeyLength) {
      throw const WatchFailure(
        WatchFailure.invalidResult,
        'Invalid KV key: must be a non-empty string <= $maxKeyLength characters',
      );
    }
    return key;
  }

  /// The parsed JSON value, or the raw text when it is not JSON. `found` is
  /// false when the key is not set (the provider then sees `undefined`).
  Future<({bool found, Object? data})> get(
    String author,
    String value,
    Object? key,
  ) async {
    final k = scopedKey(author, value, validateKey(key));
    final raw = (await _load())[k];
    if (raw == null) {
      return (found: false, data: null);
    }
    try {
      return (found: true, data: jsonDecode(raw));
    } on FormatException {
      return (found: true, data: raw);
    }
  }

  /// Stores [data] as JSON. When [hasValue] is false (the provider passed
  /// `undefined`) the key is deleted.
  Future<void> set(
    String author,
    String value,
    Object? key, {
    required bool hasValue,
    Object? data,
  }) async {
    final k = scopedKey(author, value, validateKey(key));
    final map = await _load();
    if (!hasValue) {
      if (map.remove(k) != null) _save();
      return;
    }
    final String serialized;
    try {
      serialized = jsonEncode(data);
    } on JsonUnsupportedObjectError {
      throw const WatchFailure(
        WatchFailure.invalidResult,
        'KV value must be JSON-serializable',
      );
    }
    if (serialized.length > maxValueLength) {
      throw const WatchFailure(
        WatchFailure.invalidResult,
        'KV value exceeds limit of $maxValueLength bytes',
      );
    }
    map[k] = serialized;
    _save();
  }

  /// Deletes the key; true when it existed.
  Future<bool> delete(String author, String value, Object? key) async {
    final k = scopedKey(author, value, validateKey(key));
    final existed = (await _load()).remove(k) != null;
    if (existed) _save();
    return existed;
  }

  /// The provider's keys, without the scope prefix.
  Future<List<String>> keys(String author, String value) async {
    final p = prefix(author, value);
    return [
      for (final k in (await _load()).keys)
        if (k.startsWith(p)) k.substring(p.length),
    ];
  }

  /// Deletes all of one provider's keys.
  Future<void> clear(String author, String value) async {
    final p = prefix(author, value);
    final map = await _load();
    final before = map.length;
    map.removeWhere((k, _) => k.startsWith(p));
    if (map.length != before) _save();
  }
}
