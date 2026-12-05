import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/app/shell/app_tabs.dart';
import 'package:octo/app/shell/mode_island.dart';
import 'package:octo/core/brand/octo_intro.dart';
import 'package:octo/core/brand/octo_mark.dart';
import 'package:octo/core/design/page_route.dart';
import 'package:octo/core/settings/app_settings.dart';
import 'package:octo/features/home/home_page.dart';
import 'package:octo/features/home/profile_avatar.dart';
import 'package:octo/features/library/library_page.dart';
import 'package:octo/features/player/player_sheet.dart';
import 'package:octo/features/search/search_page.dart';
import 'package:octo/features/settings/settings_page.dart';
import 'package:octo/features/watch/movies_home.dart';
import 'package:octo/features/watch/watch_page.dart';
import 'package:octo/music/models.dart' show ArtistRef, SongItem;
import 'package:octo/playback/playback_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/watch/fake_watch_repository.dart' show FakeWatchRepository, fakeProvider;
import 'shell_test_support.dart';

/// The painted extent of a Text: its paragraph can be wider than the glyphs (inside an Expanded).
Rect _glyphs(WidgetTester tester, Finder text) {
  final box = tester.getRect(text);
  final paragraph = tester.renderObject<RenderParagraph>(text);
  final width = math.min(paragraph.getMaxIntrinsicWidth(double.infinity), box.width);
  return Rect.fromLTWH(box.left, box.top, width, box.height);
}

Finder _inPage(Type page, Finder matching) => find.descendant(of: find.byType(page), matching: matching);

Finder _row(AppMode mode) => find.byKey(ModeIsland.rowKey(mode));

