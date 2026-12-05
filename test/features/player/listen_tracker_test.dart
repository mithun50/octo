import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/player/listen_tracker.dart';

/// Plays [acc]'s song from [from] to [to] ms in 250 ms reports.
List<(String, int)> play(ListenAccumulator<String> acc, int from, int to, {bool playing = true}) {
  final out = <(String, int)>[];
  for (var p = from; p <= to; p += 250) {
    final r = acc.onPosition(p, playing: playing);
    if (r != null) out.add(r);
  }
  return out;
}

void main() {
  test('30 s of play records one listen, once', () {
    final acc = ListenAccumulator<String>();
    acc.onSong('a', key: 'a', durationMs: 200000);
    expect(play(acc, 0, 29750), isEmpty);
    final hit = play(acc, 30000, 31000);
    expect(hit, hasLength(1));
    expect(hit.single.$1, 'a');
    expect(hit.single.$2, 30000);
    expect(play(acc, 31250, 120000), isEmpty, reason: 'once per play');
    expect(acc.onSong('b', key: 'b', durationMs: 200000), isNull, reason: 'already counted');
  });

  test('seeking ahead does not count as play', () {
    final acc = ListenAccumulator<String>();
    acc.onSong('a', key: 'a', durationMs: 200000);
    expect(play(acc, 0, 10000), isEmpty);
    // a jump to 1:40 is a seek
    expect(acc.onPosition(100000, playing: true), isNull);
    expect(acc.playedMs, 10000);
    expect(play(acc, 100250, 119750), isEmpty);
    expect(play(acc, 120000, 120250), hasLength(1));
  });

  test('paused reports do not count', () {
    final acc = ListenAccumulator<String>();
    acc.onSong('a', key: 'a', durationMs: 200000);
    expect(play(acc, 0, 40000, playing: false), isEmpty);
    expect(acc.playedMs, 0);
  });

  test('a short song played to its end counts when the next one starts', () {
    final acc = ListenAccumulator<String>();
    acc.onSong('short', key: 'short', durationMs: 20000);
    expect(play(acc, 0, 19000), isEmpty);
    final r = acc.onSong('next', key: 'next', durationMs: 200000);
    expect(r, isNotNull);
    expect(r!.$1, 'short');
    expect(r.$2, 19000);
  });

  test('skipping a song early records nothing', () {
    final acc = ListenAccumulator<String>();
    acc.onSong('a', key: 'a', durationMs: 200000);
    play(acc, 0, 12000);
    expect(acc.onSong('b', key: 'b', durationMs: 200000), isNull);
  });

  test('seeking to the last seconds of a long song is not a listen', () {
    final acc = ListenAccumulator<String>();
    acc.onSong('a', key: 'a', durationMs: 240000);
    play(acc, 0, 2000);
    acc.onPosition(230000, playing: true);
    play(acc, 230250, 239000);
    expect(acc.onSong('b', key: 'b', durationMs: 1), isNull);
  });

  test('repeat one: looping back to the start begins a new play', () {
    final acc = ListenAccumulator<String>();
    acc.onSong('loop', key: 'loop', durationMs: 20000);
    play(acc, 0, 19500);
    final first = acc.onPosition(200, playing: true);
    expect(first, isNotNull, reason: 'the first play ran to its end');
    expect(acc.playedMs, 0);
    play(acc, 450, 19500);
    expect(acc.onSong(null), isNotNull, reason: 'and so did the second');
  });

  test('the same song reported again keeps counting', () {
    final acc = ListenAccumulator<String>();
    acc.onSong('a', key: 'a', durationMs: 200000);
    play(acc, 0, 20000);
    expect(acc.onSong('a', key: 'a', durationMs: 201000), isNull);
    expect(acc.playedMs, 20000);
  });

  group('early skips', () {
    ListenAccumulator<String> played(int ms, {int durationMs = 200000}) {
      final acc = ListenAccumulator<String>()..onSong('a', durationMs: durationMs);
      for (var p = 0; p <= ms; p += 1000) {
        acc.onPosition(p, playing: true);
      }
      return acc;
    }

    test('a song left after a few seconds is a skip, once', () {
      final acc = played(5000);
      acc.onSong('b', durationMs: 200000);
      expect(acc.skipped, 'a');
      acc.onSong('b', durationMs: 200000);
      expect(acc.skipped, isNull, reason: 'the same song reported again is not another skip');
    });

    test('not a skip: never heard, played past 30 s, a short jingle, or playback stopped', () {
      expect((ListenAccumulator<String>()..onSong('a', durationMs: 200000)..onSong('b')).skipped, isNull);
      expect((played(40000)..onSong('b')).skipped, isNull);
      expect((played(5000, durationMs: 20000)..onSong('b')).skipped, isNull);
      expect((played(5000)..onSong(null)).skipped, isNull);
    });
  });
}
