import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/chrome_glass.dart';
import 'package:octo/core/design/responsive.dart';
import 'package:octo/core/design/theme.dart';
import 'package:octo/features/home/hero_carousel.dart';
import 'package:octo/features/home/home_page.dart';
import 'package:octo/features/library/library_page.dart';
import 'package:octo/features/music/collection_page.dart';
import 'package:octo/features/music/widgets/cover_card.dart';
import 'package:octo/features/music/widgets/song_row.dart';
import 'package:octo/features/onboarding/onboarding_flow.dart';
import 'package:octo/features/player/full_player.dart';
import 'package:octo/features/player/player_layout.dart';
import 'package:octo/features/player/player_sheet.dart';
import 'package:octo/features/settings/settings_page.dart';
import 'package:octo/features/settings/settings_widgets.dart';
import 'package:octo/features/watch/details_page.dart';
import 'package:octo/features/watch/video_player_page.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/models.dart' hide HomePage;
import 'package:octo/playback/playback_providers.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/watch_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/fakes.dart';
import '../responsive_test_support.dart';
import '../watch/fake_video_controller.dart';
import '../watch/fake_watch_repository.dart';

const _songs = [
  SongItem(id: 'a', title: 'First Song', artists: [ArtistRef('A')], durationSec: 200),
  SongItem(id: 'b', title: 'Second Song', artists: [ArtistRef('B')], durationSec: 180),
];

/// The open player's cover (a private tile the sheet moves with a transform).
final _cover = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_CoverTile');

