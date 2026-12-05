import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/widgets.dart';
import 'package:octo/features/watch/provider_manager_page.dart';
import 'package:octo/features/watch/watch_page.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_watch_repository.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('without sources the Watch tab asks for one and opens the provider picker', (tester) async {
    usePhoneSurface(tester);
    final repo = FakeWatchRepository()
      ..manifestsByAuthor['Zenda-Cross'] = const [
        ManifestEntry(value: 'alpha', displayName: 'Alpha', version: '1.0', type: 'english'),
      ];
    await tester.pumpWidget(watchTestApp(repo, const WatchPage()));
    await pumpFor(tester, const Duration(milliseconds: 300));

    expect(find.text('Bring your own providers'), findsOneWidget);
    expect(find.text('Add source'), findsOneWidget);
    expect(find.text('GitHub user like Zenda-Cross, or a manifest URL'), findsOneWidget);

    // an empty field is refused without calling the repository
    await tester.tap(find.text('Add source'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Paste a source first'), findsOneWidget);
    expect(repo.count('addSource'), 0);

    await tester.enterText(find.byType(TextField), ' Zenda-Cross ');
    await tester.tap(find.text('Add source'));
    await pumpFor(tester, const Duration(milliseconds: 800));

    expect(repo.calls, contains('addSource Zenda-Cross'));
    expect(find.byType(ProviderManagerPage), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Install'), findsOneWidget);
  });

  testWidgets("a provider's own page shows its hero, chips, rows and a per-row retry", (tester) async {
    usePhoneSurface(tester);
    final demo = fakeProvider('demo', displayName: 'Demo');
    final other = fakeProvider('other', displayName: 'Other');
    var brokenCalls = 0;
    final repo = FakeWatchRepository()
      ..installedList.addAll([demo, other])
      ..catalogs['demo'] = const [
        Catalog(title: 'Trending', filter: 'trending'),
        Catalog(title: 'Broken row', filter: 'broken'),
      ]
      ..genreLists['demo'] = const [Catalog(title: 'Comedy', filter: 'comedy')]
      ..onPosts = (p, filter, page) async {
        if (filter == 'broken') {
          brokenCalls++;
          if (brokenCalls == 1) throw const WatchFailure(WatchFailure.providerError, 'Row exploded');
          return [fakePost('Fixed movie')];
        }
        return [
          fakePost('Movie A'),
          fakePost('Movie B'),
          // the same link again is dropped
          fakePost('Movie A copy', link: 'link-Movie A'),
        ];
      };
    // the Watch tab shows the movies home; each provider's home is this page
    await tester.pumpWidget(watchTestApp(repo, ProviderHomePage(provider: demo)));
    await pumpFor(tester, const Duration(milliseconds: 500));

    // the hero is built from the first row
    expect(find.text('Watch'), findsWidgets);
    expect(find.text('Movie A'), findsWidgets);
    // the header names the provider; the chips switch to another one
    final chips = find.byType(OctoChips);
    expect(find.descendant(of: chips, matching: find.text('Demo')), findsOneWidget);
    expect(find.descendant(of: chips, matching: find.text('Other')), findsOneWidget);
    expect(find.text('Demo'), findsNWidgets(2), reason: 'the title and the chip');
    // rows
    expect(find.text('Trending'), findsWidgets);
    expect(find.text('Movie A copy'), findsNothing);
    expect(repo.count('posts demo trending 1'), 1);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text('Broken row'), findsOneWidget);
    expect(find.text('Row exploded'), findsOneWidget);
    expect(find.text('Comedy'), findsOneWidget);
    // one broken row is not a broken provider
    expect(find.byKey(OctoChips.flagKey), findsNothing);

    await tester.tap(find.text('Retry'));
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text('Row exploded'), findsNothing);
    expect(find.text('Fixed movie'), findsOneWidget);
    expect(brokenCalls, 2);

    // picking another provider loads its home and remembers the choice
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
    await pumpFor(tester, const Duration(milliseconds: 200));
    await tester.tap(find.descendant(of: chips, matching: find.text('Other')));
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(repo.calls, contains('catalog other'));
    expect(find.text('Other has no home rows. Try search, or another provider.'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('octo.watch.selectedProvider'), 'alice/other');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed catalog is tried again by itself', (tester) async {
    usePhoneSurface(tester);
    final demo = fakeProvider('demo', displayName: 'Demo');
    final repo = _FlakyCatalogRepository(failures: 1)
      ..installedList.add(demo)
      ..catalogs['demo'] = const [Catalog(title: 'Trending', filter: 'trending')]
      ..onPosts = (p, filter, page) async => [fakePost('Movie A')];
    await tester.pumpWidget(watchTestApp(repo, const WatchPage()));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(repo.count('catalog'), 1);
    await pumpFor(tester, const Duration(milliseconds: 1200));
    expect(repo.count('catalog'), 2);
    expect(find.text('Trending'), findsWidgets);
    expect(find.text('Catalog exploded'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('when no row loads, the rows are tried 3 more times, then a plain-language card replaces them', (tester) async {
    usePhoneSurface(tester);
    final demo = fakeProvider('demo', displayName: 'Demo');
    final spare = fakeProvider('spare', displayName: 'Spare');
    var healthy = false;
    final repo = FakeWatchRepository()
      ..installedList.addAll([demo, spare])
      ..catalogs['demo'] = const [
        Catalog(title: 'Trending', filter: 'trending'),
        Catalog(title: 'Latest', filter: 'latest'),
      ]
      ..onPosts = (p, filter, page) async {
        if (!healthy) throw const WatchFailure(WatchFailure.providerError, 'Request failed with status code 503');
        return [fakePost('Movie $filter')];
      };
    await tester.pumpWidget(watchTestApp(repo, ProviderHomePage(provider: demo)));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(repo.count('posts'), 2);
    expect(find.text("Demo isn't working right now"), findsNothing);
    // 1, 2 and 4 s later (vega-app useHomePageData retryDelay)
    await pumpFor(tester, const Duration(seconds: 8));
    expect(repo.count('posts'), 8);
    // what happened in plain words, what to do, and nothing technical until Details
    expect(find.text("Demo isn't working right now"), findsOneWidget);
    expect(find.text('Its site is having trouble (error 503). Try again later, or try another provider.'), findsOneWidget);
    expect(find.textContaining('Request failed with status code 503'), findsNothing);
    expect(find.text('Trending'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Try Spare'), findsOneWidget);
    expect(find.text('Change site address'), findsNothing, reason: 'a 503 does not mean the site moved');
    expect(find.byKey(OctoChips.flagKey), findsOneWidget, reason: 'the failing provider gets a red dot');

    await tester.tap(find.text('Details'));
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(find.textContaining('Request failed with status code 503'), findsOneWidget);

    healthy = true;
    await tester.tap(find.text('Retry'));
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text("Demo isn't working right now"), findsNothing);
    expect(find.text('Movie trending'), findsWidgets);
    expect(find.byKey(OctoChips.flagKey), findsNothing, reason: 'working again');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the provider picker lists, filters, installs and offers updates', (tester) async {
    usePhoneSurface(tester);
    final repo = FakeWatchRepository()
      ..sourceList.add(ProviderSource.parse('Zenda-Cross'))
      ..manifestsByAuthor['Zenda-Cross'] = const [
        ManifestEntry(value: 'alpha', displayName: 'Alpha', version: '1.0', type: 'english'),
        ManifestEntry(value: 'beta', displayName: 'Beta', version: '2.0', type: 'anime'),
        ManifestEntry(value: 'off', displayName: 'Off', version: '1.0', disabled: true),
      ]
      ..installedList.add(fakeProvider('beta', author: 'Zenda-Cross', version: '1.5', displayName: 'Beta'));
    await tester.pumpWidget(watchTestApp(repo, const ProviderManagerPage()));
    await pumpFor(tester, const Duration(milliseconds: 300));

    expect(find.text('Zenda-Cross'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    expect(find.text('Install'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
    expect(find.text('Disabled'), findsOneWidget);
    expect(find.text('v1.5 to v2.0  Anime'), findsOneWidget);

    // the disabled provider cannot be installed
    await tester.tap(find.text('Disabled'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(repo.count('install'), 0);

    // type chips filter the list
    await tester.tap(find.text('English'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsNothing);
    await tester.tap(find.text('All'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Beta'), findsOneWidget);

    await tester.tap(find.text('Install'));
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(repo.calls, contains('install Zenda-Cross/alpha'));
    expect(find.text('Install'), findsNothing);
    expect(find.text('Installed'), findsOneWidget);

    // pull to refresh fetches the manifests again, bypassing the cache
    await tester.fling(find.text('Providers').first, const Offset(0, 400), 1000);
    await pumpFor(tester, const Duration(seconds: 2));
    expect(repo.calls, contains('manifest Zenda-Cross force=true'));
  });

  testWidgets('hidden qualities are toggled on the provider page and saved', (tester) async {
    usePhoneSurface(tester);
    final repo = FakeWatchRepository();
    await tester.pumpWidget(watchTestApp(repo, const ProviderManagerPage()));
    await pumpFor(tester, const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(find.text('Hide qualities'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('480p'));
    await pumpFor(tester, const Duration(milliseconds: 200));
    await tester.tap(find.text('720p'));
    await pumpFor(tester, const Duration(milliseconds: 200));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('octo.watch.excludedQualities'), ['480p', '720p']);
    await tester.tap(find.text('480p'));
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(prefs.getStringList('octo.watch.excludedQualities'), ['720p']);
  });
}

/// Fails the first [failures] catalog calls.
class _FlakyCatalogRepository extends FakeWatchRepository {
  _FlakyCatalogRepository({required this.failures});

  int failures;

  @override
  Future<List<Catalog>> catalog(InstalledProvider p) async {
    final rows = await super.catalog(p);
    if (failures > 0) {
      failures--;
      throw const WatchFailure(WatchFailure.network, 'Catalog exploded');
    }
    return rows;
  }
}
