import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/app/shell/octo_shell.dart';
import 'package:octo/core/design/press.dart';
import 'package:octo/core/design/widgets.dart';
import 'package:octo/features/watch/movies_home.dart';
import 'package:octo/features/watch/site_address_dialog.dart';
import 'package:octo/features/watch/watch_hero.dart';
import 'package:octo/features/watch/watch_history.dart';
import 'package:octo/features/watch/watch_page.dart';
import 'package:octo/features/watch/watch_widgets.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/watch/host/site_override.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_watch_repository.dart';

/// A surface tall enough for the whole movies home to be built at once, so the order of its
/// sections can be read from their positions.
void _useTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 9000);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

/// Three posts a row, titled "`provider` `filter` `n`".
Future<List<Post>> _posts(InstalledProvider p, String filter, int page) async => [
      for (var i = 1; i <= 3; i++) fakePost('${p.displayName} $filter $i'),
    ];

Finder _inPage(Type page, Finder matching) => find.descendant(of: find.byType(page), matching: matching);

double _top(WidgetTester tester, Finder finder) => tester.getTopLeft(finder).dy;

Finder _button(String label) => find.byWidgetPredicate((w) => w is WatchIconButton && w.label == label);

/// The chip of [label] in the first chip row, and whether it carries the red dot.
bool _flagged(WidgetTester tester, String label, {Finder? within}) {
  final chips = within == null ? find.byType(OctoChips) : find.descendant(of: within, matching: find.byType(OctoChips));
  final chip = find.ancestor(of: find.descendant(of: chips.first, matching: find.text(label)), matching: find.byType(Container)).first;
  return find.descendant(of: chip, matching: find.byKey(OctoChips.flagKey)).evaluate().isNotEmpty;
}

