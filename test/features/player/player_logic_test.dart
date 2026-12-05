import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;
import 'package:octo/features/player/lyrics_view.dart';
import 'package:octo/features/player/player_layout.dart';
import 'package:octo/features/player/player_state.dart';
import 'package:octo/music/lyrics/lyrics_models.dart';
import 'package:octo/music/models.dart';
import 'package:octo/playback/playback_providers.dart';
import 'package:flutter/widgets.dart';

void main() {
  group('lyric entries', () {
    test('interlude dots fill gaps of 4 s or more', () {
      final entries = buildLyricEntries(const [
        LyricLine(startMs: 6000, endMs: 8000, text: 'one'),
        LyricLine(startMs: 9000, endMs: 10000, text: 'two'),
        LyricLine(startMs: 15000, text: 'three'),
      ]);
      expect([for (final e in entries) e.isInterlude ? 'dots ${e.start}-${e.end}' : e.line!.text], [
        'dots 0-6000',
        'one',
        'two',
        'dots 10000-15000',
        'three',
      ]);
    });

    test('an empty LRC line is a break when long, dropped when short', () {
      final entries = buildLyricEntries(const [
        LyricLine(startMs: 1000, text: 'a'),
        LyricLine(startMs: 3000, text: ''),
        LyricLine(startMs: 4000, text: 'b'),
        LyricLine(startMs: 5000, text: ''),
        LyricLine(startMs: 12000, text: 'c'),
      ]);
      expect([for (final e in entries) e.isInterlude ? 'dots' : e.line!.text], ['a', 'b', 'dots', 'c']);
    });

    test('the active row is the last started one', () {
      final entries = buildLyricEntries(const [
        LyricLine(startMs: 1000, text: 'a'),
        LyricLine(startMs: 2000, text: 'b'),
        LyricLine(startMs: 2000, text: 'bg', isBackground: true),
        LyricLine(startMs: 3000, text: 'c'),
      ]);
      expect(activeLyricIndex(entries, 500), -1);
      expect(activeLyricIndex(entries, 1000), 0);
      expect(activeLyricIndex(entries, 2500), 1, reason: 'background vocals never take over');
      expect(activeLyricIndex(entries, 99999), 3);
    });

    test('line states: active, the next one upcoming, sung ones past', () {
      expect([for (var i = 0; i < 5; i++) lyricLineState(i, 2)], [
        LyricLineState.past,
        LyricLineState.past,
        LyricLineState.active,
        LyricLineState.upcoming,
        LyricLineState.other,
      ]);
      expect(lyricLineState(0, -1), LyricLineState.upcoming);
      expect(lyricLineState(4, 0, synced: false), LyricLineState.active);
      expect(lyricAlpha(LyricLineState.past), 0.24);
      expect(lyricScale(LyricLineState.active), 1.06);
    });
  });

  group('player state helpers', () {
    test('format badge reads like Mochy', () {
      expect(streamBadgeText('OPUS', 48000), 'OPUS \u00B7 48,0 KHz');
      expect(streamBadgeText('AAC', 44100), 'AAC \u00B7 44,1 KHz');
      expect(streamBadgeText('OPUS', null), 'OPUS');
      expect(streamBadgeText(null, 48000), isNull);
    });

    test('clock text', () {
      expect(formatClock(const Duration(seconds: 4)), '0:04');
      expect(formatClock(const Duration(minutes: 4, seconds: 19)), '4:19');
      expect(formatClock(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
      expect(formatClock(const Duration(seconds: -3)), '0:00');
    });

    test('neighbours wrap only with repeat all', () {
      const a = SongItem(id: 'a', title: 'A');
      const b = SongItem(id: 'b', title: 'B');
      const c = SongItem(id: 'c', title: 'C');
      final first = neighboursOf(const NowPlaying(queue: [a, b, c], index: 0));
      expect(first.previous, isNull);
      expect(first.next, b);
      final last = neighboursOf(const NowPlaying(queue: [a, b, c], index: 2, repeat: LoopMode.all));
      expect(last.next, a);
      expect(neighboursOf(NowPlaying.idle).current, isNull);
    });

    test('the clock runs on between reports while playing, and stops when paused', () {
      var t = Duration.zero;
      final clock = PlaybackClock(elapsed: () => t);
      clock.setDuration(const Duration(seconds: 100));
      clock.report(const Duration(seconds: 10));
      t = const Duration(milliseconds: 500);
      expect(clock.now, const Duration(seconds: 10), reason: 'paused');
      clock.setPlaying(true);
      t = const Duration(milliseconds: 800);
      expect(clock.now, const Duration(milliseconds: 10300));
      t = const Duration(seconds: 10);
      expect(clock.now, const Duration(milliseconds: 11500), reason: 'never more than 1.5 s past a report');
      clock.setPlaying(false);
      expect(clock.now, const Duration(milliseconds: 11500));
    });
  });

  group('layout', () {
    const layout = PlayerLayout(size: Size(411, 891), padding: EdgeInsets.only(top: 32, bottom: 24));

    test('the cover morphs from the pill slot to a squared cover 24dp in', () {
      final mini = layout.artRect(0, 0);
      expect(mini, const Rect.fromLTWH(32, 8, 48, 48));
      final full = layout.artRect(1, 0);
      expect(full.width, 411 - 48);
      expect(full.left, 24);
      expect(layout.artRect(0.5, 0), Rect.lerp(mini, full, 0.5));
      expect(layout.artRadius(0, 0), 10);
      expect(layout.artRadius(1, 0), 22);
      expect(layout.artRect(1, 1), layout.headerArt);
    });

    test('the visible shape grows from the pill to the screen', () {
      expect(layout.visibleShape(0), RRect.fromLTRBR(24, 0, 387, 64, const Radius.circular(20)));
      expect(layout.visibleShape(1), RRect.fromLTRBR(0, 0, 411, 891, Radius.zero));
    });
  });
}
