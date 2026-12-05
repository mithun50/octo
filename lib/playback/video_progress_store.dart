/// Watch progress per item (Requirement 24.5), in shared_preferences.
///
/// Keys are the stream-level link of a Watch item (a movie's direct link or
/// an episode link, design.md section 18), not a server's media URL: server
/// URLs differ per server and often per session.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Saved progress of one item.
class VideoProgress {
  const VideoProgress({
    required this.position,
    required this.duration,
    this.updatedAt,
  });

  final Duration position;
  final Duration duration;
  final DateTime? updatedAt;

  /// Watched share in [0, 1]; 0 when the duration is unknown.
  double get fraction => duration <= Duration.zero
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

  @override
  String toString() => 'VideoProgress($position of $duration)';
}

/// Saved positions at or below this are not worth resuming.
const Duration minResumePosition = Duration(seconds: 5);

/// Items watched to this share count as finished and start over. vega-app@9ccc0c8
/// `src/screens/home/Player.tsx` `getResumePosition` restarts past 85%, which is also where
/// the details page marks an episode watched.
const double maxResumeFraction = 0.85;

/// Where to resume [progress]: its position when it is over 5 s and under
/// 85% of the duration, otherwise null (start from the beginning).
Duration? resumePositionOf(VideoProgress? progress) {
  if (progress == null || progress.duration <= Duration.zero) return null;
  final position = progress.position;
  if (position <= minResumePosition) return null;
  if (position.inMilliseconds >=
      progress.duration.inMilliseconds * maxResumeFraction) {
    return null;
  }
  return position;
}

class VideoProgressStore {
  VideoProgressStore(this._prefs, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static Future<VideoProgressStore> open() async =>
      VideoProgressStore(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;
  final DateTime Function() _clock;

  static const String keyPrefix = 'octo.watch_progress.';

  static String keyFor(String link) => '$keyPrefix$link';

  /// The saved progress for [link], or null when there is none or it is
  /// unreadable.
  VideoProgress? read(String link) {
    final raw = _prefs.getString(keyFor(link));
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final p = json['p'];
      final d = json['d'];
      final t = json['t'];
      if (p is! int || d is! int || p < 0 || d < 0) return null;
      return VideoProgress(
        position: Duration(milliseconds: p),
        duration: Duration(milliseconds: d),
        updatedAt: t is int
            ? DateTime.fromMillisecondsSinceEpoch(t, isUtc: true)
            : null,
      );
    } on FormatException {
      return null;
    }
  }

  /// Saves [position] of [duration] for [link]. Ignored while the duration
  /// is unknown (zero), so an item that never loaded keeps its old entry.
  Future<void> save(String link, Duration position, Duration duration) async {
    if (duration <= Duration.zero) return;
    final clamped = position < Duration.zero
        ? Duration.zero
        : (position > duration ? duration : position);
    await _prefs.setString(
      keyFor(link),
      jsonEncode({
        'p': clamped.inMilliseconds,
        'd': duration.inMilliseconds,
        't': _clock().millisecondsSinceEpoch,
      }),
    );
  }

  Future<void> remove(String link) => _prefs.remove(keyFor(link));

  /// Where to resume [link], applying [resumePositionOf].
  Duration? resumePositionFor(String link) => resumePositionOf(read(link));
}
