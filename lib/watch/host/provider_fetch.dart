/// The host side of `fetch` and axios inside the sandbox (design.md 16.1,
/// Requirement 19.1 to 19.5).
///
/// Behaviour follows vega-app@9ccc0c8 `src/lib/sandbox/providerFetch.ts`,
/// with redirects walked here instead of inside the HTTP client so that every
/// hop is re-validated against the URL guard:
///
/// - the URL must pass [validateProviderUrl]; every redirect target too
/// - headers start from [commonHeaders]; provider headers override them
///   (case-insensitive); `Set-Cookie`/`Set-Cookie2` request headers are
///   dropped; CR or LF in a header name or value rejects the request
/// - the author's cookie jar is merged with the provider's own `Cookie`
///   header (provider wins per name); every hop's `Set-Cookie` is stored
/// - at most [ProviderFetch.maxRedirects] redirects; 303, and 301/302 for
///   methods other than GET and HEAD, continue as GET without a body;
///   `Authorization` (and the provider's own `Cookie`) are dropped when a hop
///   changes host
/// - 30 s for the whole exchange, bodies over 32 MiB abort the request
/// - the response is `{status, statusText, url, headers: [[k, v], ...],
///   bodyBase64}`, where every `set-cookie` is also copied as `x-set-cookie`
///   because the worker's `Response` hides `set-cookie`
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show InternetAddress, Platform;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:native_dio_adapter/native_dio_adapter.dart';

import '../json_util.dart';
import '../watch_errors.dart';
import 'common_headers.dart';
import 'cookie_jar.dart';
import 'rate_limiter.dart';
import 'url_guard.dart';

/// The Dio used by the Watch data layer: Cronet ([NativeAdapter]) on
/// Android, falling back to `dart:io` when no Cronet provider is enabled,
/// and the default `dart:io` adapter everywhere else (tests, desktop).
Dio createWatchDio() {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );
  // Provider requests always carry an explicit content type when they have
  // a body; Dio's guess would only log warnings for byte bodies.
  dio.interceptors.removeImplyContentTypeInterceptor();
  if (Platform.isAndroid) {
    dio.httpClientAdapter = NativeAdapter(
      createFallbackAdapter: (_, _) => IOHttpClientAdapter(),
    );
  }
  return dio;
}

/// Ordered request headers with case-insensitive replacement.
class _Headers {
  final _entries = <MapEntry<String, String>>[];

  void set(String name, String value) {
    remove(name);
    _entries.add(MapEntry(name, value));
  }

  String? get(String name) {
    final lower = name.toLowerCase();
    for (final e in _entries) {
      if (e.key.toLowerCase() == lower) return e.value;
    }
    return null;
  }

  bool has(String name) => get(name) != null;

  void remove(String name) {
    final lower = name.toLowerCase();
    _entries.removeWhere((e) => e.key.toLowerCase() == lower);
  }

  Map<String, dynamic> toMap() => {for (final e in _entries) e.key: e.value};
}

final _tokenPattern = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

/// Response-only, or managed by the HTTP client; never taken from providers.
const _droppedRequestHeaders = {
  'set-cookie',
  'set-cookie2',
  'content-length',
  'host',
  'connection',
  'keep-alive',
  'transfer-encoding',
  'upgrade',
  'te',
  'trailer',
};

const _redirectStatuses = {301, 302, 303, 307, 308};

final _hostNotFound = RegExp(
  r'Failed host lookup|ERR_NAME_NOT_RESOLVED|No address associated with hostname|'
  r'Name or service not known|nodename nor servname|UnknownHostException',
  caseSensitive: false,
);

/// True when [e] failed because the host name does not resolve (a DNS failure): `dart:io`,
/// Cronet and OkHttp each word it differently.
bool isHostNotFound(DioException e) => _hostNotFound.hasMatch('${e.error ?? ''} ${e.message ?? ''}');

/// The addresses the system resolver gives for [host], for [ProviderFetch.resolveHost].
Future<List<String>> systemResolveHost(String host) async =>
    [for (final a in await InternetAddress.lookup(host)) a.address];

class ProviderFetch {
  ProviderFetch({
    required this._dio,
    required this._cookies,
    DomainRateLimiter? limiter,
    this.timeout = const Duration(seconds: 30),
    this.maxBytes = 32 * 1024 * 1024,
    this.resolveHost,
  }) : _limiter = limiter ?? DomainRateLimiter();

  /// Resolves a host name to its addresses ([systemResolveHost] in the app). When set, every
  /// hop is refused if the name points at a loopback, private or link-local address: the URL
  /// guard alone only sees the name, and a public name can carry a private A record.
  final Future<List<String>> Function(String host)? resolveHost;

