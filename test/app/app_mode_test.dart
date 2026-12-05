import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/app/shell/app_tabs.dart';
import 'package:octo/app/shell/octo_shell.dart';
import 'package:octo/core/design/page_route.dart';
import 'package:octo/core/settings/app_settings.dart';
import 'package:octo/features/home/home_page.dart';
import 'package:octo/features/library/library_page.dart';
import 'package:octo/features/search/search_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'shell_test_support.dart';

void main() {
  group('the saved mode', () {
    setUp(AppSettings.debugReset);
    tearDown(AppSettings.debugReset);

    test('defaults to Everything, so the app looks as it did before modes', () async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings.load();
      expect(AppSettings.mode.value, AppMode.everything);
    });

    test('loads what was saved, and anything unknown as Everything', () async {
      SharedPreferences.setMockInitialValues({AppSettings.modeKey: 'music'});
      await AppSettings.load();
      expect(AppSettings.mode.value, AppMode.music);

      AppSettings.debugReset();
      SharedPreferences.setMockInitialValues({AppSettings.modeKey: 'podcasts'});
      await AppSettings.load();
      expect(AppSettings.mode.value, AppMode.everything);
    });

    test('setMode switches at once and saves under appMode', () async {
      SharedPreferences.setMockInitialValues({});
      final seen = <AppMode>[];
      AppSettings.mode.addListener(() => seen.add(AppSettings.mode.value));
      final saving = AppSettings.setMode(AppMode.movies);
      expect(AppSettings.mode.value, AppMode.movies, reason: 'before the write finishes');
      await saving;
      expect(seen, [AppMode.movies]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('appMode'), 'movies');

      // and it comes back on the next launch
      AppSettings.debugReset();
      await AppSettings.load();
      expect(AppSettings.mode.value, AppMode.movies);
    });
  });

  test('each mode shows its tabs in order, mapped to the fixed branches', () {
    expect(branchesFor(AppMode.music), [0, 2, 3, 4]);
    expect(branchesFor(AppMode.movies), [1, 2, 3, 4]);
    expect(branchesFor(AppMode.everything), [0, 1, 2, 3, 4]);
    expect(OctoBranch.paths[OctoBranch.search], '/search');
  });

  testWidgets('a saved Movies mode starts on Watch', (tester) async {
    final app = await pumpShell(tester, prefs: {AppSettings.modeKey: 'movies'});
    expect(AppSettings.mode.value, AppMode.movies);
    expect(app.branch, OctoBranch.watch);
    expect(app.tabLabels, ['Watch', 'Search', 'Library', 'Settings']);
    expect(app.pill.selected, 0);
  });

  for (final (mode, labels, branches) in [
    (AppMode.music, ['Home', 'Search', 'Library', 'Settings'], [0, 2, 3, 4]),
    (AppMode.movies, ['Watch', 'Search', 'Library', 'Settings'], [1, 2, 3, 4]),
    (AppMode.everything, ['Home', 'Watch', 'Search', 'Library', 'Settings'], [0, 1, 2, 3, 4]),
  ]) {
    testWidgets('${mode.name}: the pill shows $labels and each slot opens its branch', (tester) async {
      final app = await pumpShell(tester, mode: mode);
      expect(app.tabLabels, labels);
      expect(app.branch, branches.first, reason: 'starts on the first tab');
      expect(app.pill.searchSlot, branches.indexOf(OctoBranch.search));
      for (final slot in [for (var i = branches.length - 1; i >= 0; i--) i]) {
        await app.tapSlot(slot);
        expect(tester.takeException(), isNull);
        expect(app.branch, branches[slot], reason: 'slot $slot');
        expect(app.pill.selected, slot, reason: 'slot $slot lit');
      }
      for (final label in labels) {
        expect(find.bySemanticsLabel(label), findsWidgets, reason: label);
      }
      if (mode == AppMode.music) expect(find.bySemanticsLabel('Watch'), findsNothing);
    });
  }

  testWidgets('switching to a mode that hides the open tab opens its first tab', (tester) async {
    final app = await pumpShell(tester);
    await app.tapSlot(1);
    expect(app.branch, OctoBranch.watch);

    await AppSettings.setMode(AppMode.music);
    await pumpFor(tester, const Duration(milliseconds: 700));
    expect(app.branch, OctoBranch.home, reason: 'Watch is hidden in Music mode');
    expect(app.pill.selected, 0);
    expect(app.tabLabels, ['Home', 'Search', 'Library', 'Settings']);

    await AppSettings.setMode(AppMode.movies);
    await pumpFor(tester, const Duration(milliseconds: 700));
    expect(app.branch, OctoBranch.watch, reason: 'Home is hidden in Movies mode');

    // a tab both modes have stays open
    await app.tapSlot(2);
    expect(app.branch, OctoBranch.library);
    await AppSettings.setMode(AppMode.music);
    await pumpFor(tester, const Duration(milliseconds: 700));
    expect(app.branch, OctoBranch.library);
    expect(app.pill.selected, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a double tap on Search focuses the field in Music mode, where Search is slot 1', (tester) async {
    final app = await pumpShell(tester, mode: AppMode.music);
    // the pill times the double tap on the wall clock, so build the search page first: its first
    // build in a debug test can outlast the 300 ms double tap window
    await app.tapSlot(1);
    await app.tapSlot(0);
    expect(app.branch, OctoBranch.home);

    await tester.tapAt(app.slotCenter(1));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(app.slotCenter(1));
    await pumpFor(tester, const Duration(milliseconds: 600));

    expect(app.branch, OctoBranch.search);
    final field = tester.widget<EditableText>(
      find.descendant(of: find.byType(SearchPage), matching: find.byType(EditableText)),
    );
    expect(field.focusNode.hasFocus, isTrue);

    // slot 2 is Library in this mode: its double tap is two plain taps
    field.focusNode.unfocus();
    await tester.pump();
    final requests = searchFocusRequest.value;
    await tester.tapAt(app.slotCenter(2));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(app.slotCenter(2));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(app.branch, OctoBranch.library);
    expect(searchFocusRequest.value, requests);
  });

  // Regression: the pill timed taps on the wall clock, so a slow test run (here: 400 ms of real
  // time between the taps, 50 ms of test time) missed the double tap.
  testWidgets('a quick double tap on Search counts however long the machine takes', (tester) async {
    final app = await pumpShell(tester, mode: AppMode.music);
    await app.tapSlot(1);
    await app.tapSlot(0);
    final requests = searchFocusRequest.value;

    await tester.tapAt(app.slotCenter(1));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.tapAt(app.slotCenter(1));
    await pumpFor(tester, const Duration(milliseconds: 600));

    expect(app.branch, OctoBranch.search);
    expect(searchFocusRequest.value, requests + 1);
  });

  testWidgets('two Search taps further apart than the double tap window are two plain taps', (tester) async {
    final app = await pumpShell(tester, mode: AppMode.music);
    await app.tapSlot(1);
    await app.tapSlot(0);
    final requests = searchFocusRequest.value;

    await tester.tapAt(app.slotCenter(1));
    await pumpFor(tester, const Duration(milliseconds: 500));
    await tester.tapAt(app.slotCenter(1));
    await pumpFor(tester, const Duration(milliseconds: 600));

    expect(app.branch, OctoBranch.search);
    expect(searchFocusRequest.value, requests, reason: 'the pill must time taps on the test clock');
  });

  testWidgets('tapping the lit tab pops its detail pages, then scrolls its root to the top', (tester) async {
    final app = await pumpShell(tester, mode: AppMode.music);
    await app.tapSlot(2);
    expect(app.branch, OctoBranch.library);

    pushPage<void>(app.rootContext(LibraryPage), const Scaffold(body: Center(child: Text('detail page'))));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text('detail page'), findsOneWidget);

    await app.tapSlot(2);
    expect(find.text('detail page'), findsNothing);
    expect(app.branch, OctoBranch.library);

    final scroll = TabScrollRegistry.controllers[OctoBranch.library]!;
    if (scroll.position.maxScrollExtent > 0) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await app.tapSlot(2);
      expect(scroll.offset, 0);
    }

    // the home root is untouched by the Library tab's pops
    await app.tapSlot(0);
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('on a 1280 dp wide screen the nav pill stops at 560 dp, centered', (tester) async {
    final app = await pumpShell(tester, size: const Size(1280, 800));
    final glass = app.pillGlass;
    expect(glass.width, closeTo(560, 0.5));
    expect(glass.center.dx, closeTo(640, 0.5));

    // the slots still map onto the narrower bar
    await app.tapSlot(3);
    expect(app.branch, OctoBranch.library);

    // and the island stays centered
    expect(app.islandHitBox.center.dx, closeTo(640, 0.5));
  });

  testWidgets('on a phone the nav pill keeps its full width', (tester) async {
    final app = await pumpShell(tester);
    expect(app.pillGlass.width, closeTo(compactPhone.width - 48, 0.5));
  });
}