/// Layout rules for small and large screens, asserted with rects (no goldens).
void main() {
  setUpAll(() => LibraryStore.inMemory = true);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('player', () {
    Future<PlayerSheetController> openPlayer(WidgetTester tester, ScreenSize size, {bool open = true}) async {
      useScreenSize(tester, size);
      final now = StreamController<NowPlaying>();
      addTearDown(now.close);
      final sheet = PlayerSheetController();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          nowPlayingStreamProvider.overrideWith((ref) => now.stream),
          positionProvider.overrideWith((ref) => Stream.value(Duration.zero)),
          playerActionsProvider.overrideWithValue(FakeActions()),
        ],
        child: MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(children: [Positioned.fill(child: PlayerSheet(controller: sheet))]),
          ),
        ),
      ));
      now.add(const NowPlaying(queue: _songs, index: 0, playing: false, duration: Duration(seconds: 200)));
      await tester.pumpAndSettle();
      if (open) {
        sheet.open();
        await tester.pumpAndSettle();
      }
      return sheet;
    }

    Rect label(WidgetTester tester, String text) => tester.getRect(find.bySemanticsLabel(text).first);

    testWidgets('tablet landscape: the cover sits on the left, title, seek bar and transport beside it', (tester) async {
      await openPlayer(tester, tabletLandscape);
      final cover = tester.getRect(_cover.first);
      final title = tester.getRect(find.byType(SongInfoRow));
      final play = label(tester, 'Play');
      final seek = label(tester, 'Seek');
      expect(cover.width, closeTo(PlayerLayout.maxCover, 0.5));
      expect(cover.height, closeTo(cover.width, 0.5));
      expect(onScreen(cover, tabletLandscape), isTrue);
      for (final r in [title, play, seek]) {
        expect(r.left, greaterThan(cover.right), reason: '$r should be right of the cover $cover');
        expect(onScreen(r, tabletLandscape), isTrue);
      }
      // the controls column reads top to bottom beside the cover
      expect(title.bottom, lessThanOrEqualTo(seek.top + 0.5));
      expect(seek.bottom, lessThanOrEqualTo(play.top + 0.5));
      expect(play.width, greaterThanOrEqualTo(64 - 0.01));
      // the cover and the controls are centred as a group
      expect((cover.left - (tabletLandscape.width - title.right)).abs(), lessThan(1));
    });

    testWidgets('phone landscape, a small phone on its side and desktop are side by side too, all on screen', (tester) async {
      for (final size in [phoneLandscape, smallPhoneLandscape, desktop]) {
        await openPlayer(tester, size);
        final cover = tester.getRect(_cover.first);
        expect(onScreen(cover, size), isTrue, reason: '${size.label}: $cover');
        for (final text in ['Play', 'Next', 'Previous', 'Shuffle off', 'Lyrics', 'Repeat off']) {
          final r = label(tester, text);
          expect(onScreen(r, size), isTrue, reason: '${size.label}: $text at $r');
          expect(r.left, greaterThan(cover.right), reason: '${size.label}: $text beside the cover');
        }
        expect(label(tester, 'Play').width, greaterThanOrEqualTo(48), reason: '${size.label}: the play target');
        // the handle at the top and the close button beside the title
        for (final e in find.bySemanticsLabel('Close player').evaluate()) {
          expect(onScreen(tester.getRect(find.byWidget(e.widget)), size), isTrue, reason: '${size.label}: Close player');
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('the reference phone keeps the stacked player: a 363dp cover 24dp in, the title under it', (tester) async {
      await openPlayer(tester, referencePhone);
      final cover = tester.getRect(_cover.first);
      final title = tester.getRect(find.byType(SongInfoRow));
      expect(cover.left, closeTo(24, 0.5));
      expect(cover.width, closeTo(411 - 48, 0.5));
      expect(title.top, closeTo(cover.bottom + 24, 0.5));
      expect(title.left, closeTo(32, 0.5));
    });

    testWidgets('a small phone with large text: the cover gives way and the transport keeps 64dp targets', (tester) async {
      await openPlayer(tester, smallPhoneLargeText);
      final cover = tester.getRect(_cover.first);
      final title = tester.getRect(find.byType(SongInfoRow));
      expect(title.top, greaterThan(cover.bottom));
      for (final text in ['Play', 'Next', 'Previous']) {
        final r = label(tester, text);
        expect(r.width, greaterThanOrEqualTo(64 - 0.01), reason: text);
        expect(r.height, greaterThanOrEqualTo(64 - 0.01), reason: text);
        expect(onScreen(r, smallPhoneLargeText), isTrue, reason: '$text at $r');
      }
      expect(onScreen(label(tester, 'Repeat off'), smallPhoneLargeText), isTrue);
    });

    testWidgets('the mini pill is capped at the chrome width and centred on wide screens', (tester) async {
      await openPlayer(tester, desktop, open: false);
      final pill = PlayerLayout(size: desktop.size, padding: EdgeInsets.zero).visibleShape(0).outerRect;
      expect(pill.width, OctoLayout.chromeMaxWidth);
      expect(pill.center.dx, desktop.width / 2);
      final title = tester.getRect(find.text('First Song'));
      expect(title.left, greaterThan(pill.left));
      expect(title.right, lessThan(pill.right));
      await tester.pumpWidget(const SizedBox());

      await openPlayer(tester, referencePhone, open: false);
      final phonePill = PlayerLayout(size: referencePhone.size, padding: EdgeInsets.zero).visibleShape(0).outerRect;
      expect(phonePill, const Rect.fromLTRB(24, 0, 387, 64), reason: 'unchanged on the phone');
    });
  });

  group('content width', () {
    testWidgets('Settings rows are capped at 720 and centred at 1440; full width on the phone', (tester) async {
      GlassSettings.blur.value = true;
      for (final (size, width) in [(desktop, 720.0 - 40), (referencePhone, 411.0 - 40)]) {
        useScreenSize(tester, size);
        await tester.pumpWidget(watchTestApp(FakeWatchRepository(), const SettingsPage()));
        await pumpSteps(tester, const Duration(milliseconds: 300));
        final group = tester.getRect(find.byType(SettingsGroup).first);
        expect(group.width, closeTo(width, 0.5), reason: size.label);
        expect(group.center.dx, closeTo(size.width / 2, 0.5), reason: size.label);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('an album list is 720 wide and centred at 1440, with the cover beside the title', (tester) async {
      useScreenSize(tester, desktop);
      await pumpMusicPageAt(tester, const CollectionPage.album(browseId: 'MPREb_test'));
      await pumpSteps(tester, const Duration(milliseconds: 400));
      final row = tester.getRect(find.byType(SongRow).first);
      expect(row.width, closeTo(OctoLayout.contentMaxWidth, 0.5));
      expect(row.center.dx, closeTo(desktop.width / 2, 0.5));
      // the cover sits left of the title and the actions, so the songs show sooner
      final play = tester.getRect(find.bySemanticsLabel('Play'));
      final column = (desktop.width - OctoLayout.contentMaxWidth) / 2;
      expect(play.left, greaterThan(column + 24 + 200));
      expect(play.top, lessThan(desktop.height * 0.5));
      expect(row.top, lessThan(desktop.height), reason: 'the first song is on the first screen');
    });

    testWidgets('Library cards: two across on the phone, four across in a 720 column at 1440', (tester) async {
      for (final (size, perRow) in [(referencePhone, 2), (desktop, 4)]) {
        useScreenSize(tester, size);
        await pumpMusicPageAt(tester, const LibraryPage());
        await pumpSteps(tester, const Duration(milliseconds: 300));
        final cards = [
          for (final name in ['Liked songs, 0', 'History, 0', 'Artists, 0', 'Watchlist, 0'])
            tester.getRect(find.bySemanticsLabel(name)),
        ];
        final firstRow = cards.where((r) => (r.top - cards.first.top).abs() < 1).length;
        expect(firstRow, perRow, reason: size.label);
        expect(cards.last.right - cards.first.left, lessThanOrEqualTo(OctoLayout.contentMaxWidth - 40 + 0.5));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('watch details text is capped at 720 and the poster lines up with it at 1440', (tester) async {
      useScreenSize(tester, desktop);
      final repo = FakeWatchRepository()
        ..onMeta = (_, _) async => Info(title: 'Big Movie', type: 'movie', synopsis: 'Long story. ' * 40);
      await tester.pumpWidget(watchTestApp(repo, DetailsPage(provider: fakeProvider('demo'), link: 'movie', title: 'Big Movie')));
      await pumpSteps(tester, const Duration(milliseconds: 400));
      final synopsis = tester.getRect(find.textContaining('Long story.'));
      expect(synopsis.width, lessThanOrEqualTo(OctoLayout.contentMaxWidth - 40 + 0.5));
      expect(synopsis.left, closeTo((desktop.width - OctoLayout.contentMaxWidth) / 2 + 20, 0.5));
      final title = tester.getRect(find.text('Big Movie'));
      expect(title.left, greaterThan(synopsis.left), reason: 'the title sits right of the poster, in the column');
      // the header leaves the play button on the first screen
      expect(tester.getRect(find.text('Play')).bottom, lessThan(desktop.height));
    });

    testWidgets('the onboarding sheet is at most 640 wide and centred on a tablet; the phone keeps the full width', (tester) async {
      for (final (size, width) in [(tabletPortrait, onboardingSheetMaxWidth), (referencePhone, 411.0)]) {
        useScreenSize(tester, size);
        await tester.pumpWidget(MaterialApp(home: OnboardingFlow(onComplete: (_) {}, blurVerdictOverride: false)));
        await pumpSteps(tester, const Duration(milliseconds: 600));
        final sheet = tester.getRect(find.byType(ClipRRect).first);
        expect(sheet.width, closeTo(width, 0.5), reason: size.label);
        expect(sheet.center.dx, closeTo(size.width / 2, 0.5), reason: size.label);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('rows and heroes', () {
    testWidgets('the number of cover cards in a home row grows with the width', (tester) async {
      final counts = <int>[];
      for (final size in [smallPhone, referencePhone, tabletPortrait, desktop]) {
        useScreenSize(tester, size);
        await pumpMusicPageAt(tester, const HomePage());
        await pumpSteps(tester, const Duration(milliseconds: 600));
        final row = find.byType(CardRow).first;
        await tester.ensureVisible(row);
        await tester.pump();
        final cards = find.descendant(of: row, matching: find.byType(CoverCard));
        counts.add(cards.evaluate().where((e) {
          final r = tester.getRect(find.byWidget(e.widget));
          return r.left >= 0 && r.right <= size.width;
        }).length);
        await tester.pumpWidget(const SizedBox());
      }
      expect(counts.first, greaterThanOrEqualTo(1));
      for (var i = 1; i < counts.length; i++) {
        expect(counts[i], greaterThan(counts[i - 1]), reason: 'cards fully on screen per width: $counts');
      }
    });

    testWidgets('the home hero is 0.6 of a portrait phone and capped in landscape so the chips show', (tester) async {
      for (final (size, height) in [(referencePhone, 914 * 0.6), (phoneLandscape, 240.0), (tabletLandscape, 400.0)]) {
        useScreenSize(tester, size);
        await pumpMusicPageAt(tester, const HomePage());
        await pumpSteps(tester, const Duration(milliseconds: 600));
        final hero = tester.getRect(find.byType(HeroCarousel));
        expect(hero.height, closeTo(height, 0.5), reason: size.label);
        expect(tester.getRect(find.text('Romance')).bottom, lessThan(size.height), reason: '${size.label}: the mood chips');
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('video player', () {
    setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null));
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    testWidgets('at 320 wide and on a small phone in landscape the three 72dp targets fit', (tester) async {
      for (final size in [smallPhone, smallPhoneLandscape]) {
        useScreenSize(tester, size);
        final probe = LayoutProbe(tester);
        final repo = FakeWatchRepository()
          ..onStreams = (_, _) async => [
                const VideoStream(server: 'Alpha', link: 'https://cdn.example.com/a.m3u8', type: 'm3u8', quality: '1080'),
              ];
        await tester.pumpWidget(ProviderScope(
          overrides: [
            watchRepositoryProvider.overrideWithValue(repo),
            videoControllerFactoryProvider.overrideWithValue((stream) => FakeVideoController(stream)),
          ],
          child: MaterialApp(
            theme: octoTheme(),
            home: Scaffold(
              body: VideoPlayerPage(provider: fakeProvider('demo'), link: 'ep', type: 'movie', title: 'A movie', subtitle: 'Part one'),
            ),
          ),
        ));
        await pumpSteps(tester, const Duration(milliseconds: 600));
        probe.check(size.label);
        for (final text in ['Back 10 seconds', 'Pause', 'Forward 10 seconds']) {
          final r = tester.getRect(find.bySemanticsLabel(text));
          expect(r.width, closeTo(72, 0.5), reason: '${size.label}: $text');
          expect(onScreen(r, size), isTrue, reason: '${size.label}: $text at $r');
        }
        await tester.pumpWidget(const SizedBox());
        await pumpSteps(tester, const Duration(milliseconds: 100));
        probe.expectClean(size.label);
      }
    });
  });
}
