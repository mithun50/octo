import 'package:flutter_test/flutter_test.dart';
import 'package:octo/playback/video_progress_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoProgress _at(int positionMs, int durationMs) => VideoProgress(
  position: Duration(milliseconds: positionMs),
  duration: Duration(milliseconds: durationMs),
);

const _link = 'https://provider.example/movie/42';

void main() {
  group('resumePositionOf', () {
    const hour = 3600000;

    test('nothing saved or no duration starts from the beginning', () {
      expect(resumePositionOf(null), isNull);
      expect(resumePositionOf(_at(60000, 0)), isNull);
    });

    test('5 s or less starts from the beginning', () {
      expect(resumePositionOf(_at(0, hour)), isNull);
      expect(resumePositionOf(_at(5000, hour)), isNull);
    });

    test('just over 5 s resumes', () {
      expect(
        resumePositionOf(_at(5001, hour)),
        const Duration(milliseconds: 5001),
      );
    });

    test('under 85% resumes', () {
      expect(
        resumePositionOf(_at(hour * 84 ~/ 100, hour)),
        Duration(milliseconds: hour * 84 ~/ 100),
      );
      expect(
        resumePositionOf(_at(hour * 85 ~/ 100 - 1, hour)),
        Duration(milliseconds: hour * 85 ~/ 100 - 1),
      );
    });

    // vega-app@9ccc0c8 Player.tsx getResumePosition restarts past 85%, the
    // share at which the details page already marks an episode watched.
    test('85% or more counts as finished and starts over', () {
      expect(resumePositionOf(_at(hour * 85 ~/ 100, hour)), isNull);
      expect(resumePositionOf(_at(hour * 90 ~/ 100, hour)), isNull);
      expect(resumePositionOf(_at(hour, hour)), isNull);
    });

    test('a short clip under 5 s never resumes', () {
      expect(resumePositionOf(_at(4000, 4500)), isNull);
    });
  });

  test('fraction is clamped and 0 without a duration', () {
    expect(_at(30000, 60000).fraction, 0.5);
    expect(_at(90000, 60000).fraction, 1.0);
    expect(_at(1000, 0).fraction, 0.0);
  });

  group('VideoProgressStore', () {
    late SharedPreferences prefs;
    late VideoProgressStore store;
    final now = DateTime.utc(2026, 11, 14, 12);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      store = VideoProgressStore(prefs, clock: () => now);
    });

    test('saves position and duration in milliseconds keyed by link', () async {
      await store.save(
        _link,
        const Duration(minutes: 12, milliseconds: 345),
        const Duration(minutes: 95),
      );
      final saved = store.read(_link);
      expect(saved?.position, const Duration(minutes: 12, milliseconds: 345));
      expect(saved?.duration, const Duration(minutes: 95));
      expect(saved?.updatedAt, now);
      expect(prefs.getString(VideoProgressStore.keyFor(_link)), isNotNull);
      expect(VideoProgressStore.keyFor(_link), 'octo.watch_progress.$_link');
    });

    test('resumePositionFor applies the resume rule', () async {
      await store.save(_link, const Duration(minutes: 10), const Duration(minutes: 90));
      expect(store.resumePositionFor(_link), const Duration(minutes: 10));
      await store.save(_link, const Duration(minutes: 80), const Duration(minutes: 90));
      expect(store.resumePositionFor(_link), isNull);
      await store.save(_link, const Duration(seconds: 3), const Duration(minutes: 90));
      expect(store.resumePositionFor(_link), isNull);
    });

    test('links are kept apart', () async {
      await store.save('a', const Duration(minutes: 1), const Duration(minutes: 20));
      await store.save('b', const Duration(minutes: 2), const Duration(minutes: 20));
      expect(store.read('a')?.position, const Duration(minutes: 1));
      expect(store.read('b')?.position, const Duration(minutes: 2));
      expect(store.read('c'), isNull);
    });

    test('an unknown duration does not overwrite saved progress', () async {
      await store.save(_link, const Duration(minutes: 10), const Duration(minutes: 90));
      await store.save(_link, Duration.zero, Duration.zero);
      expect(store.read(_link)?.position, const Duration(minutes: 10));
    });

    test('the position is clamped into the duration', () async {
      await store.save(_link, const Duration(minutes: 99), const Duration(minutes: 90));
      expect(store.read(_link)?.position, const Duration(minutes: 90));
      await store.save(_link, const Duration(seconds: -4), const Duration(minutes: 90));
      expect(store.read(_link)?.position, Duration.zero);
    });

    test('unreadable entries read as nothing saved', () async {
      final key = VideoProgressStore.keyFor(_link);
      await prefs.setString(key, 'not json');
      expect(store.read(_link), isNull);
      await prefs.setString(key, '[1, 2]');
      expect(store.read(_link), isNull);
      await prefs.setString(key, '{"p": "x", "d": 10}');
      expect(store.read(_link), isNull);
      await prefs.setString(key, '{"p": -1, "d": 10}');
      expect(store.read(_link), isNull);
    });

    test('remove forgets the link', () async {
      await store.save(_link, const Duration(minutes: 10), const Duration(minutes: 90));
      await store.remove(_link);
      expect(store.read(_link), isNull);
    });

    test('open uses the shared preferences instance', () async {
      await store.save(_link, const Duration(minutes: 10), const Duration(minutes: 90));
      final opened = await VideoProgressStore.open();
      expect(opened.read(_link)?.position, const Duration(minutes: 10));
    });
  });
}