  /// Throws [WatchFailure.blockedUrl] when [host] resolves to a private address. A name that
  /// does not resolve is left to the request itself, which reports it as a network failure.
  Future<void> _checkResolved(String host) async {
    final resolve = resolveHost;
    if (resolve == null) return;
    final List<String> addresses;
    try {
      addresses = await resolve(host);
    } on Object {
      return;
    }
    for (final address in addresses) {
      // an IPv6 zone ("fe80::1%wlan0") is not part of the address
      final zone = address.indexOf('%');
      if (isPrivateHostname(zone < 0 ? address : address.substring(0, zone))) {
        throw const WatchFailure(WatchFailure.blockedUrl, 'Provider URL resolves to a private address');
      }
    }
  }

  static const maxRedirects = 10;

  final Dio _dio;
  final ProviderCookieJar _cookies;
  final DomainRateLimiter _limiter;
  final Duration timeout;
  final int maxBytes;

  /// Runs one provider request for [author]. [rawUrl] and [rawInit] are the
  /// `url` and `init` of the sandbox `fetch` RPC (`SerializedRequest`).
  ///
  /// Throws [WatchFailure]; its message is what the provider sees.
  Future<Map<String, dynamic>> fetch(
    String author,
    Object? rawUrl,
    Object? rawInit, {
    WatchCancel? cancel,
  }) async {
    var url = validateProviderUrl(rawUrl);
    final init = jsonMap(rawInit) ?? const <String, dynamic>{};

    var method = (jsonString(init['method']) ?? 'GET').trim().toUpperCase();
    if (method.isEmpty) method = 'GET';
    if (!_tokenPattern.hasMatch(method)) {
      throw const WatchFailure(WatchFailure.invalidResult, 'Invalid request method');
    }
    final manualRedirect = jsonString(init['redirect']) == 'manual';

    final headers = _Headers();
    commonHeaders.forEach(headers.set);
    for (final (name, value) in _headerPairs(init['headers'])) {
      if (_hasLineBreak(name) || _hasLineBreak(value)) {
        throw const WatchFailure(WatchFailure.invalidResult, 'Invalid header value');
      }
      final key = name.trim();
      if (key.isEmpty) continue;
      if (_droppedRequestHeaders.contains(key.toLowerCase())) continue;
      if (!_tokenPattern.hasMatch(key)) {
        throw const WatchFailure(WatchFailure.invalidResult, 'Invalid header name');
      }
      headers.set(key, value);
    }

    Uint8List? body = _body(init['body'], headers);
    var providerCookie = headers.get('cookie');
    headers.remove('cookie');
    final originalHost = url.host.toLowerCase();

    final cancelToken = CancelToken();
    var timedOut = false;
    var tooLarge = false;
    final deadline = Timer(timeout, () {
      timedOut = true;
      cancelToken.cancel('timeout');
    });
    final removeCancel = cancel?.onCancel(() => cancelToken.cancel('cancelled'));

    try {
      for (var redirects = 0; ; redirects++) {
        final jarCookie = await _cookies.cookieHeader(author, url);
        final cookie = mergeCookieHeaders(
          url.host.toLowerCase() == originalHost ? providerCookie : null,
          jarCookie,
        );
        final hopHeaders = headers.toMap();
        if (cookie.isNotEmpty) {
          hopHeaders['Cookie'] = cookie;
        }

        await _checkResolved(url.host);
        final release = await _limiter.acquire(url.host);
        final Response<List<int>> response;
        try {
          response = await _dio.requestUri<List<int>>(
            url,
            data: body,
            cancelToken: cancelToken,
            options: Options(
              method: method,
              headers: hopHeaders,
              followRedirects: false,
              maxRedirects: 0,
              validateStatus: (_) => true,
              receiveDataWhenStatusError: true,
              responseType: ResponseType.bytes,
            ),
            onReceiveProgress: (received, total) {
              if (received > maxBytes || total > maxBytes) {
                tooLarge = true;
                cancelToken.cancel('too large');
              }
            },
          );
        } finally {
          release();
        }

        final bytes = response.data ?? const <int>[];
        if (bytes.length > maxBytes) {
          throw const WatchFailure(
            WatchFailure.invalidResult,
            'Provider response is too large',
          );
        }

        final setCookies = <String>[
          for (final value in response.headers.map['set-cookie'] ?? const <String>[])
            ...splitSetCookieHeader(value),
        ];
        if (setCookies.isNotEmpty) {
          await _cookies.setCookies(author, url, setCookies);
        }

        final status = response.statusCode ?? 0;
        // Not Headers.value(), which throws when a server repeats the header.
        final location = response.headers.map['location']?.first;
        if (!manualRedirect &&
            _redirectStatuses.contains(status) &&
            location != null &&
            location.trim().isNotEmpty) {
          if (redirects >= maxRedirects) {
            throw const WatchFailure(
              WatchFailure.network,
              'Provider request exceeded $maxRedirects redirects',
            );
          }
          final Uri next;
          try {
            next = url.resolve(location.trim());
          } on FormatException {
            throw const WatchFailure(
              WatchFailure.blockedUrl,
              'Provider redirect is not valid',
            );
          }
          validateProviderUrl(next.toString());
          if (status == 303 ||
              ((status == 301 || status == 302) &&
                  method != 'GET' &&
                  method != 'HEAD')) {
            method = 'GET';
            body = null;
            headers.remove('content-type');
          }
          if (next.host.toLowerCase() != url.host.toLowerCase()) {
            headers.remove('authorization');
            headers.remove('proxy-authorization');
          }
          url = next.removeFragment();
          continue;
        }

        return {
          'status': status,
          'statusText': response.statusMessage ?? '',
          'url': url.toString(),
          'headers': _responseHeaders(response.headers, setCookies),
          'bodyBase64': base64Encode(bytes),
        };
      }
    } on DioException catch (e) {
      if (tooLarge) {
        throw const WatchFailure(
          WatchFailure.invalidResult,
          'Provider response is too large',
        );
      }
      if (timedOut ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        throw const WatchFailure(WatchFailure.timeout, 'Provider request timed out');
      }
      if (e.type == DioExceptionType.cancel) {
        throw const WatchFailure(WatchFailure.cancelled, 'Provider request aborted');
      }
      // No URL in the message: query strings may carry tokens.
      if (isHostNotFound(e)) {
        throw const WatchFailure(
          WatchFailure.network,
          'Provider request failed (host not found)',
        );
      }
      throw WatchFailure(
        WatchFailure.network,
        'Provider request failed (${e.type.name})',
      );
    } finally {
      deadline.cancel();
      removeCancel?.call();
    }
  }

