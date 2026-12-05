/// The Watch data layer's public API: provider sources, manifests, install
/// and uninstall, and provider calls with validated results.
///
/// Calls follow Requirement 20.1 and vega-app@9ccc0c8
/// `src/lib/services/ProviderManager.ts`: the catalog module runs without an
/// export name (every exported function is called and the resolved exports
/// are read as `catalog` and `genres`), `posts.getPosts({filter, page,
/// providerValue})`, `posts.getSearchPosts({searchQuery, page,
/// providerValue})`, `meta.getMeta({link, provider})`,
/// `episodes.getEpisodes({url})` and `stream.getStream({link, type,
/// isDownload})`. `commonHeaders` is added to every call's arguments, as
/// vega-app's `executeModule` does.
///
/// Not built yet: source access tokens (Requirement 16.3, needs encrypted
/// storage), choosing the active provider among authors (17.8), the update
/// job (17.5), provider settings (25) and the WAF sheet (16.4).
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'host/common_headers.dart';
import 'host/cookie_jar.dart';
import 'host/provider_fetch.dart' show createWatchDio;
import 'host/provider_kv.dart';
import 'host/site_override.dart';
import 'host/url_guard.dart';
import 'json_util.dart';
import 'models.dart';
import 'sandbox/provider_runtime.dart';
import 'sources/versions.dart';
import 'store/watch_store.dart';
import 'validation.dart';
import 'watch_errors.dart';

/// One provider call (or install) in [WatchRepository.log].
class ProviderLogEntry {
  const ProviderLogEntry({
    required this.time,
    required this.author,
    required this.value,
    required this.operation,
    required this.duration,
    this.count,
    this.issues = const [],
    this.errorCode,
    this.message,
  });

  final DateTime time;
  final String author;
  final String value;

  /// `catalog`, `genres`, `getPosts`, `getSearchPosts`, `getMeta`,
  /// `getEpisodes`, `getStream`, `install` or `siteAddress` (a site address override
  /// was set, cleared or first used, see [SiteOverrides]).
  final String operation;
  final Duration duration;

  /// Number of valid items returned.
  final int? count;

  /// Why items were dropped (`path: reason`), at most 20.
  final List<String> issues;

  /// [WatchFailure.code] when the call failed.
  final String? errorCode;
  final String? message;

  bool get ok => errorCode == null;

  @override
  String toString() {
    final note = message == null ? '' : ': $message';
    final outcome = ok ? 'ok ${count ?? ''}$note' : 'failed $errorCode: $message';
    final dropped = issues.isEmpty ? '' : ', dropped ${issues.length}';
    return '$author/$value $operation ${duration.inMilliseconds} ms $outcome$dropped';
  }
}

class _Cached {
  _Cached(this.at, this.exports);
  final DateTime at;
  final Future<Map<String, dynamic>> exports;
}

class WatchRepository {
  WatchRepository({
    required WatchStore store,
    required this._runtime,
    Dio? dio,
    ProviderCookieJar? cookies,
    ProviderKvStore? kv,
    DateTime Function()? clock,
  }) : _store = store,
       _dio = dio ?? createWatchDio(),
       _cookies = cookies ?? ProviderCookieJar.forStore(store),
       _kv = kv ?? ProviderKvStore.forStore(store),
       _clock = clock ?? DateTime.now;

  static const manifestTimeout = Duration(seconds: 10);
  static const manifestTtl = Duration(hours: 24);
  static const moduleTimeout = Duration(seconds: 15);
  static const maxModuleBytes = 2000000;
  static const maxManifestBytes = 5 * 1024 * 1024;
  static const requiredModules = ['posts', 'meta', 'stream', 'catalog'];
  static const optionalModules = ['episodes', 'settings'];
  static const logLimit = 500;
  static const moduleCacheSize = 20;
  static const catalogCacheTtl = Duration(minutes: 5);

  final WatchStore _store;
  final ProviderRuntime _runtime;
  final Dio _dio;
  final ProviderCookieJar _cookies;
  final ProviderKvStore _kv;
  final DateTime Function() _clock;

