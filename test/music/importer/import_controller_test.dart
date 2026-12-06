import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/importer/import_controller.dart';
import 'package:octo/music/importer/link_importer.dart';
import 'package:octo/music/importer/track_matcher.dart';
import 'package:octo/music/models.dart';
import 'package:octo/music/music_providers.dart';

import '../../features/music/music_test_support.dart';

/// Finds a song for every query except ones holding "Missing".
Future<List<SongItem>> findAll(String query, SearchFilter filter) async {
  if (query.contains('Missing') || filter != SearchFilter.songs) return const [];
  final title = query.substring(0, query.lastIndexOf(' '));
  final artist = query.substring(query.lastIndexOf(' ') + 1);
  return [SongItem(id: 'yt-$title', title: title, artists: [ArtistRef(artist)])];
}

ProviderContainer container({SongSearch search = findAll, LinkGet? get}) {
  LibraryStore.inMemory = true;
  final c = ProviderContainer(
    overrides: [
      musicRepositoryProvider.overrideWithValue(FakeMusicRepository()),
      importSearchProvider.overrideWithValue(search),
      importLinkGetProvider.overrideWithValue(get ?? (u) async => LinkResponse(404, '', u)),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

const csv = 'Track name,Artist name,Playlist name,Type\n'
    'Alpha,Ann,Road Trip,Playlist\n'
    'Missing One,Bob,Road Trip,Playlist\n'
    'Alpha,Ann,Road Trip,Playlist\n'
    'Beta,Cat,Chill,Playlist\n'
    'Gamma,Dan,,Favorite\n';

void main() {
  test('a CSV import saves playlists and liked songs, and lists what was not found', () async {
    final c = container();
    final import = c.read(importProvider.notifier);
    import.readCsv(csv, fileName: 'export.csv');
    expect(c.read(importProvider).stage, ImportStage.ready);
    expect(c.read(importProvider).total, 5);

    await import.start();
    final state = c.read(importProvider);
    expect(state.stage, ImportStage.done);
    expect(state.processed, 5);
    expect(state.matched, 4);
    expect(state.cancelled, isFalse);
    expect(state.unmatched.single.track.title, 'Missing One');
    expect(state.unmatched.single.playlist, 'Road Trip');
    expect(state.likedAdded, 1);

    final library = c.read(libraryProvider);
    expect([for (final p in library.playlists) p.name], ['Road Trip', 'Chill']);
    expect(state.playlistIds, [for (final p in library.playlists) p.id]);
    // the repeated track is in the playlist once
    expect([for (final s in library.playlists.first.songs) s.id], ['yt-Alpha']);
    expect(library.playlists.first.source, isNull);
    expect(library.liked.single.id, 'yt-Gamma');
  });

  test('a file with nothing usable is an error, and reset clears it', () {
    final c = container();
    final import = c.read(importProvider.notifier);
    import.readCsv('foo,bar\n1,2');
    expect(c.read(importProvider).stage, ImportStage.idle);
    expect(c.read(importProvider).error, contains('No songs found'));
    import.reset();
    expect(c.read(importProvider).error, isNull);
  });

  test('a link error is shown; nothing starts', () async {
    final c = container();
    final import = c.read(importProvider.notifier);
    await import.readLink('https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M');
    expect(c.read(importProvider).stage, ImportStage.idle);
    expect(c.read(importProvider).error, contains('public'));
    await import.start();
    expect(c.read(libraryProvider).playlists, isEmpty);
  });

  test('importing the same link again replaces the playlist', () async {
    var songs = 2;
    final c = container(
      get: (u) async => LinkResponse(
        200,
        '{"title":"Mix","data":[${[for (var i = 0; i < songs; i++) '{"title":"S$i","artist":{"name":"A$i"}}'].join(',')}]}',
        u,
      ),
    );
    final import = c.read(importProvider.notifier);
    await import.readLink('https://www.deezer.com/playlist/42');
    await import.start();
    final first = c.read(libraryProvider).playlists.single;
    expect(first.songs.length, 2);
    expect(first.source, 'deezer');

    songs = 3;
    import.reset();
    await import.readLink('https://www.deezer.com/playlist/42');
    await import.start();
    final again = c.read(libraryProvider).playlists.single;
    expect(again.id, first.id);
    expect(again.songs.length, 3);
  });

  test('cancel keeps what was matched; reset throws it away', () async {
    final gates = <Completer<void>>[];
    Future<List<SongItem>> slow(String query, SearchFilter filter) async {
      final gate = Completer<void>();
      gates.add(gate);
      await gate.future;
      return findAll(query, filter);
    }

    final rows = [for (var i = 0; i < 12; i++) 'Song$i,Artist$i'].join('\n');
    final c = container(search: slow);
    final import = c.read(importProvider.notifier);
    import.readCsv('Title,Artist\n$rows', fileName: 'big.csv');
    final run = import.start();
    await pumpEventQueue();
    expect(gates.length, ImportController.workers);
    gates[0].complete();
    gates[1].complete();
    await pumpEventQueue();
    expect(c.read(importProvider).processed, 2);

    import.cancel();
    // a second tap while the last searches finish must not throw the results away
    import.cancel();
    for (final g in gates) {
      if (!g.isCompleted) g.complete();
    }
    await run;
    final state = c.read(importProvider);
    expect(state.stage, ImportStage.done);
    expect(state.cancelled, isTrue);
    expect(state.matched, 2);
    expect(state.unmatched, isEmpty);
    expect(c.read(libraryProvider).playlists.single.songs.length, 2);

    // a reset in the middle saves nothing
    gates.clear();
    import.reset();
    import.readCsv('Title,Artist\n$rows', fileName: 'other.csv');
    final second = import.start();
    await pumpEventQueue();
    import.reset();
    for (final g in gates) {
      g.complete();
    }
    await second;
    expect(c.read(importProvider).stage, ImportStage.idle);
    expect(c.read(libraryProvider).playlists.length, 1);
  });

  test('library: playlists survive JSON, likeAll skips known songs, delete removes', () {
    final c = container();
    final store = c.read(libraryProvider.notifier);
    const a = SongItem(id: 'a', title: 'A');
    const b = SongItem(id: 'b', title: 'B');
    store.toggleLike(a);
    expect(store.likeAll([a, b, b]), 1);
    expect([for (final s in c.read(libraryProvider).liked) s.id], ['b', 'a']);

    final saved = store.savePlaylist(
      LibraryPlaylist(id: 'p1', name: 'One', songs: const [a, b], at: DateTime(2026), source: 'spotify', url: 'u'),
    );
    final back = LibraryState.fromJson(c.read(libraryProvider).toJson());
    expect(back.playlists.single.name, 'One');
    expect(back.playlists.single.url, 'u');
    expect([for (final s in back.playlists.single.songs) s.id], ['a', 'b']);
    expect(back.playlists.single.artwork, isNull);

    // a partial import of the same link keeps the songs the old playlist had
    const d = SongItem(id: 'd', title: 'D');
    final partial = store.savePlaylist(
      LibraryPlaylist(id: 'p2', name: 'One', songs: const [d, a], at: DateTime(2026), url: 'u'),
      keepOld: true,
    );
    expect(partial.id, saved.id);
    expect([for (final s in c.read(libraryProvider).playlists.single.songs) s.id], ['d', 'a', 'b']);

    store.deletePlaylist(saved.id);
    expect(c.read(libraryProvider).playlists, isEmpty);
  });
}
