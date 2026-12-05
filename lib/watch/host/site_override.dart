/// Site address overrides: when a provider's site moves (the old address answers 404 or no
/// longer resolves), the user can give the new address and the host sends that provider's
/// requests for the old host to the new one. Octo's own addition; vega-app@9ccc0c8 relies on
/// the source updating `urls.json` instead.
///
/// - One override per installed provider (`author` and `value`), never shared between
///   providers, stored in `sites.json` of the [WatchStore].
/// - Both addresses pass [validateProviderUrl], so an override can never point a provider at
///   a private network address.
/// - Only the scheme, host and port change; path, query and fragment are kept. `www.` on
///   either side is ignored when matching.
/// - [suggestSiteFromHtml] and [findSiteSuggestion] look at the old site's home page for a
///   link to a new domain carrying the same brand (world4ufree.vu linking to
///   new3.world4ufree.watch). A suggestion is only ever shown, never applied by itself.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../json_util.dart';
import '../store/watch_store.dart';
import '../watch_errors.dart';
import 'common_headers.dart';
import 'url_guard.dart';

/// [host] in lower case without a trailing dot or a leading `www.`.
String bareHost(String host) {
  var h = host.trim().toLowerCase();
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  if (h.startsWith('www.')) h = h.substring(4);
  return h;
}

int _defaultPort(String scheme) => scheme == 'http' ? 80 : 443;

/// Reads a site address as people type it ("world4ufree.vu", "https://new3.world4ufree.watch/
/// page/1/") and returns its origin: scheme, host and port, no path. Throws [WatchFailure]
/// with [WatchFailure.blockedUrl] when it is not a public http(s) address.
Uri parseSiteAddress(String input) {
  var text = input.trim();
  if (text.isEmpty) {
    throw const WatchFailure(WatchFailure.blockedUrl, 'Enter a site address');
  }
  if (!text.contains('://')) text = 'https://$text';
  final url = validateProviderUrl(text);
  final scheme = url.scheme.toLowerCase();
  return Uri(
    scheme: scheme,
    host: url.host.toLowerCase(),
    port: url.hasPort && url.port != _defaultPort(scheme) ? url.port : null,
  );
}

/// The origin of [url] as text, without a trailing slash.
String originText(Uri url) => Uri(scheme: url.scheme, host: url.host, port: url.hasPort ? url.port : null).toString();

/// One provider's override: requests to [fromHost] go to [to] instead.
@immutable
class SiteOverride {
  const SiteOverride({required this.fromHost, required this.to, this.at});

  /// The old host, see [bareHost].
  final String fromHost;

  /// The new origin (scheme, host and optional port).
  final Uri to;
  final DateTime? at;

  /// True when [host] is the old site.
  bool matches(String host) => bareHost(host) == fromHost;

  /// [url] moved to the new site: same path, query and fragment.
  Uri apply(Uri url) => url.replace(
        scheme: to.scheme,
        host: to.host,
        port: to.hasPort ? to.port : _defaultPort(to.scheme),
      );

  Map<String, dynamic> toJson() => {
        'from': fromHost,
        'to': originText(to),
        if (at != null) 'at': at!.millisecondsSinceEpoch,
      };

  static SiteOverride? tryFromJson(Object? json) {
    final map = jsonMap(json);
    final from = jsonNonEmptyString(map?['from']);
    final to = jsonNonEmptyString(map?['to']);
    if (from == null || to == null) return null;
    try {
      final at = jsonInt(map?['at']);
      return SiteOverride(
        fromHost: bareHost(parseSiteAddress(from).host),
        to: parseSiteAddress(to),
        at: at == null ? null : DateTime.fromMillisecondsSinceEpoch(at),
      );
    } on WatchFailure {
      return null;
    }
  }

  @override
  bool operator ==(Object other) => other is SiteOverride && other.fromHost == fromHost && other.to == to;

  @override
  int get hashCode => Object.hash(fromHost, to);

  @override
  String toString() => '$fromHost -> ${originText(to)}';
}

/// Something the overrides did, for the provider log.
@immutable
class SiteEvent {
  const SiteEvent({required this.time, required this.author, required this.value, required this.message});

  final DateTime time;
  final String author;
  final String value;
  final String message;
}

