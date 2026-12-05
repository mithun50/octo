import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/theme.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/sandbox/provider_runtime.dart';
import 'package:octo/watch/store/watch_store.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:octo/watch/watch_providers.dart';
import 'package:octo/watch/watch_repository.dart';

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
      throw UnimplementedError('the fake repository answers every call itself');
}

/// A [WatchRepository] whose answers the test sets; it records every call in [calls].
class FakeWatchRepository extends WatchRepository {
  FakeWatchRepository() : super(store: MemoryWatchStore(), runtime: _NoRuntime(), dio: Dio());

  final sourceList = <ProviderSource>[];
  final manifestsByAuthor = <String, List<ManifestEntry>>{};
  final installedList = <InstalledProvider>[];
  final catalogs = <String, List<Catalog>>{};
  final genreLists = <String, List<Catalog>>{};

  /// Thrown by [catalog] for these provider values.
  final catalogErrors = <String, Object>{};
  final calls = <String>[];

  Future<List<Post>> Function(InstalledProvider p, String filter, int page) onPosts = (_, _, _) async => const [];
  Future<List<Post>> Function(InstalledProvider p, String query) onSearch = (_, _) async => const [];
  Future<Info> Function(InstalledProvider p, String link) onMeta =
      (_, _) async => throw const WatchFailure(WatchFailure.notFound, 'no meta');
  Future<List<EpisodeLink>> Function(InstalledProvider p, String url) onEpisodes = (_, _) async => const [];
  Future<List<VideoStream>> Function(InstalledProvider p, String link) onStreams = (_, _) async => const [];

  /// What [suggestSiteAddress] finds on an old site's home page; nothing by default, so no
  /// test touches the network.
  Future<Uri?> Function(Uri oldSite) onSuggestSite = (_) async => null;

  int count(String prefix) => calls.where((c) => c.startsWith(prefix)).length;

  @override
  Future<List<ProviderSource>> sources() async => List.of(sourceList);

  @override
  Future<ProviderSource> addSource(String input) async {
    calls.add('addSource $input');
    final source = ProviderSource.parse(input);
    sourceList
      ..removeWhere((s) => s.author == source.author)
      ..add(source);
    return source;
  }

  @override
  Future<void> removeSource(String author) async {
    calls.add('removeSource $author');
    sourceList.removeWhere((s) => s.author == author);
  }

  @override
  Future<List<ManifestEntry>> manifest(String author, {bool force = false}) async {
    calls.add('manifest $author force=$force');
    return manifestsByAuthor[author] ?? const [];
  }

  @override
  Future<List<InstalledProvider>> installed() async => List.of(installedList);

  @override
  Future<InstalledProvider> install(String author, ManifestEntry entry) async {
    calls.add('install $author/${entry.value}');
    final p = fakeProvider(entry.value, author: author, version: entry.version, displayName: entry.displayName);
    installedList
      ..removeWhere((i) => i.author == author && i.value == entry.value)
      ..add(p);
    return p;
  }

  @override
  Future<void> uninstall(InstalledProvider p) async {
    calls.add('uninstall ${p.id}');
    installedList.removeWhere((i) => i.author == p.author && i.value == p.value);
  }

  @override
  Future<List<Catalog>> catalog(InstalledProvider p) async {
    calls.add('catalog ${p.value}');
    final error = catalogErrors[p.value];
    if (error != null) throw error;
    return catalogs[p.value] ?? const [];
  }

  @override
  Future<List<Catalog>> genres(InstalledProvider p) async => genreLists[p.value] ?? const [];

  @override
  Future<List<Post>> posts(InstalledProvider p, String filter, int page, {WatchCancel? cancel}) {
    calls.add('posts ${p.value} $filter $page');
    return onPosts(p, filter, page);
  }

  @override
  Future<List<Post>> search(InstalledProvider p, String query, int page, {WatchCancel? cancel}) {
    calls.add('search ${p.value} $query');
    return onSearch(p, query);
  }

  @override
  Future<Info> meta(InstalledProvider p, String link, {WatchCancel? cancel}) {
    calls.add('meta ${p.value} $link');
    return onMeta(p, link);
  }

  @override
  Future<List<EpisodeLink>> episodes(InstalledProvider p, String url, {WatchCancel? cancel}) {
    calls.add('episodes ${p.value} $url');
    return onEpisodes(p, url);
  }

  @override
  Future<List<VideoStream>> streams(InstalledProvider p, String link, String type, {WatchCancel? cancel}) {
    calls.add('streams ${p.value} $link $type');
    return onStreams(p, link);
  }

  @override
  Future<Uri?> suggestSiteAddress(Uri oldSite) {
    calls.add('suggestSite ${oldSite.host}');
    return onSuggestSite(oldSite);
  }
}

InstalledProvider fakeProvider(String value, {String author = 'alice', String version = '1.0', String? displayName, String type = 'global'}) =>
    InstalledProvider(
      author: author,
      value: value,
      displayName: displayName ?? value,
      version: version,
      type: type,
      icon: '',
      hasSettings: false,
      modules: const ['posts', 'meta', 'stream', 'catalog', 'episodes'],
    );

/// Images are left empty so no test touches the network or the image cache plugins.
Post fakePost(String title, {String? link}) => Post(title: title, link: link ?? 'link-$title', image: '');

/// A phone-sized surface (1080x2400 at 2.625, as the reference device).
void usePhoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

/// [child] inside a ProviderScope using [repo], a themed MaterialApp and a Scaffold.
Widget watchTestApp(FakeWatchRepository repo, Widget child) => ProviderScope(
      overrides: [watchRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(theme: octoTheme(), home: Scaffold(body: child)),
    );

/// Pumps frames for [total] in 50 ms steps (spinners never settle, so no pumpAndSettle).
Future<void> pumpFor(WidgetTester tester, Duration total) async {
  const step = Duration(milliseconds: 50);
  for (var t = Duration.zero; t < total; t += step) {
    await tester.pump(step);
  }
}
