import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/music/artist_page.dart';
import 'package:octo/features/music/widgets/artist_circle.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/innertube/parsers.dart';
import 'package:octo/music/models.dart' hide ArtistPage;

import 'music_test_support.dart';

void main() {
  testWidgets('shows the banner header, top songs as rows and the other sections', (tester) async {
    final repo = FakeMusicRepository();
    final player = FakePlayerActions();
    await pumpMusicPage(
      tester,
      const ArtistPage(artistId: 'UCdaft', preview: ArtistItem(id: 'UCdaft', title: 'Daft Punk')),
      repo: repo,
      player: player,
    );
    await pumpFor(tester, const Duration(milliseconds: 300));

    final page = parseArtist(fixture('artist.json'), 'UCdaft');
    final top = page.sections.first.items.cast<SongItem>();
    expect(repo.calls, ['artist:UCdaft']);
    expect(find.text('Daft Punk'), findsWidgets);
    expect(find.text('7.22M subscribers'), findsOneWidget);
    expect(find.text('Top songs'), findsOneWidget);
    expect(find.text(top.first.title), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump();
    expect(player.radio?.id, top.first.id, reason: 'Play is the top song radio');

    await tester.tap(find.text(top[1].title));
    await tester.pump();
    expect(player.queue?.map((s) => s.id), top.map((s) => s.id));
    expect(player.index, 1);

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Albums'), 300, scrollable: scrollable);
    expect(find.text('Albums'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Fans might also like'), 300, scrollable: scrollable);
    await tester.pump();
    expect(find.byType(ArtistCircle), findsWidgets);
    expect(find.text('Justice'), findsOneWidget);
  });

  testWidgets('the heart follows and unfollows the artist', (tester) async {
    final container = await pumpMusicPage(
      tester,
      const ArtistPage(artistId: 'UCdaft'),
    );
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(container.read(libraryProvider).follows('UCdaft'), isFalse);

    await tester.tap(find.bySemanticsLabel('Follow'));
    await tester.pump();
    final followed = container.read(libraryProvider).artists.single;
    expect(followed.id, 'UCdaft');
    expect(followed.name, 'Daft Punk');
    expect(find.bySemanticsLabel('Following'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Following'));
    await tester.pump();
    expect(container.read(libraryProvider).follows('UCdaft'), isFalse);
  });

  testWidgets('a related artist circle opens that artist', (tester) async {
    final repo = FakeMusicRepository();
    await pumpMusicPage(tester, const ArtistPage(artistId: 'UCdaft'), repo: repo);
    await pumpFor(tester, const Duration(milliseconds: 300));
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Justice'), 300, scrollable: scrollable);
    await tester.pump();
    await tester.tap(find.text('Justice'));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(repo.calls, ['artist:UCdaft', 'artist:UCcJLC91v0A0iD-CMUWdZkig']);
  });

  testWidgets('shows a retry when the artist cannot load', (tester) async {
    final repo = FakeMusicRepository()..failing.add('artist');
    await pumpMusicPage(tester, const ArtistPage(artistId: 'UCx', preview: ArtistItem(id: 'UCx', title: 'Someone')), repo: repo);
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(find.text('Someone'), findsWidgets);
    expect(find.text("You're offline"), findsOneWidget);
    repo.failing.clear();
    await tester.tap(find.text('Retry'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Top songs'), findsOneWidget);
  });
}
