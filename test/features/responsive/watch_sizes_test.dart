import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/theme.dart';
import 'package:octo/features/watch/details_page.dart';
import 'package:octo/features/watch/provider_manager_page.dart';
import 'package:octo/features/watch/see_all_page.dart';
import 'package:octo/features/watch/video_player_page.dart';
import 'package:octo/features/watch/watch_page.dart';
import 'package:octo/features/watch/watch_search.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/watch_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../responsive_test_support.dart';
import '../watch/fake_video_controller.dart';
import '../watch/fake_watch_repository.dart';

const _longTitle = 'The Extraordinarily Long Title of a Movie That Keeps Going: Part Two';

/// A provider with a full home: two rows, genres, and posts with long titles.
FakeWatchRepository _homeRepo() {
  final demo = fakeProvider('demo', displayName: 'Demo');
  final other = fakeProvider('other', displayName: 'Another provider with a long name');
  return FakeWatchRepository()
    ..installedList.addAll([demo, other])
    ..catalogs['demo'] = const [
      Catalog(title: 'Trending this week everywhere in the world', filter: 'trending'),
      Catalog(title: 'Latest', filter: 'latest'),
      Catalog(title: 'Top rated', filter: 'top'),
    ]
    ..genreLists['demo'] = const [
      Catalog(title: 'Comedy', filter: 'comedy'),
      Catalog(title: 'Science fiction and fantasy', filter: 'scifi'),
      Catalog(title: 'Drama', filter: 'drama'),
    ]
    ..onPosts = (p, filter, page) async => [
          for (var i = 0; i < 12; i++) fakePost(i.isEven ? '$_longTitle $filter $i' : 'Movie $filter $i'),
        ];
}

const _movie = Info(
  title: _longTitle,
  type: 'movie',
  synopsis: 'A long story about a big movie. It goes on and on through many sentences, telling of '
      'heroes and villains, of lost cities and found families, until the very last line of the '
      'synopsis, which wraps over several lines on every screen there is.',
  rating: '7.9',
  tags: ['Action', '2021', 'Adventure', 'Science fiction', 'Thriller', 'English', 'Hindi dubbed'],
  cast: ['Ann Someone', 'Bob Someone Else', 'Carol Third', 'Dan Fourth', 'Eve Fifth', 'Frank Sixth'],
  linkList: [
    LinkGroup(title: '2160p HDR Dolby Vision WEB-DL', quality: '2160', directLinks: [DirectLink(title: 'Movie', link: 'movie-2160')]),
    LinkGroup(title: '1080p', quality: '1080', directLinks: [DirectLink(title: 'Movie', link: 'movie-1080')]),
    LinkGroup(title: '720p', quality: '720', directLinks: [
      DirectLink(title: 'Movie part 1', link: 'movie-720a'),
      DirectLink(title: 'Movie part 2', link: 'movie-720b'),
    ]),
  ],
);

const _series = Info(
  title: 'Some Show With a Rather Long Name',
  type: 'series',
  synopsis: 'Seasons of a show.',
  tags: ['Drama', '2019'],
  linkList: [
    LinkGroup(title: 'Season 1', episodesLink: 'series-s1'),
    LinkGroup(title: 'Season 2', episodesLink: 'series-s2'),
    LinkGroup(title: 'Season 3 (the final season, extended)', directLinks: [DirectLink(title: 'S3 Opener', link: 'series-s3e1')]),
  ],
);

VideoStream _stream(String server, {String? quality, List<SubtitleTrack> subtitles = const []}) => VideoStream(
      server: server,
      link: 'https://cdn.example.com/$server/index.m3u8',
      type: 'm3u8',
      quality: quality,
      subtitles: subtitles,
    );

