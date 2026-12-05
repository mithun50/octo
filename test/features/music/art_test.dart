import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/music/widgets/art.dart';
import 'package:octo/features/music/widgets/cover_card.dart';
import 'package:octo/features/music/widgets/song_row.dart';
import 'package:octo/music/models.dart';

import 'music_test_support.dart';

void main() {
  testWidgets('a cover without a picture shows the initial of its name', (tester) async {
    await pumpMusicPage(
      tester,
      const Column(
        children: [
          Art.square(url: null, size: 48, fallbackName: 'paper boats'),
          Art.square(url: '', size: 48, fallbackName: 'Ocean'),
        ],
      ),
    );
    expect(find.text('P'), findsOneWidget);
    expect(find.text('O'), findsOneWidget);
  });

  testWidgets('while a picture loads the bone stays plain', (tester) async {
    // tests never fetch pictures, which looks like a load in progress
    await pumpMusicPage(
      tester,
      const Art.square(url: 'https://lh3.googleusercontent.com/x=w60-h60', size: 48, fallbackName: 'Paper'),
    );
    expect(find.text('P'), findsNothing);
  });

  testWidgets('an explicit placeholder wins over the initial', (tester) async {
    await pumpMusicPage(
      tester,
      const Art.square(url: null, size: 48, fallbackName: 'Paper', placeholder: Icon(Icons.person)),
    );
    expect(find.text('P'), findsNothing);
    expect(find.byIcon(Icons.person), findsOneWidget);
  });

  testWidgets('song rows and cover cards fall back to the initial', (tester) async {
    await pumpMusicPage(
      tester,
      Column(
        children: [
          SongRow(song: const SongItem(id: 'v1', title: 'Wildflower'), onTap: () {}),
          const CoverCard(title: 'Kite', thumbnail: null),
        ],
      ),
    );
    await tester.pump();
    expect(find.text('W'), findsOneWidget);
    expect(find.text('K'), findsOneWidget);
  });

  test('initialOf', () {
    expect(InitialPlaceholder.initialOf(' ana'), 'A');
    expect(InitialPlaceholder.initialOf(''), '?');
  });
}
