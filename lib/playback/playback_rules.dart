/// Small pure rules the audio handler follows (design.md section 10), kept
/// apart so they can be unit tested without a device.
library;

import 'dart:math' as math;

import 'queue_controller.dart';

/// Mochy `MAX_CONSECUTIVE_ERR` (MusicService.kt:5398): after this many items
/// fail in a row, playback stops instead of walking the whole queue
/// (Requirement 12.6). Mochy adds 2 per skip (`skipAfterFailure`,
/// MusicService.kt:1704-1720), so it stops on the third; Octo keeps the 5 of
/// the requirement and also stops once every song of a shorter queue failed.
const int maxConsecutiveFailures = 5;

/// Mochy `MAX_RETRY_PER_SONG` (MusicService.kt:736): how many times one
/// song's stream is fetched again after player errors (an expired or
/// refused URL, a source error mid-song) before it counts as failed.
const int maxRecoveriesPerSong = 3;

/// A song that plays this long after its last recovery gets its full
/// [maxRecoveriesPerSong] back (Mochy resets the count at STATE_READY,
/// MusicService.kt:2974-2983; a time window also stops an
/// error-ready-error loop).
const Duration recoveryBudgetReset = Duration(minutes: 1);

/// Mochy `MAX_RETRY_COUNT` (MusicService.kt:5405): retries of a song that
/// failed for lack of a connection before playback gives up.
const int maxNetworkRetries = 10;

/// How long the player waits for the connection before it stops waiting,
/// so it does not start playing by itself long after the user gave up.
const Duration networkWaitLimit = Duration(minutes: 10);

/// The pause before the [attempt]th (from 0) retry of a song that failed
/// for lack of a connection: Mochy's `min(3000 * 2^n, 30000)` ms
/// (MusicService.kt:1675).
Duration networkRetryDelay(int attempt) {
  final ms = 3000 * (1 << attempt.clamp(0, 10));
  return Duration(milliseconds: ms > 30000 ? 30000 : ms);
}

/// The waits the audio handler uses after failures. Tests shorten them.
class FailureTimings {
  const FailureTimings({
    this.retryDelay = networkRetryDelay,
    this.waitLimit = networkWaitLimit,
    this.budgetReset = recoveryBudgetReset,
  });

  /// See [networkRetryDelay].
  final Duration Function(int attempt) retryDelay;

  /// See [networkWaitLimit].
  final Duration waitLimit;

  /// See [recoveryBudgetReset].
  final Duration budgetReset;
}

/// What the player does after a song could not be played.
enum AfterFailure {
  /// Tell the user and play the next song.
  skip,

  /// Tell the user and stop; the queue stays and play tries again.
  stop,
}

/// Decides between skipping and stopping after the [failures]th song in a
/// row failed. Stops when skipping is off ("don't skip on failure"), when
/// nothing follows, after [maxConsecutiveFailures], once every song of a
/// shorter queue failed (repeat all would loop), and at once for
/// [networkWide] failures (a rate limit or a bot check fails every song the
/// same way).
AfterFailure afterSongFailure({
  required int failures,
  required int queueLength,
  required bool skipOnFailure,
  required bool hasNext,
  bool networkWide = false,
}) {
  if (!skipOnFailure || !hasNext || networkWide) return AfterFailure.stop;
  if (failures >= maxConsecutiveFailures || failures >= queueLength) {
    return AfterFailure.stop;
  }
  return AfterFailure.skip;
}

/// Counts recoveries per queue entry: at most [max], refilled once
/// [resetAfter] has passed since the entry's last one.
class RecoveryBudget {
  RecoveryBudget({
    this.max = maxRecoveriesPerSong,
    this.resetAfter = recoveryBudgetReset,
  });

  final int max;
  final Duration resetAfter;
  final Map<int, ({int used, DateTime at})> _used = {};

  /// Takes one recovery for [key] at [now]; false when none is left.
  bool tryUse(int key, DateTime now) {
    final last = _used[key];
    final used = last == null || now.difference(last.at) >= resetAfter
        ? 0
        : last.used;
    if (used >= max) return false;
    _used[key] = (used: used + 1, at: now);
    return true;
  }

  /// Recoveries [key] has used in the current window.
  int usedBy(int key) => _used[key]?.used ?? 0;

  void clear() => _used.clear();
}

/// "Previous" restarts the current item when it has played longer than this,
/// and goes to the previous item otherwise.
const Duration previousRestartThreshold = Duration(seconds: 3);

/// The infinite queue fetches more songs when fewer than this many follow
/// the current one (Requirement 7.3).
const int infiniteQueueThreshold = 3;

