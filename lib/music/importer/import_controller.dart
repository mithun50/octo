/// Runs an import: reads a link or a CSV file, matches every track to a YouTube Music song and
/// saves the result as playlists and liked songs in the library.
///
/// The work lives in a provider, so it carries on when the import page is closed.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../library/library_store.dart';
import '../innertube/http.dart';
import '../models.dart';
import '../music_providers.dart';
import 'csv_import.dart';
import 'import_models.dart';
import 'link_importer.dart';
import 'track_matcher.dart';

enum ImportStage {
  /// Nothing read yet.
  idle,

  /// Fetching the link.
  reading,

  /// Read; waiting for the user to start.
  ready,

  /// Matching tracks.
  running,

  /// Finished or cancelled; what was matched is saved.
  done,
}

@immutable
class ImportState {
  const ImportState({
    this.stage = ImportStage.idle,
    this.parsed,
    this.error,
    this.total = 0,
    this.processed = 0,
    this.matched = 0,
    this.unmatched = const [],
    this.playlistIds = const [],
    this.likedAdded = 0,
    this.cancelled = false,
  });

  final ImportStage stage;
  final ParsedImport? parsed;

  /// Why the link or file could not be read.
  final String? error;
  final int total;
  final int processed;
  final int matched;
  final List<UnmatchedTrack> unmatched;

  /// The library playlists this import saved.
  final List<String> playlistIds;
  final int likedAdded;
  final bool cancelled;

  double get progress => total == 0 ? 0 : processed / total;
}

/// The search an import matches with. Overridden in tests.
final importSearchProvider = Provider<SongSearch>((ref) {
  final repo = ref.watch(musicRepositoryProvider);
  return (query, filter) async => (await repo.search(query, filter)).items.whereType<SongItem>().toList();
});

/// Fetches share pages. Overridden in tests.
final importLinkGetProvider = Provider<LinkGet>((ref) {
  final dio = createMusicDio(
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(seconds: 30),
  );
  ref.onDispose(dio.close);
  return dioLinkGet(dio);
});

class ImportController extends Notifier<ImportState> {
  /// Searches running at once.
  static const int workers = 4;

  int _run = 0;
  int? _cancelledRun;

  /// The run [start] is matching for, until it is cancelled or replaced.
  int? _activeRun;

  @override
  ImportState build() => const ImportState();

  /// Forgets what was read. A running import is stopped; what it matched so far is not saved.
  void reset() {
    _run++;
    state = const ImportState();
  }

  Future<void> readLink(String link) async {
    final run = ++_run;
    state = const ImportState(stage: ImportStage.reading);
    try {
      final importer = LinkImporter(ref.read(importLinkGetProvider), ref.read(musicRepositoryProvider));
      final parsed = await importer.fetch(link);
      if (run != _run) return;
      _ready(parsed);
    } on ImportException catch (e) {
      if (run == _run) state = ImportState(error: e.message);
    } on Exception {
      if (run == _run) state = const ImportState(error: "Couldn't read that link. Try again.");
    }
  }

  /// Reads the text of a CSV file named [fileName].
  void readCsv(String text, {String? fileName}) {
    _run++;
    var name = (fileName ?? '').trim();
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    final parsed = parseImportCsv(text, fallbackName: name.isEmpty ? 'Imported playlist' : name);
    if (parsed.isEmpty) {
      state = const ImportState(
        error: 'No songs found in that file. It needs a header row with a track name and an artist column.',
      );
      return;
    }
    _ready(parsed);
  }

  void _ready(ParsedImport parsed) {
    if (parsed.isEmpty) {
      state = const ImportState(error: 'There are no songs in there.');
      return;
    }
    state = ImportState(stage: ImportStage.ready, parsed: parsed, total: parsed.totalSongs);
  }

  /// Stops matching. The songs matched so far are saved.
  void cancel() {
    // a second tap while the last searches wind down must not move the run on again, or the
    // results would be thrown away and the page left on "running"
    if (state.stage == ImportStage.running && _activeRun == _run) _cancelledRun = _run++;
  }

  /// Matches every track and saves the playlists.
  Future<void> start() async {
    final parsed = state.parsed;
    if (parsed == null || state.stage != ImportStage.ready) return;
    final run = ++_run;
    _activeRun = run;
    final matcher = TrackMatcher(ref.read(importSearchProvider));

    // every track with the list it belongs to: null for the liked songs
    final jobs = <(ImportedTrack, ImportedPlaylist?)>[
      for (final t in parsed.liked) (t, null),
      for (final p in parsed.playlists)
        for (final t in p.tracks) (t, p),
    ];
    final found = List<SongItem?>.filled(jobs.length, null);
    final tried = List<bool>.filled(jobs.length, false);
    var next = 0;
    var processed = 0;
    var matched = 0;
    var failed = false;
    state = ImportState(stage: ImportStage.running, parsed: parsed, total: jobs.length);

    Future<void> worker() async {
      while (run == _run && next < jobs.length) {
        final i = next++;
        SongItem? song;
        try {
          song = await matcher.match(jobs[i].$1);
        } on Exception {
          song = null;
          failed = true;
        }
        if (run != _run) return;
        found[i] = song;
        tried[i] = true;
        processed++;
        if (song != null) matched++;
        state = ImportState(
          stage: ImportStage.running,
          parsed: parsed,
          total: jobs.length,
          processed: processed,
          matched: matched,
        );
      }
    }

    await Future.wait([for (var i = 0; i < workers; i++) worker()]);
    // reset() moved on to something else; only cancel() keeps what was matched
    final cancelled = run != _run;
    if (cancelled && _cancelledRun != run) return;

    final library = ref.read(libraryProvider.notifier);
    final liked = <SongItem>[];
    final songsOf = <ImportedPlaylist, List<SongItem>>{};
    final unmatched = <UnmatchedTrack>[];
    for (var i = 0; i < jobs.length; i++) {
      final (track, playlist) = jobs[i];
      final song = found[i];
      if (song == null) {
        if (tried[i]) unmatched.add(UnmatchedTrack(track, playlist?.name));
      } else if (playlist == null) {
        liked.add(song);
      } else {
        songsOf.putIfAbsent(playlist, () => []).add(song);
      }
    }

    final now = DateTime.now();
    final ids = <String>[];
    var n = 0;
    // saved last to first, so the first playlist of the file ends on top
    for (final p in parsed.playlists.reversed) {
      final seen = <String>{};
      final songs = [for (final s in songsOf[p] ?? const <SongItem>[]) if (seen.add(s.id)) s];
      if (songs.isEmpty) continue;
      final saved = library.savePlaylist(LibraryPlaylist(
        id: 'pl_${now.microsecondsSinceEpoch}_${n++}',
        name: p.name,
        songs: songs,
        at: now,
        cover: p.cover,
        source: parsed.source == ImportSource.file ? null : parsed.source.key,
        url: p.url,
      ), keepOld: cancelled || failed);
      ids.insert(0, saved.id);
    }
    final likedAdded = library.likeAll(liked);

    state = ImportState(
      stage: ImportStage.done,
      parsed: parsed,
      total: jobs.length,
      processed: processed,
      matched: matched,
      unmatched: unmatched,
      playlistIds: ids,
      likedAdded: likedAdded,
      cancelled: cancelled,
    );
  }
}

final importProvider = NotifierProvider<ImportController, ImportState>(ImportController.new);
