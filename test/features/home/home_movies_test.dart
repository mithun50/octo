import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/settings/app_settings.dart';
import 'package:octo/features/home/home_page.dart';
import 'package:octo/features/watch/movies_home.dart';
import 'package:octo/features/watch/watch_page.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/watch_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../music/music_test_support.dart';
import '../watch/fake_watch_repository.dart' show FakeWatchRepository, fakePost, fakeProvider;

/// A movie provider and a live one, each with one row of two posts.
FakeWatchRepository _watch() => FakeWatchRepository()
  ..installedList.addAll([
    fakeProvider('alpha', displayName: 'Alpha'),
    fakeProvider('durbinLive', displayName: 'DurbinLive'),
  ])
  ..catalogs['alpha'] = const [Catalog(title: 'Trending', filter: 'trending')]
  ..catalogs['durbinLive'] = const [Catalog(title: 'Sports Events', filter: '/sports')]
  ..onPosts = (p, filter, page) async => [fakePost('${p.displayName} $filter 1'), fakePost('${p.displayName} $filter 2')];

Finder get _vertical => find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;

/// Removes the page, then lets the 5 minutes pass for which a provider home is kept after its
/// last listener left, so no timer outlives the test.
Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 5, seconds: 1));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppSettings.debugReset();
  });
  tearDown(AppSettings.debugReset);

  testWidgets('in Everything mode the music home also has movies and live TV; Music mode drops them', (tester) async {
    expect(AppSettings.mode.value, AppMode.everything);
    final watch = _watch();
    await pumpMusicPage(tester, const HomePage(), overrides: [watchRepositoryProvider.overrideWithValue(watch)]);
    await pumpFor(tester, const Duration(milliseconds: 600));

    await tester.scrollUntilVisible(find.text('Movies and shows'), 300, scrollable: _vertical);
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.byType(HomeMoviesSection), findsWidgets);
    expect(find.text('From your providers'), findsOneWidget);
    expect(find.text('Alpha trending 1'), findsOneWidget);
    // live channels have their own shelf
    final moviesShelf = find.ancestor(of: find.text('Movies and shows'), matching: find.byType(ShelfView));
    expect(find.descendant(of: moviesShelf, matching: find.textContaining('DurbinLive')), findsNothing);
    await tester.scrollUntilVisible(find.text('Live TV and Sports'), 300, scrollable: _vertical);
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('DurbinLive /sports 1'), findsOneWidget);
    expect(find.text('Continue watching'), findsNothing, reason: 'nothing watched yet, so not even its gap');

    await AppSettings.setMode(AppMode.music);
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.byType(HomeMoviesSection), findsNothing);
    expect(find.text('Live TV and Sports'), findsNothing);
    expect(find.text('Alpha trending 1'), findsNothing);
    await _leave(tester);
  });

  testWidgets('in Music mode the music home never loads a provider', (tester) async {
    await AppSettings.setMode(AppMode.music);
    final watch = _watch();
    await pumpMusicPage(tester, const HomePage(), overrides: [watchRepositoryProvider.overrideWithValue(watch)]);
    await pumpFor(tester, const Duration(milliseconds: 600));
    for (var i = 0; i < 8; i++) {
      expect(find.byType(HomeMoviesSection), findsNothing, reason: 'after $i scrolls');
      await tester.drag(_vertical, const Offset(0, -400));
      await pumpFor(tester, const Duration(milliseconds: 200));
    }
    expect(watch.count('catalog'), 0);
    expect(watch.count('posts'), 0);
    await _leave(tester);
  });

  testWidgets('a movie shelf title on the music home opens the Watch page', (tester) async {
    final watch = _watch();
    await pumpMusicPage(tester, const HomePage(), overrides: [watchRepositoryProvider.overrideWithValue(watch)]);
    await pumpFor(tester, const Duration(milliseconds: 600));
    await tester.scrollUntilVisible(find.text('Movies and shows'), 300, scrollable: _vertical);
    await pumpFor(tester, const Duration(milliseconds: 300));
    await tester.tap(find.text('Movies and shows'));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.byType(WatchPage), findsOneWidget);
    expect(find.byType(MoviesHome), findsOneWidget);
    await _leave(tester);
  });
}