void main() {
  setUpAll(() => LibraryStore.inMemory = true);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await pumpSteps(tester, const Duration(milliseconds: 100));
  }

  testAtSizes('Watch home', (tester, size, probe) async {
    await tester.pumpWidget(watchTestApp(_homeRepo(), const WatchPage()));
    await pumpSteps(tester, const Duration(milliseconds: 600));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'watch home');
    await leave(tester);
  });

  testAtSizes('Watch with no sources', (tester, size, probe) async {
    await tester.pumpWidget(watchTestApp(FakeWatchRepository(), const WatchPage()));
    await pumpSteps(tester, const Duration(milliseconds: 300));
    probe.check('empty');
    await scrollThrough(tester, probe, 'empty');
    await leave(tester);
  });

  testAtSizes('Watch search results', (tester, size, probe) async {
    final repo = _homeRepo()..onSearch = (p, q) async => [for (var i = 0; i < 9; i++) fakePost('$_longTitle $i')];
    await tester.pumpWidget(watchTestApp(repo, const WatchSearchResults(query: 'movie')));
    await pumpSteps(tester, const Duration(milliseconds: 600));
    probe.check('results');
    await scrollThrough(tester, probe, 'results');
    await leave(tester);
  });

  testAtSizes('Watch details, movie', (tester, size, probe) async {
    final repo = FakeWatchRepository()..onMeta = (_, _) async => _movie;
    await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: fakeProvider('demo'), link: 'movie-page', title: _longTitle)));
    await pumpSteps(tester, const Duration(milliseconds: 500));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'movie');
    await leave(tester);
  });

  testAtSizes('Watch details, series', (tester, size, probe) async {
    final repo = FakeWatchRepository()
      ..onMeta = ((_, _) async => _series)
      ..onEpisodes = (_, url) async => [
            for (var i = 1; i <= 14; i++)
              EpisodeLink(
                title: i.isEven ? 'Episode $i: a title long enough to wrap onto a second line' : 'Episode $i',
                link: '$url-e$i',
                description: i == 1 ? 'It begins, and the description is long enough to need two lines.' : null,
              ),
          ];
    await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: fakeProvider('demo'), link: 'series-page')));
    await pumpSteps(tester, const Duration(milliseconds: 500));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'series');
    await leave(tester);
  });

  testAtSizes('See all grid', (tester, size, probe) async {
    final repo = _homeRepo();
    await tester.pumpWidget(watchTestApp(
      repo,
      SeeAllPage(provider: repo.installedList.first, catalog: const Catalog(title: 'Trending this week', filter: 'trending')),
    ));
    await pumpSteps(tester, const Duration(milliseconds: 500));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'see all', maxSteps: 4);
    await leave(tester);
  });

  testAtSizes('provider manager page', (tester, size, probe) async {
    final repo = FakeWatchRepository()
      ..sourceList.add(ProviderSource.parse('Zenda-Cross'))
      ..manifestsByAuthor['Zenda-Cross'] = const [
        ManifestEntry(value: 'alpha', displayName: 'Alpha', version: '1.0', type: 'english'),
        ManifestEntry(value: 'beta', displayName: 'Beta with a much longer provider name', version: '2.0', type: 'anime'),
        ManifestEntry(value: 'gamma', displayName: 'Gamma', version: '1.0', type: 'india'),
        ManifestEntry(value: 'off', displayName: 'Off', version: '1.0', disabled: true),
      ]
      ..installedList.add(fakeProvider('beta', author: 'Zenda-Cross', version: '1.5', displayName: 'Beta with a much longer provider name'));
    await tester.pumpWidget(watchTestApp(repo, const ProviderManagerPage()));
    await pumpSteps(tester, const Duration(milliseconds: 400));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'providers');
  });

  group('video player', () {
    late List<FakeVideoController> created;

    Widget app(FakeWatchRepository repo, {void Function(FakeVideoController c)? setup}) => ProviderScope(
          overrides: [
            watchRepositoryProvider.overrideWithValue(repo),
            videoControllerFactoryProvider.overrideWithValue((stream) {
              final c = FakeVideoController(stream);
              setup?.call(c);
              created.add(c);
              return c;
            }),
            subtitleFetcherProvider.overrideWithValue((uri, headers) async => 'WEBVTT\n\n00:00:01.000 --> 00:00:03.000\nHello\n'),
          ],
          child: MaterialApp(
            theme: octoTheme(),
            home: Scaffold(
              body: VideoPlayerPage(
                provider: fakeProvider('demo', displayName: 'Demo'),
                link: 'ep-1',
                type: 'series',
                title: _longTitle,
                subtitle: 'Season 1, Episode 1: The one where everything starts',
              ),
            ),
          ),
        );

    setUp(() => created = []);

    testAtSizes('video player controls and panels', (tester, size, probe) async {
      final repo = FakeWatchRepository()
        ..onStreams = (_, _) async => [
              _stream('A server with a long name', quality: '1080', subtitles: const [
                SubtitleTrack(title: 'English', language: 'en', type: 'text/vtt', uri: 'https://subs.example.org/en.vtt'),
              ]),
              _stream('Beta', quality: '720'),
            ];
      await tester.pumpWidget(app(repo, setup: (c) {
        c.audioTracks = const [
          VideoAudioTrack(id: 'a0', isSelected: true, label: 'English', language: 'en'),
          VideoAudioTrack(id: 'a1', isSelected: false, label: 'Hindi', language: 'hi'),
        ];
        c.videoTracks = const [
          VideoTrack(id: 'v0', isSelected: false, height: 720, bitrate: 2000000),
          VideoTrack(id: 'v1', isSelected: true, height: 1080, bitrate: 5000000),
        ];
      }));
      await pumpSteps(tester, const Duration(milliseconds: 600));
      probe.check('playing, controls shown');
      expect(created, isNotEmpty);
      for (final label in ['Pause', 'Back 10 seconds', 'Forward 10 seconds', 'Back']) {
        final box = tester.getRect(find.bySemanticsLabel(label).first);
        expect(onScreen(box, size), isTrue, reason: '$label at $box');
      }
      for (final panel in ['Speed', 'Subtitles', 'Audio', 'Quality']) {
        await tester.tap(find.bySemanticsLabel(RegExp('^$panel ')).first);
        await pumpSteps(tester, const Duration(milliseconds: 300));
        probe.check('$panel panel');
        await tester.tap(find.bySemanticsLabel('Close').first);
        await pumpSteps(tester, const Duration(milliseconds: 300));
      }
      await tester.tap(find.text('A server with a long name').first);
      await pumpSteps(tester, const Duration(milliseconds: 300));
      probe.check('servers panel');
      await leave(tester);
    });

    testAtSizes('video player, no working server', (tester, size, probe) async {
      final repo = FakeWatchRepository()
        ..onStreams = (_, _) async => const [
              VideoStream(
                server: 'Locked',
                link: 'https://cdn.example.com/a.mpd',
                type: 'mpd',
                quality: '1080',
                drm: {'type': 'widevine', 'licenseServer': 'https://license.example.com'},
              ),
              VideoStream(
                server: 'Also locked with a long server name',
                link: 'https://cdn.example.com/b.mpd',
                type: 'mpd',
                quality: '720',
                drm: {'type': 'widevine', 'licenseServer': 'https://license.example.com'},
              ),
            ];
      await tester.pumpWidget(app(repo));
      await pumpSteps(tester, const Duration(milliseconds: 600));
      expect(find.text('No working server'), findsOneWidget);
      probe.check('no working server');
      await leave(tester);
    });
  });
}
