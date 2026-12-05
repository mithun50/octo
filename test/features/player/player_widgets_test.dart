import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/player/full_player.dart';
import 'package:octo/features/player/player_layout.dart';
import 'package:octo/features/player/player_sheet.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/models.dart';
import 'package:octo/playback/playback_providers.dart';

import 'fakes.dart';

const _songs = [
  SongItem(id: 'a', title: 'Paper Boats', artists: [ArtistRef('The Band')], durationSec: 200),
  SongItem(id: 'b', title: 'Second Song', artists: [ArtistRef('Other')], durationSec: 180),
];

NowPlaying _now({bool playing = true, int index = 0}) => NowPlaying(
      queue: _songs,
      index: index,
      playing: playing,
      duration: const Duration(seconds: 200),
    );

void main() {
  setUpAll(() => LibraryStore.inMemory = true);

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
  }

  testWidgets('full player: play/pause and next go to the player', (tester) async {
    phone(tester);
    final actions = FakeActions();
    final now = StreamController<NowPlaying>();
    final position = StreamController<Duration>();
    addTearDown(now.close);
    addTearDown(position.close);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        nowPlayingStreamProvider.overrideWith((ref) => now.stream),
        positionProvider.overrideWith((ref) => position.stream),
        playerActionsProvider.overrideWithValue(actions),
      ],
      child: MaterialApp(
        home: Builder(builder: (context) {
          final mq = MediaQuery.of(context);
          return Scaffold(
            backgroundColor: Colors.black,
            body: FullPlayer(
              layout: PlayerLayout(size: mq.size, padding: mq.padding),
              onClose: () {},
              onOpenQueue: () {},
              onOpenLyrics: () {},
            ),
          );
        }),
      ),
    ));
    now.add(_now(playing: true));
    await tester.pump();
    position.add(const Duration(seconds: 42));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Paper Boats'), findsWidgets);
    expect(find.text('The Band'), findsWidgets);
    expect(find.text('Second Song - Other'), findsOneWidget, reason: 'the next song card');
    expect(find.text('0:42'), findsOneWidget);
    expect(find.text('3:20'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Pause'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(actions.calls, ['toggle']);

    now.add(_now(playing: false));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Play'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.pumpAndSettle();
    expect(actions.calls, ['toggle', 'next']);

    await tester.tap(find.bySemanticsLabel('Shuffle off'));
    await tester.pump();
    expect(actions.calls.last, 'shuffle true');
  });

  testWidgets('sheet: the mini pill appears, opens on tap, and back closes it', (tester) async {
    phone(tester);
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
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(children: [Positioned.fill(child: PlayerSheet(controller: sheet))]),
        ),
      ),
    ));
    expect(find.text('Paper Boats'), findsNothing, reason: 'nothing playing yet');

    now.add(_now(playing: false));
    await tester.pumpAndSettle();
    expect(find.text('Paper Boats'), findsOneWidget);
    expect(sheet.progress.value, 0);

    // the pill's own play button plays, and does not open the sheet
    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pumpAndSettle();
    expect(actions.calls, ['toggle']);
    expect(sheet.progress.value, 0);

    await tester.tap(find.text('Paper Boats'));
    await tester.pumpAndSettle();
    expect(sheet.progress.value, 1);
    expect(sheet.isOpen, isTrue);
    expect(find.text('Next Song'), findsOneWidget);

    expect(sheet.handleBack(), isTrue);
    await tester.pumpAndSettle();
    expect(sheet.progress.value, 0);
    expect(sheet.handleBack(), isFalse, reason: 'collapsed: back goes to the app');
  });

  testWidgets('sheet: dragging the pill up follows the finger and opens it', (tester) async {
    phone(tester);
    final now = StreamController<NowPlaying>();
    addTearDown(now.close);
    final sheet = PlayerSheetController();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        nowPlayingStreamProvider.overrideWith((ref) => now.stream),
        positionProvider.overrideWith((ref) => Stream.value(Duration.zero)),
        playerActionsProvider.overrideWithValue(FakeActions()),
      ],
      child: MaterialApp(
        home: Scaffold(body: Stack(children: [Positioned.fill(child: PlayerSheet(controller: sheet))])),
      ),
    ));
    now.add(_now());
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(tester.getCenter(find.text('Paper Boats')));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final held = sheet.progress.value;
    expect(held, greaterThan(0.05), reason: 'the sheet rides the finger');
    expect(held, lessThan(0.5));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(sheet.progress.value, 1);
  });

  testWidgets('sheet: pulling the pill down stops playback', (tester) async {
    phone(tester);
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
    now.add(_now());
    await tester.pumpAndSettle();
    await tester.drag(find.text('Paper Boats'), const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(actions.calls, contains('stop'));
  });
}
