/// Provider cookie jars (design.md section 16.2, Requirement 19.6).
///
/// One jar per source author. Matching is by domain only, as in vega-app
/// (paths are stored but not used to filter), except that `Secure` cookies
/// are only sent over https. At most [ProviderCookieJar.maxCookiesPerAuthor]
/// cookies per author, oldest evicted first. Session cookies expire
/// [ProviderCookieJar.sessionLifetime] after they were set; `Max-Age` and
/// `Expires` are honoured. Jars are persisted through [WatchStore] as
/// `{author: [cookie, ...]}`.
library;

import 'dart:io' show HttpDate, HttpException;

import '../json_util.dart';
import '../store/watch_store.dart';

/// One stored cookie.
class StoredCookie {
  const StoredCookie({
    required this.name,
    required this.value,
    required this.domain,
    required this.hostOnly,
    required this.path,
    required this.secure,
    required this.httpOnly,
    required this.createdAt,
    required this.expiresAt,
  });

  static StoredCookie? tryFromJson(Object? json) {
    final map = jsonMap(json);
    final name = jsonNonEmptyString(map?['name']);
    final value = jsonString(map?['value']);
    final domain = jsonNonEmptyString(map?['domain']);
    final createdAt = jsonInt(map?['createdAt']);
    final expiresAt = jsonInt(map?['expiresAt']);
    if (map == null ||
        name == null ||
        value == null ||
        domain == null ||
        createdAt == null ||
        expiresAt == null) {
      return null;
    }
    return StoredCookie(
      name: name,
      value: value,
      domain: domain,
      hostOnly: jsonBool(map['hostOnly'], fallback: true),
      path: jsonNonEmptyString(map['path']) ?? '/',
      secure: jsonBool(map['secure']),
      httpOnly: jsonBool(map['httpOnly']),
      createdAt: createdAt,
      expiresAt: expiresAt,
    );
  }

  final String name;
  final String value;

  /// Lowercase, without a leading dot.
  final String domain;

  /// True when the cookie had no `Domain` attribute: it then matches only
  /// [domain] itself, not its subdomains.
  final bool hostOnly;
  final String path;
  final bool secure;
  final bool httpOnly;

  /// Milliseconds since the epoch.
  final int createdAt;
  final int expiresAt;

  bool matches(Uri url) {
    final host = url.host.toLowerCase();
    if (secure && url.scheme.toLowerCase() != 'https') {
      return false;
    }
    if (hostOnly) {
      return host == domain;
    }
    return host == domain || host.endsWith('.$domain');
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'value': value,
    'domain': domain,
    'hostOnly': hostOnly,
    'path': path,
    'secure': secure,
    'httpOnly': httpOnly,
    'createdAt': createdAt,
    'expiresAt': expiresAt,
  };
}

final _tokenPattern = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

/// Splits a `Set-Cookie` header value that a client folded into one string
/// with commas (Cronet does this) back into separate cookies. Commas inside
/// `Expires=Wed, 21 Oct 2015 ...` are kept.
List<String> splitSetCookieHeader(String header) => [
  for (final part in header.split(RegExp(r',\s*(?=[^;,=\s]+=)')))
    if (part.trim().isNotEmpty) part.trim(),
];

/// Merges a provider's own `Cookie` header with cookies from the jar; the
/// provider wins for names that appear in both.
String mergeCookieHeaders(String? provided, String jar) {
  final own = provided?.trim() ?? '';
  if (own.isEmpty) {
    return jar;
  }
  if (jar.isEmpty) {
    return own;
  }
  final names = {
    for (final part in own.split(';'))
      if (part.trim().isNotEmpty) part.split('=').first.trim(),
  };
  final missing = [
    for (final part in jar.split(';'))
      if (part.trim().isNotEmpty && !names.contains(part.split('=').first.trim()))
        part.trim(),
  ];
  return missing.isEmpty ? own : '$own; ${missing.join('; ')}';
}

DateTime? _parseCookieDate(String text) {
  final value = text.trim();
  try {
    return HttpDate.parse(value);
  } on HttpException {
    // fall through to the lenient parser
  } on FormatException {
    // fall through to the lenient parser
  }
  // RFC 6265 section 5.1.1, simplified: find a time, day, month and year
  // anywhere in the string ("Wed, 21-Oct-2015 07:28:00 GMT" and similar).
  const months = [
    'jan', 'feb', 'mar', 'apr', 'may', 'jun',
    'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
  ];
  int? hour, minute, second, day, month, year;
  for (final token in value.split(RegExp(r'[\s,\-/]+'))) {
    if (token.isEmpty) continue;
    final time = RegExp(r'^(\d{1,2}):(\d{1,2}):(\d{1,2})').firstMatch(token);
    if (hour == null && time != null) {
      hour = int.parse(time.group(1)!);
      minute = int.parse(time.group(2)!);
      second = int.parse(time.group(3)!);
      continue;
    }
    final lower = token.toLowerCase();
    if (month == null && lower.length >= 3) {
      final index = months.indexOf(lower.substring(0, 3));
      if (index >= 0) {
        month = index + 1;
        continue;
      }
    }
    final number = int.tryParse(token);
    if (number == null) continue;
    if (day == null && token.length <= 2 && number >= 1 && number <= 31) {
      day = number;
    } else if (year == null && (token.length == 2 || token.length == 4)) {
      year = token.length == 2 ? (number < 70 ? 2000 + number : 1900 + number) : number;
    }
  }
  if (hour == null || day == null || month == null || year == null) {
    return null;
  }
  if (hour > 23 || minute! > 59 || second! > 59 || year < 1601) {
    return null;
  }
  return DateTime.utc(year, month, day, hour, minute, second);
}

