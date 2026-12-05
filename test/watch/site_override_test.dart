import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/host/cookie_jar.dart';
import 'package:octo/watch/host/host_rpc.dart';
import 'package:octo/watch/host/provider_fetch.dart';
import 'package:octo/watch/host/provider_kv.dart';
import 'package:octo/watch/host/site_override.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/sandbox/provider_runtime.dart';
import 'package:octo/watch/store/watch_store.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:octo/watch/watch_repository.dart';

/// The home page of https://world4ufree.vu/ as it was when its rows started failing: a portal
/// whose "View Full Site" button links to https://new3.world4ufree.watch/.
final _portal = File('test/watch/fixtures/world4ufree_portal.html').readAsStringSync();

/// Answers every request with [handler] and records the URLs asked for.
class _Sites implements HttpClientAdapter {
  _Sites(this.handler);

  final ResponseBody Function(Uri url) handler;
  final seen = <Uri>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    seen.add(options.uri);
    return handler(options.uri);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _page(int status, [String body = '', Map<String, List<String>> headers = const {}]) =>
    ResponseBody.fromString(body, status, headers: {
      'content-type': ['text/html; charset=utf-8'],
      ...headers,
    });

/// The old site has moved: it answers 404 for every page but its home, which is [_portal];
/// the new site answers every page.
ResponseBody _moved(Uri url) => switch (url.host) {
      'world4ufree.vu' || 'www.world4ufree.vu' => url.path.isEmpty || url.path == '/' ? _page(200, _portal) : _page(404, 'Not Found'),
      'new3.world4ufree.watch' => _page(200, 'posts of ${url.path}'),
      _ => _page(200, 'other site'),
    };

class _NoRuntime implements ProviderRuntime {
  @override
  Future<dynamic> invoke({
    required String author,
    required String value,
    required String moduleCode,
    String? exportName,
    Map<String, dynamic> args = const {},
    WatchCancel? cancel,
  }) =>
      throw UnimplementedError();
}

Matcher _blocked() => throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.blockedUrl));

const _world4u = InstalledProvider(
  author: 'alice',
  value: 'world4u',
  displayName: 'World4uFree',
  version: '1.8',
  type: 'global',
  icon: '',
  hasSettings: false,
  modules: ['posts', 'meta', 'stream', 'catalog'],
);

