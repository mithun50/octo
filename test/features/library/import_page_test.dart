import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/library/import_page.dart';
import 'package:octo/features/library/library_page.dart';
import 'package:octo/features/music/collection_page.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/importer/import_controller.dart';
import 'package:octo/music/importer/link_importer.dart';
import 'package:octo/music/models.dart';

import '../music/music_test_support.dart';

Future<List<SongItem>> findAll(String query, SearchFilter filter) async {
  if (query.contains('Missing') || filter != SearchFilter.songs) return const [];
  final title = query.substring(0, query.lastIndexOf(' '));
  return [SongItem(id: 'yt-$title', title: title, artists: [ArtistRef(query.substring(query.lastIndexOf(' ') + 1))])];
}

const csv = 'Track name,Artist name\nAlpha,Ann\nMissing One,Bob\nBeta,Cat\n';

void main() {
  testWidgets('a CSV file: preview, import, result, and the playlist opens', (tester) async {
    final container = await pumpMusicPage(
      tester,
      ImportPage(pickFile: () async => (name: 'Road Trip.csv', text: csv)),
      overrides: [
        importSearchProvider.overrideWithValue(findAll),
        importLinkGetProvider.overrideWithValue((u) async => LinkResponse(404, '', u)),
      ],
    );
    expect(find.text('Import music'), findsOneWidget);
    expect(find.text('Paste a playlist or album link'), findsOneWidget);

    await tester.tap(find.text('Open a CSV file'));
    await tester.pump();
    expect(find.text('Road Trip'), findsOneWidget);
    expect(find.text('3 songs'), findsOneWidget);

    await tester.tap(find.text('Import 3 songs'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 3 songs imported'), findsOneWidget);
    expect(find.text('Not found (1)'), findsOneWidget);
    expect(find.textContaining('Missing One'), findsOneWidget);
    expect(container.read(libraryProvider).playlists.single.songs.length, 2);

    await tester.tap(find.text('Road Trip'));
    await tester.pumpAndSettle();
    expect(find.byType(CollectionPage), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.bySemanticsLabel('Delete playlist'), findsOneWidget);
  });

  testWidgets('a link that cannot be read shows why', (tester) async {
    await pumpMusicPage(
      tester,
      const ImportPage(),
      overrides: [
        importSearchProvider.overrideWithValue(findAll),
        importLinkGetProvider.overrideWithValue((u) async => LinkResponse(404, '', u)),
      ],
    );
    await tester.enterText(find.byType(TextField), 'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M');
    await tester.tap(find.text('Read link'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Is it public?'), findsOneWidget);
  });

  testWidgets('Library: playlists are listed, searched, opened and deleted', (tester) async {
    final container = await pumpMusicPage(
      tester,
      const LibraryPage(),
      library: (store) => store.savePlaylist(LibraryPlaylist(
        id: 'p1',
        name: 'Road Trip',
        songs: const [SongItem(id: 'a', title: 'Alpha'), SongItem(id: 'b', title: 'Beta')],
        at: DateTime(2026),
        source: 'spotify',
      )),
    );
    await tester.pump();
    expect(find.text('Road Trip'), findsOneWidget);
    expect(find.textContaining('Spotify'), findsWidgets);
    expect(find.text('Import music'), findsOneWidget);

    await tester.tap(find.text('Playlists').first);
    await tester.pumpAndSettle();
    expect(find.text('Road Trip'), findsOneWidget);

    await tester.tap(find.text('Road Trip'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Delete playlist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(container.read(libraryProvider).playlists, isEmpty);
    expect(find.byType(CollectionPage), findsNothing);
  });

  test('a picked file is decoded as UTF-8, UTF-16 or Windows-1252', () {
    expect(decodeImportText([0x61, 0xC3, 0xA9]), 'aé');
    expect(decodeImportText([0xFF, 0xFE, 0x61, 0x00, 0xE9, 0x00]), 'aé');
    expect(decodeImportText([0xFE, 0xFF, 0x00, 0x61, 0x00, 0xE9]), 'aé');
    expect(decodeImportText([0x61, 0xE9]), 'aé');
  });
}
