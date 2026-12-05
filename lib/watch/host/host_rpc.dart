/// Host services behind `providerContext` (design.md section 16).
///
/// The operations and their argument shapes are those of vega-app@9ccc0c8
/// `src/lib/sandbox/providerRpc.ts` (`handleProviderRpc`), plus `getCookies`
/// (Requirement 19.10). Errors reach the provider as the [WatchFailure]
/// message.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';

import '../json_util.dart';
import '../store/watch_store.dart';
import '../watch_errors.dart';
import 'common_headers.dart';
import 'cookie_jar.dart';
import 'provider_fetch.dart';
import 'provider_kv.dart';
import 'site_override.dart';
import 'url_guard.dart';

/// JavaScript `undefined` as an RPC result: the `rpc-result` frame then has
/// no `result` key, so the provider sees `undefined` rather than `null`.
enum JsUndefined { value }

class HostRpc {
  HostRpc({
    required this._fetch,
    required this._cookies,
    required this._kv,
    this._baseUrlOverride,
    this._sites,
    Random? random,
  }) : _random = random ?? Random.secure();

  /// Wires the services to [store]'s shared cookie jar and kv store.
  factory HostRpc.forStore(
    WatchStore store, {
    required Dio dio,
    Future<List<String>> Function(String host)? resolveHost,
  }) {
    final cookies = ProviderCookieJar.forStore(store);
    return HostRpc(
      fetch: ProviderFetch(dio: dio, cookies: cookies, resolveHost: resolveHost),
      cookies: cookies,
      kv: ProviderKvStore.forStore(store),
      sites: SiteOverrides.forStore(store),
    );
  }

  static const maxDigestInput = 5 * 1024 * 1024;
  static const maxRandomBytes = 1024;

  final ProviderFetch _fetch;
  final ProviderCookieJar _cookies;
  final ProviderKvStore _kv;
  final String Function(String author, String providerValue)? _baseUrlOverride;

  /// The user's site address overrides; requests to a provider's old host go to its new one.
  final SiteOverrides? _sites;
  final Random _random;

  ProviderCookieJar get cookies => _cookies;
  ProviderKvStore get kv => _kv;

  /// Handles one `rpc` frame of a call running provider [value] of
  /// [author]. Returns a JSON value or [JsUndefined.value].
  Future<Object?> handle({
    required String author,
    required String value,
    required String operation,
    Object? args,
    WatchCancel? cancel,
  }) async {
    final map = jsonMap(args) ?? const <String, dynamic>{};
    switch (operation) {
      case 'fetch':
        final url = await _moved(author, value, map['url']);
        return _fetch.fetch(author, url, map['init'], cancel: cancel);
      case 'getBaseUrl':
        final target = jsonString(map['providerValue']) ?? value;
        return _baseUrlOverride?.call(author, target) ?? '';
      case 'openWebView':
        return _openWebView(author, {...map, 'url': await _moved(author, value, map['url'])});
      case 'getCookies':
        final url = validateProviderUrl(await _moved(author, value, map['url']));
        return _cookies.cookieMap(author, url);
      case 'crypto':
        return _crypto(map);
      case 'kvGet':
        final result = await _kv.get(author, value, map['key']);
        return result.found ? result.data : JsUndefined.value;
      case 'kvSet':
        await _kv.set(
          author,
          value,
          map['key'],
          hasValue: map.containsKey('value'),
          data: map['value'],
        );
        return JsUndefined.value;
      case 'kvDelete':
        return _kv.delete(author, value, map['key']);
      case 'kvKeys':
        return _kv.keys(author, value);
      case 'kvClear':
        await _kv.clear(author, value);
        return JsUndefined.value;
      default:
        throw WatchFailure(
          WatchFailure.invalidResult,
          'Unsupported provider operation: $operation',
        );
    }
  }

  /// [rawUrl] moved to the provider's new site when the user set one (see [SiteOverrides]).
  Future<Object?> _moved(String author, String value, Object? rawUrl) async {
    final sites = _sites;
    return sites == null ? rawUrl : sites.rewriteRaw(author, value, rawUrl);
  }

  /// Octo has no browser-check sheet yet (design.md 16.4 is not built). The
  /// shortcut of vega-app's `openWebView` still works: when the awaited
  /// cookie is already in the jar and `force` is not set, the stored cookies
  /// are returned. Everything else fails with `waf_not_supported`.
  Future<Map<String, dynamic>> _openWebView(
    String author,
    Map<String, dynamic> args,
  ) async {
    final url = validateProviderUrl(args['url']);
    final options = jsonMap(args['options']) ?? const <String, dynamic>{};
    final waitForCookie = jsonNonEmptyString(options['waitForCookie']);
    final force = jsonBool(options['force']);
    if (waitForCookie != null && !force) {
      final cookieMap = await _cookies.cookieMap(author, url);
      if (cookieMap.containsKey(waitForCookie)) {
        final header = [
          for (final e in cookieMap.entries) '${e.key}=${e.value}',
        ].join('; ');
        final providerHeaders = jsonStringMap(options['headers']);
        final userAgent =
            providerHeaders.entries
                .where((e) => e.key.toLowerCase() == 'user-agent')
                .map((e) => e.value)
                .firstOrNull ??
            commonHeaders['User-Agent']!;
        return {
          'data': '',
          'cookies': header,
          'cookieMap': cookieMap,
          'url': url.toString(),
          'userAgent': userAgent,
          'cookie': header,
        };
      }
    }
    throw const WatchFailure(
      WatchFailure.wafNotSupported,
      'This provider needs a browser check, which Octo does not support yet',
    );
  }

  Object _crypto(Map<String, dynamic> args) {
    final method = jsonString(args['method']) ?? '';
    if (method == 'digestStringAsync') {
      final data = jsonLooseString(args['data']) ?? '';
      if (data.length > maxDigestInput) {
        throw const WatchFailure(
          WatchFailure.invalidResult,
          'Digest input is too large',
        );
      }
      final algorithmName = jsonString(args['algorithm']) ?? 'SHA-256';
      final hash = switch (algorithmName) {
        'MD5' => crypto.md5,
        'SHA-1' => crypto.sha1,
        'SHA-256' => crypto.sha256,
        'SHA-384' => crypto.sha384,
        'SHA-512' => crypto.sha512,
        _ => null,
      };
      if (hash == null) {
        throw WatchFailure(
          WatchFailure.invalidResult,
          'Unsupported digest algorithm: $algorithmName',
        );
      }
      final digest = hash.convert(utf8.encode(data));
      final encoding = jsonString(jsonMap(args['options'])?['encoding']) ?? 'hex';
      return encoding == 'base64'
          ? base64Encode(digest.bytes)
          : digest.toString();
    }
    if (method == 'getRandomBytesAsync') {
      final count = args['byteCount'];
      if (count is! num || count != count.truncate() || count <= 0) {
        throw const WatchFailure(
          WatchFailure.invalidResult,
          'byteCount must be a positive integer',
        );
      }
      if (count > maxRandomBytes) {
        throw const WatchFailure(
          WatchFailure.invalidResult,
          'byteCount is too large',
        );
      }
      final bytes = Uint8List(count.toInt());
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = _random.nextInt(256);
      }
      return base64Encode(bytes);
    }
    throw WatchFailure(
      WatchFailure.invalidResult,
      'Unsupported crypto method: $method',
    );
  }
}
