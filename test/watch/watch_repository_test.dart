import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/host/cookie_jar.dart';
import 'package:octo/watch/host/provider_kv.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/sandbox/provider_runtime.dart';
import 'package:octo/watch/store/watch_store.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:octo/watch/watch_repository.dart';

class ProviderCall {
  ProviderCall(this.author, this.value, this.moduleCode, this.exportName, this.args);
  final String author;
  final String value;
  final String moduleCode;
  final String? exportName;
  final Map<String, dynamic> args;
}

/// Answers provider calls from [handler] and records them.
class FakeRuntime implements ProviderRuntime, ProviderStateOwner {
  FakeRuntime(this.handler);

  dynamic Function(ProviderCall call) handler;
  final calls = <ProviderCall>[];
  final cleared = <String>[];

  @override
  Future<dynamic> invoke({
    required String author,
    required String value,
    required String moduleCode,
    String? exportName,
    Map<String, dynamic> args = const {},
    WatchCancel? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final call = ProviderCall(author, value, moduleCode, exportName, args);
    calls.add(call);
    // The real sandbox returns JSON-round-tripped data.
    return jsonDecode(jsonEncode(handler(call)));
  }

  @override
  void clearProviderState(String author, String value) => cleared.add('$author/$value');
}

/// Serves files from [files] (path -> body or status) and records requests.
class _FakeHttp implements HttpClientAdapter {
  _FakeHttp(this.files);
  final Map<String, Object> files;
  final requests = <RequestOptions>[];
  int Function(String path, int seenBefore)? statusFor;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    final path = options.uri.path;
    final value = files[path];
    if (value is String) {
      return ResponseBody.fromString(value, 200);
    }
    if (value is String Function(int)) {
      final n = requests.where((r) => r.uri.path == path).length;
      return ResponseBody.fromString(value(n), 200);
    }
    return ResponseBody.fromString('not found', value is int ? value : 404);
  }

  @override
  void close({bool force = false}) {}
}

const _base = '/Zenda-Cross/vega-providers/main';

String _module(String value, String version, String body) =>
    '// @vega-provider $value\n// @vega-version $version\n$body';

final _manifest = jsonEncode([
  {'display_name': 'Internet Archive', 'value': 'internetArchive', 'version': '1.2', 'icon': 'i.png', 'type': 'english', 'hasSettings': true},
  {'display_name': 'Off', 'value': 'off', 'version': '1.0', 'disabled': true},
  {'value': 'bad path', 'version': '1'},
  {'display_name': 'Pathy', 'value': 'pathy', 'version': '2.0', 'path': 'builds/pathy'},
]);

