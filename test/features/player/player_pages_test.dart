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

import 'fakes.dart';

class _StaticLyrics extends LyricsProvider {
  _StaticLyrics(this.lyrics);
  final Lyrics lyrics;

  @override
  String get name => lyrics.provider;

  @override
  Future<Lyrics?> fetch(LyricsQuery query) async => lyrics;
}

const _songs = [
  SongItem(id: 'a', title: 'First Song', artists: [ArtistRef('A')], durationSec: 200),
  SongItem(id: 'b', title: 'Second Song', artists: [ArtistRef('B')], durationSec: 180),
  SongItem(id: 'c', title: 'Third Song', artists: [ArtistRef('C')], durationSec: 160),
];

void main() {
  setUpAll(() => LibraryStore.inMemory = true);

  Future<(PlayerSheetController, FakeActions)> pumpSheet(WidgetTester tester, {Lyrics? lyrics, LyricsService? service}) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final actions = FakeActions();
    final now = StreamController<NowPlaying>();
    final position = StreamController<Duration>();
    addTearDown(now.close);
    addTearDown(position.close);
    final sheet = PlayerSheetController();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        nowPlayingStreamProvider.overrideWith((ref) => now.stream),
        positionProvider.overrideWith((ref) => position.stream),
        playerActionsProvider.overrideWithValue(actions),
        if (lyrics != null) lyricsServiceProvider.overrideWithValue(LyricsService([_StaticLyrics(lyrics)])),
        if (service != null) lyricsServiceProvider.overrideWithValue(service),
      ],
      child: MaterialApp(
        home: Scaffold(body: Stack(children: [Positioned.fill(child: PlayerSheet(controller: sheet))])),
      ),
    ));
    now.add(const NowPlaying(queue: _songs, index: 1, playing: false, duration: Duration(seconds: 180)));
    await tester.pump();
    position.add(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    return (sheet, actions);
  }

  testWidgets('queue page lists the queue; tap plays, swipe removes', (tester) async {
    final (sheet, actions) = await pumpSheet(tester);
    sheet.openPage(PlayerPage.queue);
    await tester.pumpAndSettle();
    expect(sheet.progress.value, 1);
    expect(sheet.page.value, PlayerPage.queue);
    expect(find.text('Third Song'), findsOneWidget);

    await tester.tap(find.text('Third Song'));
    await tester.pumpAndSettle();
    expect(actions.calls.last, 'skipTo 2');

    await tester.drag(find.text('First Song'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(actions.calls.last, 'remove 0');
    expect(find.text('First Song'), findsNothing);

    // back closes the page first, then the sheet
    expect(sheet.handleBack(), isTrue);
    await tester.pumpAndSettle();
    expect(sheet.page.value, PlayerPage.none);
    expect(sheet.progress.value, 1);
    expect(sheet.handleBack(), isTrue);
    await tester.pumpAndSettle();
    expect(sheet.progress.value, 0);
  });

  testWidgets('lyrics page shows synced lines and a tap seeks', (tester) async {
    const lyrics = Lyrics(
      provider: 'TestLyrics',
      sync: LyricsSync.line,
      lines: [
        LyricLine(startMs: 1000, text: 'Line one'),
        LyricLine(startMs: 4000, text: 'Line two'),
        LyricLine(startMs: 9000, text: 'Line three'),
      ],
    );
    final (sheet, actions) = await pumpSheet(tester, lyrics: lyrics);
    sheet.openPage(PlayerPage.lyrics);
    await tester.pumpAndSettle();
    expect(find.text('Line two'), findsOneWidget);
    expect(find.text('Lyrics from TestLyrics'), findsOneWidget);
    await tester.tap(find.text('Line three'));
    await tester.pump();
    expect(actions.calls.last, 'seek 9');
    sheet.close();
    await tester.pumpAndSettle();
    expect(sheet.progress.value, 0);
    expect(sheet.page.value, PlayerPage.none);
  });

  testWidgets('lyrics that could not load say so, keep the player working, and try again on tap', (tester) async {
    final flaky = _FlakyLyrics();
    final (sheet, actions) = await pumpSheet(tester, service: LyricsService([flaky]));
    sheet.openPage(PlayerPage.lyrics);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text("Couldn't load lyrics. Check your connection."), findsOneWidget);
    expect(find.text('No lyrics for this song'), findsNothing);
    expect(find.text('Second Song'), findsWidgets);

    flaky.offline = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(flaky.calls, 2);
    expect(find.text('Back again'), findsOneWidget);
    await tester.tap(find.text('Back again'));
    await tester.pump();
    expect(actions.calls.last, 'seek 1');
  });
}

/// Fails like a provider without a connection until [offline] is cleared.
class _FlakyLyrics extends LyricsProvider {
  bool offline = true;
  int calls = 0;

  @override
  String get name => 'Flaky';

  @override
  Future<Lyrics?> fetch(LyricsQuery query) async {
    calls++;
    if (offline) throw StateError('no connection');
    return const Lyrics(
      provider: 'Flaky',
      sync: LyricsSync.line,
      lines: [LyricLine(startMs: 1000, text: 'Back again')],
    );
  }
}