  Map<String, dynamic>? _state;
  Future<void> _lock = Future<void>.value();
  final _modules = <String, String>{};
  final _catalogs = <String, _Cached>{};
  final _log = Queue<ProviderLogEntry>();

  /// The last [logLimit] provider calls, oldest first, with the site address events of
  /// [siteOverrides] among them.
  List<ProviderLogEntry> get log {
    final events = siteOverrides.events;
    if (events.isEmpty) return List.unmodifiable(_log);
    final merged = [
      ..._log,
      for (final e in events)
        ProviderLogEntry(
          time: e.time,
          author: e.author,
          value: e.value,
          operation: 'siteAddress',
          duration: Duration.zero,
          message: e.message,
        ),
    ]..sort((a, b) => a.time.compareTo(b.time));
    return List.unmodifiable(merged);
  }

  /// The user's site address overrides, shared with the host's fetch.
  SiteOverrides get siteOverrides => SiteOverrides.forStore(_store);

  /// Sends [p]'s requests for the site [from] to [to] from now on (both as people type them,
  /// see [parseSiteAddress]). Its cached catalog is dropped so the next load uses the new site.
  Future<SiteOverride> setSiteAddress(InstalledProvider p, {required String from, required String to}) async {
    final override = await siteOverrides.set(p.author, p.value, from: from, to: to);
    _catalogs.removeWhere((key, _) => key.startsWith('${p.author}|${p.value}|'));
    return override;
  }

  /// Removes [p]'s site address override.
  Future<void> clearSiteAddress(InstalledProvider p) async {
    await siteOverrides.clear(p.author, p.value);
    _catalogs.removeWhere((key, _) => key.startsWith('${p.author}|${p.value}|'));
  }

  /// Where [oldSite] seems to have moved, from its home page (see [findSiteSuggestion]); null
  /// when it does not say. Only a suggestion: nothing is changed.
  Future<Uri?> suggestSiteAddress(Uri oldSite) => findSiteSuggestion(_dio, oldSite);

  // ---------------------------------------------------------------------
  // State

  Future<Map<String, dynamic>> _readState() async =>
      _state ??= await _store.readState();

  /// Runs [change] on the state and writes it, one change at a time.
  Future<T> _mutate<T>(T Function(Map<String, dynamic> state) change) {
    final previous = _lock;
    final done = Completer<void>();
    _lock = done.future;
    return () async {
      await previous;
      try {
        final state = await _readState();
        final result = change(state);
        await _store.writeState(state);
        return result;
      } finally {
        done.complete();
      }
    }();
  }

  // ---------------------------------------------------------------------
  // Sources and manifests

  Future<List<ProviderSource>> sources() async => [
    for (final item in jsonList((await _readState())['sources']) ?? const [])
      ?ProviderSource.tryFromJson(item),
  ];

  Future<ProviderSource> _source(String author) async {
    for (final source in await sources()) {
      if (source.author == author) return source;
    }
    throw WatchFailure(WatchFailure.notFound, 'No provider source "$author"');
  }

  /// Parses [input] (see [ProviderSource.parse]), fetches its manifest to
  /// check it, and stores the source (replacing one with the same author).
  Future<ProviderSource> addSource(String input) async {
    final ProviderSource source;
    try {
      source = ProviderSource.parse(input);
    } on FormatException catch (e) {
      throw WatchFailure(WatchFailure.invalidSource, e.message);
    }
    final entries = await _fetchManifest(source, force: true);
    await _mutate((state) {
      state['sources'] = [
        for (final item in jsonList(state['sources']) ?? const [])
          if (ProviderSource.tryFromJson(item)?.author != source.author) item,
        source.toJson(),
      ];
      _manifests(state)[source.author] = _manifestJson(entries);
    });
    return source;
  }

