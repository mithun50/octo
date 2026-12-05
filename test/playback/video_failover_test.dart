import 'package:flutter_test/flutter_test.dart';
import 'package:octo/playback/video_failover.dart';

/// Reports positions every [step] while playing for [length], from [from].
Duration _play(
  VideoFailover f, {
  required Duration from,
  required Duration length,
  Duration step = const Duration(milliseconds: 500),
}) {
  var position = from;
  f.onProgress(position);
  final end = from + length;
  while (position < end) {
    position += step;
    f.onProgress(position);
  }
  return position;
}

void main() {
  group('onError', () {
    test('retries a stream once, then moves to the next', () {
      final f = VideoFailover(streamCount: 3);
      expect(f.onError(), const RetrySameStream(0));
      expect(f.retriedCurrent, isTrue);
      expect(f.onError(), const SwitchStream(1));
      expect(f.index, 1);
      expect(f.retriedCurrent, isFalse);
      expect(f.onError(), const RetrySameStream(1));
      expect(f.onError(), const SwitchStream(2));
      expect(f.onError(), const RetrySameStream(2));
      expect(f.onError(), const NoWorkingStream());
    });

    test('a single stream gets one retry', () {
      final f = VideoFailover(streamCount: 1);
      expect(f.onError(), const RetrySameStream(0));
      expect(f.onError(), const NoWorkingStream());
    });

    test('errors that cannot get better switch at once', () {
      final f = VideoFailover(streamCount: 2);
      expect(f.onError(retryable: false), const SwitchStream(1));
      expect(f.onError(retryable: false), const NoWorkingStream());
    });

    test('starting from a remembered server wraps round to the others', () {
      final f = VideoFailover(streamCount: 4, startIndex: 2);
      expect(f.index, 2);
      expect(f.onError(retryable: false), const SwitchStream(3));
      expect(f.onError(retryable: false), const SwitchStream(0));
      expect(f.onError(retryable: false), const SwitchStream(1));
      expect(f.onError(retryable: false), const NoWorkingStream());
      expect(f.failed, {0, 1, 2, 3});
    });

    test('an out of range start index is clamped', () {
      expect(VideoFailover(streamCount: 2, startIndex: 9).index, 1);
      expect(VideoFailover(streamCount: 2, startIndex: -1).index, 0);
    });
  });

  group('budget reset after 60 s of clean playback', () {
    test('a stream that played 60 s gets a new retry', () {
      final f = VideoFailover(streamCount: 2);
      expect(f.onError(), const RetrySameStream(0));
      _play(f, from: Duration.zero, length: const Duration(seconds: 60));
      expect(f.retriedCurrent, isFalse);
      expect(f.onError(), const RetrySameStream(0));
    });

    test('59 s is not enough', () {
      final f = VideoFailover(streamCount: 2);
      expect(f.onError(), const RetrySameStream(0));
      _play(f, from: Duration.zero, length: const Duration(seconds: 59));
      expect(f.retriedCurrent, isTrue);
      expect(f.onError(), const SwitchStream(1));
    });

    test('the reset also forgives servers given up on', () {
      final f = VideoFailover(streamCount: 2);
      f.onError();
      expect(f.onError(), const SwitchStream(1));
      _play(f, from: Duration.zero, length: const Duration(seconds: 61));
      f.onError();
      expect(f.onError(), const SwitchStream(0), reason: 'not NoWorkingStream');
    });

    test('seeks are not counted as playback', () {
      final f = VideoFailover(streamCount: 2);
      f.onError();
      for (final s in [0, 100, 200, 300, 250, 400]) {
        f.onProgress(Duration(seconds: s));
      }
      expect(f.cleanPlayback, Duration.zero);
      expect(f.retriedCurrent, isTrue);
    });

    test('an error starts the count again', () {
      final f = VideoFailover(streamCount: 3);
      _play(f, from: Duration.zero, length: const Duration(seconds: 40));
      expect(f.cleanPlayback, const Duration(seconds: 40));
      f.onError();
      expect(f.cleanPlayback, Duration.zero);
      final at = _play(
        f,
        from: const Duration(seconds: 40),
        length: const Duration(seconds: 30),
      );
      expect(at, const Duration(seconds: 70));
      expect(f.cleanPlayback, const Duration(seconds: 30));
      expect(f.retriedCurrent, isTrue);
    });

    test('the first report after reopening only sets the baseline', () {
      final f = VideoFailover(streamCount: 1);
      f.onProgress(const Duration(seconds: 10));
      f.resetProgressTracking();
      f.onProgress(const Duration(seconds: 11));
      expect(f.cleanPlayback, Duration.zero);
      f.onProgress(const Duration(seconds: 12));
      expect(f.cleanPlayback, const Duration(seconds: 1));
    });
  });

  group('select', () {
    test('a stream the user picks gets a fresh retry', () {
      final f = VideoFailover(streamCount: 2);
      f.onError();
      f.onError();
      f.onError();
      expect(f.onError(), const NoWorkingStream());
      f.select(0);
      expect(f.index, 0);
      expect(f.onError(), const RetrySameStream(0));
    });

    test('rejects an index outside the list', () {
      final f = VideoFailover(streamCount: 2);
      expect(() => f.select(2), throwsRangeError);
    });
  });
}