/// Cookie jars for all authors, backed by one [WatchStore].
class ProviderCookieJar {
  ProviderCookieJar(this._store, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// The jar shared by everything that uses [store], so the host RPC
  /// services and the repository see the same cookies.
  static ProviderCookieJar forStore(WatchStore store) =>
      _shared[store] ??= ProviderCookieJar(store);
  static final _shared = Expando<ProviderCookieJar>('ProviderCookieJar');

  static const maxCookiesPerAuthor = 500;
  static const sessionLifetime = Duration(hours: 12);
  static const _maxNameLength = 256;
  static const _maxValueLength = 4096;

  final WatchStore _store;
  final DateTime Function() _clock;

  Map<String, List<StoredCookie>>? _jars;
  Future<Map<String, List<StoredCookie>>>? _loading;
  Future<void>? _pendingSave;
  Future<void> _lastWrite = Future<void>.value();

  int get _now => _clock().millisecondsSinceEpoch;

  Future<Map<String, List<StoredCookie>>> _load() async {
    if (_jars != null) {
      return _jars!;
    }
    return _loading ??= () async {
      final raw = await _store.readCookies();
      final jars = <String, List<StoredCookie>>{};
      for (final entry in raw.entries) {
        final cookies = [
          for (final item in jsonList(entry.value) ?? const [])
            ?StoredCookie.tryFromJson(item),
        ];
        if (cookies.isNotEmpty) {
          jars[entry.key] = cookies;
        }
      }
      return _jars = jars;
    }();
  }

  /// Writes the jars once per event-loop turn, however many cookies changed.
  /// Writes run one after another, each with a snapshot of the jars.
  void _scheduleSave() {
    if (_pendingSave != null) {
      return;
    }
    _pendingSave = Future<void>(() {
      _pendingSave = null;
      final jars = _jars;
      if (jars == null) {
        return _lastWrite;
      }
      final snapshot = <String, dynamic>{
        for (final entry in jars.entries)
          if (entry.value.isNotEmpty)
            entry.key: [for (final c in entry.value) c.toJson()],
      };
      return _lastWrite = _lastWrite
          .then((_) => _store.writeCookies(snapshot))
          .catchError((Object _) {});
    });
  }

  /// Completes when pending writes have reached the store.
  Future<void> flush() async {
    while (_pendingSave != null) {
      await _pendingSave;
    }
    await _lastWrite;
  }

  List<StoredCookie> _live(Map<String, List<StoredCookie>> jars, String author) {
    final list = jars[author];
    if (list == null) {
      return const [];
    }
    final now = _now;
    final before = list.length;
    list.removeWhere((c) => c.expiresAt <= now);
    if (list.length != before) {
      _scheduleSave();
    }
    return list;
  }

  /// Parses one `Set-Cookie` value received from [url] and stores it.
  /// Malformed cookies and cookies for another site are ignored.
  Future<void> setCookie(String author, Uri url, String header) async {
    final jars = await _load();
    if (_apply(jars, author, url, header)) {
      _scheduleSave();
    }
  }

  /// Stores every `Set-Cookie` value of one response.
  Future<void> setCookies(String author, Uri url, Iterable<String> headers) async {
    final jars = await _load();
    var changed = false;
    for (final header in headers) {
      changed = _apply(jars, author, url, header) || changed;
    }
    if (changed) {
      _scheduleSave();
    }
  }

  bool _apply(
    Map<String, List<StoredCookie>> jars,
    String author,
    Uri url,
    String header,
  ) {
    if (header.contains('\r') || header.contains('\n')) {
      return false;
    }
    final parts = header.split(';');
    final pair = parts.first;
    final eq = pair.indexOf('=');
    if (eq <= 0) {
      return false;
    }
    final name = pair.substring(0, eq).trim();
    var value = pair.substring(eq + 1).trim();
    if (name.isEmpty ||
        name.length > _maxNameLength ||
        value.length > _maxValueLength ||
        !_tokenPattern.hasMatch(name)) {
      return false;
    }
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1);
    }
    if (value.contains(';') || value.codeUnits.any((c) => c < 0x20 || c == 0x7f)) {
      return false;
    }