  /// Removes the source and its cached manifest. Providers already installed
  /// from it stay installed and usable; they just stop getting updates.
  Future<void> removeSource(String author) => _mutate((state) {
    state['sources'] = [
      for (final item in jsonList(state['sources']) ?? const [])
        if (ProviderSource.tryFromJson(item)?.author != author) item,
    ];
    _manifests(state).remove(author);
  });

  Map<String, dynamic> _manifests(Map<String, dynamic> state) {
    final existing = jsonMap(state['manifests']);
    final map = existing ?? <String, dynamic>{};
    state['manifests'] = map;
    return map;
  }

  Map<String, dynamic> _manifestJson(List<ManifestEntry> entries) => {
    'fetchedAt': _clock().millisecondsSinceEpoch,
    'entries': [for (final e in entries) e.toJson()],
  };

  /// A source's providers. Served from a 24 h cache unless [force]; a forced
  /// fetch adds `?t=<now>` and `Cache-Control: no-cache`. When the fetch
  /// fails and a cached copy exists, the cached copy is returned
  /// (Requirement 16.4).
  Future<List<ManifestEntry>> manifest(String author, {bool force = false}) async {
    final source = await _source(author);
    final cached = jsonMap(jsonMap((await _readState())['manifests'])?[author]);
    final cachedAt = jsonInt(cached?['fetchedAt']);
    final cachedEntries = cached == null
        ? null
        : [
            for (final item in jsonList(cached['entries']) ?? const [])
              ?ManifestEntry.tryParse(item),
          ];
    if (!force &&
        cachedEntries != null &&
        cachedAt != null &&
        _clock().millisecondsSinceEpoch - cachedAt < manifestTtl.inMilliseconds) {
      return cachedEntries;
    }
    try {
      final entries = await _fetchManifest(source, force: force);
      await _mutate((state) {
        // The source may have been removed while the fetch ran.
        final stillThere = (jsonList(state['sources']) ?? const []).any(
          (item) => ProviderSource.tryFromJson(item)?.author == author,
        );
        if (stillThere) {
          _manifests(state)[author] = _manifestJson(entries);
        }
      });
      return entries;
    } on WatchFailure {
      if (cachedEntries != null) {
        return cachedEntries;
      }
      rethrow;
    }
  }