void main() {
  testWidgets('the capsule is small, centered under the status bar, with a 48 dp target', (tester) async {
    final app = await pumpShell(tester);
    for (final mode in AppMode.values) {
      await AppSettings.setMode(mode);
      await pumpFor(tester, const Duration(milliseconds: 700));
      final hit = app.islandHitBox;
      final glass = app.islandGlass;
      expect(hit.height, greaterThanOrEqualTo(48), reason: mode.name);
      expect(glass.height, closeTo(ModeIsland.capsuleHeight, 0.5), reason: mode.name);
      expect(glass.width, lessThanOrEqualTo(ModeIsland.maxCollapsedWidth), reason: mode.name);
      expect(hit.center.dx, closeTo(compactPhone.width / 2, 0.5), reason: mode.name);
      expect(hit.top, greaterThanOrEqualTo(24), reason: 'below the status bar');
      expect(find.bySemanticsLabel('Mode: ${mode.label}'), findsOneWidget);
      expect(_row(AppMode.music), findsNothing, reason: 'closed');
    }
  });

  testWidgets('it opens into the three modes; picking one switches, saves and closes', (tester) async {
    final app = await pumpShell(tester);
    final collapsed = app.islandGlass;
    await app.openIsland();

    for (final m in AppMode.values) {
      expect(_row(m), findsOneWidget, reason: m.name);
      expect(find.descendant(of: _row(m), matching: find.text(m.label)), findsOneWidget);
      expect(find.descendant(of: _row(m), matching: find.text(m.subtitle)), findsOneWidget);
      expect(
        find.descendant(of: _row(m), matching: find.byIcon(Icons.check_rounded)),
        m == AppMode.everything ? findsOneWidget : findsNothing,
        reason: 'the check marks the current mode',
      );
    }
    final open = app.islandGlass;
    expect(open.width, closeTo(math.min(compactPhone.width - 24, ModeIsland.maxPanelWidth), 1));
    expect(open.height, greaterThan(collapsed.height * 4));
    expect(open.top, closeTo(collapsed.top, 0.5), reason: 'it grows down from the capsule');
    expect(open.center.dx, closeTo(collapsed.center.dx, 0.5));
    expect(app.islandState.isOpen, isTrue);

    await tester.tap(_row(AppMode.movies));
    await pumpFor(tester, const Duration(milliseconds: 800));
    expect(AppSettings.mode.value, AppMode.movies);
    expect((await SharedPreferences.getInstance()).getString(AppSettings.modeKey), 'movies');
    expect(app.islandState.isOpen, isFalse);
    expect(_row(AppMode.music), findsNothing, reason: 'the panel morphed closed');
    expect(app.islandGlass.height, closeTo(ModeIsland.capsuleHeight, 0.5));
    expect(find.bySemanticsLabel('Mode: Movies'), findsOneWidget);
    expect(app.branch, OctoBranch.watch, reason: 'Home is hidden in Movies mode');
    expect(app.tabLabels, ['Watch', 'Search', 'Library', 'Settings']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap outside or system back closes it, and leaves the mode and tab alone', (tester) async {
    final app = await pumpShell(tester, mode: AppMode.music);
    await app.tapSlot(2);
    expect(app.branch, OctoBranch.library);

    await app.openIsland();
    expect(find.byKey(ModeIsland.barrierKey), findsOneWidget);
    await tester.tapAt(const Offset(180, 600));
    await pumpFor(tester, const Duration(milliseconds: 700));
    expect(app.islandState.isOpen, isFalse);
    expect(find.byKey(ModeIsland.barrierKey), findsNothing);
    expect(AppSettings.mode.value, AppMode.music);
    expect(app.branch, OctoBranch.library, reason: 'the tap went to the barrier, not the page');

    await app.openIsland();
    final handled = await tester.binding.handlePopRoute();
    await pumpFor(tester, const Duration(milliseconds: 700));
    expect(handled, isTrue);
    expect(app.islandState.isOpen, isFalse);
    expect(app.branch, OctoBranch.library);
    expect(find.byType(LibraryPage), findsOneWidget);

    // tapping the selected mode just closes
    await app.openIsland();
    await tester.tap(_row(AppMode.music));
    await pumpFor(tester, const Duration(milliseconds: 700));
    expect(app.islandState.isOpen, isFalse);
    expect(AppSettings.mode.value, AppMode.music);
  });

  testWidgets('with animations off it opens and closes without animating', (tester) async {
    final app = await pumpShell(tester, animations: false);
    final collapsed = app.islandGlass;

    await tester.tap(find.byKey(ModeIsland.capsuleKey));
    await tester.pump();
    expect(_row(AppMode.music), findsOneWidget);
    final open = app.islandGlass;
    expect(open.width, closeTo(math.min(compactPhone.width - 24, ModeIsland.maxPanelWidth), 0.5));
    expect(open.height, closeTo(AppMode.values.length * ModeIsland.rowHeight + ModeIsland.panelPadding * 2, 0.5));
    final panelOpacity = tester
        .widgetList<Opacity>(find.ancestor(of: _row(AppMode.music), matching: find.byType(Opacity)))
        .map((o) => o.opacity);
    expect(panelOpacity, everyElement(1.0), reason: 'fully shown on the first frame');

    await tester.tap(_row(AppMode.music));
    await tester.pump();
    expect(_row(AppMode.music), findsNothing);
    expect(app.islandGlass.height, collapsed.height, reason: 'back to the capsule on the first frame');
    expect(app.islandGlass.width, lessThanOrEqualTo(ModeIsland.maxCollapsedWidth));
    expect(AppSettings.mode.value, AppMode.music);
  });

  testWidgets('it hides on a detail page and comes back after the pop', (tester) async {
    final app = await pumpShell(tester);
    expect(app.island.visible, isTrue);
    expect(app.islandOpacity, 1);

    pushPage<void>(app.rootContext(HomePage), const Scaffold(body: Center(child: Text('album page'))));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text('album page'), findsOneWidget);
    expect(app.stacks.canPop(OctoBranch.home).value, isTrue);
    expect(app.island.visible, isFalse);
    expect(app.islandOpacity, 0);
    // hidden means untouchable: a tap where it was reaches the page instead
    await tester.tap(find.byKey(ModeIsland.capsuleKey), warnIfMissed: false);
    await tester.pump();
    expect(app.islandState.isOpen, isFalse);

    // another tab's root shows it; back on Home the album page still hides it
    await app.tapSlot(3);
    expect(app.branch, OctoBranch.library);
    expect(app.island.visible, isTrue);
    await app.tapSlot(0);
    expect(app.island.visible, isFalse);

    // system back pops the album page and the island returns
    await tester.binding.handlePopRoute();
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text('album page'), findsNothing);
    expect(app.stacks.canPop(OctoBranch.home).value, isFalse);
    expect(app.island.visible, isTrue);
    expect(app.islandOpacity, 1);

    // two pages deep, popped one at a time
    final ctx = app.rootContext(HomePage);
    pushPage<void>(ctx, const Scaffold(body: Text('one')));
    await pumpFor(tester, const Duration(milliseconds: 500));
    pushPage<void>(tester.element(find.text('one')), const Scaffold(body: Text('two')));
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(app.island.visible, isFalse);
    Navigator.of(tester.element(find.text('two'))).pop();
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(app.island.visible, isFalse, reason: 'page one is still over the root');
    Navigator.of(tester.element(find.text('one'))).pop();
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(app.island.visible, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an open panel closes when a detail page covers the root', (tester) async {
    final app = await pumpShell(tester);
    await app.openIsland();
    // a deep link or a notification can push while the menu is open
    pushPage<void>(app.rootContext(HomePage), const Scaffold(body: Text('pushed')));
    await pumpFor(tester, const Duration(milliseconds: 700));
    expect(app.island.visible, isFalse);
    expect(app.islandState.isOpen, isFalse);
    expect(find.byKey(ModeIsland.barrierKey), findsNothing);
  });

  testWidgets('it hides while the player sheet is open', (tester) async {
    const song = SongItem(id: 'a', title: 'First Song', artists: [ArtistRef('A')], durationSec: 200);
    final app = await pumpShell(tester, nowPlaying: const NowPlaying(queue: [song], index: 0, playing: true));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('First Song'), findsWidgets, reason: 'the mini pill is up');
    expect(app.island.visible, isTrue, reason: 'the mini pill alone does not hide it');

    playerSheet.open();
    await pumpFor(tester, const Duration(milliseconds: 1500));
    expect(playerSheetProgress.value, greaterThan(0.9));
    expect(app.island.visible, isFalse);
    expect(app.islandOpacity, 0);

    playerSheet.close();
    await pumpFor(tester, const Duration(milliseconds: 1500));
    expect(playerSheetProgress.value, 0);
    expect(app.island.visible, isTrue);
  });

  group('on a 360 dp phone it stays clear of the root pages\' headers', () {
    testWidgets('Home: the logo and the avatar', (tester) async {
      final app = await pumpShell(tester);
      final island = app.islandHitBox;
      final logo = tester.getRect(find.byKey(OctoIntro.targetKey));
      // the avatar's label also reads its initial ("Profile\nO")
      final avatar = tester.getRect(find.bySemanticsLabel(RegExp(r'^Profile')));
      expect(avatar.width, closeTo(40, 0.5));
      expect(island.overlaps(logo), isFalse, reason: 'logo $logo, island $island');
      expect(island.overlaps(avatar), isFalse, reason: 'avatar $avatar, island $island');
      // between them, on the same row
      expect(island.left, greaterThan(logo.right));
      expect(island.right, lessThan(avatar.left));
      expect(avatar.center.dy, closeTo(app.islandGlass.center.dy, 1));
    });

    testWidgets('Watch with no providers: the title and the Providers button', (tester) async {
      final app = await pumpShell(tester, mode: AppMode.movies);
      expect(app.branch, OctoBranch.watch);
      final island = app.islandHitBox;
      final title = _glyphs(tester, _inPage(WatchPage, find.text('Watch')));
      final button = tester.getRect(_inPage(WatchPage, find.bySemanticsLabel('Providers')));
      expect(island.overlaps(title), isFalse, reason: 'title $title, island $island');
      expect(island.overlaps(button), isFalse, reason: 'button $button, island $island');
    });

    testWidgets('Watch with a provider: the movies home logo and the avatar', (tester) async {
      final watch = FakeWatchRepository()..installedList.add(fakeProvider('vega'));
      final app = await pumpShell(tester, mode: AppMode.movies, watch: watch);
      expect(find.byType(MoviesHome), findsOneWidget, reason: 'the movies home, not the empty state');
      final island = app.islandHitBox;
      // the movies home has the music home's header: the logo, the island and the avatar
      final logo = tester.getRect(_inPage(MoviesHome, find.byKey(MoviesHome.logoKey)));
      final avatar = tester.getRect(_inPage(MoviesHome, find.byType(ProfileAvatar)));
      expect(avatar.width, closeTo(40, 0.5));
      expect(island.overlaps(logo), isFalse, reason: 'logo $logo, island $island');
      expect(island.overlaps(avatar), isFalse, reason: 'avatar $avatar, island $island');
      expect(island.left, greaterThan(logo.right));
      expect(island.right, lessThan(avatar.left));
      expect(avatar.center.dy, closeTo(app.islandGlass.center.dy, 1));
    });

    testWidgets('Search, Library and Settings: their titles', (tester) async {
      final app = await pumpShell(tester);

      await app.tapSlot(2);
      var island = app.islandHitBox;
      final search = _glyphs(tester, _inPage(SearchPage, find.text('Search')));
      expect(island.overlaps(search), isFalse, reason: 'title $search, island $island');
      expect(island.bottom, lessThanOrEqualTo(search.top));
      final segmented = tester.getRect(_inPage(SearchPage, find.text('Music')));
      expect(island.overlaps(segmented), isFalse);

      await app.tapSlot(3);
      island = app.islandHitBox;
      final library = _glyphs(tester, _inPage(LibraryPage, find.text('Library')));
      expect(island.overlaps(library), isFalse, reason: 'title $library, island $island');

      await app.tapSlot(4);
      island = app.islandHitBox;
      final mark = tester.getRect(_inPage(SettingsPage, find.byType(OctoMark)).first);
      final hello = _glyphs(tester, _inPage(SettingsPage, find.textContaining('Hello again')));
      expect(island.overlaps(mark), isFalse, reason: 'mark $mark, island $island');
      expect(island.overlaps(hello), isFalse, reason: 'greeting $hello, island $island');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the open panel fits the screen', (tester) async {
      final app = await pumpShell(tester);
      await app.openIsland();
      final panel = app.islandGlass;
      expect(panel.left, greaterThanOrEqualTo(0));
      expect(panel.right, lessThanOrEqualTo(compactPhone.width));
      expect(tester.takeException(), isNull, reason: 'no overflow in the rows');
    });
  });
}
