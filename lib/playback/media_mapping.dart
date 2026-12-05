/// Conversions between Octo's music models and the audio_service and
/// just_audio types.
library;

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import '../music/models.dart';
import 'queue_controller.dart';

/// Artwork size sent to the media session, in px.
const int mediaArtSize = 544;

/// [MediaItem.extras] key holding the [QueueEntry.serial] a player source
/// belongs to, so player events can be matched to queue entries even when a
/// song is queued twice.
const String queueSerialKey = 'qid';

/// The media session's view of [song].
MediaItem mediaItemFor(SongItem song, {int? serial, Duration? duration}) {
  final thumb = song.thumbnail;
  final seconds = song.durationSec;
  return MediaItem(
    id: song.id,
    title: song.title,
    artist: song.artistsText.isEmpty ? null : song.artistsText,
    album: song.album?.name,
    artUri: thumb == null || thumb.isEmpty
        ? null
        : Uri.tryParse(thumbnailAt(thumb, mediaArtSize)),
    duration: duration ?? (seconds == null ? null : Duration(seconds: seconds)),
    extras: {
      queueSerialKey: ?serial,
      if (song.isVideo) 'isVideo': true,
    },
  );
}

/// The queue serial stored by [mediaItemFor], from a player source's tag.
int? serialOfTag(Object? tag) {
  if (tag is! MediaItem) return null;
  final serial = tag.extras?[queueSerialKey];
  return serial is int ? serial : null;
}

/// A [SongItem] for a [MediaItem] that came from outside the app (the media
/// session's queue commands).
SongItem songFromMediaItem(MediaItem item) => SongItem(
  id: item.id,
  title: item.title,
  artists: [
    if (item.artist case final artist? when artist.isNotEmpty) ArtistRef(artist),
  ],
  durationSec: item.duration?.inSeconds,
  thumbnail: item.artUri?.toString(),
  isVideo: item.extras?['isVideo'] == true,
);

/// The media session's processing state.
///
/// [resolving] (a stream URL is being fetched) shows as loading, and so does
/// a completed player when the handler is about to load the next item
/// ([hasNext]), so the notification does not flash "ended" between songs.
AudioProcessingState processingStateFor(
  ProcessingState state, {
  bool resolving = false,
  bool hasNext = false,
}) {
  if (resolving) return AudioProcessingState.loading;
  return switch (state) {
    ProcessingState.idle => AudioProcessingState.idle,
    ProcessingState.loading => AudioProcessingState.loading,
    ProcessingState.buffering => AudioProcessingState.buffering,
    ProcessingState.ready => AudioProcessingState.ready,
    ProcessingState.completed =>
      hasNext ? AudioProcessingState.loading : AudioProcessingState.completed,
  };
}

AudioServiceRepeatMode serviceRepeatModeFor(RepeatMode mode) => switch (mode) {
  RepeatMode.off => AudioServiceRepeatMode.none,
  RepeatMode.all => AudioServiceRepeatMode.all,
  RepeatMode.one => AudioServiceRepeatMode.one,
};

RepeatMode repeatModeFromService(AudioServiceRepeatMode mode) =>
    switch (mode) {
      AudioServiceRepeatMode.none => RepeatMode.off,
      AudioServiceRepeatMode.one => RepeatMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => RepeatMode.all,
    };

LoopMode loopModeFor(RepeatMode mode) => switch (mode) {
  RepeatMode.off => LoopMode.off,
  RepeatMode.all => LoopMode.all,
  RepeatMode.one => LoopMode.one,
};

RepeatMode repeatModeFromLoop(LoopMode mode) => switch (mode) {
  LoopMode.off => RepeatMode.off,
  LoopMode.all => RepeatMode.all,
  LoopMode.one => RepeatMode.one,
};
