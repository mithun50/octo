import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/widgets.dart';
import 'package:octo/features/watch/details_page.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_watch_repository.dart';

void main() {
  setUpAll(() => LibraryStore.inMemory = true);

  testWidgets('a movie shows its details, link groups and the watchlist toggle', (tester) async {
    SharedPreferences.setMockInitialValues({});
    usePhoneSurface(tester);
    final p = fakeProvider('demo');
    final repo = FakeWatchRepository()
      ..onMeta = (_, link) async => const Info(
            title: 'Big Movie',
            type: 'movie',
            synopsis: 'A long story about a big movie.',
            rating: '7.9',
            tags: ['Action', '2021'],
            cast: ['Ann', 'Bob'],
            linkList: [
              LinkGroup(title: '1080p', quality: '1080', directLinks: [DirectLink(title: 'Movie', link: 'movie-1080')]),
              LinkGroup(title: '720p', quality: '720', directLinks: [DirectLink(title: 'Movie', link: 'movie-720')]),
            ],
          );
    await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: p, link: 'movie-page', title: 'Big Movie')));
    await pumpFor(tester, const Duration(milliseconds: 400));

    expect(repo.calls, contains('meta demo movie-page'));
    expect(find.text('Big Movie'), findsOneWidget);
    expect(find.text('Movie'), findsOneWidget); // the type label
    expect(find.text('2021'), findsWidgets); // year from the tags, and the tag itself
    expect(find.text('7.9'), findsOneWidget);
    expect(find.text('A long story about a big movie.'), findsOneWidget);
    expect(find.text('Ann, Bob'), findsOneWidget);
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('720p'), findsOneWidget);
    // movies have no season chips
    expect(find.byType(OctoChips), findsNothing);

    final container = ProviderScope.containerOf(tester.element(find.byType(DetailsPage)));
    expect(container.read(libraryProvider).watchlist, isEmpty);
    await tester.tap(find.byIcon(Icons.bookmark_add_outlined));
    await pumpFor(tester, const Duration(milliseconds: 300));
    final saved = container.read(libraryProvider).watchlist.single;
    expect(saved.key, 'alice|demo|movie-page');
    expect(saved.title, 'Big Movie');
    expect(find.byIcon(Icons.bookmark_added_rounded), findsOneWidget);
  });

  testWidgets('a series shows season chips and fetches episodes once per season', (tester) async {
    SharedPreferences.setMockInitialValues({
      // the pilot is 90% watched
      'octo.watch_progress.series-s1e1': jsonEncode({'p': 900000, 'd': 1000000, 't': 0}),
    });
    usePhoneSurface(tester);
    final p = fakeProvider('demo');
    final repo = FakeWatchRepository()
      ..onMeta = ((_, link) async => const Info(
            title: 'Some Show',
            type: 'series',
            linkList: [
              LinkGroup(title: 'Season 1', episodesLink: 'series-s1'),
              LinkGroup(title: 'Season 2', directLinks: [DirectLink(title: 'S2 Opener', link: 'series-s2e1')]),
            ],
          ))
      ..onEpisodes = (_, url) async => const [
            EpisodeLink(title: 'Pilot', link: 'series-s1e1', description: 'It begins'),
            EpisodeLink(title: 'Second', link: 'series-s1e2'),
          ];
    await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: p, link: 'series-page')));
    await pumpFor(tester, const Duration(milliseconds: 400));

    expect(find.text('Some Show'), findsOneWidget);
    expect(find.text('Series'), findsOneWidget);
    expect(find.text('Seasons'), findsOneWidget);
    expect(find.text('Season 1'), findsOneWidget);
    expect(find.text('Season 2'), findsOneWidget);
    expect(find.text('Pilot'), findsOneWidget);
    expect(find.text('It begins'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);
    expect(repo.count('episodes demo series-s1'), 1);
    // the watched pilot carries the mark
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

    await tester.tap(find.text('Season 2'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('S2 Opener'), findsOneWidget);
    expect(find.text('Pilot'), findsNothing);

    await tester.tap(find.text('Season 1'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('Pilot'), findsOneWidget);
    expect(repo.count('episodes'), 1);
  });

  testWidgets('a failed getMeta is tried once more by itself', (tester) async {
    SharedPreferences.setMockInitialValues({});
    usePhoneSurface(tester);
    var attempts = 0;
    final repo = FakeWatchRepository()
      ..onMeta = (_, link) async {
        attempts++;
        if (attempts == 1) throw const WatchFailure(WatchFailure.network, 'Could not reach demo.example (connectionError)');
        return const Info(title: 'Second try', type: 'movie');
      };
    await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: fakeProvider('demo'), link: 'once-page', title: 'Once')));
    await pumpFor(tester, const Duration(milliseconds: 400));
    // vega-app useContentInfo retries once after 1 s; nothing is shown as failed meanwhile
    expect(find.text('Could not reach demo.example (connectionError)'), findsNothing);
    await pumpFor(tester, const Duration(milliseconds: 1000));
    expect(find.text('Second try'), findsOneWidget);
    expect(attempts, 2);
  });

  testWidgets('a getMeta that keeps failing shows what went wrong and retries on tap', (tester) async {
    SharedPreferences.setMockInitialValues({});
    usePhoneSurface(tester);
    var attempts = 0;
    final repo = FakeWatchRepository()
      ..onMeta = (_, link) async {
        attempts++;
        if (attempts <= 2) throw const WatchFailure(WatchFailure.providerError, 'Provider demo getMeta failed');
        return const Info(title: 'Back again', type: 'movie');
      };
    await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: fakeProvider('demo'), link: 'flaky-page', title: 'Flaky')));
    await pumpFor(tester, const Duration(milliseconds: 1400));
    expect(attempts, 2);
    expect(find.text("Couldn't load the details"), findsOneWidget);
    expect(find.text('The provider failed'), findsOneWidget);
    expect(find.text('Provider demo getMeta failed'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('Back again'), findsOneWidget);
    expect(find.text('The provider listed nothing to play'), findsOneWidget);
    expect(attempts, 3);
  });

  testWidgets('episodes are tried 2 more times before the season shows an error', (tester) async {
    SharedPreferences.setMockInitialValues({});
    usePhoneSurface(tester);
    var attempts = 0;
    final repo = FakeWatchRepository()
      ..onMeta = ((_, link) async => const Info(
            title: 'Show',
            type: 'series',
            linkList: [LinkGroup(title: 'Season 1', episodesLink: 'flaky-s1')],
          ))
      ..onEpisodes = (_, url) async {
        attempts++;
        throw const WatchFailure(WatchFailure.timeout, 'Provider demo timed out');
      };
    await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: fakeProvider('demo'), link: 'flaky-series')));
    await pumpFor(tester, const Duration(milliseconds: 1500));
    expect(attempts, 2);
    expect(find.text('Provider demo timed out'), findsNothing);
    await pumpFor(tester, const Duration(milliseconds: 2000));
    expect(attempts, 3);
    expect(find.text('The provider took too long'), findsOneWidget);
    expect(find.text('Provider demo timed out'), findsOneWidget);
  });

  testWidgets('hidden qualities are left out of a movie link list unless nothing would be left', (tester) async {
    SharedPreferences.setMockInitialValues({
      'octo.watch.excludedQualities': ['480p', '720p'],
    });
    usePhoneSurface(tester);
    final repo = FakeWatchRepository()
      ..onMeta = (_, link) async => Info(
            title: link,
            type: 'movie',
            linkList: link == 'mixed'
                ? const [
                    LinkGroup(title: 'HD', quality: '1080', directLinks: [DirectLink(title: 'Movie', link: 'm-1080')]),
                    LinkGroup(title: 'Small', quality: '480', directLinks: [DirectLink(title: 'Movie', link: 'm-480')]),
                  ]
                : const [
                    LinkGroup(title: 'Small', quality: '480', directLinks: [DirectLink(title: 'Movie', link: 'm-480')]),
                  ],
          );
    await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: fakeProvider('demo'), link: 'mixed')));
    await pumpFor(tester, const Duration(milliseconds: 400));
    // the group label is title and quality
    expect(find.text('HD 1080'), findsOneWidget);
    expect(find.text('Small 480'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: fakeProvider('demo'), link: 'only-low')));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('Small 480'), findsOneWidget);
  });

  testWidgets('a movie watched to 90% offers Play, not Resume', (tester) async {
    SharedPreferences.setMockInitialValues({
      'octo.watch_progress.done-1080': jsonEncode({'p': 900000, 'd': 1000000, 't': 0}),
    });
    usePhoneSurface(tester);
    final repo = FakeWatchRepository()
      ..onMeta = (_, link) async => const Info(
            title: 'Done Movie',
            type: 'movie',
            linkList: [LinkGroup(title: '1080p', directLinks: [DirectLink(title: 'Movie', link: 'done-1080')])],
          );
    await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: fakeProvider('demo'), link: 'done-page')));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Resume'), findsNothing);
  });
}