void main() {
  setUpAll(() => LibraryStore.inMemory = true);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the movies home mixes every provider: a hero from several, then its shelves in order', (tester) async {
    SharedPreferences.setMockInitialValues({
      WatchHistoryStore.key: jsonEncode([
        {'author': 'alice', 'provider': 'alpha', 'link': 'alpha-ep', 'type': 'movie', 'title': 'Half Watched', 'image': '', 'at': 0},
      ]),
      'octo.watch_progress.alpha-ep': jsonEncode({'p': 600000, 'd': 6000000, 't': 0}),
    });
    _useTallSurface(tester);
    final alpha = fakeProvider('alpha', displayName: 'Alpha');
    final beta = fakeProvider('beta', displayName: 'Beta');
    final anime = fakeProvider('anim', displayName: 'Animo', type: 'anime');
    final live = fakeProvider('durbinLive', displayName: 'DurbinLive');
    final repo = FakeWatchRepository()
      ..installedList.addAll([alpha, beta, anime, live])
      ..catalogs['alpha'] = const [Catalog(title: 'Trending', filter: 'trending'), Catalog(title: 'Latest', filter: 'latest')]
      ..catalogs['beta'] = const [Catalog(title: 'Popular now', filter: 'popular'), Catalog(title: 'Hindi', filter: 'hindi')]
      ..catalogs['anim'] = const [Catalog(title: 'Top Airing', filter: 'airing')]
      ..catalogs['durbinLive'] = const [
        Catalog(title: 'Sports Events', filter: '/sports'),
        Catalog(title: 'Live TV', filter: '/livetv'),
        Catalog(title: 'Football Events', filter: '/sports?cat_id=12'),
      ]
      ..genreLists['alpha'] = const [Catalog(title: 'Action', filter: 'g/action'), Catalog(title: 'Comedy', filter: 'g/comedy')]
      ..genreLists['beta'] = const [Catalog(title: 'action ', filter: 'b/action'), Catalog(title: 'Drama', filter: 'b/drama')]
      ..onPosts = _posts;
    await tester.pumpWidget(watchTestApp(repo, const WatchPage()));
    await pumpFor(tester, const Duration(milliseconds: 600));

    expect(find.byType(MoviesHome), findsOneWidget);
    expect(TabScrollRegistry.controllers[1]?.hasClients, isTrue, reason: 'scroll to top on the lit tab');
    // each provider loads only its first two rows here
    expect(repo.count('posts durbinLive /sports?cat_id=12'), 0);

    // the hero takes two posts of each general provider's hot row, then anime; live channels
    // only when nothing else has posts
    final hero = tester.widget<WatchHero>(find.byType(WatchHero));
    expect(hero.posts.map((p) => p.title), [
      'Alpha trending 1',
      'Beta popular 1',
      'Animo airing 1',
      'Alpha trending 2',
      'Beta popular 2',
      'Animo airing 2',
    ]);
    expect(hero.labels, [
      'Trending on Alpha',
      'Popular now on Beta',
      'Top Airing on Animo',
      'Trending on Alpha',
      'Popular now on Beta',
      'Top Airing on Animo',
    ]);

    // the sections, top to bottom
    final order = [
      find.text('Continue watching'),
      find.text('Trending'),
      find.text('Latest'),
      find.text('Your providers'),
      find.text('Live TV and Sports'),
      find.text('Beta'),
      find.text('Anime'),
      find.text('Genres'),
    ];
    for (final f in order) {
      expect(f, findsWidgets, reason: '$f');
    }
    final tops = [for (final f in order) _top(tester, f.last)];
    for (var i = 1; i < tops.length; i++) {
      expect(tops[i], greaterThan(tops[i - 1]), reason: '${order[i]} comes after ${order[i - 1]}');
    }
    expect(find.text('Half Watched'), findsOneWidget);
    // mixed shelves name where their posts come from
    expect(find.text('Alpha and Beta'), findsOneWidget, reason: "Trending's strapline");
    expect(find.text('Hindi'), findsOneWidget, reason: "Beta's own row, the one no other shelf used");
    expect(find.text('Beta hindi 1'), findsOneWidget);
    expect(find.text('Animo'), findsWidgets);
    // live TV and sports: DurbinLive's sports events and its channels together
    expect(find.text('DurbinLive /sports 1'), findsOneWidget);
    expect(find.text('DurbinLive /livetv 1'), findsOneWidget);
    // genres once each, whatever their case
    expect(find.text('Action'), findsOneWidget);
    expect(find.text('action '), findsNothing);
    expect(find.text('Drama'), findsOneWidget);
    // everything works, so nothing is flagged
    expect(find.text('Not working right now'), findsNothing);
    expect(find.byKey(OctoChips.flagKey), findsNothing);

    // a chip opens that provider's own page
    await tester.tap(find.descendant(of: find.byType(OctoChips), matching: find.text('Beta')));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.byType(ProviderHomePage), findsOneWidget);
    expect(_inPage(ProviderHomePage, find.text('Hindi')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a provider that fails completely does not blank the page; it gets a red dot and its card offers the next one',
      (tester) async {
    usePhoneSurface(tester);
    final broken = fakeProvider('broken', displayName: 'Broken');
    final alpha = fakeProvider('alpha', displayName: 'Alpha');
    final repo = FakeWatchRepository()
      ..installedList.addAll([broken, alpha])
      ..catalogs['broken'] = const [Catalog(title: 'Trending', filter: 'trending'), Catalog(title: 'Latest', filter: 'latest')]
      ..catalogs['alpha'] = const [Catalog(title: 'Trending', filter: 'trending'), Catalog(title: 'Latest', filter: 'latest')]
      ..onPosts = (p, filter, page) async {
        if (p.value == 'broken') {
          throw WatchFailure(
            WatchFailure.providerError,
            'Broken posts failed: HTTP 503 Service Unavailable | URL https://broken.example/$filter/page/$page/ | Request failed with status code 503',
          );
        }
        return _posts(p, filter, page);
      };
    await tester.pumpWidget(watchTestApp(repo, const WatchPage()));
    await pumpFor(tester, const Duration(milliseconds: 600));
    // Alpha shows at once while Broken is still being tried
    expect(tester.widget<WatchHero>(find.byType(WatchHero)).posts.first.title, 'Alpha trending 1');

    await pumpFor(tester, const Duration(seconds: 8));
    expect(repo.count('posts broken'), 8, reason: 'tried 3 more times first');
    final hero = tester.widget<WatchHero>(find.byType(WatchHero));
    expect(hero.posts.map((p) => p.title), everyElement(startsWith('Alpha')));
    expect(find.text('Alpha trending 1'), findsWidgets);
    // the providers sit under the first rows
    final scrollable = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;
    await tester.scrollUntilVisible(find.text('Your providers'), 200, scrollable: scrollable);
    await pumpFor(tester, const Duration(milliseconds: 100));
    expect(_flagged(tester, 'Broken'), isTrue);
    expect(_flagged(tester, 'Alpha'), isFalse);

    // the bottom of the page says which provider is not working, in plain words
    await tester.scrollUntilVisible(find.text('Not working right now'), 300, scrollable: scrollable);
    await tester.scrollUntilVisible(find.text('Its site is having trouble (error 503).'), 200, scrollable: scrollable);
    expect(find.textContaining('Request failed'), findsNothing);
    await tester.tap(find.text('Its site is having trouble (error 503).'));
    await pumpFor(tester, const Duration(milliseconds: 600));

    // its page: the card with Retry, the next working provider, and the details on request
    expect(find.byType(ProviderHomePage), findsOneWidget);
    expect(_inPage(ProviderHomePage, find.text("Broken isn't working right now")), findsOneWidget);
    expect(_inPage(ProviderHomePage, find.text('Retry')), findsOneWidget);
    expect(_inPage(ProviderHomePage, find.text('Change site address')), findsNothing);
    expect(_flagged(tester, 'Broken', within: find.byType(ProviderHomePage)), isTrue);
    await tester.tap(_inPage(ProviderHomePage, find.text('Details')));
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(_inPage(ProviderHomePage, find.textContaining('URL https://broken.example/')), findsOneWidget);

    await tester.tap(_inPage(ProviderHomePage, find.text('Try Alpha')));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(_inPage(ProviderHomePage, find.text("Broken isn't working right now")), findsNothing);
    expect(_inPage(ProviderHomePage, find.text('Alpha trending 1')), findsWidgets);
    expect(_inPage(ProviderHomePage, find.text('Alpha')), findsNWidgets(2), reason: 'the title and the chip');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('octo.watch.selectedProvider'), 'alice/alpha');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('when every provider fails the page still has a hero, the chips and the reasons', (tester) async {
    usePhoneSurface(tester);
    final only = fakeProvider('only', displayName: 'Only');
    final repo = FakeWatchRepository()
      ..installedList.add(only)
      ..catalogErrors['only'] = const WatchFailure(WatchFailure.network, 'Provider request failed (host not found)');
    await tester.pumpWidget(watchTestApp(repo, const WatchPage()));
    await pumpFor(tester, const Duration(seconds: 8));
    expect(repo.count('catalog only'), 4);
    expect(find.text("Your providers aren't answering right now"), findsOneWidget);
    expect(find.text('Your providers'), findsOneWidget);
    expect(_flagged(tester, 'Only'), isTrue);
    final scrollable = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;
    await tester.scrollUntilVisible(find.text("Its site's address no longer works, so it may have moved."), 200, scrollable: scrollable);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a moved site: the card offers a new address, the old page suggests it, and only that provider moves',
      (tester) async {
    usePhoneSurface(tester);
    final portal = File('test/watch/fixtures/world4ufree_portal.html').readAsStringSync();
    final w4u = fakeProvider('world4u', displayName: 'World4uFree');
    final mirror = fakeProvider('mirror', displayName: 'Mirror4u');
    final repo = FakeWatchRepository()
      ..installedList.addAll([w4u, mirror])
      ..catalogs['world4u'] = const [Catalog(title: 'Movies', filter: 'movies')]
      ..catalogs['mirror'] = const [Catalog(title: 'Movies', filter: 'movies')]
      ..onSuggestSite = (old) async => suggestSiteFromHtml(portal, old);
    // what the host does: the provider asks for its old site, the override may move the request
    repo.onPosts = (p, filter, page) async {
      final url = await repo.siteOverrides.rewrite(p.author, p.value, Uri.parse('https://world4ufree.vu/category/$filter/page/$page/'));
      if (url.host == 'world4ufree.vu') {
        throw WatchFailure(
          WatchFailure.providerError,
          'World4u posts failed: HTTP 404 Not Found | URL $url | Request failed with status code 404',
        );
      }
      return [fakePost('${p.displayName} $filter from ${url.host}')];
    };
    await tester.pumpWidget(watchTestApp(repo, ProviderHomePage(provider: w4u)));
    await pumpFor(tester, const Duration(seconds: 8));

    expect(find.text("World4uFree isn't working right now"), findsOneWidget);
    expect(find.text('Its site answered 404, so it may have moved. Try another provider.'), findsOneWidget);
    expect(find.text('Try Mirror4u'), findsOneWidget);
    await tester.tap(find.text('Change site address'));
    await pumpFor(tester, const Duration(milliseconds: 500));

    // the old address comes from the error; the new one is only suggested
    final fields = find.descendant(of: find.byType(SiteAddressDialog), matching: find.byType(TextField));
    String field(int i) => tester.widget<TextField>(fields.at(i)).controller!.text;
    expect(find.text('Site address for World4uFree'), findsOneWidget);
    expect(repo.calls, contains('suggestSite world4ufree.vu'));
    expect(field(0), 'world4ufree.vu');
    expect(field(1), isEmpty);
    expect(find.text('world4ufree.vu links to new3.world4ufree.watch'), findsOneWidget);
    expect(repo.siteOverrides.cached('alice', 'world4u'), isNull);

    await tester.tap(find.text('Use it'));
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(field(1), 'https://new3.world4ufree.watch');
    expect(repo.siteOverrides.cached('alice', 'world4u'), isNull, reason: 'nothing is saved before Save');

    await tester.tap(find.text('Save'));
    await pumpFor(tester, const Duration(seconds: 1));
    expect(find.byType(SiteAddressDialog), findsNothing);
    expect(repo.siteOverrides.cached('alice', 'world4u')?.to, Uri.parse('https://new3.world4ufree.watch'));
    expect(find.text("World4uFree isn't working right now"), findsNothing);
    expect(find.text('World4uFree movies from new3.world4ufree.watch'), findsWidgets);
    expect(find.byKey(OctoChips.flagKey), findsNothing);
    expect(
      [for (final e in repo.log) if (e.operation == 'siteAddress' && e.value == 'world4u') e.message],
      contains('Site address set: world4ufree.vu now goes to https://new3.world4ufree.watch'),
    );

    // the other provider on the same old site is not moved
    await tester.tap(find.descendant(of: find.byType(OctoChips), matching: find.text('Mirror4u')));
    await pumpFor(tester, const Duration(seconds: 8));
    expect(find.text("Mirror4u isn't working right now"), findsOneWidget);
    expect(repo.siteOverrides.cached('alice', 'mirror'), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a site address saved on the Providers page reloads that provider on the movies home', (tester) async {
    usePhoneSurface(tester);
    final portal = File('test/watch/fixtures/world4ufree_portal.html').readAsStringSync();
    final w4u = fakeProvider('world4u', displayName: 'World4uFree');
    final repo = FakeWatchRepository()
      ..sourceList.add(ProviderSource.parse('alice'))
      ..manifestsByAuthor['alice'] = const [ManifestEntry(value: 'world4u', displayName: 'World4uFree', version: '1.0')]
      ..installedList.add(w4u)
      ..catalogs['world4u'] = const [Catalog(title: 'Movies', filter: 'movies')]
      ..onSuggestSite = (old) async => suggestSiteFromHtml(portal, old);
    repo.onPosts = (p, filter, page) async {
      final url = await repo.siteOverrides.rewrite(p.author, p.value, Uri.parse('https://world4ufree.vu/category/$filter/page/$page/'));
      if (url.host == 'world4ufree.vu') {
        throw WatchFailure(WatchFailure.providerError, 'World4u posts failed: HTTP 404 | URL $url | Request failed with status code 404');
      }
      return [fakePost('${p.displayName} $filter from ${url.host}')];
    };
    await tester.pumpWidget(watchTestApp(repo, const WatchPage()));
    await pumpFor(tester, const Duration(seconds: 8));
    expect(_flagged(tester, 'World4uFree'), isTrue);
    final catalogCalls = repo.count('catalog world4u');

    await tester.tap(_button('Providers'));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text('Not working right now'), findsWidgets);
    await tester.tap(_button('Site address for World4uFree'));
    await pumpFor(tester, const Duration(milliseconds: 500));
    await tester.tap(find.text('Use it'));
    await pumpFor(tester, const Duration(milliseconds: 200));
    await tester.tap(find.text('Save'));
    await pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Site: new3.world4ufree.watch'), findsOneWidget);

    await tester.tap(find.byWidgetPredicate((w) => w is PressBounce && w.semanticLabel == 'Back').first);
    await pumpFor(tester, const Duration(seconds: 1));
    expect(repo.count('catalog world4u'), greaterThan(catalogCalls), reason: 'loaded again from the new address');
    expect(tester.widget<WatchHero>(find.byType(WatchHero)).posts.first.title, 'World4uFree movies from new3.world4ufree.watch');
    expect(find.byKey(OctoChips.flagKey), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the header scrim darkens as the page scrolls', (tester) async {
    usePhoneSurface(tester);
    expect(HeaderScrim.opacityAt(0, 200), 0);
    expect(HeaderScrim.opacityAt(50, 200), 0.25);
    expect(HeaderScrim.opacityAt(500, 200), 1);
    expect(HeaderScrim.opacityAt(-20, 200), 0, reason: 'overscroll at the top');

    final repo = FakeWatchRepository()
      ..installedList.add(fakeProvider('alpha', displayName: 'Alpha'))
      ..catalogs['alpha'] = const [Catalog(title: 'Trending', filter: 'trending'), Catalog(title: 'Latest', filter: 'latest')]
      ..onPosts = _posts;
    await tester.pumpWidget(watchTestApp(repo, const WatchPage()));
    await pumpFor(tester, const Duration(milliseconds: 600));
    final scroll = TabScrollRegistry.controllers[1]!;
    double opacity() => tester.widget<Opacity>(find.byKey(HeaderScrim.scrollLayerKey)).opacity;

    expect(opacity(), 0);
    final seen = <double>[];
    for (final offset in [40.0, 80.0, 160.0, 400.0]) {
      scroll.jumpTo(offset);
      await tester.pump();
      seen.add(opacity());
    }
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], greaterThan(seen[i - 1]), reason: 'at ${seen.length} offsets: $seen');
    }
    expect(seen.first, greaterThan(0));
    expect(seen.last, 1);
    scroll.jumpTo(0);
    await tester.pump();
    expect(opacity(), 0);
    await tester.pumpWidget(const SizedBox());
  });
}