  Future<List<ManifestEntry>> _fetchManifest(
    ProviderSource source, {
    required bool force,
  }) async {
    var url = source.manifestUrl;
    final headers = <String, dynamic>{};
    if (force) {
      url = url.replace(
        queryParameters: {
          ...url.queryParametersAll,
          't': '${_clock().millisecondsSinceEpoch}',
        },
      );
      headers['Cache-Control'] = 'no-cache';
    }
    final (status, bytes) = await _get(
      url,
      timeout: manifestTimeout,
      maxBytes: maxManifestBytes,
      headers: headers,
      what: 'The manifest',
    );
    if (status == 403 || status == 429) {
      throw WatchFailure(
        WatchFailure.rateLimited,
        '${source.manifestUrl.host} is rate limiting requests. Try again later',
      );
    }
    if (status == 401 || status == 404 || status == 410) {
      throw WatchFailure(
        WatchFailure.notFound,
        'No manifest found at ${source.manifestUrl.host} (HTTP $status)',
      );
    }
    if (status < 200 || status >= 300) {
      throw WatchFailure(
        WatchFailure.network,
        'The manifest could not be loaded (HTTP $status)',
      );
    }
    Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const WatchFailure(
        WatchFailure.invalidResult,
        'The manifest is not valid JSON',
      );
    }
    if (json is! List) {
      throw WatchFailure(
        WatchFailure.invalidResult,
        'The manifest is ${jsTypeOf(json)}, expected an array',
      );
    }
    final seen = <String>{};
    return [
      for (final item in json)
        if (ManifestEntry.tryParse(item) case final entry?)
          if (seen.add(entry.value)) entry,
    ];
  }

  /// GET [url] as bytes with an overall [timeout] and a size cap.
  Future<(int, Uint8List)> _get(
    Uri url, {
    required Duration timeout,
    required int maxBytes,
    required String what,
    Map<String, dynamic> headers = const {},
  }) async {
    if (!isSafeExternalUrl(url.toString())) {
      throw const WatchFailure(WatchFailure.blockedUrl, 'Only http and https URLs can be used');
    }
    final cancelToken = CancelToken();
    var timedOut = false;
    var tooLarge = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      cancelToken.cancel('timeout');
    });
    try {
      final response = await _dio.getUri<List<int>>(
        url,
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          responseType: ResponseType.bytes,
          validateStatus: (_) => true,
          receiveDataWhenStatusError: true,
          sendTimeout: timeout,
          receiveTimeout: timeout,
        ),
        onReceiveProgress: (received, total) {
          if (received > maxBytes || total > maxBytes) {
            tooLarge = true;
            cancelToken.cancel('too large');
          }
        },
      );
      final data = response.data ?? const <int>[];
      if (data.length > maxBytes) {
        tooLarge = true;
        throw WatchFailure(WatchFailure.invalidResult, '$what is too large');
      }
      return (
        response.statusCode ?? 0,
        data is Uint8List ? data : Uint8List.fromList(data),
      );
    } on DioException catch (e) {
      if (tooLarge) {
        throw WatchFailure(WatchFailure.invalidResult, '$what is too large');
      }
      if (timedOut ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        throw WatchFailure(WatchFailure.timeout, '$what took too long to load');
      }
      throw WatchFailure(
        WatchFailure.network,
        'Could not reach ${url.host} (${e.type.name})',
      );
    } finally {
      timer.cancel();
    }
  }

  // ---------------------------------------------------------------------
  // Install

  Future<List<InstalledProvider>> installed() async => [
    for (final item in jsonList((await _readState())['installed']) ?? const [])
      ?InstalledProvider.tryFromJson(item),
  ];

  /// Downloads, verifies and stores a provider (design.md 14.3), then
  /// records it and deletes its older versions. Re-installing replaces the
  /// code and version together.
  Future<InstalledProvider> install(String author, ManifestEntry entry) async {
    final watch = Stopwatch()..start();
    try {
      final provider = await _install(author, entry);
      _record(author, entry.value, 'install', watch, count: provider.modules.length);
      return provider;
    } on WatchFailure catch (failure) {
      _record(author, entry.value, 'install', watch, failure: failure);
      rethrow;
    } catch (error) {
      // Storage errors (disk full, permissions) are not WatchFailures.
      _record(
        author,
        entry.value,
        'install',
        watch,
        failure: WatchFailure('storage', 'Saving the provider failed (${error.runtimeType})'),
      );
      rethrow;
    }
  }

  Future<InstalledProvider> _install(String author, ManifestEntry entry) async {
    if (entry.disabled) {
      throw WatchFailure(
        WatchFailure.providerDisabled,
        '${entry.displayName} is disabled by its source',
      );
    }
    final source = await _source(author);
    final folder = source.filesUrl(entry.value, path: entry.path);
    const names = [...requiredModules, ...optionalModules];

    Map<String, String>? modules;
    for (var attempt = 1; attempt <= 2 && modules == null; attempt++) {
      final stamp = '${_clock().millisecondsSinceEpoch}-$attempt';
      final codes = await Future.wait([
        for (final name in names)
          _downloadModule(
            folder,
            name,
            entry,
            stamp,
            optional: optionalModules.contains(name),
          ),
      ]);
      final found = <String, String>{
        for (var i = 0; i < names.length; i++)
          if (codes[i] != null) names[i]: codes[i]!,
      };
      final stamps = {
        for (final e in found.entries) e.key: parseVersionStamp(e.value),
      };
      final mismatch = stamps.values.any(
        (s) =>
            s != null &&
            (s.provider != entry.value ||
                compareVersions(s.version, entry.version) != 0),
      );
      if (mismatch) {
        if (attempt < 2) continue;
        throw WatchFailure(
          WatchFailure.versionMismatch,
          '${entry.displayName} ${entry.version} is not available yet '
          '(the server sent another version). Try again later',
        );
      }
      final stampedCount = stamps.values.where((s) => s != null).length;
      if (stampedCount != 0 && stampedCount != found.length) {
        throw WatchFailure(
          WatchFailure.invalidResult,
          '${entry.displayName} mixes stamped and unstamped modules',
        );
      }
      modules = found;
    }

    await _store.writeModules(author, entry.value, entry.version, modules!);
    final provider = InstalledProvider(
      author: author,
      value: entry.value,
      displayName: entry.displayName,
      version: entry.version,
      type: entry.type,
      icon: entry.icon,
      hasSettings: entry.hasSettings,
      modules: [for (final name in names) if (modules.containsKey(name)) name],
      installedAt: _clock(),
    );
    await _mutate((state) {
      state['installed'] = [
        for (final item in jsonList(state['installed']) ?? const [])
          if (InstalledProvider.tryFromJson(item) case final p?)
            if (p.author != author || p.value != entry.value) item,
        provider.toJson(),
      ];
    });
    await _store.deleteModules(author, entry.value, keepVersion: entry.version);
    _forgetCode(author, entry.value);
    return provider;
  }

  Future<String?> _downloadModule(
    Uri folder,
    String name,
    ManifestEntry entry,
    String stamp, {
    required bool optional,
  }) async {
    final url = folder.replace(
      pathSegments: [...folder.pathSegments, '$name.js'],
      queryParameters: {'v': entry.version, 't': stamp},
    );
    final (status, bytes) = await _get(
      url,
      timeout: moduleTimeout,
      maxBytes: maxModuleBytes,
      what: 'The $name module',
    );
    if (status == 404 || status == 410) {
      if (optional) return null;
      throw WatchFailure(
        WatchFailure.notFound,
        '${entry.displayName} has no $name module (HTTP $status)',
      );
    }
    if (status < 200 || status >= 300) {
      throw WatchFailure(
        status == 403 || status == 429
            ? WatchFailure.rateLimited
            : WatchFailure.network,
        'Downloading the $name module of ${entry.displayName} failed (HTTP $status)',
      );
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw WatchFailure(
        WatchFailure.invalidResult,
        'The $name module of ${entry.displayName} is not UTF-8 text',
      );
    }
  }

  /// Deletes the provider's modules, key-value data (its settings live
  /// there) and in-memory state (Requirement 17.7).
  Future<void> uninstall(InstalledProvider p) async {
    await _mutate((state) {
      state['installed'] = [
        for (final item in jsonList(state['installed']) ?? const [])
          if (InstalledProvider.tryFromJson(item) case final i?)
            if (i.author != p.author || i.value != p.value) item,
      ];
    });
    await _store.deleteModules(p.author, p.value);
    await _kv.clear(p.author, p.value);
    await siteOverrides.clear(p.author, p.value);
    if (_runtime case final ProviderStateOwner owner) {
      owner.clearProviderState(p.author, p.value);
    }
    _forgetCode(p.author, p.value);
  }

  void _forgetCode(String author, String value) {
    final prefix = '$author|$value|';
    _modules.removeWhere((key, _) => key.startsWith(prefix));
    _catalogs.removeWhere((key, _) => key.startsWith(prefix));
  }

  /// Module code, read from disk once per version and kept in an LRU of
  /// [moduleCacheSize] modules (design.md 17).
  Future<String?> _code(InstalledProvider p, String module) async {
    final key = '${p.author}|${p.value}|${p.version}|$module';
    final cached = _modules.remove(key);
    if (cached != null) {
      _modules[key] = cached;
      return cached;
    }
    final code = await _store.readModule(p.author, p.value, p.version, module);
    if (code != null) {
      _modules[key] = code;
      while (_modules.length > moduleCacheSize) {
        _modules.remove(_modules.keys.first);
      }
    }
    return code;
  }

  Future<String> _requiredCode(InstalledProvider p, String module) async {
    final code = await _code(p, module);
    if (code == null) {
      throw WatchFailure(
        WatchFailure.notFound,
        'No $module module found for provider ${p.value}',
      );
    }
    return code;
  }

  // ---------------------------------------------------------------------
  // Provider calls

  void _record(
    String author,
    String value,
    String operation,
    Stopwatch watch, {
    int? count,
    List<ValidationIssue> issues = const [],
    WatchFailure? failure,
  }) {
    _log.add(
      ProviderLogEntry(
        time: _clock(),
        author: author,
        value: value,
        operation: operation,
        duration: watch.elapsed,
        count: count,
        issues: [for (final issue in issues.take(20)) '$issue'],
        errorCode: failure?.code,
        message: failure?.message,
      ),
    );
    while (_log.length > logLimit) {
      _log.removeFirst();
    }
  }

  /// Runs [body] for [p] and records it in [log]. Errors that are not
  /// [WatchFailure]s become `provider_error`.
  Future<T> _call<T>(
    InstalledProvider p,
    String operation,
    WatchCancel? cancel,
    Future<Validated<T>> Function() body, {
    int Function(T value)? count,
  }) async {
    final watch = Stopwatch()..start();
    try {
      cancel?.throwIfCancelled();
      final result = await body();
      _record(
        p.author,
        p.value,
        operation,
        watch,
        count: count?.call(result.value),
        issues: result.issues,
      );
      return result.value;
    } on WatchFailure catch (failure) {
      _record(p.author, p.value, operation, watch, failure: failure);
      rethrow;
    } catch (error) {
      final failure = WatchFailure(
        WatchFailure.providerError,
        'Provider ${p.value} $operation failed',
      );
      _record(p.author, p.value, operation, watch, failure: failure);
      throw failure;
    }
  }

  Future<dynamic> _invoke(
    InstalledProvider p,
    String moduleCode, {
    String? exportName,
    Map<String, dynamic> args = const {},
    WatchCancel? cancel,
  }) => _runtime.invoke(
    author: p.author,
    value: p.value,
    moduleCode: moduleCode,
    exportName: exportName,
    args: {...args, 'commonHeaders': commonHeaders},
    cancel: cancel,
  );

  /// The resolved exports of the catalog module, shared by [catalog] and
  /// [genres] for [catalogCacheTtl]; null when there is no catalog module.
  Future<Map<String, dynamic>?> _catalogExports(InstalledProvider p) async {
    final key = '${p.author}|${p.value}|${p.version}';
    final cached = _catalogs[key];
    if (cached != null && _clock().difference(cached.at) < catalogCacheTtl) {
      return cached.exports;
    }
    final code = await _code(p, 'catalog');
    if (code == null) return null;
    final exports = _invoke(p, code).then((result) {
      final map = jsonMap(result);
      if (map == null) {
        throw WatchFailure(
          WatchFailure.invalidResult,
          'Provider ${p.value} catalog module returned ${jsTypeOf(result)}, expected an object',
        );
      }
      return map;
    });
    _catalogs[key] = _Cached(_clock(), exports);
    exports.catchError((Object _) {
      if (identical(_catalogs[key]?.exports, exports)) {
        _catalogs.remove(key);
      }
      return const <String, dynamic>{};
    });
    return exports;
  }

  Future<List<Catalog>> _catalogList(InstalledProvider p, String name) =>
      _call(p, name, null, () async {
        final exports = await _catalogExports(p);
        if (exports == null) {
          return const Validated(<Catalog>[], []);
        }
        final list = requireArray(exports[name] ?? const [], p.value, name);
        return validateCatalog(list);
      }, count: (v) => v.length);

  /// The home rows: `exports.catalog` of the catalog module.
  Future<List<Catalog>> catalog(InstalledProvider p) => _catalogList(p, 'catalog');

  /// `exports.genres` of the catalog module.
  Future<List<Catalog>> genres(InstalledProvider p) => _catalogList(p, 'genres');

  /// `posts.getPosts({filter, page, providerValue})`.
  Future<List<Post>> posts(
    InstalledProvider p,
    String filter,
    int page, {
    WatchCancel? cancel,
  }) => _call(p, 'getPosts', cancel, () async {
    final code = await _requiredCode(p, 'posts');
    final result = await _invoke(
      p,
      code,
      exportName: 'getPosts',
      args: {'filter': filter, 'page': page, 'providerValue': p.value},
      cancel: cancel,
    );
    return validatePosts(
      requireArray(result, p.value, 'getPosts'),
      providerValue: p.value,
    );
  }, count: (v) => v.length);

  /// `posts.getSearchPosts({searchQuery, page, providerValue})`.
  Future<List<Post>> search(
    InstalledProvider p,
    String query,
    int page, {
    WatchCancel? cancel,
  }) => _call(p, 'getSearchPosts', cancel, () async {
    final code = await _requiredCode(p, 'posts');
    final result = await _invoke(
      p,
      code,
      exportName: 'getSearchPosts',
      args: {'searchQuery': query, 'page': page, 'providerValue': p.value},
      cancel: cancel,
    );
    return validatePosts(
      requireArray(result, p.value, 'getSearchPosts'),
      providerValue: p.value,
    );
  }, count: (v) => v.length);

  /// `meta.getMeta({link, provider})`. Fails when the result has no title,
  /// type or linkList.
  Future<Info> meta(InstalledProvider p, String link, {WatchCancel? cancel}) =>
      _call(p, 'getMeta', cancel, () async {
        final code = await _requiredCode(p, 'meta');
        final result = await _invoke(
          p,
          code,
          exportName: 'getMeta',
          args: {'link': link, 'provider': p.value},
          cancel: cancel,
        );
        return validateInfo(result, providerValue: p.value);
      }, count: (v) => v.linkList.length);

  /// `episodes.getEpisodes({url})`. Fails with `not_found` when the
  /// provider has no episodes module.
  Future<List<EpisodeLink>> episodes(
    InstalledProvider p,
    String url, {
    WatchCancel? cancel,
  }) => _call(p, 'getEpisodes', cancel, () async {
    final code = await _requiredCode(p, 'episodes');
    final result = await _invoke(
      p,
      code,
      exportName: 'getEpisodes',
      args: {'url': url},
      cancel: cancel,
    );
    return validateEpisodes(requireArray(result, p.value, 'getEpisodes'));
  }, count: (v) => v.length);

  /// `stream.getStream({link, type, isDownload: false})`. Invalid streams
  /// and streams with invalid DRM are dropped; http(s) streams without a
  /// `Cookie` header get the author's jar cookies (Requirement 20.6).
  Future<List<VideoStream>> streams(
    InstalledProvider p,
    String link,
    String type, {
    WatchCancel? cancel,
  }) => _call(p, 'getStream', cancel, () async {
    final code = await _requiredCode(p, 'stream');
    final result = await _invoke(
      p,
      code,
      exportName: 'getStream',
      args: {'link': link, 'type': type, 'isDownload': false},
      cancel: cancel,
    );
    final validated = validateStreams(requireArray(result, p.value, 'getStream'));
    final withCookies = <VideoStream>[];
    for (final stream in validated.value) {
      withCookies.add(await _withJarCookies(p.author, stream));
    }
    return Validated(withCookies, validated.issues);
  }, count: (v) => v.length);

  Future<VideoStream> _withJarCookies(String author, VideoStream stream) async {
    final uri = Uri.tryParse(stream.link);
    final scheme = uri?.scheme.toLowerCase();
    if (uri == null || (scheme != 'http' && scheme != 'https') || uri.host.isEmpty) {
      return stream;
    }
    if (stream.headers.keys.any((k) => k.toLowerCase() == 'cookie')) {
      return stream;
    }
    final cookie = await _cookies.cookieHeader(author, uri);
    if (cookie.isEmpty) {
      return stream;
    }
    return stream.copyWith(headers: {...stream.headers, 'Cookie': cookie});
  }
}
