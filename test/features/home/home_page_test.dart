import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/home/home_page.dart';
import 'package:octo/features/music/collection_page.dart';
import 'package:octo/features/music/widgets/track_columns.dart';
import 'package:octo/features/onboarding/profile_provider.dart';
import 'package:octo/music/models.dart' hide HomePage;
import 'package:shared_preferences/shared_preferences.dart';

import '../music/music_test_support.dart';

void main() {
  late List<SongItem> songs;

  setUp(() => songs = fixtureSongs());

  testWidgets('with history: hero, Recently played, Quick picks, Because you like, YouTube sections', (tester) async {
    final repo = FakeMusicRepository();
    final player = FakePlayerActions();
    await pumpMusicPage(
      tester,
      const HomePage(),
      repo: repo,
      player: player,
      library: (store) {
        for (final s in songs.take(4)) {
          store.recordListen(s, 200000);
        }
        store.toggleLike(songs[5]);
        store.follow(const ArtistItem(id: 'UCRr1xG_2WIDs18a6cIiCxeA', title: 'Daft Punk'));
      },
    );
    await pumpFor(tester, const Duration(milliseconds: 600));

    // sources: the home feed once, radios of the top songs (3 at most) and of the top
    // artists' first songs (4 at most), pages of the top artists
    expect(repo.calls.where((c) => c == 'home'), hasLength(1));
    expect(repo.calls.where((c) => c.startsWith('next:')), isNotEmpty);
    expect(repo.calls.where((c) => c.startsWith('next:')).length, lessThanOrEqualTo(7));
    expect(repo.calls.where((c) => c.startsWith('artist:')), isNotEmpty);
    expect(repo.calls.where((c) => c.startsWith('artist:')).length, lessThanOrEqualTo(4));

    expect(find.text('Because you listen to'), findsWidgets);
    expect(find.text('Recently played'), findsOneWidget);
    expect(find.text('Liked'), findsOneWidget, reason: 'the Liked card leads Recently played');
    expect(find.text('Romance'), findsOneWidget, reason: 'mood chips from the home feed');

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Quick picks'), 300, scrollable: scrollable);
    await tester.pump();
    expect(find.text('Quick picks'), findsOneWidget);
    expect(find.byType(TrackTile), findsWidgets);

    await tester.scrollUntilVisible(find.textContaining('Because you like').first, 300, scrollable: scrollable);
    expect(find.textContaining('Because you like'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Your artists'), 300, scrollable: scrollable);
    expect(find.text('Your artists'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('biggest hits'), 300, scrollable: scrollable);
    expect(find.textContaining('biggest hits'), findsOneWidget);

    // the end of the feed loads the next page
    await tester.scrollUntilVisible(find.text('Romance Right Now'), 400, scrollable: scrollable, maxScrolls: 80);
    expect(repo.calls, contains('home:continuation'));
  });

  testWidgets('tapping a quick pick plays the whole shelf from that song', (tester) async {
    final player = FakePlayerActions();
    await pumpMusicPage(
      tester,
      const HomePage(),
      player: player,
      library: (store) {
        for (final s in songs.take(3)) {
          store.recordListen(s, 200000);
        }
      },
    );
    await pumpFor(tester, const Duration(milliseconds: 600));
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byType(TrackTile).first, 300, scrollable: scrollable);
    await tester.pump();

    final tile = find.byType(TrackTile).first;
    final title = tester.widget<TrackTile>(tile).song.title;
    await tester.tap(tile);
    await tester.pump();
    expect(player.calls, ['playQueue']);
    expect(player.queue, isNotNull);
    expect(player.queue![player.index!].title, title);
    expect(player.queue!.length, greaterThan(4));
  });

  testWidgets('a fresh install shows YouTube home sections, and the hero opens the first one', (tester) async {
    final repo = FakeMusicRepository();
    await pumpMusicPage(tester, const HomePage(), repo: repo);
    await pumpFor(tester, const Duration(milliseconds: 600));

    expect(repo.calls.where((c) => c.startsWith('next:') || c.startsWith('artist:')), isEmpty,
        reason: 'no seeds, so no radios or artist pages');
    expect(repo.calls.first, 'home');
    expect(find.text('Quick picks'), findsNothing);
    expect(find.text('Recently played'), findsNothing);
    expect(find.textContaining('biggest hits'), findsWidgets, reason: 'the hero label and the section');
    expect(find.text('View'), findsWidgets);

    await tester.tap(find.text('View').first);
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.byType(CollectionPage), findsOneWidget);
    expect(repo.calls.last, startsWith('playlist:RDCLAK5uy_'));
  });

  testWidgets('a mood chip loads its home variant; tapping it again goes back', (tester) async {
    final repo = FakeMusicRepository();
    await pumpMusicPage(tester, const HomePage(), repo: repo);
    await pumpFor(tester, const Duration(milliseconds: 600));

    await tester.tap(find.text('Romance'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(repo.calls.where((c) => c.startsWith('home:chip:')), hasLength(1));
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Chip mix'), 300, scrollable: scrollable);
    expect(find.text('Chip mix'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Romance'), -300, scrollable: scrollable);
    await tester.tap(find.text('Romance'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('Chip mix'), findsNothing);
  });

  testWidgets('offline: local sections and an offline banner with retry', (tester) async {
    final repo = FakeMusicRepository()..offline = true;
    await pumpMusicPage(
      tester,
      const HomePage(),
      repo: repo,
      library: (store) => store.recordListen(songs.first, 200000),
    );
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text("You're offline"), findsOneWidget);
    expect(find.text('Recently played'), findsOneWidget);
    expect(find.text(songs.first.title), findsWidgets);

    repo.offline = false;
    await tester.tap(find.text('Retry'));
    await pumpFor(tester, const Duration(seconds: 1));
    expect(find.text("You're offline"), findsNothing);
    expect(find.text('Because you listen to'), findsWidgets);
  });

  testWidgets('pull to refresh fetches the sources again', (tester) async {
    final repo = FakeMusicRepository();
    await pumpMusicPage(tester, const HomePage(), repo: repo);
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(repo.calls.where((c) => c == 'home'), hasLength(1));

    await tester.fling(find.byType(Scrollable).first, const Offset(0, 500), 1500);
    await pumpFor(tester, const Duration(seconds: 2));
    expect(repo.calls.where((c) => c == 'home'), hasLength(2));
  });
  // Regression: the profile button always showed "O" whatever the username was.
  testWidgets('the profile button shows the username initial', (tester) async {
    SharedPreferences.setMockInitialValues({
      'setupCompleted': true,
      'username': 'mithun',
      'profileCardNumber': '12345678901',
      'profileJoinedMs': 0,
    });
    await pumpMusicPage(tester, const HomePage());
    await pumpFor(tester, const Duration(milliseconds: 600));

    expect(find.text('M'), findsOneWidget);
    expect(find.text('O'), findsNothing);
  });

  test('profileInitial', () {
    expect(profileInitial('mithun'), 'M');
    expect(profileInitial('  ana '), 'A');
    expect(profileInitial(''), 'O');
    expect(profileInitial(null), 'O');
  });
}
