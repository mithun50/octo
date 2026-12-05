import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/player/lyrics_view.dart';
import 'package:octo/features/player/player_sheet.dart';
import 'package:octo/features/player/player_state.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/lyrics/lyrics_models.dart';
import 'package:octo/music/models.dart';
import 'package:octo/playback/playback_providers.dart';

import 'fakes.dart';

const _songs = [
  SongItem(id: 'a', title: 'First Song', artists: [ArtistRef('A')], durationSec: 200),
  SongItem(id: 'b', title: 'Second Song', artists: [ArtistRef('B')], durationSec: 180),
];

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(() => LibraryStore.inMemory = true);

  testWidgets('a sideways swipe on the mini pill skips, and the new song settles in place', (tester) async {
    _phone(tester);
    final actions = FakeActions();
    final now = StreamController<NowPlaying>();
    addTearDown(now.close);
    final sheet = PlayerSheetController();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        nowPlayingStreamProvider.overrideWith((ref) => now.stream),
        positionProvider.overrideWith((ref) => Stream.value(Duration.zero)),
        playerActionsProvider.overrideWithValue(actions),
      ],
      child: MaterialApp(
        home: Scaffold(body: Stack(children: [Positioned.fill(child: PlayerSheet(controller: sheet))])),
      ),
    ));
    now.add(const NowPlaying(queue: _songs, index: 0, playing: true));
    await tester.pumpAndSettle();

    // slow and short: springs back
    await tester.timedDrag(find.text('First Song'), const Offset(-40, 0), const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(actions.calls, isEmpty);

    // past a third of the pill: next
    await tester.timedDrag(find.text('First Song'), const Offset(-160, 0), const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 100));
    expect(actions.calls, ['next']);
    expect(find.text('Second Song'), findsOneWidget, reason: 'the next song slides in beside it');
    now.add(const NowPlaying(queue: _songs, index: 1, playing: true));
    await tester.pumpAndSettle();
    expect(find.text('Second Song'), findsOneWidget);
    expect(find.text('First Song'), findsNothing);
    expect(sheet.progress.value, 0, reason: 'a sideways swipe never opens the sheet');

    // nothing after the last song: a swipe left only gives a little
    await tester.timedDrag(find.text('Second Song'), const Offset(-200, 0), const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(actions.calls, ['next']);
  });

  testWidgets('word synced lines sweep while playing without errors', (tester) async {
    _phone(tester);
    var t = Duration.zero;
    final clock = PlaybackClock(elapsed: () => t);
    clock.setDuration(const Duration(seconds: 60));
    final seeks = <Duration>[];
    final lyrics = Lyrics(
      provider: 'Test',
      sync: LyricsSync.word,
      lines: [
        const LyricLine(startMs: 500, endMs: 2000, text: 'Hello there world', words: [
          LyricWord('Hello ', 500, 900),
          LyricWord('there ', 900, 1400),
          LyricWord('world', 1400, 2000),
        ]),
        for (var i = 0; i < 12; i++) LyricLine(startMs: 7000 + i * 1500, text: 'Line number $i'),
      ],
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: LyricsView(lyrics: lyrics, clock: clock, onSeek: seeks.add),
      ),
    ));
    await tester.pump();
    clock.report(const Duration(milliseconds: 1000));
    clock.setPlaying(true);
    for (var i = 0; i < 20; i++) {
      t += const Duration(milliseconds: 50);
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    // into the 5 s break after the first line: the dots row
    clock.report(const Duration(milliseconds: 4000));
    for (var i = 0; i < 10; i++) {
      t += const Duration(milliseconds: 50);
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    clock.setPlaying(false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Line number 2'));
    expect(seeks, [const Duration(milliseconds: 10000)]);
    // the list follows the playing line, and is idle once paused
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  test('entries for the word synced sample have the break', () {
    final entries = buildLyricEntries(const [
      LyricLine(startMs: 500, endMs: 2000, text: 'a', words: [LyricWord('a', 500, 2000)]),
      LyricLine(startMs: 7000, text: 'b'),
    ]);
    expect(entries.map((e) => e.isInterlude), [false, true, false]);
  });
}
