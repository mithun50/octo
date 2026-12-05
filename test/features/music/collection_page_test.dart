import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/music/collection_page.dart';
import 'package:octo/features/music/widgets/song_row.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/innertube/parsers.dart';

import 'music_test_support.dart';

void main() {
  testWidgets('a playlist loads every page by continuation, then plays all of it', (tester) async {
    final repo = FakeMusicRepository();
    final player = FakePlayerActions();
    await pumpMusicPage(tester, const CollectionPage.playlist(playlistId: 'PLtest'), repo: repo, player: player);
    await pumpFor(tester, const Duration(milliseconds: 400));

    expect(repo.calls, ['playlist:PLtest', 'playlist:PLtest:continuation']);
    expect(find.text('Indie Disco'), findsWidgets);
    expect(find.text('YouTube Music'), findsOneWidget);
    expect(find.textContaining('110 songs'), findsOneWidget, reason: '100 on the first page, 10 on the next');
    expect(find.bySemanticsLabel('Shuffle'), findsOneWidget);
    expect(find.bySemanticsLabel('Radio'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump();
    expect(player.calls, ['playQueue']);
    expect(player.queue, hasLength(110));
    expect(player.index, 0);

    await tester.tap(find.bySemanticsLabel('Shuffle'));
    await tester.pump();
    expect(player.calls, ['playQueue', 'setShuffle', 'playQueue']);
    expect(player.shuffle, isTrue);
  });

  testWidgets('an album shows track numbers; rows swipe right to queue and left to like', (tester) async {
    final player = FakePlayerActions();
    final container = await pumpMusicPage(tester, const CollectionPage.album(browseId: 'MPREb_test'), player: player);
    await pumpFor(tester, const Duration(milliseconds: 300));

    final album = parseAlbum(fixture('album.json'), 'MPREb_test');
    expect(find.text(album.album.title), findsWidgets);
    expect(find.text('Daft Punk'), findsOneWidget);
    expect(find.textContaining('Album'), findsWidgets);
    expect(find.textContaining('2013'), findsWidgets);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    final first = album.songs.first;
    final row = find.widgetWithText(SongRow, first.title);
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    await tester.pump();

    await tester.drag(row, const Offset(200, 0));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(player.queued.map((s) => s.id), [first.id]);

    await tester.drag(row, const Offset(-200, 0));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(container.read(libraryProvider).isLiked(first.id), isTrue);

    // a short drag does nothing
    await tester.drag(row, const Offset(40, 0));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(player.queued, hasLength(1));

    await tester.tap(row);
    await tester.pump();
    expect(player.queue, hasLength(album.songs.length));
    expect(player.index, 0);
    await pumpFor(tester, const Duration(seconds: 2));
  });

  testWidgets('the album page shows an inline error with retry when offline', (tester) async {
    final repo = FakeMusicRepository()..offline = true;
    await pumpMusicPage(tester, const CollectionPage.album(browseId: 'MPREb_x'), repo: repo);
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(find.text("You're offline"), findsOneWidget);

    repo.offline = false;
    await tester.tap(find.text('Retry'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(repo.calls, ['album:MPREb_x', 'album:MPREb_x']);
    expect(find.text("You're offline"), findsNothing);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('the Liked page lists liked songs, plays and shuffles them', (tester) async {
    final player = FakePlayerActions();
    final songs = fixtureSongs().take(3).toList();
    await pumpMusicPage(
      tester,
      const CollectionPage.liked(),
      player: player,
      library: (store) {
        for (final s in songs.reversed) {
          store.toggleLike(s);
        }
      },
    );
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(find.text('Liked songs'), findsWidgets);
    expect(find.textContaining('3 songs'), findsOneWidget);
    for (final s in songs) {
      expect(find.text(s.title), findsOneWidget);
    }
    expect(find.bySemanticsLabel('Radio'), findsNothing);

    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump();
    expect(player.queue!.map((s) => s.id), songs.map((s) => s.id));
  });
}
