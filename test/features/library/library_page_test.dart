import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/library/library_page.dart';
import 'package:octo/features/music/collection_page.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/models.dart';

import '../music/music_test_support.dart';

void main() {
  late List<SongItem> songs;

  setUp(() => songs = fixtureSongs());

  void fill(LibraryStore store) {
    for (final s in songs.take(3)) {
      store.recordListen(s, 120000);
    }
    store.toggleLike(songs[4]);
    store.toggleLike(songs[5]);
    store.follow(const ArtistItem(id: 'UCRr1xG_2WIDs18a6cIiCxeA', title: 'Daft Punk'));
  }

  testWidgets('All: the count cards and previews', (tester) async {
    await pumpMusicPage(tester, const LibraryPage(), library: fill);
    await tester.pump();
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('Search anything in your library'), findsOneWidget);
    expect(find.text('ALL MUSIC'), findsOneWidget);
    expect(find.bySemanticsLabel('Liked songs, 2'), findsOneWidget);
    expect(find.bySemanticsLabel('History, 3'), findsOneWidget);
    expect(find.bySemanticsLabel('Artists, 1'), findsOneWidget);
    expect(find.bySemanticsLabel('Watchlist, 0'), findsOneWidget);
    expect(find.text(songs[4].title), findsWidgets);
  });

  testWidgets('the Liked card opens the Liked songs page, which plays them', (tester) async {
    final player = FakePlayerActions();
    await pumpMusicPage(tester, const LibraryPage(), player: player, library: fill);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Liked songs, 2'));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.byType(CollectionPage), findsOneWidget);
    await tester.tap(find.text('Play').last);
    await tester.pump();
    expect(player.queue?.map((s) => s.id), [songs[5].id, songs[4].id], reason: 'newest like first');
  });

  testWidgets('History groups listens by day and can be cleared', (tester) async {
    final container = await pumpMusicPage(tester, const LibraryPage(), library: fill);
    await tester.pump();
    await tester.tap(find.text('History').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('3 plays'), findsOneWidget);
    for (final s in songs.take(3)) {
      expect(find.text(s.title), findsOneWidget);
    }

    await tester.tap(find.text('Clear'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Clear listening history?'), findsOneWidget);
    await tester.tap(find.text('Clear').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(container.read(libraryProvider).history, isEmpty);
  });

  testWidgets('Liked and Artists chips, and the search over the library', (tester) async {
    await pumpMusicPage(tester, const LibraryPage(), library: fill);
    await tester.pump();

    await tester.tap(find.text('Liked').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('2 songs'), findsOneWidget);
    expect(find.text(songs[4].title), findsOneWidget);
    expect(find.text(songs[0].title), findsNothing);

    await tester.tap(find.text('Artists').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Daft Punk'), findsOneWidget);

    await tester.enterText(find.byType(TextField), songs[1].title.substring(0, 6));
    await tester.pump();
    expect(find.text(songs[1].title), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'zzzz no match');
    await tester.pump();
    expect(find.textContaining('Nothing in your library matches'), findsOneWidget);
  });

  test('history days: Today, Yesterday, the weekday, then the date', () {
    final now = DateTime(2026, 11, 15, 10); // a Sunday
    final s = songs.first;
    final days = groupHistoryByDay([
      ListenEvent(s, DateTime(2026, 11, 15, 9), 1),
      ListenEvent(s, DateTime(2026, 11, 15, 1), 1),
      ListenEvent(s, DateTime(2026, 11, 14, 23), 1),
      ListenEvent(s, DateTime(2026, 11, 11, 12), 1),
      ListenEvent(s, DateTime(2026, 10, 3, 12), 1),
      ListenEvent(s, DateTime(2025, 12, 31, 12), 1),
    ], now);
    expect(days.map((d) => d.label), ['Today', 'Yesterday', 'Wednesday', '3 Oct', '31 Dec 2025']);
    expect(days.first.events, hasLength(2));
  });
}