  static bool _hasLineBreak(String s) => s.contains('\r') || s.contains('\n');

  /// `init.headers` is a list of `[name, value]` pairs; a plain object is
  /// accepted too.
  static List<(String, String)> _headerPairs(Object? raw) {
    final out = <(String, String)>[];
    if (raw is List) {
      for (final pair in raw) {
        if (pair is List && pair.length >= 2) {
          out.add(('${pair[0]}', '${pair[1]}'));
        }
      }
    } else if (jsonMap(raw) case final map?) {
      for (final entry in map.entries) {
        final v = entry.value;
        if (v is String || v is num || v is bool) {
          out.add((entry.key, '$v'));
        }
      }
    }
    return out;
  }

  /// Decodes `init.body` (`SerializedBody`) and sets a content type when
  /// the provider gave none, as `fetch` would.
  static Uint8List? _body(Object? raw, _Headers headers) {
    final body = jsonMap(raw);
    switch (jsonString(body?['kind'])) {
      case 'text':
        final value = jsonString(body!['value']) ?? '';
        if (!headers.has('content-type')) {
          headers.set('Content-Type', 'text/plain;charset=UTF-8');
        }
        return Uint8List.fromList(utf8.encode(value));
      case 'base64':
        final Uint8List bytes;
        try {
          bytes = base64Decode(jsonString(body!['value']) ?? '');
        } on FormatException {
          throw const WatchFailure(WatchFailure.invalidResult, 'Invalid request body');
        }
        if (!headers.has('content-type')) {
          headers.set(
            'Content-Type',
            jsonNonEmptyString(body['contentType']) ?? 'application/octet-stream',
          );
        }
        return bytes;
      default:
        return null;
    }
  }

  static bool _isHeaderSafe(String value) =>
      !value.codeUnits.any((c) => c == 0x0d || c == 0x0a || c == 0 || c > 0xff);

  static List<List<String>> _responseHeaders(
    Headers headers,
    List<String> setCookies,
  ) {
    final out = <List<String>>[];
    headers.forEach((name, values) {
      final key = name.toLowerCase();
      if (key == 'set-cookie' || key == 'x-set-cookie') {
        return;
      }
      final value = values.join(', ');
      if (_isHeaderSafe(key) && _isHeaderSafe(value)) {
        out.add([key, value]);
      }
    });
    for (final cookie in setCookies) {
      if (_isHeaderSafe(cookie)) {
        out.add(['set-cookie', cookie]);
        out.add(['x-set-cookie', cookie]);
      }
    }
    return out;
  }
}
