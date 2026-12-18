import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/import/import_page.dart';
import 'package:octo/features/music/collection_page.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/models.dart';

import '../music/music_test_support.dart';

const _csv = 'Track Name,Artist Name(s),Duration (ms)\nOne,A,100000\nTwo,A,100000\nGone,A,100000\n';

class _Repo extends FakeMusicRepository {
  bool online = true;

  @override
  Future<SearchPage> search(String query, SearchFilter filter, {String? continuation}) async {
    if (!online) throw DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError);
    return const SearchPage(items: [
      SongItem(id: '1', title: 'One', artists: [ArtistRef('A')], durationSec: 100),
      SongItem(id: '2', title: 'Two', artists: [ArtistRef('A')], durationSec: 100),
    ]);
  }
}

void main() {
  final pick = csvPickerProvider.overrideWithValue(() async => (name: 'Road_trip.csv', text: _csv));

  testWidgets('a CSV file becomes a playlist', (tester) async {
    final container = await pumpMusicPage(tester, const ImportPage(), repo: _Repo(), overrides: [pick]);
    await tester.tap(find.text('CSV file'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('Road trip'), findsWidgets);
    expect(find.text('2 of 3 songs ready'), findsOneWidget);
    expect(find.text('Not found (1)'), findsOneWidget);

    await tester.tap(find.text('Save playlist'));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.byType(CollectionPage), findsOneWidget);
    final saved = container.read(libraryProvider).playlists.single;
    expect(saved.name, 'Road trip');
    expect(saved.songs.map((s) => s.id), ['1', '2']);
    expect(find.text('One'), findsOneWidget);
  });

  testWidgets('likes every song, without doubles', (tester) async {
    final container = await pumpMusicPage(tester, const ImportPage(), repo: _Repo(), overrides: [pick]);
    await tester.tap(find.text('CSV file'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    await tester.tap(find.text('Add to Liked'));
    await tester.pump();
    await tester.tap(find.text('Add to Liked'));
    await pumpFor(tester, const Duration(seconds: 5));
    expect(container.read(libraryProvider).liked.map((s) => s.id), ['1', '2']);
  });

  testWidgets('offline in the middle: nothing is called missing, Retry finishes', (tester) async {
    final repo = _Repo()..online = false;
    await pumpMusicPage(tester, const ImportPage(), repo: repo, overrides: [pick]);
    await tester.tap(find.text('CSV file'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text("You're offline"), findsOneWidget);
    expect(find.text('Save playlist'), findsNothing);
    repo.online = true;
    await tester.tap(find.text('Retry'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('2 of 3 songs ready'), findsOneWidget);
  });

  testWidgets('something that is not a link gets a plain answer', (tester) async {
    await pumpMusicPage(tester, const ImportPage());
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.tap(find.text('Import').last);
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(find.textContaining('Paste a link to a Spotify'), findsOneWidget);
  });

  test('playlists survive being saved', () {
    final p = LocalPlaylist(
      id: 'local-1', name: 'N', author: 'A', songs: const [SongItem(id: '1', title: 'One')], at: DateTime(2026),
    );
    final back = LibraryState.fromJson(LibraryState(playlists: [p]).toJson()).playlists.single;
    expect((back.id, back.name, back.author, back.songs.single.title, back.at), ('local-1', 'N', 'A', 'One', DateTime(2026)));
  });
}
