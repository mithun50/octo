import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/page_route.dart';
import '../../../music/models.dart' hide ArtistPage;
import '../../../playback/playback_providers.dart';
import '../artist_page.dart';
import '../collection_page.dart';

/// Reads the player from [container] and runs [action] on it, logging (not throwing) failures:
/// the player reports playback problems through its own error stream.
void runPlayer(ProviderContainer container, Future<Object?> Function(PlayerActions p) action) {
  final PlayerActions player;
  try {
    player = container.read(playerActionsProvider);
  } catch (e) {
    debugPrint('player unavailable: $e');
    return;
  }
  unawaited(action(player).then<void>((_) {}, onError: (Object e) => debugPrint('player action failed: $e')));
}

ProviderContainer _container(BuildContext context) => ProviderScope.containerOf(context, listen: false);

/// Replaces the queue with [songs] and plays [index].
void playSongs(BuildContext context, List<SongItem> songs, int index) {
  if (songs.isEmpty) return;
  final queue = List<SongItem>.unmodifiable(songs);
  runPlayer(_container(context), (p) => p.playQueue(queue, index.clamp(0, queue.length - 1)));
}

/// Plays [seed] followed by its radio.
void playRadio(BuildContext context, SongItem seed) => runPlayer(_container(context), (p) => p.playRadio(seed));

/// Turns shuffle on and plays [songs] from a random one.
void shufflePlay(BuildContext context, List<SongItem> songs) {
  if (songs.isEmpty) return;
  final queue = List<SongItem>.unmodifiable(songs);
  final start = math.Random().nextInt(queue.length);
  runPlayer(_container(context), (p) async {
    await p.setShuffle(true);
    await p.playQueue(queue, start);
    return null;
  });
}

/// Opens an album page on the current tab.
Future<void> openAlbum(BuildContext context, String browseId, {AlbumItem? preview}) =>
    pushPage<void>(context, CollectionPage.album(browseId: browseId, preview: preview));

/// Opens a playlist page on the current tab.
Future<void> openPlaylist(BuildContext context, String playlistId, {PlaylistItem? preview}) =>
    pushPage<void>(context, CollectionPage.playlist(playlistId: playlistId, preview: preview));

/// What tapping an item does: a song plays ([queue] from [index] when it sits in a song shelf,
/// else as a radio seed); albums, playlists and artists open their page.
void openItem(BuildContext context, YTItem item, {List<SongItem>? queue, int index = 0}) {
  switch (item) {
    case SongItem song:
      if (queue != null && queue.isNotEmpty) {
        playSongs(context, queue, index);
      } else {
        playRadio(context, song);
      }
    case AlbumItem album:
      openAlbum(context, album.id, preview: album);
    case PlaylistItem playlist:
      openPlaylist(context, playlist.id, preview: playlist);
    case ArtistItem artist:
      pushPage<void>(context, ArtistPage(artistId: artist.id, preview: artist));
  }
}

/// The songs among [items], for playing a mixed shelf as a queue.
List<SongItem> songsOf(Iterable<YTItem> items) => items.whereType<SongItem>().toList();

/// Where [song] sits among the songs of [items], for [openItem]'s queue index.
int songIndexIn(List<SongItem> songs, SongItem song) {
  final i = songs.indexWhere((s) => s.id == song.id);
  return i < 0 ? 0 : i;
}
