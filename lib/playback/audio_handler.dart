/// The music player behind the media session (design.md section 10).
///
/// [OctoAudioHandler] owns one just_audio [AudioPlayer] and keeps its
/// playlist at the sliding window [current, next] (section 10.2). The queue
/// logic lives in [QueueController] and the window logic in [planWindow] and
/// [diffWindow]; this class only moves data between them, the resolver and
/// the player.
library;

import 'dart:async';
import 'dart:developer' as developer;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart';

import '../music/innertube/failures.dart';
import '../music/models.dart';
import '../music/music_repository.dart';
import '../music/network_monitor.dart';
import '../music/resolver/stream_resolver.dart';
import 'media_mapping.dart';
import 'playback_messages.dart';
import 'playback_models.dart';
import 'playback_rules.dart';
import 'player_window.dart';
import 'queue_controller.dart';

export 'playback_models.dart';
export 'queue_controller.dart' show RepeatMode;

/// A queue entry loaded into the player, with the stream it plays.
class _Loaded {
  _Loaded(this.entry, this.stream);

  final QueueEntry<SongItem> entry;
  final ResolvedStream stream;
}

/// A song that failed for lack of a connection, waiting for it to return.
class _NetworkWait {
  _NetworkWait(this.entry, this.position, {required this.resume});

  final QueueEntry<SongItem> entry;

  /// Where to continue in [entry].
  final Duration position;

  /// Whether to play when it loads; a pause while waiting clears it.
  bool resume;
}

/// Holds the latest value and replays it to every new listener.
class _Latest<T> {
  _Latest(this._value);

  T _value;
  final StreamController<T> _changes = StreamController<T>.broadcast();

  T get value => _value;

  void add(T value) {
    _value = value;
    if (!_changes.isClosed) _changes.add(value);
  }

  Stream<T> get stream => Stream<T>.multi((sink) {
    sink.add(_value);
    final sub = _changes.stream.listen(
      sink.add,
      onError: sink.addError,
      onDone: sink.close,
    );
    sink.onCancel = sub.cancel;
  });

  Future<void> close() => _changes.close();
}

class OctoAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  /// [network] defaults to [NetworkMonitor.shared], the pages' monitor.
  /// [createPlayer] is for tests: it gets the audio pipeline the real
  /// player would use. [timings] shortens the failure waits in tests.
  OctoAudioHandler({
    required this._resolver,
    required this._repo,
    NetworkMonitor? network,
    @visibleForTesting AudioPlayer Function(AudioPipeline pipeline)? createPlayer,
    @visibleForTesting this._timings = const FailureTimings(),
  }) : _network = network ?? NetworkMonitor.shared,
       _recoveries = RecoveryBudget(resetAfter: _timings.budgetReset) {
    final pipeline = AudioPipeline(androidAudioEffects: [_loudness]);
    _player =
        createPlayer?.call(pipeline) ??
        AudioPlayer(
          // Android sends the client's stream headers natively.
          useProxyForRequestHeaders: false,
          // Focus changes are handled here: just_audio only ducks game audio.
          handleInterruptions: false,
          // Skipping after errors is decided here, against the queue.
          maxSkipsOnError: 0,
          audioPipeline: pipeline,
        );
    _listenToPlayer();
  }

  final StreamResolver _resolver;
  final MusicRepository _repo;
  final NetworkMonitor _network;
  final FailureTimings _timings;
  final AndroidLoudnessEnhancer _loudness = AndroidLoudnessEnhancer();
  late final AudioPlayer _player;

  final QueueController<SongItem> _queue = QueueController<SongItem>(
    idOf: (song) => song.id,
  );

  /// Mirrors the player's playlist: index 0 is the current entry.
  final List<_Loaded> _window = [];

  /// Bumped by every full rebuild; async work from an older one is dropped.
  int _gen = 0;

  /// Bumped when a new queue is played; radio pages for an old one are
  /// dropped.
  int _session = 0;

  /// The entry whose stream is being resolved for player index 0.
  QueueEntry<SongItem>? _resolvingEntry;
  bool get _resolving => _resolvingEntry != null;

  /// Songs that failed in a row; reset when one gets ready to play.
  int _failures = 0;

  /// Stream re-fetches per entry after player errors.
  final RecoveryBudget _recoveries;

  /// The song waiting for the connection to come back, if any.
  _NetworkWait? _waiting;

  /// Retries after offline failures since a song last got ready.
  int _networkRetries = 0;

  /// When the current offline spell began, for [networkWaitLimit].
  DateTime? _offlineSince;
  Timer? _networkDelay;
  Timer? _networkLimit;
  bool _networkDelayDone = false;
  StreamSubscription<bool>? _networkChanges;

  /// Player durations by entry serial, once the player knows them.
  final Map<int, Duration> _durations = {};

  RadioSource? _radio;
  bool _radioExhausted = false;
  bool _extending = false;
  DateTime? _extendRetryAt;

  bool _ducked = false;
  bool _muted = false;
  bool _resumeAfterInterruption = false;
  String? _fatalError;

  List<SongItem> _items = const [];
  final _Latest<NowPlaying> _now = _Latest(NowPlaying.idle);
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];

  // ---------------------------------------------------------------------
  // Settings (the settings screen writes these).

  /// Append radio songs when fewer than 3 follow the current one.
  bool infiniteQueue = true;

  /// Move on to the next song when one fails to load (Requirement 12.5).
  bool skipOnFailure = true;

  AudioQuality audioQuality = AudioQuality.auto;

  /// Whether the network is metered, for [AudioQuality.auto].
  bool metered = false;

  bool _normalization = true;
  bool get normalization => _normalization;
  set normalization(bool enabled) {
    _normalization = enabled;
    _fireAndForget(
      _applyNormalization(_window.isEmpty ? null : _window.first.stream),
      'normalization',
    );
  }

  // ---------------------------------------------------------------------
  // Read side for the UI.

  NowPlaying get nowPlaying => _now.value;

  /// The current [NowPlaying], then every change.
  Stream<NowPlaying> get nowPlayingStream => _now.stream;

  /// The playback position, from just_audio.
  Stream<Duration> get positionStream => _player.positionStream;

  /// Problems worth telling the user about (one event per failure).
  Stream<PlaybackError> get errors => _errors.stream;

  /// Whether a song is waiting for the connection to come back.
  bool get waitingForNetwork => _waiting != null;

  /// Called once by `initAudioHandler`: music focus, ducking to 20% and
  /// pausing when headphones are unplugged (Requirement 12.2).
  Future<void> configureAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(
        const AudioSessionConfiguration.music().copyWith(
          androidWillPauseWhenDucked: false,
        ),
      );
      _subs.add(session.interruptionEventStream.listen(_onInterruption));
      _subs.add(session.becomingNoisyEventStream.listen((_) => pause()));
    } on Object catch (e) {
      // Windows and Linux have no audio session; playback works without one
      _log('Audio session: $e');
    }
  }

  // ---------------------------------------------------------------------
  // Commands.

  /// Replaces the queue with [songs] and plays [index].
  Future<void> playSongs(List<SongItem> songs, {int index = 0}) async {
    if (songs.isEmpty) return;
    _startSession(null);
    _queue.setItems(songs, index: index);
    _publishQueue();
    unawaited(_maybeExtend());
    await _rebuild(autoplay: true);
  }

  /// Plays [seed] followed by its radio.
  Future<void> playRadio(SongItem seed) async {
    _startSession(RadioSource.radioOf(seed.id));
    _queue.setItems([seed]);
    _publishQueue();
    unawaited(_maybeExtend());
    await _rebuild(autoplay: true);
  }

  @override
  Future<void> play() async {
    if (_queue.isEmpty) return;
    _resumeAfterInterruption = false;
    final wait = _waiting;
    if (wait != null) {
      // Asked again while offline: try now, from where it stopped, and say
      // so again if it still fails.
      _cancelNetworkWait();
      _networkRetries = 0;
      final current = _queue.currentEntry;
      await _rebuild(
        position: identical(current, wait.entry) ? wait.position : Duration.zero,
        autoplay: true,
      );
      return;
    }
    if (_window.isEmpty && !_resolving) {
      await _rebuild(autoplay: true);
      return;
    }
    // Completes only when playback pauses or ends, so it is not awaited.
    _fireAndForget(_player.play(), 'play');
  }

  @override
  Future<void> pause() async {
    _resumeAfterInterruption = false;
    // Still reloads when the connection returns, but stays paused.
    _waiting?.resume = false;
    await _player.pause();
  }

  Future<void> toggle() => _player.playing ? pause() : play();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() async {
    _resumeAfterInterruption = false;
    _cancelNetworkWait();
    await _player.stop();
    _publishState();
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    if (!_player.playing) await stop();
  }

  @override
  Future<void> skipToNext() async {
    final next = _queue.nextIndex();
    if (next == null) return;
    await _goTo(next);
  }

  /// Restarts the song after 3 s, otherwise goes to the previous one.
  @override
  Future<void> skipToPrevious() async {
    final previous = _queue.previousIndex();
    if (restartsOnPrevious(_player.position) || previous == null) {
      await _player.seek(Duration.zero);
      return;
    }
    _queue.jump(previous);
    await _rebuild();
  }

  /// Plays the queue item at [index] (play order).
  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _queue.length) return;
    if (index == _queue.index && _window.isNotEmpty && !_resolving) {
      await _player.seek(Duration.zero);
      _fireAndForget(_player.play(), 'play');
      return;
    }
    await _goTo(index, autoplay: true);
  }

  Future<void> setShuffle(bool enabled) async {
    _queue.setShuffle(enabled);
    _publishQueue();
    await _reconcile();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) =>
      setShuffle(shuffleMode != AudioServiceShuffleMode.none);

  Future<void> setRepeat(RepeatMode mode) async {
    _queue.setRepeat(mode);
    await _reconcile();
    unawaited(_maybeExtend());
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) =>
      setRepeat(repeatModeFromService(repeatMode));

  /// off, all, one, off. Returns the new mode.
  Future<RepeatMode> cycleRepeat() async {
    final mode = _queue.cycleRepeat();
    await _reconcile();
    unawaited(_maybeExtend());
    return mode;
  }

  /// "Play next". False when the same song is already next.
  Future<bool> addNext(SongItem song) async {
    if (!_queue.insertNext(song)) return false;
    _radioExhausted = false;
    _publishQueue();
    await _reconcile();
    return true;
  }

  /// "Add to queue". False when the same song was just added.
  Future<bool> addToQueue(SongItem song) async {
    if (!_queue.add(song)) return false;
    _radioExhausted = false;
    _publishQueue();
    await _reconcile();
    return true;
  }

  /// Removes the queue item at [position] (play order).
  Future<void> removeAt(int position) async {
    if (position < 0 || position >= _queue.length) return;
    final wasCurrent = position == _queue.index;
    final wasLast = position == _queue.length - 1;
    _queue.remove(position);
    // Removing the playing last song leaves the previous one current; do not
    // start replaying it.
    if (wasCurrent && wasLast) await _player.pause();
    _publishQueue();
    await _reconcile();
  }

  /// Moves the queue item at [from] to [to] (play order, list semantics).
  Future<void> move(int from, int to) async {
    final n = _queue.length;
    if (from < 0 || from >= n || to < 0 || to >= n || from == to) return;
    _queue.move(from, to);
    _publishQueue();
    await _reconcile();
  }

  // Media session queue commands, mapped onto the same operations.

  @override
  Future<void> addQueueItem(MediaItem mediaItem) async {
    await addToQueue(_songFor(mediaItem));
  }

  @override
  Future<void> addQueueItems(List<MediaItem> mediaItems) async {
    for (final item in mediaItems) {
      _queue.add(_songFor(item));
    }
    _publishQueue();
    await _reconcile();
  }

  @override
  Future<void> insertQueueItem(int index, MediaItem mediaItem) async {
    if (!_queue.add(_songFor(mediaItem))) return;
    final to = index.clamp(0, _queue.length - 1);
    if (to != _queue.length - 1) _queue.move(_queue.length - 1, to);
    _publishQueue();
    await _reconcile();
  }

  @override
  Future<void> removeQueueItem(MediaItem mediaItem) async {
    final position = _queue.items.indexWhere((s) => s.id == mediaItem.id);
    if (position >= 0) await removeAt(position);
  }

  @override
  Future<void> removeQueueItemAt(int index) => removeAt(index);

  @override
  Future<void> updateQueue(List<MediaItem> queue) async {
    final songs = [for (final item in queue) _songFor(item)];
    final currentId = _queue.current?.id;
    final keep = songs.indexWhere((s) => s.id == currentId);
    _queue.setItems(songs, index: keep < 0 ? 0 : keep);
    _publishQueue();
    await _reconcile();
  }

  @override
  Future<void> updateMediaItem(MediaItem mediaItem) async {}

  SongItem _songFor(MediaItem item) {
    for (final song in _queue.originalItems) {
      if (song.id == item.id) return song;
    }
    return songFromMediaItem(item);
  }

  Future<void> dispose() async {
    _gen++;
    _cancelNetworkWait();
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _player.dispose();
    await _errors.close();
    await _now.close();
  }

  // ---------------------------------------------------------------------
  // The window.

  void _startSession(RadioSource? radio) {
    _session++;
    _radio = radio;
    _radioExhausted = false;
    _extending = false;
    _extendRetryAt = null;
    _failures = 0;
    _recoveries.clear();
    _cancelNetworkWait();
    _networkRetries = 0;
    _offlineSince = null;
    _durations.clear();
    _fatalError = null;
  }

  /// Goes to [position], using the prefetched source when it is the one.
  Future<void> _goTo(int position, {bool autoplay = false}) async {
    final target = _queue.entryAt(position);
    if (!_resolving &&
        _window.length > 1 &&
        identical(_window[1].entry, target)) {
      // The hand-off listener does the bookkeeping.
      await _player.seek(Duration.zero, index: 1);
      if (autoplay) _fireAndForget(_player.play(), 'play');
      return;
    }
    _queue.jump(position);
    await _rebuild(autoplay: autoplay);
  }

  /// Loads the current entry into the player from scratch, then prefetches
  /// the next one. Keeps the play/pause state unless [autoplay].
  Future<void> _rebuild({
    Duration position = Duration.zero,
    bool autoplay = false,
  }) async {
    final gen = ++_gen;
    // Whatever was waiting for the connection is superseded.
    _cancelNetworkWait();
    final plan = planWindow(_queue);
    final entry = plan.current;
    _window.clear();
    if (entry == null) {
      await _halt();
      return;
    }
    _resolvingEntry = entry;
    _fatalError = null;
    // The old song may still be playing until the new source is set.
    _setMuted(true);
    if (autoplay) _fireAndForget(_player.play(), 'play');
    _publishCurrent();

    final ResolvedStream stream;
    try {
      stream = await _resolve(entry.item);
    } on Object catch (e) {
      if (gen != _gen) return;
      _resolvingEntry = null;
      if (_isOffline(e)) {
        _log(
          'No connection for ${entry.item.id}: ${technicalDetail(e)}',
          level: 'WARNING',
        );
        await _waitForNetwork(entry, position, resume: _player.playing);
        return;
      }
      await _fail(entry, e);
      return;
    }
    if (gen != _gen) return;
    _network.reportOnline();

    final loaded = _Loaded(entry, stream);
    _window.add(loaded);
    try {
      await _setLoop(plan.loopCurrent);
      await _applyNormalization(stream);
      await _player.setAudioSources([
        _sourceFor(loaded),
      ], initialPosition: position);
    } on PlayerInterruptedException {
      return;
    } on PlayerException catch (e) {
      // errorStream may report the same error first; whichever comes first
      // recovers, and the other sees a newer generation.
      if (gen != _gen) return;
      _resolvingEntry = null;
      await _recover(entry, e, position: position);
      return;
    } on Object catch (e) {
      _log('Load failed for ${entry.item.id}: $e', level: 'WARNING');
    }
    if (gen != _gen) return;
    _resolvingEntry = null;
    _setMuted(false);
    _publishCurrent();
    unawaited(_fillNext(gen));
    unawaited(_maybeExtend());
  }

  /// Resolves the plan's next entry and appends it as player index 1.
  Future<void> _fillNext(int gen) async {
    final plan = planWindow(_queue);
    final next = plan.next;
    if (next == null ||
        _window.length != 1 ||
        !identical(_window.first.entry, plan.current)) {
      return;
    }
    final ResolvedStream stream;
    try {
      stream = await _resolve(next.item);
    } on Object catch (e) {
      // Tried again, with a toast on failure, when playback reaches it.
      _log('Prefetch failed for ${next.item.id}: ${technicalDetail(e)}');
      return;
    }
    if (gen != _gen) return;
    final now = planWindow(_queue);
    if (_window.length != 1 ||
        !identical(_window.first.entry, now.current) ||
        !identical(now.next, next)) {
      return;
    }
    final loaded = _Loaded(next, stream);
    _window.add(loaded);
    try {
      await _player.addAudioSource(_sourceFor(loaded));
    } on Object catch (e) {
      _window.remove(loaded);
      _log('Could not append ${next.item.id}: $e');
    }
  }

  /// Brings the player in line with the queue after an edit, shuffle or
  /// repeat change. The current song keeps playing unless it changed.
  Future<void> _reconcile() async {
    final plan = planWindow(_queue);
    if (_resolving) {
      // The running rebuild prefetches from the newest plan when it ends.
      if (!identical(plan.current, _resolvingEntry)) await _rebuild();
      _publishState();
      return;
    }
    if (_window.isEmpty) {
      // Stopped or never started: play() rebuilds from the queue.
      if (plan.current == null) await _halt();
      _publishCurrent();
      return;
    }
    final change = diffWindow([for (final l in _window) l.entry], plan);
    if (change.stop) {
      await _halt();
      return;
    }
    if (change.rebuild) {
      await _rebuild();
      return;
    }
    final gen = _gen;
    await _setLoop(plan.loopCurrent);
    if (change.dropNext && _window.length > 1) {
      _window.removeAt(1);
      try {
        await _player.removeAudioSourceAt(1);
      } on Object catch (e) {
        _log('Could not drop the prefetched source: $e');
      }
    }
    if (change.appendNext) await _fillNext(gen);
    _publishState();
  }

  /// The player reached index 1 by itself (gapless) or through a skip.
  void _onCurrentIndex(int? index) {
    if (index != 1 || _window.length < 2) return;
    if (serialOfTag(_tagAt(1)) != _window[1].entry.serial) return;
    unawaited(_handoff());
  }

  Future<void> _handoff() async {
    final gen = _gen;
    final arrived = _window[1];
    final position = _queue.positionOf(arrived.entry);
    if (position < 0) {
      await _rebuild();
      return;
    }
    _window.removeAt(0);
    _queue.jump(position);
    _publishCurrent();
    unawaited(_applyNormalization(arrived.stream));
    try {
      await _setLoop(planWindow(_queue).loopCurrent);
      await _player.removeAudioSourceAt(0);
    } on Object catch (e) {
      _log('Could not drop the finished source: $e');
    }
    if (gen != _gen) return;
    _publishState();
    await _fillNext(gen);
    unawaited(_maybeExtend());
  }

  void _onProcessingState(ProcessingState state) {
    if (state == ProcessingState.ready) {
      _failures = 0;
      _networkRetries = 0;
      _offlineSince = null;
    }
    if (state == ProcessingState.completed && !_resolving) {
      unawaited(_onCompleted());
    }
  }

  /// The last source in the player ended and nothing was loaded after it.
  Future<void> _onCompleted() async {
    final gen = _gen;
    final next = _queue.nextIndex(auto: true);
    if (next == null) {
      // End of the queue: stay on the last song, ready to replay.
      await _player.pause();
      await _player.seek(Duration.zero);
      return;
    }
    if (gen != _gen) return;
    _queue.jump(next);
    await _rebuild(autoplay: true);
  }

  void _onPlayerError(PlayerException error) {
    final serial = serialOfTag(
      _tagAt(error.index ?? _player.currentIndex ?? 0),
    );
    // Errors from sources that are no longer in the window (a rebuild is
    // replacing them) are ignored.
    for (final loaded in _window) {
      if (loaded.entry.serial == serial) {
        unawaited(_recover(loaded.entry, error));
        return;
      }
    }
  }

  /// A player error on [entry] (HTTP 403/410, or a source error that may be
  /// one, or the connection dropping mid-song): fetch a fresh stream and
  /// continue at the same position, up to [maxRecoveriesPerSong] times in
  /// [recoveryBudgetReset] (Mochy `handleExpiredUrlError`,
  /// MusicService.kt:3540-3567). Offline, wait for the connection instead.
  /// Anything else, or once the budget is spent: report and skip.
  Future<void> _recover(
    QueueEntry<SongItem> entry,
    PlayerException error, {
    Duration? position,
  }) async {
    final queued = _queue.positionOf(entry);
    if (queued < 0) return;
    final at =
        position ??
        (identical(entry, _queue.currentEntry) ? _player.position : Duration.zero);
    final resume = _player.playing;
    _queue.jump(queued);
    _log(
      'Player error on ${entry.item.id} at ${_clockText(at)}: '
      '${technicalDetail(error)}',
      level: 'WARNING',
    );
    if (mayBeExpiredUrl(error.code, error.message) &&
        _recoveries.tryUse(entry.serial, clock.now())) {
      _log(
        'Fetching a fresh stream for ${entry.item.id} '
        '(${_recoveries.usedBy(entry.serial)}/$maxRecoveriesPerSong) and '
        'continuing at ${_clockText(at)}',
        level: 'INFO',
      );
      _resolver.invalidate(entry.item.id);
      await _rebuild(position: at);
      return;
    }
    if (_network.offline) {
      await _waitForNetwork(entry, at, resume: resume);
      return;
    }
    await _fail(entry, error);
  }

  /// Reports a failed entry, then skips to the next one, or stops (see
  /// [afterSongFailure]). The toast gets a plain sentence; the playback log
  /// gets the detail.
  Future<void> _fail(QueueEntry<SongItem> entry, Object error) async {
    _failures++;
    final song = entry.item;
    final position = _queue.positionOf(entry);
    final next = position < 0 ? _queue.nextIndex() : _queue.nextAfter(position);
    final message = songFailureMessage(song, error);
    _log(
      'Could not play ${song.id} ($_failures in a row): ${technicalDetail(error)}',
      level: 'ERROR',
    );
    final step = afterSongFailure(
      failures: _failures,
      queueLength: _queue.length,
      skipOnFailure: skipOnFailure,
      hasNext: next != null && next != position,
      networkWide: error is RateLimited,
    );
    if (step == AfterFailure.skip) {
      _errors.add(PlaybackError(skippingMessage(message), videoId: song.id));
      _queue.jump(next!);
      await _rebuild();
      return;
    }
    final String fatal;
    if (_failures >= maxConsecutiveFailures) {
      fatal = stoppedAfterFailuresMessage(_failures);
    } else if (_failures > 1 && _failures >= _queue.length) {
      fatal = nothingPlayableMessage;
    } else {
      fatal = message;
    }
    _log('Playback stopped: $fatal', level: 'ERROR');
    _errors.add(PlaybackError(fatal, videoId: song.id, fatal: true));
    _failures = 0;
    await _halt(error: fatal);
  }

  // ---------------------------------------------------------------------
  // Waiting for the connection (Mochy `waitOnNetworkError` and
  // `triggerRetry`, MusicService.kt:1660-1701).

  bool _isOffline(Object error) =>
      error is NetworkFailure || isTransportFailure(error);

  /// [entry] could not load for lack of a connection. Instead of skipping
  /// (every next song would fail the same way), stop and wait: retry when
  /// the connection is back and at least [networkRetryDelay] has passed, at
  /// [position], playing if [resume]. Gives up after [maxNetworkRetries]
  /// retries or [networkWaitLimit] offline.
  Future<void> _waitForNetwork(
    QueueEntry<SongItem> entry,
    Duration position, {
    required bool resume,
  }) async {
    if (_queue.positionOf(entry) < 0) return;
    final now = clock.now();
    final since = _offlineSince ??= now;
    final left = _timings.waitLimit - now.difference(since);
    if (_networkRetries >= maxNetworkRetries || left <= Duration.zero) {
      _log(
        'Still offline after $_networkRetries retries: stopping',
        level: 'ERROR',
      );
      _networkRetries = 0;
      _offlineSince = null;
      _errors.add(
        PlaybackError(offlineGaveUpMessage, videoId: entry.item.id, fatal: true),
      );
      await _halt(error: offlineGaveUpMessage);
      return;
    }
    if (_networkRetries == 0) {
      _errors.add(PlaybackError(offlineWaitMessage, videoId: entry.item.id));
    }
    _network.reportOffline();
    await _halt();
    final delay = _timings.retryDelay(_networkRetries);
    _log(
      'Waiting for the connection to retry ${entry.item.id} at '
      '${_clockText(position)} (at least ${delay.inMilliseconds} ms, retry '
      '${_networkRetries + 1}/$maxNetworkRetries)',
      level: 'INFO',
    );
    _waiting = _NetworkWait(entry, position, resume: resume);
    _networkDelayDone = false;
    _networkDelay = Timer(delay, () {
      _networkDelayDone = true;
      _retryAfterNetwork();
    });
    _networkLimit = Timer(left, _stopWaiting);
    _networkChanges = _network.changes.listen((online) {
      if (online) _retryAfterNetwork();
    });
    _publishState();
  }

  void _retryAfterNetwork() {
    final wait = _waiting;
    if (wait == null || !_networkDelayDone || _network.offline) return;
    _cancelNetworkWait();
    final current = _queue.currentEntry;
    if (current == null) return;
    _networkRetries++;
    final at = identical(current, wait.entry) ? wait.position : Duration.zero;
    _log(
      'Connection back: loading ${current.item.id} at ${_clockText(at)}',
      level: 'INFO',
    );
    unawaited(_rebuild(position: at, autoplay: wait.resume));
  }

  /// The connection stayed away for [networkWaitLimit].
  void _stopWaiting() {
    final wait = _waiting;
    if (wait == null) return;
    _cancelNetworkWait();
    _networkRetries = 0;
    _offlineSince = null;
    _log('Offline for ${_timings.waitLimit.inMinutes} minutes: stopped waiting', level: 'ERROR');
    _errors.add(
      PlaybackError(offlineGaveUpMessage, videoId: wait.entry.item.id, fatal: true),
    );
    _fatalError = offlineGaveUpMessage;
    _publishState();
  }

  void _cancelNetworkWait() {
    _waiting = null;
    _networkDelay?.cancel();
    _networkDelay = null;
    _networkLimit?.cancel();
    _networkLimit = null;
    final changes = _networkChanges;
    _networkChanges = null;
    if (changes != null) unawaited(changes.cancel());
  }

  static String _clockText(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  /// Stops the player and forgets the window; the queue stays, and play()
  /// starts again from the current entry.
  Future<void> _halt({String? error}) async {
    _gen++;
    _resolvingEntry = null;
    _window.clear();
    _fatalError = error;
    _setMuted(false);
    try {
      await _player.stop();
    } on Object catch (e) {
      _log('stop: $e');
    }
    _publishCurrent();
  }

  // ---------------------------------------------------------------------
  // Infinite queue.

  Future<void> _maybeExtend() async {
    final retryAt = _extendRetryAt;
    if (retryAt != null && DateTime.now().isBefore(retryAt)) return;
    if (!shouldExtendQueue(
      enabled: infiniteQueue,
      remaining: _queue.remaining,
      repeat: _queue.repeat,
      busy: _extending,
      exhausted: _radioExhausted,
    )) {
      return;
    }
    final originals = _queue.originalItems;
    if (originals.isEmpty) return;
    final request = _radio ?? RadioSource.radioOf(originals.last.id);
    final session = _session;
    _extending = true;
    var added = 0;
    try {
      final page = await _repo.next(
        request.videoId,
        playlistId: request.playlistId,
        params: request.params,
        continuation: request.continuation,
      );
      if (session != _session) return;
      added = _queue.addAllNew(page.items);
      final step = afterRadioPage(
        request,
        continuation: page.continuation,
        added: added,
      );
      _radio = step.source;
      _radioExhausted = step.exhausted;
      _extendRetryAt = null;
      if (added > 0) {
        _publishQueue();
        await _reconcile();
      }
    } on Object catch (e) {
      if (session != _session) return;
      _extendRetryAt = DateTime.now().add(const Duration(seconds: 30));
      _log('Infinite queue: next page failed: $e', level: 'WARNING');
    } finally {
      if (session == _session) _extending = false;
    }
    if (added > 0 && session == _session) unawaited(_maybeExtend());
  }

  // ---------------------------------------------------------------------
  // Player plumbing.

  void _listenToPlayer() {
    _subs
      ..add(
        _player.playbackEventStream.listen(
          (_) => _publishState(),
          onError: (Object e, StackTrace st) => _log('playback event: $e'),
        ),
      )
      ..add(_player.playingStream.listen((_) => _publishState()))
      ..add(_player.currentIndexStream.listen(_onCurrentIndex))
      ..add(_player.processingStateStream.listen(_onProcessingState))
      ..add(_player.errorStream.listen(_onPlayerError))
      ..add(_player.durationStream.listen(_onDuration));
  }

  void _onDuration(Duration? duration) {
    if (duration == null) return;
    final serial = serialOfTag(_tagAt(_player.currentIndex ?? 0));
    if (serial == null || _durations[serial] == duration) return;
    _durations[serial] = duration;
    if (serial == _queue.currentEntry?.serial) _publishCurrent();
  }

  void _onInterruption(AudioInterruptionEvent event) {
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          _ducked = true;
          _applyVolume();
        case AudioInterruptionType.pause:
          if (_player.playing) {
            _fireAndForget(_player.pause(), 'pause');
            _resumeAfterInterruption = true;
          }
        case AudioInterruptionType.unknown:
          // Permanent loss: another app took over.
          _resumeAfterInterruption = false;
          _fireAndForget(_player.pause(), 'pause');
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          _ducked = false;
          _applyVolume();
        case AudioInterruptionType.pause:
          if (_resumeAfterInterruption) {
            _resumeAfterInterruption = false;
            _fireAndForget(_player.play(), 'play');
          }
        case AudioInterruptionType.unknown:
          _resumeAfterInterruption = false;
      }
    }
  }

  Future<ResolvedStream> _resolve(SongItem song) =>
      _resolver.resolve(song.id, quality: audioQuality, metered: metered);

  AudioSource _sourceFor(_Loaded loaded) => AudioSource.uri(
    loaded.stream.url,
    headers: loaded.stream.headers,
    tag: mediaItemFor(
      loaded.entry.item,
      serial: loaded.entry.serial,
      duration: _durations[loaded.entry.serial],
    ),
  );

  Object? _tagAt(int index) {
    final sequence = _player.sequence;
    return index >= 0 && index < sequence.length ? sequence[index].tag : null;
  }

  Future<void> _setLoop(bool loopCurrent) async {
    final mode = loopCurrent ? LoopMode.one : LoopMode.off;
    if (_player.loopMode != mode) await _player.setLoopMode(mode);
  }

  Future<void> _applyNormalization(ResolvedStream? stream) async {
    final gain = _normalization
        ? normalizationGainDb(stream?.loudnessDb)
        : null;
    try {
      if (gain == null) {
        await _loudness.setEnabled(false);
        return;
      }
      await _loudness.setTargetGain(gain);
      await _loudness.setEnabled(true);
    } on Object catch (e) {
      _log('Loudness enhancer: $e');
    }
  }

  void _setMuted(bool muted) {
    if (_muted == muted) return;
    _muted = muted;
    _applyVolume();
  }

  void _applyVolume() => _fireAndForget(
    _player.setVolume(playerVolume(ducked: _ducked, muted: _muted)),
    'volume',
  );

  // ---------------------------------------------------------------------
  // Publishing.

  /// After a structural queue change: queue, media item and state.
  void _publishQueue() {
    _items = _queue.items;
    queue.add([
      for (final entry in _queue.entries)
        mediaItemFor(
          entry.item,
          serial: entry.serial,
          duration: _durations[entry.serial],
        ),
    ]);
    _publishCurrent();
  }

  /// After the current entry or its details changed.
  void _publishCurrent() {
    final entry = _queue.currentEntry;
    final item = entry == null
        ? null
        : mediaItemFor(
            entry.item,
            serial: entry.serial,
            duration: _durations[entry.serial],
          );
    final old = mediaItem.value;
    if (item?.id != old?.id ||
        item?.duration != old?.duration ||
        item?.extras?[queueSerialKey] != old?.extras?[queueSerialKey]) {
      mediaItem.add(item);
    }
    _publishState();
  }

  void _publishState() {
    final playing = _player.playing;
    final playerState = _player.processingState;
    final processing = _fatalError != null
        ? AudioProcessingState.error
        : processingStateFor(
            playerState,
            resolving: _resolving,
            hasNext: _queue.nextIndex(auto: true) != null,
          );
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processing,
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        errorMessage: _fatalError,
        repeatMode: serviceRepeatModeFor(_queue.repeat),
        shuffleMode: _queue.shuffle
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        queueIndex: _queue.index < 0 ? null : _queue.index,
      ),
    );

    final entry = _queue.currentEntry;
    final loaded = _window.isNotEmpty && identical(_window.first.entry, entry)
        ? _window.first
        : null;
    final listed = entry?.item.durationSec;
    _now.add(
      NowPlaying(
        queue: _items,
        index: _queue.index,
        playing: playing,
        buffering:
            _resolving ||
            playerState == ProcessingState.loading ||
            playerState == ProcessingState.buffering,
        position: _player.position,
        duration:
            (entry == null ? null : _durations[entry.serial]) ??
            (listed == null ? null : Duration(seconds: listed)),
        stream: loaded?.stream,
        shuffle: _queue.shuffle,
        repeat: loopModeFor(_queue.repeat),
      ),
    );
  }

  void _fireAndForget(Future<void> future, String what) {
    unawaited(future.catchError((Object e) => _log('$what: $e')));
  }

  /// Logs to the console and to the playback log Settings > Diagnostics
  /// shows (DEBUG, INFO, WARNING or ERROR).
  void _log(String message, {String level = 'DEBUG'}) {
    developer.log(message, name: 'OctoAudioHandler');
    try {
      _resolver.note(level, message);
    } on Object {
      // The log is a nicety; it never breaks playback.
    }
  }
}
