import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/onboarding/blur_capability.dart';

FrameProbe _probe({required int frames, required int slow, double averageMs = 16.7, double hz = 60}) =>
    FrameProbe(frames: frames, slowFrames: slow, averageFrameMs: averageMs, refreshHz: hz);

void main() {
  group('decideBlur', () {
    test('laggy when more than a fifth of at least 20 frames were slow', () {
      expect(decideBlur(_probe(frames: 20, slow: 5)), BlurVerdict.laggy);
      expect(decideBlur(_probe(frames: 200, slow: 41)), BlurVerdict.laggy);
    });

    test('fine at or under a fifth slow with a normal average', () {
      expect(decideBlur(_probe(frames: 20, slow: 4)), BlurVerdict.fine);
      expect(decideBlur(_probe(frames: 200, slow: 40)), BlurVerdict.fine);
      expect(decideBlur(_probe(frames: 300, slow: 10, averageMs: 8.4, hz: 120)), BlurVerdict.fine);
    });

    test('laggy when the average frame is over 1.3 refresh intervals', () {
      // 60 Hz: 16.67 ms an interval, so the limit is 21.67 ms
      expect(decideBlur(_probe(frames: 100, slow: 0, averageMs: 22)), BlurVerdict.laggy);
      expect(decideBlur(_probe(frames: 100, slow: 0, averageMs: 21.5)), BlurVerdict.fine);
    });

    test('fine when there were not enough frames to judge', () {
      expect(decideBlur(_probe(frames: 19, slow: 19, averageMs: 100)), BlurVerdict.fine);
      expect(decideBlur(_probe(frames: 0, slow: 0, averageMs: 0)), BlurVerdict.fine);
      expect(decideBlur(null), BlurVerdict.fine);
    });
  });

  group('FrameProbe', () {
    test('slow ratio and summary', () {
      final probe = _probe(frames: 50, slow: 6);
      expect(probe.slowRatio, closeTo(0.12, 1e-9));
      expect(probe.summary, '12% slow frames at 60 Hz');
      expect(_probe(frames: 0, slow: 0).slowRatio, 0);
    });
  });

  group('FrameProbeRecorder', () {
    Duration at(num us) => Duration(microseconds: us.round());

    test('skips the 400 ms warm-up and counts intervals after it', () {
      final recorder = FrameProbeRecorder(60);
      const interval = 1e6 / 60;
      for (var i = 0; i <= 60; i++) {
        recorder.onFrame(at(i * interval));
      }
      final probe = recorder.result();
      // frame 24 is the first past 400 ms; intervals count from the one after it, 25..60
      expect(probe.frames, 36);
      expect(probe.slowFrames, 0);
      expect(probe.averageFrameMs, closeTo(16.667, 0.01));
      expect(decideBlur(probe), BlurVerdict.fine);
    });

    test('an interval over 1.5 refresh intervals is slow', () {
      final recorder = FrameProbeRecorder(60);
      var t = 0.0;
      recorder.onFrame(at(t));
      t = 500000;
      recorder.onFrame(at(t));
      // 20 frames at 40 ms (slow) and 20 at 20 ms (not slow: the limit is 25 ms)
      for (var i = 0; i < 20; i++) {
        t += 40000;
        recorder.onFrame(at(t));
      }
      for (var i = 0; i < 20; i++) {
        t += 20000;
        recorder.onFrame(at(t));
      }
      final probe = recorder.result();
      expect(probe.frames, 40);
      expect(probe.slowFrames, 20);
      expect(probe.averageFrameMs, closeTo(30, 1e-9));
      expect(decideBlur(probe), BlurVerdict.laggy);
    });

    test('nothing measured is fine', () {
      final probe = FrameProbeRecorder(90).result();
      expect(probe.frames, 0);
      expect(probe.averageFrameMs, 0);
      expect(probe.refreshHz, 90);
      expect(decideBlur(probe), BlurVerdict.fine);
    });
  });

  // The display reports its top rate, but adaptive refresh can run the panel slower. The probe has
  // to judge frames against the cadence they arrived at without letting a slow phone through.
  group('FrameProbeRecorder against the cadence the display runs', () {
    test('steady 60 Hz on a 120 Hz panel is fine and reads as 60 Hz', () {
      // Nothing CMF A001: display.refreshRate said 120 while the OS ran the panel at 60
      final probe = _record(120, _jittered(1e6 / 60, 180));
      expect(probe.frames, 180);
      expect(probe.slowFrames, 0);
      expect(probe.refreshHz, 60);
      expect(probe.summary, '0% slow frames at 60 Hz');
      expect(decideBlur(probe), BlurVerdict.fine);
    });

    test('about 63 frames a second, as that phone logged, still reads as 60 Hz', () {
      final probe = _record(120, List.filled(180, 1e6 / 63));
      expect(probe.slowFrames, 0);
      expect(probe.summary, '0% slow frames at 60 Hz');
      expect(decideBlur(probe), BlurVerdict.fine);
    });

    test('steady 120 Hz on a 120 Hz panel is fine', () {
      final probe = _record(120, _jittered(1e6 / 120, 240));
      expect(probe.frames, 240);
      expect(probe.slowFrames, 0);
      expect(probe.summary, '0% slow frames at 120 Hz');
      expect(decideBlur(probe), BlurVerdict.fine);
    });

    test('40 fps on a 120 Hz panel is laggy: the cadence never goes under 60 Hz', () {
      // the median of 25 ms is clamped to 60 Hz, and 25 ms is over 1.3 x 16.7 ms on average
      final probe = _record(120, List.filled(120, 25000));
      expect(probe.refreshHz, 60);
      expect(decideBlur(probe), BlurVerdict.laggy);
    });

    test('120 Hz with 30% of frames at 25 ms is laggy', () {
      final probe = _record(120, [for (var i = 0; i < 200; i++) i % 10 < 3 ? 25000 : 1e6 / 120]);
      expect(probe.frames, 200);
      expect(probe.slowFrames, 60);
      expect(probe.refreshHz, 120);
      expect(decideBlur(probe), BlurVerdict.laggy);
    });

    test('too few frames is fine, however slow they were', () {
      final probe = _record(120, List.filled(blurMinFrames - 1, 50000));
      expect(probe.frames, blurMinFrames - 1);
      expect(decideBlur(probe), BlurVerdict.fine);
    });

    test('a panel under 60 Hz keeps its own rate', () {
      final probe = _record(50, _jittered(1e6 / 50, 100));
      expect(probe.refreshHz, 50);
      expect(probe.slowFrames, 0);
      expect(decideBlur(probe), BlurVerdict.fine);
    });
  });

  test('refresh rate falls back to 60 Hz when implausible', () {
    expect(refreshRateOrDefault(null), 60);
    expect(refreshRateOrDefault(0), 60);
    expect(refreshRateOrDefault(24), 60);
    expect(refreshRateOrDefault(120), 120);
  });
}

/// Runs a recorder for a [refreshHz] display through the warm-up, then one frame per interval, so
/// every interval in [intervalsUs] is counted.
FrameProbe _record(double refreshHz, Iterable<num> intervalsUs) {
  final recorder = FrameProbeRecorder(refreshHz);
  recorder.onFrame(Duration.zero);
  // the first frame past the warm-up only starts the first counted interval
  var t = FrameProbeRecorder.warmup.inMicroseconds.toDouble();
  recorder.onFrame(Duration(microseconds: t.round()));
  for (final interval in intervalsUs) {
    t += interval;
    recorder.onFrame(Duration(microseconds: t.round()));
  }
  return recorder.result();
}

/// [count] intervals of [periodUs] from vsync timestamps that each land up to [jitterUs] off.
List<double> _jittered(double periodUs, int count, {double jitterUs = 300}) {
  final random = math.Random(7);
  double offset() => (random.nextDouble() * 2 - 1) * jitterUs;
  final intervals = <double>[];
  var previous = offset();
  for (var i = 0; i < count; i++) {
    final next = offset();
    intervals.add(periodUs + next - previous);
    previous = next;
  }
  return intervals;
}
