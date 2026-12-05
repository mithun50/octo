/// Riverpod wiring for music playback (plain providers, no codegen).
///
/// The audio service must start before `runApp`, so main.dart builds the
/// music data layer itself, starts the handler with [initAudioHandler] and
/// overrides the providers with those instances (one InnerTube shared by the
/// repository, the resolver and the handler):
///
/// ```dart
/// Future<void> main() async {
///   WidgetsFlutterBinding.ensureInitialized();
///   final locale = deviceContentLocale();
///   final innerTube = InnerTube(gl: locale.gl, hl: locale.hl);
///   final repo = MusicRepository(innerTube);
///   final resolver = StreamResolver(innerTube);
///   final handler = await initAudioHandler(resolver: resolver, repo: repo);
///   runApp(
///     ProviderScope(
///       overrides: [
///         innerTubeProvider.overrideWithValue(innerTube),
///         musicRepositoryProvider.overrideWithValue(repo),
///         streamResolverProvider.overrideWithValue(resolver),
///         audioHandlerProvider.overrideWithValue(handler),
///       ],
///       child: const OctoApp(),
///     ),
///   );
/// }
/// ```
///
/// Android also needs `MainActivity` to extend `AudioServiceActivity` and the
/// audio_service service and receiver in AndroidManifest.xml (done).
library;

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/models.dart';
import '../music/music_repository.dart';
import '../music/resolver/stream_resolver.dart';
import 'audio_handler.dart';

export 'audio_handler.dart'
    show NowPlaying, OctoAudioHandler, PlaybackError, RepeatMode;

/// Notification channel and service options (Requirement 12.1).
const AudioServiceConfig octoAudioServiceConfig = AudioServiceConfig(
  androidNotificationChannelId: 'com.octo.app.audio',
  androidNotificationChannelName: 'Playback',
  androidNotificationOngoing: true,
  androidStopForegroundOnPause: true,
);

/// Starts the audio service with an [OctoAudioHandler] and configures the
/// audio session. Call once, before `runApp`, then override
/// [audioHandlerProvider] with the result (see the library comment).
Future<OctoAudioHandler> initAudioHandler({
  required StreamResolver resolver,
  required MusicRepository repo,
}) async {
  final handler = await AudioService.init<OctoAudioHandler>(
    builder: () => OctoAudioHandler(resolver: resolver, repo: repo),
    config: octoAudioServiceConfig,
  );
  await handler.configureAudioSession();
  return handler;
}

/// The running handler. main.dart overrides it with the handler from
/// [initAudioHandler]; reading it without the override throws.
final audioHandlerProvider = Provider<OctoAudioHandler>(
  (ref) => throw UnimplementedError(
    'audioHandlerProvider must be overridden in main() with the handler '
    'returned by initAudioHandler()',
  ),
);

/// Queue, current song and play state. Changes on state changes, not on
/// position ticks.
final nowPlayingStreamProvider = StreamProvider<NowPlaying>(
  (ref) => ref.watch(audioHandlerProvider).nowPlayingStream,
);

/// The playback position, for seek bars and lyrics.
final positionProvider = StreamProvider<Duration>(
  (ref) => ref.watch(audioHandlerProvider).positionStream,
);

/// The latest playback problem as a plain message, for the top toast. Use
/// `ref.listen` so each new message shows once.
final playbackErrorsProvider = StreamProvider<String>(
  (ref) => ref.watch(audioHandlerProvider).errors.map((e) => e.message),
);

/// What the UI can ask the player to do.
class PlayerActions {
  PlayerActions(this._handler);

  final OctoAudioHandler _handler;

  /// Replaces the queue with [songs] and plays [index]. With the infinite
  /// queue on, radio songs follow when fewer than 3 are left.
  Future<void> playQueue(List<SongItem> songs, int index) =>
      _handler.playSongs(songs, index: index);

  /// Plays [seed] followed by its radio.
  Future<void> playRadio(SongItem seed) => _handler.playRadio(seed);

  Future<void> toggle() => _handler.toggle();
  Future<void> play() => _handler.play();
  Future<void> pause() => _handler.pause();
  Future<void> next() => _handler.skipToNext();

  /// Restarts the song after 3 s of it, otherwise plays the previous one.
  Future<void> previous() => _handler.skipToPrevious();

  Future<void> seek(Duration position) => _handler.seek(position);

  /// Plays the queue row at [index] (`NowPlaying.queue` order).
  Future<void> skipTo(int index) => _handler.skipToQueueItem(index);

  Future<void> setShuffle(bool enabled) => _handler.setShuffle(enabled);

  /// off, all, one, off. Returns the new mode.
  Future<RepeatMode> cycleRepeat() => _handler.cycleRepeat();

  /// "Play next". False when the same song is already next.
  Future<bool> addNext(SongItem song) => _handler.addNext(song);

  /// "Add to queue". False when the same song was just added
  /// (Requirement 7.5).
  Future<bool> addToQueue(SongItem song) => _handler.addToQueue(song);

  /// Removes the queue row at [index].
  Future<void> remove(int index) => _handler.removeAt(index);

  /// Moves the queue row at [from] to [to]. [to] is the final index (list
  /// `removeAt` then `insert`); a `ReorderableListView.onReorder` newIndex
  /// needs `if (newIndex > oldIndex) newIndex -= 1` first.
  Future<void> move(int from, int to) => _handler.move(from, to);

  Future<void> stop() => _handler.stop();
}

final playerActionsProvider = Provider<PlayerActions>(
  (ref) => PlayerActions(ref.watch(audioHandlerProvider)),
);
