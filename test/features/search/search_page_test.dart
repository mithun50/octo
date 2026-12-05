import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/app/shell/octo_shell.dart';
import 'package:octo/core/design/widgets.dart';
import 'package:octo/features/music/artist_page.dart';
import 'package:octo/features/search/search_page.dart';
import 'package:octo/library/library_store.dart';

import '../music/music_test_support.dart';

void main() {
  testWidgets('typing shows debounced suggestions; submitting shows the summary and records history', (tester) async {
    final repo = FakeMusicRepository();
    final container = await pumpMusicPage(tester, const SearchPage(), repo: repo);
    await tester.pump();
    expect(find.text('Moods and genres'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'daf');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'daft');
    await tester.pump(const Duration(milliseconds: 100));
    expect(repo.calls, isEmpty, reason: 'still inside the 250 ms debounce');
    await tester.pump(const Duration(milliseconds: 300));
    expect(repo.calls, ['suggestions:daft'], reason: 'one request for the settled text');
    await tester.pump();
    expect(find.text('daft punk instant crush'), findsOneWidget);

    await tester.tap(find.text('daft punk instant crush'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(repo.calls.last, 'summary:daft punk instant crush');
    expect(container.read(libraryProvider).searches, ['daft punk instant crush']);

    // the top result card (an artist) and the grouped shelves
    expect(find.text('Daft Punk'), findsWidgets);
    expect(find.text('Songs'), findsWidgets);
    expect(find.descendant(of: find.byType(OctoChips), matching: find.text('Songs')), findsOneWidget, reason: 'filter chips');
  });

  testWidgets('a filter lists its results and loads more by continuation at the end', (tester) async {
    final repo = FakeMusicRepository()..songsContinuationToken = null;
    final player = FakePlayerActions();
    await pumpMusicPage(tester, const SearchPage(), repo: repo, player: player);
    await tester.enterText(find.byType(TextField), 'daft punk');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpFor(tester, const Duration(milliseconds: 300));

    await tester.tap(find.text('Songs').first);
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(repo.calls, contains('search:songs'));
    expect(find.text('Instant Crush (feat. Julian Casablancas)'), findsOneWidget);

    final scrollable = find.byType(Scrollable).first;
    for (var i = 0; i < 30 && !repo.calls.contains('search:songs:continuation'); i++) {
      await tester.drag(scrollable, const Offset(0, -600));
      await tester.pump();
      await tester.pump();
    }
    expect(repo.calls.where((c) => c == 'search:songs:continuation'), hasLength(1));

    // a song result plays as a radio seed
    await tester.drag(scrollable, const Offset(0, 20000));
    await tester.pump();
    await tester.tap(find.text('Instant Crush (feat. Julian Casablancas)'));
    await tester.pump();
    expect(player.radio?.title, 'Instant Crush (feat. Julian Casablancas)');
  });

  testWidgets('history chips search again and can be removed; an artist result opens the artist', (tester) async {
    final repo = FakeMusicRepository();
    final container = await pumpMusicPage(
      tester,
      const SearchPage(),
      repo: repo,
      library: (store) => store
        ..addSearch('older')
        ..addSearch('daft punk'),
    );
    await tester.pump();
    expect(find.text('Recent searches'), findsOneWidget);
    expect(find.text('daft punk'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Remove older'));
    await tester.pump();
    expect(container.read(libraryProvider).searches, ['daft punk']);

    await tester.tap(find.text('daft punk'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(repo.calls, ['summary:daft punk']);

    final chips = find.descendant(of: find.byType(OctoChips), matching: find.byType(Scrollable));
    final artistsChip = find.descendant(of: find.byType(OctoChips), matching: find.text('Artists'));
    await tester.scrollUntilVisible(artistsChip, 120, scrollable: chips);
    await pumpFor(tester, const Duration(milliseconds: 500));
    await tester.tap(artistsChip);
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(repo.calls.last, 'search:artists');
    await tester.tap(find.text('Daft Punk').first);
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.byType(ArtistPage), findsOneWidget);
  });

  testWidgets('the Watch half shows a placeholder, or the builder with the submitted query', (tester) async {
    await pumpMusicPage(tester, const SearchPage());
    await tester.tap(find.text('Watch'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('once a provider is installed'), findsOneWidget);
  });

  testWidgets('the Watch builder gets the query; a double tap on Search focuses the field', (tester) async {
    final queries = <String>[];
    final repo = FakeMusicRepository();
    await pumpMusicPage(
      tester,
      SearchPage(
        watchResultsBuilder: (context, query) {
          queries.add(query);
          return Text('watch results for "$query"');
        },
      ),
      repo: repo,
    );
    await tester.tap(find.text('Watch'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('watch results for ""'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'dune');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('watch results for "dune"'), findsOneWidget);
    expect(repo.calls, isEmpty, reason: 'the music half is not asked');

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    searchFocusRequest.value++;
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode?.hasFocus, isTrue);
  });
}
