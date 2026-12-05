import 'package:flutter/foundation.dart';

/// Whether onboarding suggests turning blur off, decided by timing real frames on the Hello page
/// (Mochy BlurCapability.kt). Octo has no chip lists or Android version gate: Flutter blurs on
/// every Android version, so only the measured frames count.
enum BlurVerdict { fine, laggy }

/// Frame timings measured on the Hello page.
@immutable
class FrameProbe {
  const FrameProbe({
    required this.frames,
    required this.slowFrames,
    required this.averageFrameMs,
    required this.refreshHz,
  });

  final int frames;
  final int slowFrames;
  final double averageFrameMs;

  /// The rate the frames were judged at. From [FrameProbeRecorder] that is the cadence the display
  /// actually ran, which can be below the rate it reports.
  final double refreshHz;

  double get slowRatio => frames == 0 ? 0 : slowFrames / frames;

  /// As the Blur Warning page prints it, "12% slow frames at 60 Hz".
  String get summary => '${(slowRatio * 100).toInt()}% slow frames at ${refreshHz.toInt()} Hz';

  @override
  String toString() =>
      'FrameProbe(frames: $frames, slow: $slowFrames, avg: ${averageFrameMs.toStringAsFixed(2)} ms, $refreshHz Hz)';
}

/// More than this share of late frames (over 1.5 refresh intervals) reads as stutter.
const double blurSlowRatioLimit = 0.2;

/// Or an average frame taking this much longer than one refresh interval.
const double blurAverageLimit = 1.3;

/// The probe needs at least this many intervals before it can call a phone laggy.
const int blurMinFrames = 20;

/// Laggy when there were enough frames and either too many were late or the average was slow,
/// both measured against [FrameProbe.refreshHz].
BlurVerdict decideBlur(FrameProbe? probe) {
  if (probe == null || probe.frames < blurMinFrames) return BlurVerdict.fine;
  final interval = 1000 / probe.refreshHz;
  final laggy = probe.slowRatio > blurSlowRatioLimit || probe.averageFrameMs > interval * blurAverageLimit;
  return laggy ? BlurVerdict.laggy : BlurVerdict.fine;
}

/// The display's refresh rate, or 60 when it reports something implausible.
double refreshRateOrDefault(double? hz) => (hz != null && hz >= 30) ? hz : 60;

/// Collects frame intervals from frame timestamps (a Ticker or the scheduler's frame time).
///
/// [refreshHz] is the rate the display reports, which with adaptive refresh is often its top rate
/// while the OS runs the panel slower (a 120 Hz phone sitting at 60 Hz). [result] therefore judges
/// the frames against the cadence they actually arrived at, not the reported rate.
class FrameProbeRecorder {
  FrameProbeRecorder(this.refreshHz);

  final double refreshHz;

  /// The first 400 ms are layout, image decodes and shader compiles: not representative.
  static const warmup = Duration(milliseconds: 400);

  /// The effective rate never goes below this, so a phone that can't hold 60 fps still reads slow.
  static const double _floorHz = 60;

  /// Panel modes the effective rate snaps to (the reported rate is always a candidate too).
  static const List<double> _commonHz = [60, 90, 120, 144];

  /// An interval over this many refresh intervals is a slow frame.
  static const double _slowIntervals = 1.5;

  int? _startedUs;
  int? _lastUs;
  final List<int> _intervalsUs = [];

  void onFrame(Duration timestamp) {
    final now = timestamp.inMicroseconds;
    final started = _startedUs ??= now;
    final warm = warmup.inMicroseconds;
    if (now - started < warm) {
      _lastUs = now;
      return;
    }
    final last = _lastUs;
    // an interval counts only when both of its frames are past the warm-up
    if (last != null && last - started >= warm) _intervalsUs.add(now - last);
    _lastUs = now;
  }

  FrameProbe result() {
    final frames = _intervalsUs.length;
    if (frames == 0) return FrameProbe(frames: 0, slowFrames: 0, averageFrameMs: 0, refreshHz: refreshHz);
    final sorted = [..._intervalsUs]..sort();
    // the middle interval (the upper one for an even count) is always a real vsync multiple,
    // never a blend of two cadences
    final hz = _effectiveHz(sorted[frames ~/ 2]);
    final slowUs = 1e6 / hz * _slowIntervals;
    final totalUs = sorted.fold<int>(0, (sum, interval) => sum + interval);
    return FrameProbe(
      frames: frames,
      slowFrames: sorted.where((interval) => interval > slowUs).length,
      averageFrameMs: totalUs / frames / 1000,
      refreshHz: hz,
    );
  }

  /// The rate the frames arrived at: the median interval as a rate, held between 60 Hz and the
  /// reported rate. The floor keeps a slow phone from passing (40 fps on a 120 Hz panel is still
  /// judged against 16.7 ms frames); the ceiling keeps it no stricter than the panel can run.
  ///
  /// It then snaps to the nearest panel mode in [_commonHz] or the reported rate. Vsync timestamps
  /// jitter and panels run a little off nominal (the CMF phone logged about 63 frames a second at
  /// 60 Hz), so the raw median reads 61 to 64 Hz. Snapping gives the real vsync period, so the
  /// summary reads "60 Hz" and the slow cut-off sits at 1.5 real periods. A mode missing from the
  /// list (72 or 96 Hz) snaps to a neighbour within 20%, so on-time frames stay under the cut-off
  /// and a missed vsync (two periods) still lands over it.
  double _effectiveHz(int medianUs) {
    if (refreshHz < _floorHz) return refreshHz;
    final measured = (1e6 / medianUs).clamp(_floorHz, refreshHz);
    var best = refreshHz;
    for (final mode in _commonHz) {
      if (mode <= refreshHz && (mode - measured).abs() < (best - measured).abs()) best = mode;
    }
    return best;
  }
}
