/// Server failover for video playback (design.md section 19.2,
/// Requirement 24.4): retry a failing stream once, then move to the next
/// one; the budget comes back after 60 s of clean playback.
///
/// Pure Dart and clock-free: clean playback is measured from the position
/// reports the player sends while playing, so paused or buffering time does
/// not count and a seek is not mistaken for playback.
library;

/// What to do after a playback error.
sealed class FailoverDecision {
  const FailoverDecision();
}

/// Reopen the same stream at the last position.
final class RetrySameStream extends FailoverDecision {
  const RetrySameStream(this.index);

  final int index;

  @override
  bool operator ==(Object other) =>
      other is RetrySameStream && other.index == index;

  @override
  int get hashCode => Object.hash(RetrySameStream, index);

  @override
  String toString() => 'RetrySameStream($index)';
}

/// Open stream [index] at the last position.
final class SwitchStream extends FailoverDecision {
  const SwitchStream(this.index);

  final int index;

  @override
  bool operator ==(Object other) =>
      other is SwitchStream && other.index == index;

  @override
  int get hashCode => Object.hash(SwitchStream, index);

  @override
  String toString() => 'SwitchStream($index)';
}

/// Every stream failed: show "No working server" with the list.
final class NoWorkingStream extends FailoverDecision {
  const NoWorkingStream();

  @override
  bool operator ==(Object other) => other is NoWorkingStream;

  @override
  int get hashCode => (NoWorkingStream).hashCode;

  @override
  String toString() => 'NoWorkingStream()';
}

class VideoFailover {
  VideoFailover({
    required this.streamCount,
    int startIndex = 0,
    this.budgetResetAfter = const Duration(seconds: 60),
  }) : assert(streamCount > 0, 'needs at least one stream'),
       _index = startIndex.clamp(0, streamCount - 1);

  final int streamCount;

  /// Clean playback after which retries and failed streams are forgiven.
  final Duration budgetResetAfter;

  /// Position steps larger than this are seeks, not playback.
  static const Duration maxProgressStep = Duration(seconds: 3);

  int _index;
  final Set<int> _retried = {};
  final Set<int> _failed = {};
  Duration _clean = Duration.zero;
  Duration? _lastPosition;

  /// The stream that should be playing.
  int get index => _index;

  /// Whether the current stream has used its one retry.
  bool get retriedCurrent => _retried.contains(_index);

  /// Clean playback counted since the last error or reset.
  Duration get cleanPlayback => _clean;

  /// Streams given up on since the last reset.
  Set<int> get failed => Set.unmodifiable(_failed);

  /// Reports the position while the stream plays (not paused, not
  /// buffering).
  void onProgress(Duration position) {
    final last = _lastPosition;
    _lastPosition = position;
    if (last == null) return;
    final step = position - last;
    if (step <= Duration.zero || step > maxProgressStep) return;
    _clean += step;
    if (_clean >= budgetResetAfter) {
      _retried.clear();
      _failed.clear();
      _clean = Duration.zero;
    }
  }

  /// Forget the last position, for example after the stream was reopened,
  /// so the jump to the resume position is not counted.
  void resetProgressTracking() => _lastPosition = null;

  /// Decides what to do about an error on the current stream.
  ///
  /// A [retryable] error (network, IO, decoder) gets one retry of the same
  /// stream; after that, or for errors that cannot get better (DRM, a bad
  /// link), the next stream not given up on yet is chosen, wrapping around
  /// from the last to the first.
  FailoverDecision onError({bool retryable = true}) {
    _clean = Duration.zero;
    _lastPosition = null;
    if (retryable && _retried.add(_index)) return RetrySameStream(_index);
    _failed.add(_index);
    for (var step = 1; step < streamCount; step++) {
      final candidate = (_index + step) % streamCount;
      if (!_failed.contains(candidate)) {
        _index = candidate;
        return SwitchStream(candidate);
      }
    }
    return const NoWorkingStream();
  }

  /// The user picked stream [index]: it gets a fresh retry.
  void select(int index) {
    RangeError.checkValueInInterval(index, 0, streamCount - 1, 'index');
    _index = index;
    _retried.remove(index);
    _failed.remove(index);
    _clean = Duration.zero;
    _lastPosition = null;
  }
}
