import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/player/player_sheet.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/lyrics/lyrics_models.dart';
import 'package:octo/music/lyrics/lyrics_providers.dart';
import 'package:octo/music/lyrics/lyrics_service.dart';
import 'package:octo/music/models.dart';
import 'package:octo/playback/playback_providers.dart';

import '../player/fakes.dart';
import '../responsive_test_support.dart';

class _StaticLyrics extends LyricsProvider {
  @override
  String get name => 'TestLyrics';

  @override
  Future<Lyrics?> fetch(LyricsQuery query) async => Lyrics(
        provider: 'TestLyrics',
        sync: LyricsSync.line,
        lines: [
          for (var i = 0; i < 30; i++)
            LyricLine(startMs: 1000 + i * 3000, text: i.isEven ? 'Line $i' : 'A long lyric line $i that has to wrap across the screen'),
        ],
      );
}

const _songs = [
  SongItem(id: 'a', title: 'First Song', artists: [ArtistRef('A')], durationSec: 200),
  SongItem(
    id: 'b',
    title: 'A Second Song With a Title Far Too Long for Any Screen',
    artists: [ArtistRef('Some Artist'), ArtistRef('Another Artist With a Long Name')],
    durationSec: 180,
  ),
  SongItem(id: 'c', title: 'Third Song', artists: [ArtistRef('C')], durationSec: 160),
];

/// The matrix, and the small phone turned on its side: the app turns with the phone.
const _sizes = [...screenSizes, smallPhoneLandscape];

/// The player sheet (mini pill, full player, queue and lyrics) at every size of the matrix.
void main() {
  setUpAll(() => LibraryStore.inMemory = true);

  Future<PlayerSheetController> pumpSheet(WidgetTester tester) async {
    final now = StreamController<NowPlaying>();
    final position = StreamController<Duration>();
    addTearDown(now.close);
    addTearDown(position.close);
    final sheet = PlayerSheetController();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        nowPlayingStreamProvider.overrideWith((ref) => now.stream),
        positionProvider.overrideWith((ref) => position.stream),
        playerActionsProvider.overrideWithValue(FakeActions()),
        lyricsServiceProvider.overrideWithValue(LyricsService([_StaticLyrics()])),
      ],
      child: MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(children: [Positioned.fill(child: PlayerSheet(controller: sheet))]),
        ),
      ),
    ));
    now.add(const NowPlaying(queue: _songs, index: 1, playing: false, duration: Duration(seconds: 180)));
    await tester.pump();
    position.add(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    return sheet;
  }

  void expectOnScreen(WidgetTester tester, ScreenSize size, List<String> labels) {
    for (final label in labels) {
      // the queue card merges its text into its label
      final finder = find.bySemanticsLabel(RegExp('^${RegExp.escape(label)}(\$|\\n)'));
      expect(finder, findsWidgets, reason: label);
      final box = tester.getRect(finder.first);
      expect(onScreen(box, size), isTrue, reason: '$label at $box on ${size.label}');
    }
  }

  testAtSizes('mini pill', (tester, size, probe) async {
    await pumpSheet(tester);
    probe.check('collapsed');
    expectOnScreen(tester, size, ['Play']);
  }, sizes: _sizes);

  testAtSizes('full player', (tester, size, probe) async {
    final sheet = await pumpSheet(tester);
    sheet.open();
    await tester.pumpAndSettle();
    probe.check('open');
    expectOnScreen(tester, size, ['Play', 'Next', 'Previous', 'Shuffle off', 'Lyrics', 'Repeat off', 'Queue', 'Close player']);
  }, sizes: _sizes);

  testAtSizes('queue page', (tester, size, probe) async {
    final sheet = await pumpSheet(tester);
    sheet.openPage(PlayerPage.queue);
    await tester.pumpAndSettle();
    probe.check('queue');
    expect(find.text('Third Song'), findsOneWidget);
    expectOnScreen(tester, size, ['Close Queue']);
  }, sizes: _sizes);

  testAtSizes('lyrics page', (tester, size, probe) async {
    final sheet = await pumpSheet(tester);
    sheet.openPage(PlayerPage.lyrics);
    await tester.pumpAndSettle();
    probe.check('lyrics');
    expect(find.text('Line 0'), findsOneWidget);
    expectOnScreen(tester, size, ['Close Lyrics']);
  }, sizes: _sizes);
}
