/// What the playback engine tells the UI.
library;

import 'package:just_audio/just_audio.dart' show LoopMode;

import '../music/models.dart';
import '../music/resolver/stream_resolver.dart';

/// A snapshot of the music player for the UI.
///
/// Emitted on state changes (play, pause, buffering, track change, queue
/// edits), not on every position tick: use `OctoAudioHandler.positionStream`
/// (or `positionProvider`) for a moving seek bar.
class NowPlaying {
  const NowPlaying({
    this.queue = const [],
    this.index = -1,
    this.playing = false,
    this.buffering = false,
    this.position = Duration.zero,
    this.duration,
    this.stream,
    this.shuffle = false,
    this.repeat = LoopMode.off,
  });

  static const NowPlaying idle = NowPlaying();

  /// The queue in play order (shuffled order while [shuffle] is on), which
  /// is the order the queue page lists. Row indices go straight to
  /// `PlayerActions.remove`, `move` and `skipTo`.
  final List<SongItem> queue;

  /// Position of the current song in [queue], -1 when the queue is empty.
  final int index;

  /// Whether playback is wanted (true while buffering towards play).
  final bool playing;

  /// Resolving a stream, loading or buffering.
  final bool buffering;

  /// Position when this snapshot was taken.
  final Duration position;

  /// The player's duration once known, else the song's listed duration.
  final Duration? duration;

  /// The resolved stream of the current song (codec, bitrate, loudness), or
  /// null while it is being resolved.
  final ResolvedStream? stream;
  final bool shuffle;

  /// Repeat mode: [LoopMode.off], [LoopMode.all] or [LoopMode.one].
  final LoopMode repeat;

  SongItem? get current =>
      index >= 0 && index < queue.length ? queue[index] : null;

  bool get hasNext => index >= 0 && index < queue.length - 1;

  @override
  String toString() =>
      'NowPlaying(${current?.id}, $index/${queue.length}, '
      'playing: $playing, buffering: $buffering)';
}

/// A playback problem worth a top toast (Requirement 12.5).
class PlaybackError {
  const PlaybackError(this.message, {this.videoId, this.fatal = false});

  /// Plain reason for the user (the resolver's `StreamFailure.message` when
  /// resolution failed).
  final String message;
  final String? videoId;

  /// Playback stopped because of it (for example after 5 failures in a row).
  final bool fatal;

  @override
  String toString() => 'PlaybackError($message)';
}
