import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/widgets.dart';
import 'package:octo/core/settings/app_settings.dart';
import 'package:octo/features/search/search_page.dart';
import 'package:octo/features/watch/watch_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/shell_test_support.dart' show pumpShell, ShellHarness;
import '../music/music_test_support.dart';

const _musicHint = 'Songs, albums, artists';
const _watchHint = 'Movies and shows from your providers';

Widget _search() => SearchPage(watchResultsBuilder: (context, query) => Text('watch results for "$query"'));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppSettings.debugReset();
  });
  tearDown(AppSettings.debugReset);

  testWidgets('Everything offers the switch; Music and Movies show only their half', (tester) async {
    await pumpMusicPage(tester, _search());
    await tester.pump();
    expect(find.byType(OctoSegmented), findsOneWidget);
    expect(find.text(_musicHint), findsOneWidget);

    await AppSettings.setMode(AppMode.movies);
    await tester.pump();
    expect(find.byType(OctoSegmented), findsNothing);
    expect(find.text(_watchHint), findsOneWidget);
    expect(find.text('watch results for ""'), findsOneWidget);
    expect(find.text('Moods and genres'), findsNothing);

    await AppSettings.setMode(AppMode.music);
    await tester.pump();
    expect(find.byType(OctoSegmented), findsNothing);
    expect(find.text(_musicHint), findsOneWidget);
    expect(find.text('Moods and genres'), findsOneWidget);
    expect(find.textContaining('watch results'), findsNothing);

    // back in Everything the switch returns on the half the last mode showed
    await AppSettings.setMode(AppMode.movies);
    await tester.pump();
    await AppSettings.setMode(AppMode.everything);
    await tester.pump();
    expect(find.byType(OctoSegmented), findsOneWidget);
    expect(tester.widget<OctoSegmented>(find.byType(OctoSegmented)).selected, 1);
    expect(find.text('watch results for ""'), findsOneWidget);
  });

  testWidgets('a page opened in Music mode starts on the music half, in Movies mode on Watch', (tester) async {
    await AppSettings.setMode(AppMode.movies);
    await pumpMusicPage(tester, _search());
    await tester.pump();
    expect(find.byType(OctoSegmented), findsNothing);
    expect(find.text(_watchHint), findsOneWidget);

    // the submitted query still reaches the Watch results
    await tester.enterText(find.byType(TextField), 'dune');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('watch results for "dune"'), findsOneWidget);
  });

  testWidgets('in the app, Movies mode searches providers and Music mode searches music', (tester) async {
    final ShellHarness app = await pumpShell(tester, mode: AppMode.movies);
    await app.tapSlot(1);
    expect(find.byType(SearchPage), findsOneWidget);
    expect(find.byType(OctoSegmented), findsNothing);
    expect(find.byType(WatchSearchResults), findsOneWidget);

    await AppSettings.setMode(AppMode.music);
    await pumpFor(tester, const Duration(milliseconds: 700));
    expect(find.byType(SearchPage), findsOneWidget, reason: 'Search stays open across the switch');
    expect(find.byType(OctoSegmented), findsNothing);
    expect(find.byType(WatchSearchResults), findsNothing);
    expect(find.text(_musicHint), findsOneWidget);

    await AppSettings.setMode(AppMode.everything);
    await pumpFor(tester, const Duration(milliseconds: 700));
    expect(find.byType(OctoSegmented), findsOneWidget);
  });
}
