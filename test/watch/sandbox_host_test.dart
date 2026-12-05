import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/host/cookie_jar.dart';
import 'package:octo/watch/host/host_rpc.dart';
import 'package:octo/watch/host/provider_fetch.dart';
import 'package:octo/watch/host/provider_kv.dart';
import 'package:octo/watch/sandbox/sandbox_host.dart';
import 'package:octo/watch/store/watch_store.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Decodes a script built by [SandboxHost.encodeHostFrame].
Map<String, dynamic> decodeScript(String script) {
  final match = RegExp(r'^window\.__sandboxReceive\((.*)\)$', dotAll: true).firstMatch(script);
  expect(match, isNotNull, reason: script);
  final literal = jsonDecode(match!.group(1)!) as String;
  return jsonDecode(utf8.decode(base64Decode(literal))) as Map<String, dynamic>;
}

/// Stands in for the sandbox document: records host frames and lets the
/// test post sandbox frames.
class FakeDocument implements SandboxPage {
  FakeDocument(this._onFrame);

  final void Function(String frame) _onFrame;
  final received = <Map<String, dynamic>>[];
  final _waiters = <(bool Function(Map<String, dynamic>), Completer<Map<String, dynamic>>)>[];
  bool disposed = false;

  @override
  WebViewController? get controller => null;

  @override
  Future<void> runJavaScript(String source) async {
    final frame = decodeScript(source);
    received.add(frame);
    for (final waiter in [..._waiters]) {
      if (waiter.$1(frame)) {
        _waiters.remove(waiter);
        waiter.$2.complete(frame);
      }
    }
  }

  void post(Map<String, dynamic> frame) => _onFrame(jsonEncode(frame));

  /// The next host frame matching [test] (or one already received).
  Future<Map<String, dynamic>> next(bool Function(Map<String, dynamic>) test) {
    for (final frame in received) {
      if (test(frame)) {
        received.remove(frame);
        return Future.value(frame);
      }
    }
    final completer = Completer<Map<String, dynamic>>();
    _waiters.add((
      (f) {
        if (!test(f)) return false;
        received.remove(f);
        return true;
      },
      completer,
    ));
    return completer.future.timeout(const Duration(seconds: 5));
  }

  Future<Map<String, dynamic>> nextInvoke() => next((f) => f['type'] == 'invoke');

  List<Map<String, dynamic>> get invokes => [for (final f in received) if (f['type'] == 'invoke') f];

  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  late List<FakeDocument> pages;
  late bool sendReady;
  late MemoryWatchStore store;
  late HostRpc rpc;

  setUp(() {
    pages = [];
    sendReady = true;
    store = MemoryWatchStore();
    final cookies = ProviderCookieJar(store);
    rpc = HostRpc(
      fetch: ProviderFetch(dio: Dio(), cookies: cookies),
      cookies: cookies,
      kv: ProviderKvStore(store),
    );
  });

  SandboxHost makeHost([SandboxLimits limits = const SandboxLimits()]) => SandboxHost(
    rpc: rpc,
    limits: limits,
    loadRuntime: () async => '/* runtime */',
    pageFactory: ({required html, required baseUrl, required onFrame, required onConsole}) async {
      expect(baseUrl, SandboxHost.origin);
      expect(html, contains('/* runtime */'));
      final page = FakeDocument(onFrame);
      pages.add(page);
      // The real document can announce itself before loadHtmlString returns.
      if (sendReady) page.post({'type': 'ready'});
      return page;
    },
  );

  Future<dynamic> invoke(SandboxHost host, {String author = 'alice', String value = 'demo', String code = 'exports.x=1', String? exportName = 'getPosts', Map<String, dynamic> args = const {}, WatchCancel? cancel}) =>
      host.invoke(author: author, value: value, moduleCode: code, exportName: exportName, args: args, cancel: cancel);

  Matcher fails(String code) => throwsA(isA<WatchFailure>().having((f) => f.code, 'code', code));

