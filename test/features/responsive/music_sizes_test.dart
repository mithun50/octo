import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/widgets.dart';
import 'package:octo/features/home/home_page.dart';
import 'package:octo/features/library/library_page.dart';
import 'package:octo/features/music/artist_page.dart';
import 'package:octo/features/music/collection_page.dart';
import 'package:octo/features/music/shelf_page.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/innertube/parsers.dart';
import 'package:octo/music/models.dart' hide HomePage, ArtistPage;
import 'package:shared_preferences/shared_preferences.dart';

import '../music/music_test_support.dart';
import '../responsive_test_support.dart';

/// Taps the Library chip [chip], scrolling the chip row to it first (it scrolls on small screens).
Future<void> tapChip(WidgetTester tester, String chip) async {
  final chips = find.byType(OctoChips);
  final target = find.descendant(of: chips, matching: find.text(chip));
  // the row may have scrolled past the chip: start from its left end
  tester.state<ScrollableState>(find.descendant(of: chips, matching: find.byType(Scrollable))).position.jumpTo(0);
  await tester.pump();
  await tester.dragUntilVisible(target, chips, const Offset(-80, 0));
  await tester.pump();
  await tester.tap(target);
}

/// Every music screen at every size of the matrix, failing on any overflow or exception.
void main() {
  late List<SongItem> songs;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    songs = fixtureSongs();
  });

  void fill(LibraryStore store) {
    for (final s in songs.take(4)) {
      store.recordListen(s, 200000);
    }
    store.toggleLike(songs[4]);
    store.toggleLike(songs[5]);
    store.follow(const ArtistItem(id: 'UCRr1xG_2WIDs18a6cIiCxeA', title: 'Daft Punk'));
  }

  testAtSizes('music Home with history', (tester, size, probe) async {
    await pumpMusicPageAt(tester, const HomePage(), library: fill);
    await pumpSteps(tester, const Duration(milliseconds: 600));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'home');
  });

  testAtSizes('music Home, fresh install', (tester, size, probe) async {
    await pumpMusicPageAt(tester, const HomePage());
    await pumpSteps(tester, const Duration(milliseconds: 600));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'home');
  });

  testAtSizes('album page', (tester, size, probe) async {
    await pumpMusicPageAt(tester, const CollectionPage.album(browseId: 'MPREb_test'));
    await pumpSteps(tester, const Duration(milliseconds: 400));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'album');
  });

  testAtSizes('playlist page', (tester, size, probe) async {
    await pumpMusicPageAt(tester, const CollectionPage.playlist(playlistId: 'PLtest'));
    await pumpSteps(tester, const Duration(milliseconds: 400));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'playlist', maxSteps: 6);
  });

  testAtSizes('Liked songs collection', (tester, size, probe) async {
    await pumpMusicPageAt(tester, const CollectionPage.liked(), library: fill);
    await pumpSteps(tester, const Duration(milliseconds: 300));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'liked');
  });

  testAtSizes('artist page', (tester, size, probe) async {
    await pumpMusicPageAt(
      tester,
      const ArtistPage(artistId: 'UCdaft', preview: ArtistItem(id: 'UCdaft', title: 'Daft Punk')),
    );
    await pumpSteps(tester, const Duration(milliseconds: 400));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'artist');
  });

  testAtSizes('shelf page', (tester, size, probe) async {
    final home = parseHome(fixture('home.json'));
    final items = [for (final s in home.sections) ...s.items];
    await pumpMusicPageAt(tester, ShelfPage(title: 'Everything on the home feed', strapline: 'FOR YOU', items: items));
    await pumpSteps(tester, const Duration(milliseconds: 300));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'shelf', maxSteps: 8);
  });

  testAtSizes('Library and its chips', (tester, size, probe) async {
    await pumpMusicPageAt(tester, const LibraryPage(), library: fill);
    await pumpSteps(tester, const Duration(milliseconds: 300));
    probe.check('All');
    await scrollThrough(tester, probe, 'All');
    for (final chip in ['History', 'Liked', 'Artists']) {
      await tapChip(tester, chip);
      await pumpSteps(tester, const Duration(milliseconds: 300));
      probe.check(chip);
      await scrollThrough(tester, probe, chip);
    }
  });

  testAtSizes('empty Library', (tester, size, probe) async {
    await pumpMusicPageAt(tester, const LibraryPage());
    await pumpSteps(tester, const Duration(milliseconds: 300));
    probe.check('All');
    for (final chip in ['History', 'Liked', 'Artists']) {
      await tapChip(tester, chip);
      await pumpSteps(tester, const Duration(milliseconds: 300));
      probe.check(chip);
    }
  });
}