void main() {
  late MemoryWatchStore store;
  late _FakeHttp http;
  late FakeRuntime runtime;
  late WatchRepository repo;
  late DateTime now;

  InstalledProvider provider({String value = 'demo', List<String> modules = const ['posts', 'meta', 'stream', 'catalog', 'episodes']}) =>
      InstalledProvider(
        author: 'alice',
        value: value,
        displayName: value,
        version: '1.0',
        type: 'global',
        icon: '',
        hasSettings: false,
        modules: modules,
      );

  setUp(() async {
    store = MemoryWatchStore();
    http = _FakeHttp({'$_base/manifest.json': _manifest});
    runtime = FakeRuntime((_) => null);
    now = DateTime.utc(2026, 1, 1);
    repo = WatchRepository(
      store: store,
      runtime: runtime,
      dio: Dio()..httpClientAdapter = http,
      clock: () => now,
    );
    await store.writeModules('alice', 'demo', '1.0', {
      for (final m in ['posts', 'meta', 'stream', 'catalog', 'episodes']) m: '/* $m */',
    });
  });

  group('provider calls', () {
    test('posts: calls getPosts with filter, page, providerValue and commonHeaders', () async {
      runtime.handler = (_) => [
        {'title': 'A', 'link': 'a', 'image': 'https://i/a.jpg', 'provider': 'spoofed'},
        {'title': 'B', 'link': '', 'image': 'x'},
        {'title': 'C', 'link': 'c', 'image': 'https://i/c.jpg', 'cornerTag': 1968},
      ];
      final posts = await repo.posts(provider(), 'trending', 2);
      expect(posts.map((p) => p.title), ['A', 'C']);
      expect(posts.every((p) => p.provider == 'demo'), isTrue);
      expect(posts.last.cornerTag, '1968');
      final call = runtime.calls.single;
      expect(call.moduleCode, '/* posts */');
      expect(call.exportName, 'getPosts');
      expect(call.args['filter'], 'trending');
      expect(call.args['page'], 2);
      expect(call.args['providerValue'], 'demo');
      expect((call.args['commonHeaders'] as Map)['User-Agent'], contains('Android'));
      final entry = repo.log.single;
      expect(entry.operation, 'getPosts');
      expect(entry.count, 2);
      expect(entry.issues, ['[1].link: link must be a non-empty string']);
    });

    test('search: getSearchPosts with searchQuery', () async {
      runtime.handler = (_) => [];
      expect(await repo.search(provider(), 'night', 1), isEmpty);
      expect(runtime.calls.single.exportName, 'getSearchPosts');
      expect(runtime.calls.single.args['searchQuery'], 'night');
      expect(runtime.calls.single.args['providerValue'], 'demo');
    });

    test('a non-array result fails with the vega-app message', () async {
      runtime.handler = (_) => {'oops': true};
      await expectLater(
        repo.posts(provider(), 'x', 1),
        throwsA(isA<WatchFailure>()
            .having((f) => f.code, 'code', WatchFailure.invalidResult)
            .having((f) => f.message, 'message', 'Provider demo getPosts returned object, expected an array')),
      );
      expect(repo.log.single.errorCode, WatchFailure.invalidResult);
    });

    test('meta: getMeta({link, provider}) and validation', () async {
      runtime.handler = (_) => {
        'title': 'T',
        'type': 'series',
        'linkList': [
          {'title': 'Season 1', 'episodesLink': 'eps1'},
          {'title': ''},
        ],
      };
      final info = await repo.meta(provider(), 'https://site/x');
      expect(info.linkList.single.episodesLink, 'eps1');
      expect(runtime.calls.single.exportName, 'getMeta');
      expect(runtime.calls.single.args['link'], 'https://site/x');
      expect(runtime.calls.single.args['provider'], 'demo');

      runtime.handler = (_) => {'title': 'T', 'linkList': []};
      await expectLater(
        repo.meta(provider(), 'x'),
        throwsA(isA<WatchFailure>().having((f) => f.message, 'message', 'Provider demo getMeta returned no type')),
      );
    });

    test('episodes: getEpisodes({url}); missing module fails', () async {
      runtime.handler = (_) => [
        {'title': 'E1', 'link': 'e1'},
        {'link': 'e2'},
      ];
      final episodes = await repo.episodes(provider(), 'eps1');
      expect(episodes.single.link, 'e1');
      expect(runtime.calls.single.args, containsPair('url', 'eps1'));

      await store.writeModules('alice', 'nomod', '1.0', {'posts': '1'});
      await expectLater(
        repo.episodes(provider(value: 'nomod'), 'x'),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.notFound)),
      );
    });

    test('streams: validation, DRM and jar cookies', () async {
      final jar = ProviderCookieJar.forStore(store);
      await jar.setCookie('alice', Uri.parse('https://cdn.example.com/'), 'token=abc; Domain=example.com');
      runtime.handler = (_) => [
        {'server': 'A', 'link': 'https://cdn.example.com/a.m3u8', 'type': 'm3u8'},
        {'server': 'B', 'link': 'https://cdn.example.com/b.m3u8', 'type': 'm3u8', 'headers': {'cookie': 'own=1'}},
        {'server': 'C', 'link': 'magnet:?xt=urn:btih:x', 'type': 'torrent'},
        {'server': 'D', 'link': 'https://other.net/d.mpd', 'type': 'mpd', 'drm': {'type': 'widevine', 'licenseServer': 'https://lic/x'}},
        {'server': 'E', 'link': 'https://other.net/e.mpd', 'type': 'mpd', 'drm': {'type': 'widevine'}},
        {'server': '', 'link': 'x', 'type': 'mp4'},
      ];
      final streams = await repo.streams(provider(), 'link-1', 'movie');
      expect(streams.map((s) => s.server), ['A', 'B', 'C', 'D']);
      expect(streams[0].headers['Cookie'], 'token=abc');
      expect(streams[1].headers, {'cookie': 'own=1'});
      expect(streams[2].headers, isEmpty);
      expect(streams[3].headers, isEmpty);
      expect(streams[3].drm?['licenseServer'], 'https://lic/x');
      final call = runtime.calls.single;
      expect(call.exportName, 'getStream');
      expect(call.args['link'], 'link-1');
      expect(call.args['type'], 'movie');
      expect(call.args['isDownload'], false);
      expect(repo.log.single.issues.length, 2);
    });

    test('catalog and genres read the exports of one catalog call', () async {
      runtime.handler = (call) {
        expect(call.exportName, isNull);
        return {
          'catalog': [
            {'title': 'Popular', 'filter': 'popular'},
            {'title': 'Bad'},
          ],
          'genres': [
            {'title': 'Drama', 'filter': 'drama'},
          ],
        };
      };
      final p = provider();
      expect((await repo.catalog(p)).map((c) => c.filter), ['popular']);
      expect((await repo.genres(p)).map((c) => c.filter), ['drama']);
      expect(runtime.calls.length, 1, reason: 'the catalog module ran once');
      expect(runtime.calls.single.moduleCode, '/* catalog */');

      now = now.add(const Duration(minutes: 6));
      await repo.catalog(p);
      expect(runtime.calls.length, 2, reason: 'the cache lasts 5 minutes');
    });

    test('catalog: a missing export is empty, a non-array fails', () async {
      runtime.handler = (_) => {'catalog': 'nope'};
      await expectLater(
        repo.catalog(provider()),
        throwsA(isA<WatchFailure>().having((f) => f.message, 'message', 'Provider demo catalog returned string, expected an array')),
      );
      expect(await repo.genres(provider()), isEmpty);
    });

    test('errors that are not WatchFailures become provider_error', () async {
      runtime.handler = (_) => throw StateError('internal');
      await expectLater(
        repo.posts(provider(), 'x', 1),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.providerError)),
      );
    });

    test('the log keeps the last 500 calls', () async {
      runtime.handler = (_) => [];
      for (var i = 0; i < 505; i++) {
        await repo.posts(provider(), 'f$i', 1);
      }
      expect(repo.log.length, 500);
    });

    test('a cancelled handle fails without calling the provider', () async {
      await expectLater(
        repo.posts(provider(), 'x', 1, cancel: WatchCancel()..cancel()),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.cancelled)),
      );
      expect(runtime.calls, isEmpty);
    });
  });

  group('sources and manifests', () {
    test('addSource validates by fetching the manifest', () async {
      final source = await repo.addSource('Zenda-Cross');
      expect(source.author, 'Zenda-Cross');
      expect((await repo.sources()).single, source);
      final forced = http.requests.single.uri;
      expect(forced.queryParameters['t'], '${now.millisecondsSinceEpoch}');
      expect(http.requests.single.headers['Cache-Control'], 'no-cache');

      await expectLater(
        repo.addSource('not a source!'),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.invalidSource)),
      );
      await expectLater(
        repo.addSource('nobody'),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.notFound)),
      );
      expect((await repo.sources()).length, 1);
    });

    test('manifest parses entries, skips invalid ones and caches for 24 h', () async {
      await repo.addSource('Zenda-Cross');
      http.requests.clear();
      final entries = await repo.manifest('Zenda-Cross');
      expect(entries.map((e) => e.value), ['internetArchive', 'off', 'pathy']);
      expect(entries.first.displayName, 'Internet Archive');
      expect(entries.first.type, 'english');
      expect(http.requests, isEmpty, reason: 'served from the cache');

      now = now.add(const Duration(hours: 25));
      await repo.manifest('Zenda-Cross');
      expect(http.requests.single.uri.queryParameters.containsKey('t'), isFalse);

      await repo.manifest('Zenda-Cross', force: true);
      expect(http.requests.last.uri.queryParameters.containsKey('t'), isTrue);
    });

    test('manifest falls back to the cache on error and maps rate limiting', () async {
      await repo.addSource('Zenda-Cross');
      http.files['$_base/manifest.json'] = 429;
      expect((await repo.manifest('Zenda-Cross', force: true)).length, 3);

      await repo.removeSource('Zenda-Cross');
      expect(await repo.sources(), isEmpty);
      await expectLater(
        repo.addSource('Zenda-Cross'),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.rateLimited)),
      );
      await expectLater(
        repo.manifest('Zenda-Cross'),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.notFound)),
      );
    });

    test('a manifest that is not an array is rejected', () async {
      http.files['$_base/manifest.json'] = '{"providers": []}';
      await expectLater(
        repo.addSource('Zenda-Cross'),
        throwsA(isA<WatchFailure>().having((f) => f.message, 'message', 'The manifest is object, expected an array')),
      );
    });
  });

  group('install', () {
    late ManifestEntry entry;

    setUp(() async {
      await repo.addSource('Zenda-Cross');
      entry = (await repo.manifest('Zenda-Cross')).first;
      for (final m in ['posts', 'meta', 'stream', 'catalog', 'settings']) {
        http.files['$_base/dist/internetArchive/$m.js'] = _module('internetArchive', '1.2', '/* $m */');
      }
    });

    test('downloads required and optional modules with cache busting', () async {
      final installed = await repo.install('Zenda-Cross', entry);
      expect(installed.version, '1.2');
      expect(installed.modules, ['posts', 'meta', 'stream', 'catalog', 'settings']);
      expect(installed.hasEpisodes, isFalse);
      expect(installed.type, 'english');
      expect(await repo.installed(), [installed]);
      expect(await store.readModule('Zenda-Cross', 'internetArchive', '1.2', 'meta'), contains('/* meta */'));
      final moduleRequests = http.requests.where((r) => r.uri.path.endsWith('.js')).toList();
      expect(moduleRequests.length, 6);
      for (final r in moduleRequests) {
        expect(r.uri.queryParameters['v'], '1.2');
        expect(r.uri.queryParameters['t'], '${now.millisecondsSinceEpoch}-1');
      }
      expect(repo.log.last.operation, 'install');
    });

    test('a stale stamp is retried once, then fails with version_mismatch', () async {
      http.files['$_base/dist/internetArchive/meta.js'] =
          (int n) => _module('internetArchive', n == 1 ? '1.1' : '1.2', '/* meta */');
      final installed = await repo.install('Zenda-Cross', entry);
      expect(installed.version, '1.2');
      final metaRequests = http.requests.where((r) => r.uri.path.endsWith('/meta.js')).toList();
      expect(metaRequests.map((r) => r.uri.queryParameters['t']), ['${now.millisecondsSinceEpoch}-1', '${now.millisecondsSinceEpoch}-2']);

      http.files['$_base/dist/internetArchive/meta.js'] = _module('internetArchive', '1.1', '/* meta */');
      await expectLater(
        repo.install('Zenda-Cross', entry),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.versionMismatch)),
      );
    });

    test('a module stamped for another provider counts as a mismatch', () async {
      http.files['$_base/dist/internetArchive/posts.js'] = _module('other', '1.2', '');
      await expectLater(
        repo.install('Zenda-Cross', entry),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.versionMismatch)),
      );
    });

    test('mixing stamped and unstamped modules fails', () async {
      http.files['$_base/dist/internetArchive/stream.js'] = '/* unstamped */';
      await expectLater(
        repo.install('Zenda-Cross', entry),
        throwsA(isA<WatchFailure>().having((f) => f.message, 'message', contains('mixes stamped and unstamped'))),
      );
      expect(await repo.installed(), isEmpty);
    });

    test('a missing required module or an optional module error fails', () async {
      http.files.remove('$_base/dist/internetArchive/catalog.js');
      await expectLater(
        repo.install('Zenda-Cross', entry),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.notFound)),
      );
      http.files['$_base/dist/internetArchive/catalog.js'] = _module('internetArchive', '1.2', '');
      http.files['$_base/dist/internetArchive/episodes.js'] = 500;
      await expectLater(
        repo.install('Zenda-Cross', entry),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.network)),
      );
      http.files['$_base/dist/internetArchive/episodes.js'] = 410;
      expect((await repo.install('Zenda-Cross', entry)).hasEpisodes, isFalse);
    });

    test('modules over 2,000,000 bytes are rejected', () async {
      http.files['$_base/dist/internetArchive/posts.js'] = _module('internetArchive', '1.2', 'x' * 2000000);
      await expectLater(
        repo.install('Zenda-Cross', entry),
        throwsA(isA<WatchFailure>().having((f) => f.message, 'message', 'The posts module is too large')),
      );
    });

    test('a manifest path is used for the files URL', () async {
      final pathy = (await repo.manifest('Zenda-Cross')).firstWhere((e) => e.value == 'pathy');
      for (final m in ['posts', 'meta', 'stream', 'catalog']) {
        http.files['$_base/builds/pathy/$m.js'] = '/* $m */';
      }
      final installed = await repo.install('Zenda-Cross', pathy);
      expect(installed.modules, ['posts', 'meta', 'stream', 'catalog']);
    });

    test('disabled providers cannot be installed', () async {
      final off = (await repo.manifest('Zenda-Cross')).firstWhere((e) => e.value == 'off');
      await expectLater(
        repo.install('Zenda-Cross', off),
        throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.providerDisabled)),
      );
    });

    test('an update replaces code and version and deletes the old folder', () async {
      await repo.install('Zenda-Cross', entry);
      final next = ManifestEntry.tryParse({...entry.toJson(), 'version': '1.3'})!;
      for (final m in ['posts', 'meta', 'stream', 'catalog']) {
        http.files['$_base/dist/internetArchive/$m.js'] = _module('internetArchive', '1.3', '/* $m 1.3 */');
      }
      http.files.remove('$_base/dist/internetArchive/settings.js');
      final updated = await repo.install('Zenda-Cross', next);
      expect((await repo.installed()).single.version, '1.3');
      expect(updated.modules, isNot(contains('settings')));
      expect(await store.readModule('Zenda-Cross', 'internetArchive', '1.2', 'posts'), isNull);
      expect(await store.readModule('Zenda-Cross', 'internetArchive', '1.3', 'posts'), contains('1.3'));
    });

    test('uninstall deletes modules, kv data and in-memory state', () async {
      final installed = await repo.install('Zenda-Cross', entry);
      final kv = ProviderKvStore.forStore(store);
      await kv.set('Zenda-Cross', 'internetArchive', 'sort', hasValue: true, data: 'new');
      await kv.set('Zenda-Cross', 'other', 'sort', hasValue: true, data: 'keep');
      await repo.uninstall(installed);
      expect(await repo.installed(), isEmpty);
      expect(await store.readModule('Zenda-Cross', 'internetArchive', '1.2', 'posts'), isNull);
      expect((await kv.get('Zenda-Cross', 'internetArchive', 'sort')).found, isFalse);
      expect((await kv.get('Zenda-Cross', 'other', 'sort')).data, 'keep');
      expect(runtime.cleared, ['Zenda-Cross/internetArchive']);
    });
  });
}
