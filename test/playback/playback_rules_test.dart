import 'package:flutter_test/flutter_test.dart';
import 'package:octo/playback/playback_rules.dart';
import 'package:octo/playback/queue_controller.dart';

void main() {
  group('normalizationVolume', () {
    test('is full volume without loudness data', () {
      expect(normalizationVolume(null), 1.0);
      expect(normalizationVolume(double.nan), 1.0);
      expect(normalizationVolume(double.infinity), 1.0);
    });

    test('turns loud songs down by exactly their excess', () {
      expect(normalizationVolume(6.0206), closeTo(0.5, 0.0001));
      expect(normalizationVolume(3.41), closeTo(0.675, 0.001));
      expect(normalizationVolume(0.0), 1.0);
      expect(normalizationVolume(40.0), closeTo(0.178, 0.001));
    });

    test('never turns quiet songs up', () => expect(normalizationVolume(-8.5), 1.0));

    test('multiplies with ducking', () {
      expect(playerVolume(ducked: true, normalization: 0.5), closeTo(0.1, 0.0001));
      expect(playerVolume(ducked: false, muted: true, normalization: 0.5), 0.0);
    });
  });

  group('restartsOnPrevious', () {
    test('goes to the previous song up to 3 s in', () {
      expect(restartsOnPrevious(Duration.zero), isFalse);
      expect(restartsOnPrevious(const Duration(seconds: 3)), isFalse);
    });

    test('restarts the song after 3 s', () {
      expect(restartsOnPrevious(const Duration(milliseconds: 3001)), isTrue);
      expect(restartsOnPrevious(const Duration(minutes: 2)), isTrue);
    });
  });

  group('mayBeExpiredUrl', () {
    test('any ExoPlayer source error may be an expired URL', () {
      expect(mayBeExpiredUrl(0, 'Source error'), isTrue);
      expect(mayBeExpiredUrl(0, null), isTrue);
    });

    test('Media3 bad HTTP status counts', () {
      expect(mayBeExpiredUrl(2004, null), isTrue);
    });

    test('a message naming 403 or 410 counts', () {
      expect(mayBeExpiredUrl(1, 'Response code: 403'), isTrue);
      expect(mayBeExpiredUrl(9999999, 'HTTP 410 Gone'), isTrue);
    });

    test('renderer and unexpected errors do not', () {
      expect(mayBeExpiredUrl(1, 'Renderer error'), isFalse);
      expect(mayBeExpiredUrl(2, 'Unexpected runtime error'), isFalse);
      expect(mayBeExpiredUrl(1, 'itag 4031 failed'), isFalse);
    });
  });

  group('playerVolume', () {
    test('is full normally, 20% while ducked, silent while muted', () {
      expect(playerVolume(ducked: false), 1.0);
      expect(playerVolume(ducked: true), 0.2);
      expect(playerVolume(ducked: true, muted: true), 0.0);
      expect(playerVolume(ducked: false, muted: true), 0.0);
    });
  });

  group('shouldExtendQueue', () {
    bool extend({
      bool enabled = true,
      int remaining = 0,
      RepeatMode repeat = RepeatMode.off,
      bool busy = false,
      bool exhausted = false,
    }) => shouldExtendQueue(
      enabled: enabled,
      remaining: remaining,
      repeat: repeat,
      busy: busy,
      exhausted: exhausted,
    );

    test('fetches when fewer than 3 songs follow', () {
      expect(extend(remaining: 0), isTrue);
      expect(extend(remaining: 2), isTrue);
      expect(extend(remaining: 3), isFalse);
      expect(extend(remaining: 50), isFalse);
    });

    test('not when off, busy or exhausted', () {
      expect(extend(enabled: false), isFalse);
      expect(extend(busy: true), isFalse);
      expect(extend(exhausted: true), isFalse);
    });

    test('not under repeat all, which loops the queue instead', () {
      expect(extend(repeat: RepeatMode.all), isFalse);
      expect(extend(repeat: RepeatMode.one), isTrue);
    });
  });

  group('radio source', () {
    test('a radio of a song uses the RDAMVM playlist', () {
      expect(radioPlaylistId('abc'), 'RDAMVMabc');
      expect(
        RadioSource.radioOf('abc'),
        const RadioSource(videoId: 'abc', playlistId: 'RDAMVMabc'),
      );
    });

    test('withContinuation keeps the seed', () {
      final next = RadioSource.radioOf('abc').withContinuation('tok');
      expect(next.videoId, 'abc');
      expect(next.playlistId, 'RDAMVMabc');
      expect(next.continuation, 'tok');
    });
  });

  group('afterRadioPage', () {
    final fresh = RadioSource.radioOf('seed');

    test('follows the continuation while pages add songs', () {
      final step = afterRadioPage(fresh, continuation: 'c1', added: 10);
      expect(step.exhausted, isFalse);
      expect(step.source, fresh.withContinuation('c1'));
    });

    test('starts a radio of the last song when there is no continuation', () {
      final step = afterRadioPage(fresh, continuation: null, added: 4);
      expect(step.exhausted, isFalse);
      expect(step.source, isNull);
    });

    test('a continuation with nothing new falls back to a fresh radio', () {
      final step = afterRadioPage(
        fresh.withContinuation('c1'),
        continuation: 'c2',
        added: 0,
      );
      expect(step.exhausted, isFalse);
      expect(step.source, isNull);
    });

    test('a fresh radio with nothing new is exhausted', () {
      final step = afterRadioPage(fresh, continuation: 'c1', added: 0);
      expect(step.exhausted, isTrue);
      expect(step.source, isNull);
    });
  });

  test('stops after 5 consecutive failures (Requirement 12.6)', () {
    expect(maxConsecutiveFailures, 5);
  });

  group('afterSongFailure', () {
    AfterFailure after({
      int failures = 1,
      int queueLength = 10,
      bool skipOnFailure = true,
      bool hasNext = true,
      bool networkWide = false,
    }) => afterSongFailure(
      failures: failures,
      queueLength: queueLength,
      skipOnFailure: skipOnFailure,
      hasNext: hasNext,
      networkWide: networkWide,
    );

    test('skips while fewer than 5 failed in a row', () {
      expect(after(failures: 1), AfterFailure.skip);
      expect(after(failures: 4), AfterFailure.skip);
      expect(after(failures: 5), AfterFailure.stop);
    });

    test('stops when skipping is off or nothing follows', () {
      expect(after(skipOnFailure: false), AfterFailure.stop);
      expect(after(hasNext: false), AfterFailure.stop);
    });

    test('stops once every song of a shorter queue failed', () {
      expect(after(failures: 1, queueLength: 2), AfterFailure.skip);
      expect(after(failures: 2, queueLength: 2), AfterFailure.stop);
    });

    test('a network-wide failure stops at once', () {
      expect(after(networkWide: true), AfterFailure.stop);
    });
  });

  group('RecoveryBudget', () {
    final t0 = DateTime(2026, 1, 1, 12);

    test('allows 3 recoveries per entry, then none', () {
      final budget = RecoveryBudget();
      expect([for (var i = 0; i < 4; i++) budget.tryUse(7, t0)], [true, true, true, false]);
      expect(budget.usedBy(7), maxRecoveriesPerSong);
      expect(budget.tryUse(8, t0), isTrue, reason: 'another entry has its own');
    });

    test('refills a minute after the last recovery', () {
      final budget = RecoveryBudget();
      for (var i = 0; i < 3; i++) {
        budget.tryUse(1, t0);
      }
      expect(budget.tryUse(1, t0.add(const Duration(seconds: 59))), isFalse);
      expect(budget.tryUse(1, t0.add(const Duration(seconds: 61))), isTrue);
      expect(budget.usedBy(1), 1);
    });

    test('clear forgets everything', () {
      final budget = RecoveryBudget(max: 1)..tryUse(1, t0);
      budget.clear();
      expect(budget.tryUse(1, t0), isTrue);
    });
  });

  test('networkRetryDelay is 3 s doubling up to 30 s like Mochy', () {
    expect([for (var i = 0; i < 6; i++) networkRetryDelay(i).inSeconds], [3, 6, 12, 24, 30, 30]);
    expect(networkRetryDelay(40).inSeconds, 30);
  });
}
