/// What an import reads from another service, before and after matching.
///
/// A port of mochy:importer/ImportModels.kt, limited to links and CSV files.
library;

import '../models.dart';

/// One track as the other service describes it.
class ImportedTrack {
  const ImportedTrack({
    required this.title,
    required this.artist,
    this.album,
    this.durationMs,
    this.videoId,
    this.thumbnail,
    this.song,
  });

  final String title;

  /// Every artist in one string, the way the source wrote it ("A, B & C").
  final String artist;
  final String? album;
  final int? durationMs;

  /// The exact YouTube id when the source knows it (a YouTube link, a CSV with a Video ID
  /// column). Nothing is searched then.
  final String? videoId;
  final String? thumbnail;

  /// The whole song when the source is YouTube Music itself.
  final SongItem? song;

  @override
  String toString() => 'ImportedTrack($title, $artist)';
}

/// Where imported music came from.
enum ImportSource {
  spotify('spotify', 'Spotify'),
  appleMusic('apple_music', 'Apple Music'),
  deezer('deezer', 'Deezer'),
  youtubeMusic('youtube_music', 'YouTube Music'),

  /// A file with no service of its own (a TuneMyMusic or Exportify CSV).
  file('file', 'a file');

  const ImportSource(this.key, this.label);

  final String key;
  final String label;

  static ImportSource? fromKey(String? key) {
    for (final s in values) {
      if (s.key == key) return s;
    }
    return null;
  }
}

/// One playlist (or album) read from a source.
class ImportedPlaylist {
  const ImportedPlaylist({required this.name, required this.tracks, this.cover, this.url});

  final String name;
  final List<ImportedTrack> tracks;
  final String? cover;

  /// The share link it was read from.
  final String? url;
}

/// Everything one link or file holds.
class ParsedImport {
  const ParsedImport({
    this.liked = const [],
    this.playlists = const [],
    this.warnings = const [],
    this.source = ImportSource.file,
  });

  /// Tracks the source marks as favourites; they become liked songs.
  final List<ImportedTrack> liked;
  final List<ImportedPlaylist> playlists;

  /// Things to know before importing, for example a link that only shares part of a playlist.
  final List<String> warnings;
  final ImportSource source;

  int get totalSongs => liked.length + playlists.fold(0, (sum, p) => sum + p.tracks.length);
  bool get isEmpty => totalSongs == 0;
}

/// A problem reading a link or file, worded for the user.
class ImportException implements Exception {
  const ImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A track no song was found for, with the playlist it belongs to.
class UnmatchedTrack {
  const UnmatchedTrack(this.track, this.playlist);

  final ImportedTrack track;
  final String? playlist;
}