/// Volume while another app holds a "may duck" focus (Requirement 12.2).
const double duckVolume = 0.2;

/// The most loudness normalization turns a loud song down, in dB.
const double minNormalizationGainDb = -15.0;

bool restartsOnPrevious(Duration position) =>
    position > previousRestartThreshold;

/// The volume factor (0 to 1) that brings a stream [loudnessDb] dB above the
/// reference level down to it: `10^(-loudnessDb / 20)`.
///
/// Like YouTube, it only turns loud songs down. Quiet ones stay as they are:
/// turning them up needs Android's LoudnessEnhancer, whose compressor
/// changes how the song sounds.
double normalizationVolume(double? loudnessDb) {
  if (loudnessDb == null || !loudnessDb.isFinite) return 1.0;
  final gain = (-loudnessDb).clamp(minNormalizationGainDb, 0.0);
  return math.pow(10, gain / 20).toDouble();
}

/// The player volume for the current focus state, with the song's
/// [normalization] factor.
double playerVolume({
  required bool ducked,
  bool muted = false,
  double normalization = 1.0,
}) => muted ? 0.0 : (ducked ? duckVolume : 1.0) * normalization;

final RegExp _expiredStatus = RegExp(r'\b(403|410)\b');

/// Whether a player error may be googlevideo refusing an expired or revoked
/// URL (HTTP 403 or 410), which a fresh resolve fixes.
///
/// just_audio on Android reports `ExoPlaybackException.type` as the code and
/// its message, which for every load failure is code 0 (`TYPE_SOURCE`) and
/// "Source error": the HTTP status is not passed through. So any source
/// error counts, as does a message naming 403 or 410, or Media3's
/// `ERROR_CODE_IO_BAD_HTTP_STATUS` (2004) should a platform report that.
/// The handler re-resolves at most [maxRecoveriesPerSong] times per queue
/// entry, so a wrong guess costs one extra resolve.
bool mayBeExpiredUrl(int code, String? message) {
  if (_expiredStatus.hasMatch(message ?? '')) return true;
  return code == 0 || code == 2004;
}

/// Whether the infinite queue should fetch more songs now.
///
/// Not while repeat all is on: the queue then loops by design.
bool shouldExtendQueue({
  required bool enabled,
  required int remaining,
  required RepeatMode repeat,
  bool busy = false,
  bool exhausted = false,
}) =>
    enabled &&
    !busy &&
    !exhausted &&
    repeat != RepeatMode.all &&
    remaining < infiniteQueueThreshold;

/// The playlist id of YouTube Music's "Start radio" for [videoId].
String radioPlaylistId(String videoId) => 'RDAMVM$videoId';

/// Where the infinite queue gets its next page: the arguments of
/// `MusicRepository.next`.
class RadioSource {
  const RadioSource({
    required this.videoId,
    this.playlistId,
    this.params,
    this.continuation,
  });

  /// A radio seeded by [videoId].
  factory RadioSource.radioOf(String videoId) =>
      RadioSource(videoId: videoId, playlistId: radioPlaylistId(videoId));

  final String videoId;
  final String? playlistId;
  final String? params;

  /// `NextResult.continuation` of the last page, when there is one.
  final String? continuation;

  RadioSource withContinuation(String continuation) => RadioSource(
    videoId: videoId,
    playlistId: playlistId,
    params: params,
    continuation: continuation,
  );

  @override
  bool operator ==(Object other) =>
      other is RadioSource &&
      other.videoId == videoId &&
      other.playlistId == playlistId &&
      other.params == params &&
      other.continuation == continuation;

  @override
  int get hashCode => Object.hash(videoId, playlistId, params, continuation);

  @override
  String toString() =>
      'RadioSource($videoId, $playlistId, continuation: ${continuation != null})';
}

/// The infinite queue's state after a page came back.
class RadioStep {
  const RadioStep({this.source, this.exhausted = false});

  /// The source of the next page; null means "start a radio of the queue's
  /// last song".
  final RadioSource? source;

  /// Nothing new will come for this queue; stop asking.
  final bool exhausted;
}

/// Decides how to continue after [request] returned a page with
/// [continuation] that added [added] new songs to the queue.
///
/// - New songs and a continuation: follow the continuation.
/// - New songs, no continuation: next time start a radio of the last song.
/// - Nothing new from a continuation: the same, a fresh radio may still help.
/// - Nothing new from a fresh radio: exhausted.
RadioStep afterRadioPage(
  RadioSource request, {
  required String? continuation,
  required int added,
}) {
  if (added == 0) {
    return RadioStep(exhausted: request.continuation == null);
  }
  return RadioStep(
    source: continuation == null ? null : request.withContinuation(continuation),
  );
}