void main() {
  group('site addresses', () {
    test('are read as people type them, down to scheme, host and port', () {
      expect(parseSiteAddress('world4ufree.vu').toString(), 'https://world4ufree.vu');
      expect(parseSiteAddress(' https://New3.World4uFree.watch/page/1/?s=x ').toString(), 'https://new3.world4ufree.watch');
      expect(parseSiteAddress('http://example.com:8080/x').toString(), 'http://example.com:8080');
      expect(parseSiteAddress('https://example.com:443/').toString(), 'https://example.com');
      expect(bareHost('WWW.World4uFree.vu.'), 'world4ufree.vu');
    });

    test('go through the URL guard', () {
      for (final bad in ['', '   ', 'localhost', 'http://127.0.0.1', 'https://10.0.0.1/', 'http://192.168.1.4', 'ftp://example.com', 'https://me:pw@example.com', 'nas.local']) {
        expect(() => parseSiteAddress(bad), _blocked(), reason: bad);
      }
    });

    test('a brand is the longest name of a host', () {
      expect(siteBrand('world4ufree.vu'), 'world4ufree');
      expect(siteBrand('new3.world4ufree.watch'), 'world4ufree');
      expect(siteBrand('www.example.co'), 'example');
      expect(siteBrand('10.0.0.1'), isNull);
      expect(siteBrand('localhost'), isNull);
    });
  });

  group('SiteOverrides', () {
    late MemoryWatchStore store;
    late SiteOverrides sites;

    setUp(() {
      store = MemoryWatchStore();
      sites = SiteOverrides(store);
    });

    test('move one provider\'s requests for the old host, keeping path and query', () async {
      await sites.set('alice', 'world4u', from: 'world4ufree.vu', to: 'https://new3.world4ufree.watch/');
      Future<String> moved(String author, String value, String url) async => '${await sites.rewrite(author, value, Uri.parse(url))}';

      expect(await moved('alice', 'world4u', 'https://world4ufree.vu/category/movies/page/2/?s=a#top'),
          'https://new3.world4ufree.watch/category/movies/page/2/?s=a#top');
      expect(await moved('alice', 'world4u', 'http://www.world4ufree.vu/x'), 'https://new3.world4ufree.watch/x',
          reason: 'www. and the scheme of the old address do not matter');
      // nothing else moves: other hosts of the provider, other providers, other authors
      expect(await moved('alice', 'world4u', 'https://cdn.world4ufree.vu/a.jpg'), 'https://cdn.world4ufree.vu/a.jpg');
      expect(await moved('alice', 'mirror', 'https://world4ufree.vu/x'), 'https://world4ufree.vu/x');
      expect(await moved('bob', 'world4u', 'https://world4ufree.vu/x'), 'https://world4ufree.vu/x');
      expect(await sites.rewriteRaw('alice', 'world4u', 42), 42, reason: 'not a URL: left for the fetch to reject');
    });

    test('are saved in the store and read back by the next session', () async {
      final saved = await sites.set('alice', 'world4u', from: 'https://world4ufree.vu/', to: 'new3.world4ufree.watch');
      expect(store.sites, {
        'alice/world4u': {'from': 'world4ufree.vu', 'to': 'https://new3.world4ufree.watch', 'at': saved.at!.millisecondsSinceEpoch},
      });
      final next = SiteOverrides(store);
      expect(await next.forProvider('alice', 'world4u'), saved);
      expect(await next.forProvider('alice', 'mirror'), isNull);

      await next.clear('alice', 'world4u');
      expect(store.sites, isEmpty);
      expect(await SiteOverrides(store).forProvider('alice', 'world4u'), isNull);
    });

    test('refuse a private target or the same address, and ignore a tampered file', () async {
      await expectLater(sites.set('alice', 'world4u', from: 'world4ufree.vu', to: 'http://192.168.0.2'), _blocked());
      await expectLater(sites.set('alice', 'world4u', from: 'world4ufree.vu', to: 'localhost:8080'), _blocked());
      await expectLater(sites.set('alice', 'world4u', from: 'http://10.0.0.1', to: 'new3.world4ufree.watch'), _blocked());
      await expectLater(sites.set('alice', 'world4u', from: 'world4ufree.vu', to: 'https://www.world4ufree.vu/'), _blocked());
      expect(await sites.forProvider('alice', 'world4u'), isNull);

      store.sites = {
        'alice/world4u': {'from': 'world4ufree.vu', 'to': 'http://127.0.0.1'},
      };
      final tampered = SiteOverrides(store);
      expect(await tampered.forProvider('alice', 'world4u'), isNull);
      expect('${await tampered.rewrite('alice', 'world4u', Uri.parse('https://world4ufree.vu/x'))}', 'https://world4ufree.vu/x');
    });
  });

  group('the host fetch', () {
    test('a provider whose old site answers 404 gets the new site once its override is set', () async {
      final store = MemoryWatchStore();
      final adapter = _Sites(_moved);
      final cookies = ProviderCookieJar(store);
      final sites = SiteOverrides(store);
      final rpc = HostRpc(
        fetch: ProviderFetch(dio: Dio()..httpClientAdapter = adapter, cookies: cookies),
        cookies: cookies,
        kv: ProviderKvStore(store),
        sites: sites,
      );
      Future<Map<String, dynamic>> fetch(String value, String url) async =>
          await rpc.handle(author: 'alice', value: value, operation: 'fetch', args: {'url': url, 'init': {}}) as Map<String, dynamic>;
      const page = 'https://world4ufree.vu/category/movies/page/1/';

      expect((await fetch('world4u', page))['status'], 404);

      await sites.set('alice', 'world4u', from: 'world4ufree.vu', to: 'new3.world4ufree.watch');
      final ok = await fetch('world4u', page);
      expect(ok['status'], 200);
      expect(ok['url'], 'https://new3.world4ufree.watch/category/movies/page/1/');
      expect(utf8.decode(base64Decode(ok['bodyBase64'] as String)), 'posts of /category/movies/page/1/');
      // another provider using the same site keeps its own address
      expect((await fetch('mirror', page))['status'], 404);
      expect([for (final u in adapter.seen) u.host], ['world4ufree.vu', 'new3.world4ufree.watch', 'world4ufree.vu']);
    });

    test('the repository and the host share the overrides, and the provider log shows them', () async {
      final store = MemoryWatchStore();
      final adapter = _Sites(_moved);
      final rpc = HostRpc.forStore(store, dio: Dio()..httpClientAdapter = adapter);
      final repo = WatchRepository(store: store, runtime: _NoRuntime(), dio: Dio()..httpClientAdapter = adapter);

      await repo.setSiteAddress(_world4u, from: 'world4ufree.vu', to: 'https://new3.world4ufree.watch');
      for (var i = 0; i < 2; i++) {
        final result = await rpc.handle(
          author: 'alice',
          value: 'world4u',
          operation: 'fetch',
          args: {'url': 'https://world4ufree.vu/page/$i/', 'init': {}},
        ) as Map<String, dynamic>;
        expect(result['status'], 200);
      }
      await repo.clearSiteAddress(_world4u);

      final entries = [for (final e in repo.log) if (e.operation == 'siteAddress') e];
      expect(entries.map((e) => e.message), [
        'Site address set: world4ufree.vu now goes to https://new3.world4ufree.watch',
        'Site address in use: requests to world4ufree.vu go to https://new3.world4ufree.watch',
        'Site address cleared: world4ufree.vu is used again',
      ], reason: 'first use is logged once, not per request');
      expect(entries.every((e) => e.author == 'alice' && e.value == 'world4u' && e.ok), isTrue);
      expect(store.sites, isEmpty);
    });
  });

  group('suggestions', () {
    test("the recorded world4ufree.vu portal points to new3.world4ufree.watch", () {
      final old = Uri.parse('https://world4ufree.vu/category/movies/page/1/');
      expect(suggestSiteFromHtml(_portal, old), Uri.parse('https://new3.world4ufree.watch'));
    });

    test('only another host carrying the same name counts', () {
      final old = Uri.parse('https://world4ufree.vu/');
      expect(suggestSiteFromHtml('<a href="https://t.me/world">t</a> <a href="https://world4ufree.vu/x">same</a>', old), isNull);
      expect(suggestSiteFromHtml('<a href="http://world4ufree.local/">lan</a>', old), isNull, reason: 'private names are skipped');
      // links count three times as much as plain mentions
      const html = 'mirror https://world4ufree.mirror.example and https://world4ufree.mirror.example again '
          '<a href="https://new5.world4ufree.watch/">site</a>';
      expect(suggestSiteFromHtml(html, old), Uri.parse('https://new5.world4ufree.watch'));
      expect(suggestSiteFromHtml(_portal, Uri.parse('https://10.0.0.1/')), isNull, reason: 'no brand');
    });

    test('the old home page is opened once, at its origin, and read', () async {
      final adapter = _Sites(_moved);
      final found = await findSiteSuggestion(Dio()..httpClientAdapter = adapter, Uri.parse('https://world4ufree.vu/category/movies/page/1/'));
      expect(found, Uri.parse('https://new3.world4ufree.watch'));
      expect(adapter.seen.map((u) => '$u'), ['https://world4ufree.vu']);
    });

    test('a redirect to the new brand host is the answer; one to a private address is not followed', () async {
      final redirect = _Sites((url) => url.host == 'world4ufree.vu'
          ? _page(301, '', {'location': ['https://new4.world4ufree.watch/home']})
          : _page(500));
      expect(await findSiteSuggestion(Dio()..httpClientAdapter = redirect, Uri.parse('https://world4ufree.vu/')),
          Uri.parse('https://new4.world4ufree.watch'));
      expect(redirect.seen, hasLength(1), reason: 'the new site is not opened');

      final private = _Sites((url) => _page(302, '', {'location': ['http://127.0.0.1/admin']}));
      expect(await findSiteSuggestion(Dio()..httpClientAdapter = private, Uri.parse('https://world4ufree.vu/')), isNull);
      expect(private.seen, hasLength(1));

      final gone = _Sites((url) => _page(404, _portal));
      expect(await findSiteSuggestion(Dio()..httpClientAdapter = gone, Uri.parse('https://world4ufree.vu/')), isNull);
      final lan = _Sites((url) => _page(200, _portal));
      expect(await findSiteSuggestion(Dio()..httpClientAdapter = lan, Uri.parse('https://world4ufree.local/')), isNull);
      expect(lan.seen, isEmpty, reason: 'a private old address is never opened');
    });
  });
}
