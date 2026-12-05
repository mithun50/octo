import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/host/cookie_jar.dart';
import 'package:octo/watch/host/host_rpc.dart';
import 'package:octo/watch/host/provider_fetch.dart';
import 'package:octo/watch/host/provider_kv.dart';
import 'package:octo/watch/store/watch_store.dart';
import 'package:octo/watch/watch_errors.dart';

Matcher _fails(String code, [Object? message]) => throwsA(
  isA<WatchFailure>()
      .having((f) => f.code, 'code', code)
      .having((f) => f.message, 'message', message ?? anything),
);

void main() {
  late MemoryWatchStore store;
  late HostRpc rpc;

  setUp(() {
    store = MemoryWatchStore();
    final cookies = ProviderCookieJar(store);
    rpc = HostRpc(
      fetch: ProviderFetch(dio: Dio(), cookies: cookies),
      cookies: cookies,
      kv: ProviderKvStore(store),
    );
  });

  Future<Object?> call(String operation, [Object? args, String value = 'demo', String author = 'alice']) =>
      rpc.handle(author: author, value: value, operation: operation, args: args);

  group('kv (Requirement 19.8)', () {
    test('get, set, delete, keys and clear', () async {
      expect(await call('kvGet', {'key': 'sort'}), JsUndefined.value);
      expect(await call('kvSet', {'key': 'sort', 'value': 'downloads'}), JsUndefined.value);
      await call('kvSet', {'key': 'obj', 'value': {'a': [1, 2]}});
      expect(await call('kvGet', {'key': 'sort'}), 'downloads');
      expect(await call('kvGet', {'key': 'obj'}), {'a': [1, 2]});
      expect(await call('kvKeys', {}), unorderedEquals(['sort', 'obj']));
      expect(await call('kvDelete', {'key': 'sort'}), isTrue);
      expect(await call('kvDelete', {'key': 'sort'}), isFalse);
      await call('kvClear', {});
      expect(await call('kvKeys', {}), isEmpty);
    });

    test('a missing value (JavaScript undefined) deletes the key', () async {
      await call('kvSet', {'key': 'k', 'value': 1});
      await call('kvSet', {'key': 'k'});
      expect(await call('kvGet', {'key': 'k'}), JsUndefined.value);
      // null is a value, not a deletion.
      await call('kvSet', {'key': 'n', 'value': null});
      expect(await call('kvGet', {'key': 'n'}), isNull);
    });

    test('keys are scoped as {author}/{value}:{key} and URL-encoded', () async {
      await call('kvSet', {'key': 'k', 'value': 1}, 'demo', 'host.com/folder');
      await call('kvSet', {'key': 'k', 'value': 2}, 'other', 'host.com/folder');
      await call('kvSet', {'key': 'k', 'value': 3}, 'demo', 'bob');
      await rpc.kv.flush();
      expect(store.kv.keys, containsAll(['host.com%2Ffolder/demo:k', 'host.com%2Ffolder/other:k', 'bob/demo:k']));
      expect(await call('kvGet', {'key': 'k'}, 'demo', 'host.com/folder'), 1);
      await call('kvClear', {}, 'demo', 'host.com/folder');
      expect(await call('kvGet', {'key': 'k'}, 'other', 'host.com/folder'), 2);
      expect(await call('kvGet', {'key': 'k'}, 'demo', 'bob'), 3);
    });

    test('raw text that is not JSON comes back as a string', () async {
      store.kv['alice/demo:raw'] = 'not json';
      expect(await call('kvGet', {'key': 'raw'}), 'not json');
    });

    test('key limits', () async {
      await call('kvSet', {'key': 'k' * 256, 'value': 1});
      for (final key in ['', '   ', 'k' * 257, 5, null]) {
        expect(() => call('kvSet', {'key': key, 'value': 1}), _fails(WatchFailure.invalidResult, startsWith('Invalid KV key')), reason: '$key');
        expect(() => call('kvGet', {'key': key}), _fails(WatchFailure.invalidResult), reason: '$key');
      }
    });

    test('value limit is 1,000,000 characters of JSON', () async {
      // A string of n characters is n + 2 characters of JSON.
      await call('kvSet', {'key': 'big', 'value': 'x' * 999998});
      expect(
        () => call('kvSet', {'key': 'big', 'value': 'x' * 999999}),
        _fails(WatchFailure.invalidResult, 'KV value exceeds limit of 1000000 bytes'),
      );
      expect(await call('kvGet', {'key': 'big'}), hasLength(999998));
    });

    test('data persists through the store', () async {
      await call('kvSet', {'key': 'k', 'value': {'x': true}});
      await rpc.kv.flush();
      final reloaded = ProviderKvStore(store);
      final result = await reloaded.get('alice', 'demo', 'k');
      expect(result.found, isTrue);
      expect(result.data, {'x': true});
    });
  });

  group('crypto (Requirement 19.9)', () {
    Future<Object?> digest(String algorithm, String data, [String? encoding]) => call('crypto', {
      'method': 'digestStringAsync',
      'algorithm': algorithm,
      'data': data,
      if (encoding != null) 'options': {'encoding': encoding},
    });

    test('digests with hex and base64 output', () async {
      expect(await digest('MD5', 'abc'), '900150983cd24fb0d6963f7d28e17f72');
      expect(await digest('SHA-1', 'abc'), 'a9993e364706816aba3e25717850c26c9cd0d89d');
      expect(await digest('SHA-256', 'abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(await digest('SHA-256', 'abc', 'base64'), 'ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=');
      expect((await digest('SHA-384', 'abc') as String).length, 96);
      expect((await digest('SHA-512', 'abc') as String).length, 128);
      expect(await digest('SHA-256', '\u00e9'), isNot(await digest('SHA-256', 'e')), reason: 'UTF-8 input');
    });

    test('unsupported algorithm and oversized input', () async {
      expect(() => digest('SHA-3', 'abc'), _fails(WatchFailure.invalidResult, 'Unsupported digest algorithm: SHA-3'));
      expect(() => digest('MD5', 'x' * (5 * 1024 * 1024 + 1)), _fails(WatchFailure.invalidResult, 'Digest input is too large'));
    });

    test('random bytes, 1 to 1024', () async {
      final b64 = await call('crypto', {'method': 'getRandomBytesAsync', 'byteCount': 16}) as String;
      expect(base64Decode(b64), hasLength(16));
      expect(base64Decode(await call('crypto', {'method': 'getRandomBytesAsync', 'byteCount': 1024}) as String), hasLength(1024));
      for (final n in [0, -1, 1.5, 'x', 1025]) {
        expect(() => call('crypto', {'method': 'getRandomBytesAsync', 'byteCount': n}), _fails(WatchFailure.invalidResult), reason: '$n');
      }
    });
  });

  group('other operations', () {
    test('getBaseUrl returns an empty string', () async {
      expect(await call('getBaseUrl', {'providerValue': 'demo'}), '');
    });

    test('getCookies returns the jar for the URL', () async {
      await rpc.cookies.setCookie('alice', Uri.parse('https://example.com/'), 'cf_clearance=ok');
      expect(await call('getCookies', {'url': 'https://example.com/x'}), {'cf_clearance': 'ok'});
      expect(await call('getCookies', {'url': 'https://example.com/x'}, 'demo', 'bob'), isEmpty);
      expect(() => call('getCookies', {'url': 'http://localhost/'}), _fails(WatchFailure.blockedUrl));
    });

    test('openWebView returns stored cookies when the awaited cookie is present', () async {
      await rpc.cookies.setCookie('alice', Uri.parse('https://example.com/'), 'cf_clearance=ok');
      await rpc.cookies.setCookie('alice', Uri.parse('https://example.com/'), 'other=1');
      final result = await call('openWebView', {
        'url': 'https://example.com/page',
        'options': {'waitForCookie': 'cf_clearance', 'headers': {'User-Agent': 'UA-1'}},
      }) as Map<String, dynamic>;
      expect(result['data'], '');
      expect(result['cookieMap'], {'cf_clearance': 'ok', 'other': '1'});
      expect(result['cookies'], 'cf_clearance=ok; other=1');
      expect(result['cookie'], result['cookies']);
      expect(result['userAgent'], 'UA-1');
      expect(result['url'], 'https://example.com/page');
    });

    test('openWebView fails with waf_not_supported otherwise', () async {
      const message = 'This provider needs a browser check, which Octo does not support yet';
      // each call finishes before the jar changes, so the cookie set below cannot leak into
      // the calls made before it
      await expectLater(call('openWebView', {'url': 'https://example.com/'}), _fails(WatchFailure.wafNotSupported, message));
      await expectLater(
        call('openWebView', {'url': 'https://example.com/', 'options': {'waitForCookie': 'cf_clearance'}}),
        _fails(WatchFailure.wafNotSupported, message),
      );
      await rpc.cookies.setCookie('alice', Uri.parse('https://example.com/'), 'cf_clearance=ok');
      await expectLater(
        call('openWebView', {'url': 'https://example.com/', 'options': {'waitForCookie': 'cf_clearance', 'force': true}}),
        _fails(WatchFailure.wafNotSupported, message),
      );
      await expectLater(call('openWebView', {'url': 'http://10.0.0.1/'}), _fails(WatchFailure.blockedUrl));
    });

    test('unknown operations are rejected', () async {
      expect(() => call('eval', {}), _fails(WatchFailure.invalidResult, 'Unsupported provider operation: eval'));
      expect(() => call('crypto', {'method': 'x'}), _fails(WatchFailure.invalidResult, 'Unsupported crypto method: x'));
    });
  });
}