/// The overrides of every provider, loaded once from the store. Listeners hear about every
/// change, so pages showing an address can update.
class SiteOverrides extends ChangeNotifier {
  SiteOverrides(this._store, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  /// The overrides shared by everything that uses [store] (the host's fetch and the
  /// repository).
  static SiteOverrides forStore(WatchStore store) => _shared[store] ??= SiteOverrides(store);
  static final _shared = Expando<SiteOverrides>('SiteOverrides');

  static const maxEvents = 100;

  final WatchStore _store;
  final DateTime Function() _clock;
  Map<String, SiteOverride>? _data;
  Future<Map<String, SiteOverride>>? _loading;
  Future<void> _lastWrite = Future<void>.value();
  final _events = Queue<SiteEvent>();
  final _announced = <String>{};

  static String keyOf(String author, String value) => '${Uri.encodeComponent(author)}/${Uri.encodeComponent(value)}';

  /// The newest [maxEvents] events, oldest first.
  List<SiteEvent> get events => List.unmodifiable(_events);

  Future<Map<String, SiteOverride>> _load() {
    final data = _data;
    if (data != null) return Future.value(data);
    return _loading ??= _store.readSites().then((json) {
      final map = <String, SiteOverride>{};
      for (final e in json.entries) {
        final o = SiteOverride.tryFromJson(e.value);
        if (o != null) map[e.key] = o;
      }
      return _data = map;
    }, onError: (Object _) => _data = <String, SiteOverride>{});
  }

  /// Loads the overrides, so [cached] answers.
  Future<void> load() => _load();

  /// The override of a provider, once [load] finished; null before that or when none is set.
  SiteOverride? cached(String author, String value) => _data?[keyOf(author, value)];

  Future<SiteOverride?> forProvider(String author, String value) async => (await _load())[keyOf(author, value)];

  /// Sends the provider's requests for [from] to [to] from now on. Both are site addresses as
  /// [parseSiteAddress] reads them.
  Future<SiteOverride> set(String author, String value, {required String from, required String to}) async {
    final old = parseSiteAddress(from);
    final next = parseSiteAddress(to);
    if (bareHost(old.host) == bareHost(next.host) && old.scheme == next.scheme && old.port == next.port) {
      throw const WatchFailure(WatchFailure.blockedUrl, 'The new address is the same as the old one');
    }
    final data = await _load();
    final override = SiteOverride(fromHost: bareHost(old.host), to: next, at: _clock());
    data[keyOf(author, value)] = override;
    _announced.removeWhere((k) => k.startsWith('${keyOf(author, value)}|'));
    _event(author, value, 'Site address set: ${override.fromHost} now goes to ${originText(next)}');
    await _save(data);
    notifyListeners();
    return override;
  }

  /// Removes the provider's override; its requests go to the addresses it asks for again.
  Future<void> clear(String author, String value) async {
    final data = await _load();
    final removed = data.remove(keyOf(author, value));
    if (removed == null) return;
    _event(author, value, 'Site address cleared: ${removed.fromHost} is used again');
    await _save(data);
    notifyListeners();
  }

  Future<void> _save(Map<String, SiteOverride> data) {
    final snapshot = {for (final e in data.entries) e.key: e.value.toJson()};
    return _lastWrite = _lastWrite.then((_) => _store.writeSites(snapshot)).catchError((Object _) {});
  }

  /// [url] for a request of the provider: moved to the new site when it points at the old one.
  Future<Uri> rewrite(String author, String value, Uri url) async {
    final override = (await _load())[keyOf(author, value)];
    if (override == null || !override.matches(url.host)) return url;
    final moved = override.apply(url);
    // the target was validated when it was saved; check the whole URL again anyway
    validateProviderUrl(moved.toString());
    final announce = '${keyOf(author, value)}|${bareHost(url.host)}';
    if (_announced.add(announce)) {
      _event(author, value, 'Site address in use: requests to ${override.fromHost} go to ${originText(override.to)}');
    }
    return moved;
  }

  /// The `url` argument of a provider's fetch, moved like [rewrite] when it is a valid http(s)
  /// URL; anything else is returned as it is, so the fetch rejects it with its usual message.
  Future<Object?> rewriteRaw(String author, String value, Object? rawUrl) async {
    if (rawUrl is! String) return rawUrl;
    final Uri url;
    try {
      url = validateProviderUrl(rawUrl);
    } on WatchFailure {
      return rawUrl;
    }
    final moved = await rewrite(author, value, url);
    return identical(moved, url) ? rawUrl : moved.toString();
  }

  void _event(String author, String value, String message) {
    _events.add(SiteEvent(time: _clock(), author: author, value: value, message: message));
    while (_events.length > maxEvents) {
      _events.removeFirst();
    }
  }
}

// ---------------------------------------------------------------------------
// Suggestions

/// The name a site is known by: the longest label of [host] other than its top-level domain
/// and `www` (`world4ufree` for world4ufree.vu and new3.world4ufree.watch). Null for hosts
/// without one, such as IP addresses.
String? siteBrand(String host) {
  final labels = bareHost(host).split('.');
  if (labels.length < 2 || RegExp(r'^[0-9]+$').hasMatch(labels.last)) return null;
  String? best;
  for (final label in labels.take(labels.length - 1)) {
    if (label.length < 3) continue;
    if (best == null || label.length > best.length) best = label;
  }
  return best;
}

/// True when [candidate] is another host carrying [brand] in one of its names.
bool _sharesBrand(String candidate, String brand, String oldBare) {
  final bare = bareHost(candidate);
  if (bare == oldBare || bare.isEmpty || isPrivateHostname(bare)) return false;
  final labels = bare.split('.');
  if (labels.length < 2) return false;
  for (final label in labels.take(labels.length - 1)) {
    if (label == brand || (brand.length >= 5 && label.contains(brand))) return true;
  }
  return false;
}

final _urlPattern = RegExp(r'''https?://[^\s"'<>()\\]+''', caseSensitive: false);
final _hrefPattern = RegExp(r'''href\s*=\s*["']?(https?://[^\s"'<>]+)''', caseSensitive: false);

/// The new site [html], the home page of [oldSite], points to: the origin of a link to
/// another host with the same [siteBrand], preferring links (`href`) over other mentions and
/// the most mentioned over the first. Null when there is none.
Uri? suggestSiteFromHtml(String html, Uri oldSite) {
  final brand = siteBrand(oldSite.host);
  if (brand == null) return null;
  final oldBare = bareHost(oldSite.host);
  final scores = <String, int>{};
  final order = <String>[];
  void count(String raw, int weight) {
    final Uri url;
    try {
      url = validateProviderUrl(raw.replaceAll('&amp;', '&'));
    } on WatchFailure {
      return;
    }
    if (!_sharesBrand(url.host, brand, oldBare)) return;
    final origin = originText(parseSiteAddress(url.toString()));
    if (!scores.containsKey(origin)) order.add(origin);
    scores[origin] = (scores[origin] ?? 0) + weight;
  }

  for (final m in _hrefPattern.allMatches(html)) {
    count(m.group(1)!, 3);
  }
  for (final m in _urlPattern.allMatches(html)) {
    count(m.group(0)!, 1);
  }
  if (order.isEmpty) return null;
  var best = order.first;
  for (final origin in order) {
    if (scores[origin]! > scores[best]!) best = origin;
  }
  return Uri.parse(best);
}

/// Opens [oldSite]'s home page and suggests where the site went: a redirect to another host
/// with the same brand, or a link found by [suggestSiteFromHtml]. Every redirect is checked
/// with [validateProviderUrl]. Null when nothing points anywhere new or the page can't load.
Future<Uri?> findSiteSuggestion(
  Dio dio,
  Uri oldSite, {
  Duration timeout = const Duration(seconds: 15),
  int maxBytes = 2 * 1024 * 1024,
}) async {
  final brand = siteBrand(oldSite.host);
  if (brand == null) return null;
  final oldBare = bareHost(oldSite.host);
  final Uri start;
  try {
    start = validateProviderUrl(originText(parseSiteAddress(oldSite.toString())));
  } on WatchFailure {
    // a private or malformed address is never opened
    return null;
  }
  var url = start;
  final cancel = CancelToken();
  final timer = Timer(timeout, () => cancel.cancel('timeout'));
  try {
    for (var hop = 0; hop < 6; hop++) {
      final response = await dio.getUri<List<int>>(
        url,
        cancelToken: cancel,
        options: Options(
          headers: {'User-Agent': commonHeaders['User-Agent']},
          followRedirects: false,
          maxRedirects: 0,
          validateStatus: (_) => true,
          responseType: ResponseType.bytes,
          receiveDataWhenStatusError: true,
        ),
        onReceiveProgress: (received, total) {
          if (received > maxBytes) cancel.cancel('too large');
        },
      );
      final status = response.statusCode ?? 0;
      final location = response.headers.map['location']?.first.trim();
      if (status >= 300 && status < 400 && location != null && location.isNotEmpty) {
        final next = validateProviderUrl(url.resolve(location).toString());
        if (_sharesBrand(next.host, brand, oldBare)) return parseSiteAddress(next.toString());
        url = next;
        continue;
      }
      if (status < 200 || status >= 300) return null;
      if (bareHost(url.host) != oldBare && _sharesBrand(url.host, brand, oldBare)) {
        return parseSiteAddress(url.toString());
      }
      final bytes = response.data ?? const <int>[];
      if (bytes.length > maxBytes) return null;
      return suggestSiteFromHtml(utf8.decode(bytes, allowMalformed: true), oldSite);
    }
    return null;
  } on DioException {
    return null;
  } on WatchFailure {
    return null;
  } finally {
    timer.cancel();
  }
}
