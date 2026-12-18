/// Turns a pasted link or a CSV file into YouTube Music songs.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models.dart';
import '../music_providers.dart';
import '../music_repository.dart';
import 'import_link.dart';
import 'import_models.dart';
import 'spotify_embed.dart';
import 'track_matcher.dart';

final playlistImporterProvider = Provider<PlaylistImporter>(
  (ref) => PlaylistImporter(ref.watch(musicRepositoryProvider)),
);

class PlaylistImporter {
  PlaylistImporter(this._repo, {SpotifyEmbed? spotify})
    : _spotify = spotify ?? SpotifyEmbed();

  final MusicRepository _repo;
  final SpotifyEmbed _spotify;

  /// Searches running at once: quick, without looking like a flood.
  static const int parallel = 4;
  static const int _maxYouTubePages = 100;

  static const String likedHelp =
      'Your Liked Songs are private, so Spotify has no link that others can '
      'open. In Spotify, select the songs, add them to a new playlist, make it '
      'public and paste its link. For more than 100 songs, use a CSV file.';

  /// Reads what [text] links to. Throws an [ImportException] with a message
  /// for the user, or a transport failure when there is no connection.
  Future<ImportSource> read(String text) async {
    var link = ImportLink.parse(text);
    if (link == null) {
      throw const ImportException(
        'Paste a link to a Spotify playlist, album or song, or to a YouTube playlist.',
      );
    }
    if (link.kind == ImportLinkKind.spotifyShort) {
      link = await _spotify.expand(link.id);
    }
    switch (link.kind) {
      case ImportLinkKind.spotifyLiked:
        throw const ImportException(likedHelp);
      case ImportLinkKind.youTubePlaylist:
        return _youTube(link.id);
      default:
        final source = await _spotify.load(link);
        if (source.tracks.isEmpty) {
          throw const ImportException('There are no songs in that playlist.');
        }
        return source;
    }
  }

  Future<ImportSource> _youTube(String id) async {
    final first = await _repo.playlist(id);
    final songs = [...first.songs];
    final seen = <String>{};
    var next = first.continuation;
    while (next != null && seen.add(next) && seen.length < _maxYouTubePages) {
      final page = await _repo.playlist(id, continuation: next);
      songs.addAll(page.songs);
      next = page.continuation;
    }
    if (songs.isEmpty) {
      throw const ImportException(
        "YouTube didn't show any songs for that link. Check that the playlist is public or unlisted.",
      );
    }
    return ImportSource(
      name: first.playlist.title.isEmpty ? 'YouTube playlist' : first.playlist.title,
      author: first.playlist.author,
      cover: first.playlist.thumbnail,
      songs: songs,
    );
  }

  /// The YouTube Music song for [track].
  Future<TrackMatch> match(ImportTrack track) async {
    final first = await _search('${track.title} ${track.artists.take(2).join(' ')}');
    final best = bestMatch(track, first);
    if (best.song != null && !best.needsReview) return best;
    // "Song (From the Film) - Remastered 2011" finds less than "Song"
    final plain = '${track.artists.firstOrNull ?? ''} ${splitTitle(track.title).title}'.trim();
    final again = bestMatch(track, await _search(plain));
    return again.score > best.score ? again : best;
  }

  Future<List<SongItem>> _search(String query) async =>
      (await _repo.search(query, SearchFilter.songs)).items.whereType<SongItem>().toList();

  /// Matches every track of [tracks] that [results] does not hold yet (by
  /// index), filling it in as answers come. Throws the first failure, so a
  /// lost connection never passes for "not on YouTube Music"; calling it
  /// again carries on with what is missing. [cancelled] stops it early.
  Future<void> matchAll(
    List<ImportTrack> tracks,
    Map<int, TrackMatch> results, {
    void Function()? onProgress,
    bool Function()? cancelled,
  }) async {
    final todo = [
      for (var i = 0; i < tracks.length; i++)
        if (!results.containsKey(i)) i,
    ];
    var at = 0;
    Object? failure;
    StackTrace? trace;
    Future<void> worker() async {
      while (at < todo.length && failure == null && !(cancelled?.call() ?? false)) {
        final i = todo[at++];
        try {
          results[i] = await match(tracks[i]);
          onProgress?.call();
        } on Object catch (e, st) {
          failure ??= e;
          trace ??= st;
        }
      }
    }

    await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
  }
}