  test('creates the page lazily and returns the result', () async {
    final host = makeHost();
    expect(pages, isEmpty);
    expect(host.hasPage, isFalse);
    final call = invoke(host, args: {'filter': 'f', 'page': 1});
    await pumpEventQueue();
    expect(pages.length, 1);
    final frame = await pages.single.nextInvoke();
    expect(frame['moduleCode'], 'exports.x=1');
    expect(frame['exportName'], 'getPosts');
    expect(frame['args'], {'filter': 'f', 'page': 1});
    expect(frame['state'], isEmpty);
    expect(frame['timeoutMs'], 120000);
    pages.single.post({'type': 'result', 'token': frame['token'], 'result': [{'title': 'A'}], 'state': {}});
    expect(await call, [{'title': 'A'}]);
    host.dispose();
  });

  test('omits exportName for the catalog call', () async {
    final host = makeHost();
    final call = invoke(host, exportName: null);
    await pumpEventQueue();
    final frame = await pages.single.nextInvoke();
    expect(frame.containsKey('exportName'), isFalse);
    pages.single.post({'type': 'result', 'token': frame['token'], 'result': {'catalog': []}});
    expect(await call, {'catalog': []});
    host.dispose();
  });

  test('keeps providerGlobal state per (author, value) and rejects state over 256,000 bytes', () async {
    final host = makeHost();
    Future<Map<String, dynamic>> run(String author, String value, Object? state) async {
      final call = invoke(host, author: author, value: value);
      await pumpEventQueue();
      final frame = await pages.single.nextInvoke();
      pages.single.post({'type': 'result', 'token': frame['token'], 'result': null, 'state': state});
      await call;
      return frame['state'] as Map<String, dynamic>;
    }

    expect(await run('alice', 'demo', {'count': 1}), isEmpty);
    expect(await run('alice', 'demo', {'count': 2}), {'count': 1});
    expect(await run('bob', 'demo', {'other': true}), isEmpty);
    expect(await run('alice', 'demo', {'big': 'x' * 256000}), {'count': 2});
    expect(await run('alice', 'demo', null), {'count': 2}, reason: 'oversized state was not saved');
    host.clearProviderState('alice', 'demo');
    expect(await run('alice', 'demo', null), isEmpty);
    expect(host.providerState('bob', 'demo'), {'other': true});
    host.dispose();
  });

  test('relays RPCs to HostRpc and omits result for undefined', () async {
    final host = makeHost();
    final call = invoke(host);
    await pumpEventQueue();
    final page = pages.single;
    final token = (await page.nextInvoke())['token'];

    page.post({'type': 'rpc', 'token': token, 'id': 1, 'operation': 'kvSet', 'args': {'key': 'sort', 'value': 'new'}});
    final r1 = await page.next((f) => f['type'] == 'rpc-result' && f['id'] == 1);
    expect(r1.containsKey('result'), isFalse);
    expect(r1.containsKey('error'), isFalse);

    page.post({'type': 'rpc', 'token': token, 'id': 2, 'operation': 'kvGet', 'args': {'key': 'sort'}});
    expect((await page.next((f) => f['id'] == 2))['result'], 'new');

    page.post({'type': 'rpc', 'token': token, 'id': 3, 'operation': 'kvGet', 'args': {'key': 'missing'}});
    expect((await page.next((f) => f['id'] == 3)).containsKey('result'), isFalse);

    page.post({'type': 'rpc', 'token': token, 'id': 4, 'operation': 'nope', 'args': {}});
    expect((await page.next((f) => f['id'] == 4))['error'], 'Unsupported provider operation: nope');

    // RPCs for unknown tokens are ignored.
    page.post({'type': 'rpc', 'token': 'other', 'id': 5, 'operation': 'kvKeys', 'args': {}});
    await pumpEventQueue();
    expect(page.received.where((f) => f['id'] == 5), isEmpty);

    page.post({'type': 'result', 'token': token, 'result': 'done'});
    expect(await call, 'done');
    host.dispose();
  });

