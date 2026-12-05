import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/host/cookie_jar.dart';
import 'package:octo/watch/host/provider_fetch.dart';
import 'package:octo/watch/store/watch_store.dart';
import 'package:octo/watch/watch_errors.dart';

class _Seen {
  _Seen(this.method, this.uri, this.headers, this.body);
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final String? body;

  String? header(String name) {
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == name.toLowerCase()) return '${e.value}';
    }
    return null;
  }
}

typedef _Handler = ResponseBody Function(_Seen request);

/// Answers requests from [handler] and records them.
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final _Handler handler;
  final seen = <_Seen>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    String? body;
    if (requestStream != null) {
      final bytes = <int>[];
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
      body = utf8.decode(bytes);
    }
    expect(options.followRedirects, isFalse, reason: 'redirects are walked by ProviderFetch');
    final request = _Seen(options.method, options.uri, Map.of(options.headers), body);
    seen.add(request);
    return handler(request);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _response(int status, {String body = '', Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(body, status, headers: headers);

ResponseBody _redirect(int status, String location, {List<String> setCookie = const []}) =>
    _response(status, headers: {
      'location': [location],
      if (setCookie.isNotEmpty) 'set-cookie': setCookie,
    });

void main() {
  late MemoryWatchStore store;
  late ProviderCookieJar jar;

  setUp(() {
    store = MemoryWatchStore();
    jar = ProviderCookieJar(store);
  });

  (ProviderFetch, _FakeAdapter) make(_Handler handler, {int maxBytes = 32 * 1024 * 1024}) {
    final adapter = _FakeAdapter(handler);
    final dio = Dio()..httpClientAdapter = adapter;
    return (ProviderFetch(dio: dio, cookies: jar, maxBytes: maxBytes), adapter);
  }

  Map<String, dynamic> init({
    String method = 'GET',
    List<List<String>> headers = const [],
    Map<String, dynamic>? body,
    String? redirect,
  }) => {
    'method': method,
    'headers': headers,
    'body': body ?? {'kind': 'none'},
    'redirect': ?redirect,
  };

  test('returns the serialized response with common headers applied', () async {
    final (fetch, adapter) = make((_) => _response(
      200,
      body: 'hello \u2028 world',
      headers: {'content-type': ['text/plain'], 'x-multi': ['a', 'b']},
    ));
    final result = await fetch.fetch('alice', 'https://example.com/a?q=1', init());
    expect(result['status'], 200);
    expect(result['url'], 'https://example.com/a?q=1');
    expect(utf8.decode(base64Decode(result['bodyBase64'] as String)), 'hello \u2028 world');
    expect(result['headers'], containsAll([
      ['content-type', 'text/plain'],
      ['x-multi', 'a, b'],
    ]));
    final sent = adapter.seen.single;
    expect(sent.header('user-agent'), contains('Android 10'));
    expect(sent.header('accept-language'), 'en-US,en;q=0.9');
    expect(sent.header('sec-ch-ua-platform'), '"Android"');
  });

  test('provider headers override common headers case-insensitively; Set-Cookie is dropped', () async {
    final (fetch, adapter) = make((_) => _response(200));
    await fetch.fetch('alice', 'https://example.com/', init(headers: [
      ['user-agent', 'UA-1'],
      ['Set-Cookie', 'evil=1'],
      ['Referer', 'https://example.com/'],
    ]));
    final sent = adapter.seen.single;
    expect(sent.header('user-agent'), 'UA-1');
    expect(sent.headers.keys.where((k) => k.toLowerCase() == 'user-agent').length, 1);
    expect(sent.header('set-cookie'), isNull);
    expect(sent.header('referer'), 'https://example.com/');
  });

  test('CR or LF in a header name or value rejects the request', () async {
    final (fetch, adapter) = make((_) => _response(200));
    for (final pair in [['X-A', 'a\r\nInjected: 1'], ['X-B\n', 'b']]) {
      await expectLater(
        fetch.fetch('alice', 'https://example.com/', init(headers: [pair])),
        throwsA(isA<WatchFailure>().having((f) => f.message, 'message', 'Invalid header value')),
      );
    }
    expect(adapter.seen, isEmpty);
  });

  test('303 continues as GET without a body', () async {
    final (fetch, adapter) = make((r) => r.uri.path == '/form'
        ? _redirect(303, '/done')
        : _response(200, body: 'ok'));
    final result = await fetch.fetch('alice', 'https://example.com/form', init(
      method: 'POST',
      body: {'kind': 'text', 'value': 'a=1'},
      headers: [['Content-Type', 'application/x-www-form-urlencoded']],
    ));
    expect(result['url'], 'https://example.com/done');
    expect(adapter.seen.map((s) => s.method), ['POST', 'GET']);
    expect(adapter.seen.first.body, 'a=1');
    expect(adapter.seen.last.body, isNull);
    expect(adapter.seen.last.header('content-type'), isNull);
  });

  test('301 and 302 switch non-GET to GET; 307 and 308 keep method and body', () async {
    for (final status in [301, 302]) {
      final (fetch, adapter) = make((r) => r.uri.path == '/a' ? _redirect(status, '/b') : _response(200));
      await fetch.fetch('alice', 'https://example.com/a', init(method: 'POST', body: {'kind': 'text', 'value': 'x'}));
      expect(adapter.seen.map((s) => s.method), ['POST', 'GET'], reason: '$status');
      expect(adapter.seen.last.body, isNull);
    }
    for (final status in [307, 308]) {
      final (fetch, adapter) = make((r) => r.uri.path == '/a' ? _redirect(status, '/b') : _response(200));
      await fetch.fetch('alice', 'https://example.com/a', init(method: 'PUT', body: {'kind': 'text', 'value': 'x'}));
      expect(adapter.seen.map((s) => s.method), ['PUT', 'PUT'], reason: '$status');
      expect(adapter.seen.last.body, 'x');
    }
  });

  test('Authorization is dropped on a cross-host hop and kept on a same-host hop', () async {
    final (fetch, adapter) = make((r) => switch (r.uri.toString()) {
      'https://a.example/1' => _redirect(302, '/2'),
      'https://a.example/2' => _redirect(302, 'https://b.example/3'),
      _ => _response(200),
    });
    await fetch.fetch('alice', 'https://a.example/1', init(headers: [['Authorization', 'Bearer t']]));
    expect(adapter.seen.map((s) => s.header('authorization')), ['Bearer t', 'Bearer t', null]);
  });

  test('a redirect to a private host is rejected', () async {
    final (fetch, adapter) = make((r) => _redirect(302, 'http://192.168.1.1/admin'));
    await expectLater(
      fetch.fetch('alice', 'https://example.com/', init()),
      throwsA(isA<WatchFailure>()
          .having((f) => f.code, 'code', WatchFailure.blockedUrl)
          .having((f) => f.message, 'message', 'Provider URL is not allowed')),
    );
    expect(adapter.seen.length, 1, reason: 'the private target is never requested');
  });

  test('follows at most 10 redirects', () async {
    final (fetch, adapter) = make((r) {
      final n = int.parse(r.uri.pathSegments.last);
      return _redirect(302, '/hop/${n + 1}');
    });
    await expectLater(
      fetch.fetch('alice', 'https://example.com/hop/0', init()),
      throwsA(isA<WatchFailure>().having((f) => f.message, 'message', 'Provider request exceeded 10 redirects')),
    );
    expect(adapter.seen.length, 11);

    final (fetch10, adapter10) = make((r) {
      final n = int.parse(r.uri.pathSegments.last);
      return n < 10 ? _redirect(302, '/hop/${n + 1}') : _response(200, body: 'end');
    });
    final result = await fetch10.fetch('alice', 'https://example.com/hop/0', init());
    expect(result['url'], 'https://example.com/hop/10');
    expect(adapter10.seen.length, 11);
  });

  test('manual redirect mode returns the 3xx response', () async {
    final (fetch, adapter) = make((_) => _redirect(302, '/next'));
    final result = await fetch.fetch('alice', 'https://example.com/', init(redirect: 'manual'));
    expect(result['status'], 302);
    expect(result['headers'], anyElement(equals(['location', '/next'])));
    expect(adapter.seen.length, 1);
  });

  test('stores Set-Cookie of every hop, sends jar cookies, exposes x-set-cookie', () async {
    final (fetch, adapter) = make((r) => switch (r.uri.path) {
      '/login' => _redirect(302, '/home', setCookie: ['sid=abc; Path=/']),
      _ => _response(200, headers: {'set-cookie': ['theme=dark, lang=en; Expires=Wed, 21 Oct 2037 07:28:00 GMT']}),
    });
    final result = await fetch.fetch('alice', 'https://example.com/login', init(headers: [['Cookie', 'sid=mine; extra=1']]));
    // The provider's own Cookie wins over the jar for the same name.
    expect(adapter.seen.last.header('cookie'), 'sid=mine; extra=1');
    expect(await jar.cookieMap('alice', Uri.parse('https://example.com/')), {
      'sid': 'abc',
      'theme': 'dark',
      'lang': 'en',
    });
    final headers = (result['headers'] as List).cast<List<String>>();
    expect(headers.where((h) => h[0] == 'x-set-cookie').map((h) => h[1]), [
      'theme=dark',
      'lang=en; Expires=Wed, 21 Oct 2037 07:28:00 GMT',
    ]);
    expect(headers.where((h) => h[0] == 'set-cookie').length, 2);

    // A later request without its own Cookie header gets the jar.
    await fetch.fetch('alice', 'https://example.com/again', init());
    expect(adapter.seen.last.header('cookie'), 'sid=abc; theme=dark; lang=en');
  });

  test('the provider Cookie header is not forwarded to another host', () async {
    final (fetch, adapter) = make((r) => r.uri.host == 'a.example' ? _redirect(302, 'https://b.example/') : _response(200));
    await fetch.fetch('alice', 'https://a.example/', init(headers: [['Cookie', 'secret=1']]));
    expect(adapter.seen.first.header('cookie'), 'secret=1');
    expect(adapter.seen.last.header('cookie'), isNull);
  });

  test('bodies over the cap fail', () async {
    final (fetch, _) = make((_) => _response(200, body: 'x' * 2048), maxBytes: 1024);
    await expectLater(
      fetch.fetch('alice', 'https://example.com/', init()),
      throwsA(isA<WatchFailure>().having((f) => f.message, 'message', 'Provider response is too large')),
    );
  });

  test('base64 bodies and their content type', () async {
    final (fetch, adapter) = make((_) => _response(200));
    await fetch.fetch('alice', 'https://example.com/', init(
      method: 'POST',
      body: {'kind': 'base64', 'value': base64Encode(utf8.encode('bin')), 'contentType': 'multipart/form-data; boundary=x'},
    ));
    expect(adapter.seen.single.body, 'bin');
    expect(adapter.seen.single.header('content-type'), 'multipart/form-data; boundary=x');
  });

  test('the URL itself is validated', () async {
    final (fetch, adapter) = make((_) => _response(200));
    for (final url in ['http://localhost:8080/', 'file:///etc/hosts', 'https://u:p@example.com/', null]) {
      await expectLater(
        fetch.fetch('alice', url, init()),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.blockedUrl)),
        reason: '$url',
      );
    }
    expect(adapter.seen, isEmpty);
  });

  test('cancellation aborts the request', () async {
    final cancel = WatchCancel()..cancel();
    final (fetch, _) = make((_) => _response(200));
    await expectLater(
      fetch.fetch('alice', 'https://example.com/', init(), cancel: cancel),
      throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.cancelled)),
    );
  });
}
