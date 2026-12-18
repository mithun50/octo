/// What an import reads from another music service, before it is matched to
/// YouTube Music.
library;

import '../models.dart';

/// One track of the other service's playlist.
class ImportTrack {
  const ImportTrack({
    required this.title,
    required this.artists,
    this.album,
    this.durationSec,
    this.explicit,
  });

  final String title;

  /// The main artist first.
  final List<String> artists;
  final String? album;
  final int? durationSec;

  /// Null when the source does not say.
  final bool? explicit;

  String get artistsText => artists.join(', ');

  @override
  String toString() => 'ImportTrack($title, $artistsText, $durationSec)';
}

/// A playlist, album or song read from a link or a file.
class ImportSource {
  const ImportSource({
    required this.name,
    this.author,
    this.cover,
    this.tracks = const [],
    this.songs = const [],
    this.total,
  });

  final String name;
  final String? author;
  final String? cover;

  /// Tracks that still need a match on YouTube Music.
  final List<ImportTrack> tracks;

  /// Songs that are YouTube Music's own already (a YouTube playlist).
  final List<SongItem> songs;

  /// How many tracks the original has, when the source says; more than
  /// [tracks] when it only hands out the first ones.
  final int? total;

  bool get truncated => total != null && total! > tracks.length + songs.length;
}

/// Why a link or file could not be read, in words for the user.
class ImportException implements Exception {
  const ImportException(this.message);

  final String message;

  @override
  String toString() => message;
}