  test('runs at most 2 calls at once and queues up to 64', () async {
    final host = makeHost();
    final calls = [for (var i = 0; i < 66; i++) invoke(host, args: {'i': i})];
    for (final c in calls) {
      c.ignore();
    }
    await pumpEventQueue();
    final page = pages.single;
    expect(page.invokes.length, 2);
    expect(host.runningCount, 2);
    expect(host.queuedCount, 64);
    await expectLater(invoke(host), fails(WatchFailure.sandboxBusy));

    final first = await page.nextInvoke();
    expect(first['args'], {'i': 0});
    page.post({'type': 'result', 'token': first['token'], 'result': 0});
    expect(await calls.first, 0);
    await pumpEventQueue();
    expect(page.invokes.map((f) => f['args']['i']), [1, 2], reason: 'the next queued call started');
    host.dispose();
    for (final c in calls.skip(1)) {
      await expectLater(c, fails(WatchFailure.sandboxUnavailable));
    }
  });

  test('a call that waits too long in the queue fails', () async {
    final host = makeHost(const SandboxLimits(maxConcurrent: 1, queueWait: Duration(milliseconds: 50)));
    final running = invoke(host)..ignore();
    final waiting = invoke(host);
    await expectLater(waiting, fails(WatchFailure.timeout));
    expect(host.queuedCount, 0);
    host.dispose();
    await expectLater(running, fails(WatchFailure.sandboxUnavailable));
  });

  test('fails when the document is not ready in time, then starts a new page', () async {
    sendReady = false;
    final host = makeHost(const SandboxLimits(readyTimeout: Duration(milliseconds: 50)));
    await expectLater(invoke(host), fails(WatchFailure.sandboxUnavailable));
    expect(pages.single.disposed, isTrue);
    expect(host.hasPage, isFalse);

    sendReady = true;
    final call = invoke(host);
    await pumpEventQueue();
    expect(pages.length, 2);
    final frame = await pages.last.nextInvoke();
    pages.last.post({'type': 'result', 'token': frame['token'], 'result': 1});
    expect(await call, 1);
    host.dispose();
  });

  test('the native backstop fails the call and reloads the WebView', () async {
    final host = makeHost(const SandboxLimits(backstop: Duration(milliseconds: 80)));
    final stuck = invoke(host);
    await pumpEventQueue();
    final other = invoke(host);
    // Both fail in the same turn, so both expectations are attached first.
    final stuckFails = expectLater(stuck, fails(WatchFailure.timeout));
    final otherFails = expectLater(other, fails(WatchFailure.sandboxUnavailable));
    await stuckFails;
    await otherFails;
    expect(pages.single.disposed, isTrue);
    expect(host.consoleLines.last, contains('backstop'));

    final next = invoke(host);
    await pumpEventQueue();
    expect(pages.length, 2);
    final frame = await pages.last.nextInvoke();
    pages.last.post({'type': 'result', 'token': frame['token'], 'result': 'fresh'});
    expect(await next, 'fresh');
    host.dispose();
  });

  test('cancel sends a cancel frame, fails the call and ignores a late result', () async {
    final host = makeHost(const SandboxLimits(maxConcurrent: 1));
    final cancel = WatchCancel();
    final call = invoke(host, cancel: cancel);
    final queued = invoke(host, args: {'second': true});
    await pumpEventQueue();
    final page = pages.single;
    final frame = await page.nextInvoke();
    cancel.cancel();
    await expectLater(call, fails(WatchFailure.cancelled));
    final cancelFrame = await page.next((f) => f['type'] == 'cancel');
    expect(cancelFrame['token'], frame['token']);

    page.post({'type': 'result', 'token': frame['token'], 'result': 'late'});
    final second = await page.nextInvoke();
    expect(second['args'], {'second': true});
    page.post({'type': 'result', 'token': second['token'], 'result': 2});
    expect(await queued, 2);
    host.dispose();
  });

  test('an already cancelled handle fails at once', () async {
    final host = makeHost();
    await expectLater(invoke(host, cancel: WatchCancel()..cancel()), fails(WatchFailure.cancelled));
    expect(pages, isEmpty);
    host.dispose();
  });

  test('modules over 2,000,000 bytes are rejected before the WebView starts', () async {
    final host = makeHost();
    await expectLater(invoke(host, code: 'x' * 2000001), fails(WatchFailure.invalidResult));
    // Two-byte characters count as two bytes.
    await expectLater(invoke(host, code: '\u00e9' * 1000001), fails(WatchFailure.invalidResult));
    expect(pages, isEmpty);
    host.dispose();
  });