    final host = url.host.toLowerCase();
    if (host.isEmpty) {
      return false;
    }
    final now = _now;
    var domain = host;
    var hostOnly = true;
    var path = '/';
    var secure = false;
    var httpOnly = false;
    int? maxAgeExpiry;
    int? expiresExpiry;

    for (final attribute in parts.skip(1)) {
      final aeq = attribute.indexOf('=');
      final key = (aeq < 0 ? attribute : attribute.substring(0, aeq))
          .trim()
          .toLowerCase();
      final attrValue = aeq < 0 ? '' : attribute.substring(aeq + 1).trim();
      switch (key) {
        case 'domain':
          var d = attrValue.toLowerCase();
          while (d.startsWith('.')) {
            d = d.substring(1);
          }
          if (d.isEmpty) {
            break;
          }
          // The domain must cover the host that set it, and must not be a
          // single label such as "com" (there is no public suffix list here).
          if (host != d && !host.endsWith('.$d')) {
            return false;
          }
          if (!d.contains('.') && d != host) {
            return false;
          }
          domain = d;
          hostOnly = false;
        case 'path':
          if (attrValue.startsWith('/')) {
            path = attrValue;
          }
        case 'secure':
          secure = true;
        case 'httponly':
          httpOnly = true;
        case 'max-age':
          final seconds = int.tryParse(attrValue);
          if (seconds != null) {
            maxAgeExpiry = seconds <= 0
                ? 0
                : now + (seconds > 400 * 86400 ? 400 * 86400 : seconds) * 1000;
          }
        case 'expires':
          final date = _parseCookieDate(attrValue);
          if (date != null) {
            expiresExpiry = date.millisecondsSinceEpoch;
          }
      }
    }

    final expiresAt =
        maxAgeExpiry ?? expiresExpiry ?? now + sessionLifetime.inMilliseconds;
    final list = jars.putIfAbsent(author, () => <StoredCookie>[]);
    final existing = list.indexWhere(
      (c) => c.name == name && c.domain == domain && c.path == path,
    );
    final createdAt = existing >= 0 ? list[existing].createdAt : now;
    if (existing >= 0) {
      list.removeAt(existing);
    }
    if (expiresAt <= now) {
      // Max-Age <= 0 or an Expires in the past deletes the cookie.
      return existing >= 0;
    }
    list.add(
      StoredCookie(
        name: name,
        value: value,
        domain: domain,
        hostOnly: hostOnly,
        path: path,
        secure: secure,
        httpOnly: httpOnly,
        // A replaced cookie keeps its creation time (RFC 6265 5.3 step 11.3),
        // but session lifetime counts from now.
        createdAt: createdAt,
        expiresAt: expiresAt,
      ),
    );
    if (list.length > maxCookiesPerAuthor) {
      // Evict the oldest. The list is in insertion order, which is the order
      // cookies were last written.
      list.removeRange(0, list.length - maxCookiesPerAuthor);
    }
    return true;
  }

  /// The cookies of [author] that match [url], longest path first, then
  /// oldest first (RFC 6265 section 5.4).
  Future<List<StoredCookie>> cookiesFor(String author, Uri url) async {
    final jars = await _load();
    final live = _live(jars, author);
    final matching = [
      for (var i = 0; i < live.length; i++)
        if (live[i].matches(url)) (i, live[i]),
    ];
    matching.sort((a, b) {
      final byPath = b.$2.path.length.compareTo(a.$2.path.length);
      if (byPath != 0) return byPath;
      final byAge = a.$2.createdAt.compareTo(b.$2.createdAt);
      // Stable: fall back to the order the cookies were stored in.
      return byAge != 0 ? byAge : a.$1.compareTo(b.$1);
    });
    return [for (final (_, cookie) in matching) cookie];
  }

  /// The `Cookie` header value for [url], or an empty string.
  Future<String> cookieHeader(String author, Uri url) async => [
    for (final c in await cookiesFor(author, url)) '${c.name}=${c.value}',
  ].join('; ');

  /// `getCookies(url)`: a name-to-value map. When names repeat, the first
  /// cookie in [cookiesFor] order wins, as in the request header.
  Future<Map<String, String>> cookieMap(String author, Uri url) async {
    final map = <String, String>{};
    for (final c in await cookiesFor(author, url)) {
      map.putIfAbsent(c.name, () => c.value);
    }
    return map;
  }

  /// Number of live cookies stored for [author].
  Future<int> count(String author) async => _live(await _load(), author).length;

  /// Removes a cookie [name] that matches [url].
  Future<void> delete(String author, Uri url, String name) async {
    final jars = await _load();
    final list = jars[author];
    if (list == null) return;
    final before = list.length;
    list.removeWhere((c) => c.name == name && c.matches(url));
    if (list.length != before) {
      _scheduleSave();
    }
  }

  /// Removes every cookie of [author].
  Future<void> clearAuthor(String author) async {
    final jars = await _load();
    if (jars.remove(author) != null) {
      _scheduleSave();
    }
  }
}