  test('releases the WebView after the idle time', () async {
    final host = makeHost(const SandboxLimits(idleRelease: Duration(milliseconds: 50)));
    final call = invoke(host);
    await pumpEventQueue();
    final frame = await pages.single.nextInvoke();
    pages.single.post({'type': 'result', 'token': frame['token'], 'result': 1});
    await call;
    expect(host.hasPage, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(host.hasPage, isFalse);
    expect(pages.single.disposed, isTrue);
    host.dispose();
  });

  test('maps document errors to failures', () async {
    final host = makeHost();
    Future<dynamic> failWith(String error, [void Function(FakeDocument, Object?)? before]) async {
      final call = invoke(host);
      await pumpEventQueue();
      final page = pages.single;
      final frame = await page.nextInvoke();
      if (before != null) {
        before(page, frame['token']);
        await page.next((f) => f['type'] == 'rpc-result');
      }
      page.post({'type': 'result', 'token': frame['token'], 'error': error});
      return call;
    }

    await expectLater(failWith('Provider execution timed out'), fails(WatchFailure.timeout));
    await expectLater(failWith('Sandbox worker unavailable: x'), fails(WatchFailure.sandboxUnavailable));
    await expectLater(
      failWith('boom'),
      throwsA(isA<WatchFailure>()
          .having((f) => f.code, 'code', WatchFailure.providerError)
          .having((f) => f.message, 'message', 'boom')),
    );
    // A provider that rethrows the browser-check failure is reported as such.
    await expectLater(
      failWith('This provider needs a browser check, which Octo does not support yet', (page, token) {
        page.post({'type': 'rpc', 'token': token, 'id': 1, 'operation': 'openWebView', 'args': {'url': 'https://example.com/'}});
      }),
      fails(WatchFailure.wafNotSupported),
    );
    host.dispose();
  });

  test('keeps the last 200 console lines, each at most 2000 characters', () async {
    final host = makeHost();
    final call = invoke(host);
    await pumpEventQueue();
    final page = pages.single;
    for (var i = 0; i < 250; i++) {
      page.post({'type': 'log', 'level': 'log', 'message': 'line $i'});
    }
    page.post({'type': 'log', 'level': 'error', 'message': 'y' * 5000});
    expect(host.consoleLines.length, 200);
    expect(host.consoleLines.first, 'log: line 51');
    expect(host.consoleLines.last.length, 2000);
    final frame = await page.nextInvoke();
    page.post({'type': 'result', 'token': frame['token'], 'result': null});
    await call;
    host.dispose();
  });

  test('dispose fails waiting calls and later calls', () async {
    final host = makeHost();
    final call = invoke(host);
    await pumpEventQueue();
    host.dispose();
    await expectLater(call, fails(WatchFailure.sandboxUnavailable));
    await expectLater(invoke(host), fails(WatchFailure.sandboxUnavailable));
    expect(pages.single.disposed, isTrue);
  });

  group('frame encoding', () {
    test('jsStringLiteral escapes U+2028 and U+2029', () {
      expect(SandboxHost.jsStringLiteral('a\u2028b\u2029c"d'), r'"a\u2028b\u2029c\"d"');
    });

    test('encodeHostFrame round trips through base64 inside a string literal', () {
      final frame = {'type': 'invoke', 'moduleCode': 'x = "</script>\u2028\u2029"; // \u00e9'};
      final script = SandboxHost.encodeHostFrame(frame);
      expect(script, startsWith('window.__sandboxReceive("'));
      expect(script.contains('\u2028') || script.contains('\u2029') || script.contains('</script>'), isFalse);
      expect(decodeScript(script), frame);
    });

    test('the document carries the CSP and the inline runtime', () {
      final html = SandboxHost.buildHtml('console.log(1)');
      expect(html, contains('<meta http-equiv="Content-Security-Policy"'));
      expect(html, contains("default-src 'none'"));
      expect(html, contains('worker-src blob:'));
      expect(html, endsWith('<script>console.log(1)</script></body></html>'));
    });
  });
}
