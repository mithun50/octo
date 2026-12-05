import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:octo/app/app.dart';
import 'package:octo/app/shell/branch_stacks.dart';
import 'package:octo/app/shell/mode_island.dart';
import 'package:octo/app/shell/nav_pill.dart';
import 'package:octo/app/shell/octo_shell.dart';
import 'package:octo/core/design/artwork_color.dart';
import 'package:octo/core/design/chrome_glass.dart';
import 'package:octo/core/design/motion.dart';
import 'package:octo/core/design/tokens.dart';
import 'package:octo/core/settings/app_settings.dart';
import 'package:octo/features/music/widgets/accent.dart';
import 'package:octo/features/music/widgets/art.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/music_providers.dart';
import 'package:octo/playback/playback_providers.dart';
import 'package:octo/watch/watch_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/music/music_test_support.dart';
import '../features/watch/fake_watch_repository.dart' show FakeWatchRepository;

export '../features/music/music_test_support.dart' show pumpFor;

/// A 360 dp wide phone with a 24 dp status bar and a 16 dp gesture bar.
const compactPhone = Size(360, 780);

/// Sets the test view to [size] logical px at [dpr], with [padding] for the system bars.
void useSurface(
  WidgetTester tester,
  Size size, {
  double dpr = 3,
  EdgeInsets padding = const EdgeInsets.only(top: 24, bottom: 16),
}) {
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
  tester.view.padding = FakeViewPadding(
    left: padding.left * dpr,
    top: padding.top * dpr,
    right: padding.right * dpr,
    bottom: padding.bottom * dpr,
  );
  addTearDown(tester.view.reset);
}

/// The whole app with the music, player and watch layers faked, as test/app_test.dart pumps it,
/// started in [mode]. With [prefs] the settings are loaded from them instead (the saved mode).
Future<ShellHarness> pumpShell(
  WidgetTester tester, {
  Size size = compactPhone,
  AppMode mode = AppMode.everything,
  Map<String, Object>? prefs,
  FakeWatchRepository? watch,
  bool animations = true,
  NowPlaying nowPlaying = NowPlaying.idle,
}) async {
  SharedPreferences.setMockInitialValues(prefs ?? {});
  AppSettings.debugReset();
  AppSettings.userAnimations = animations;
  addTearDown(() {
    AppSettings.debugReset();
    AppSettings.userAnimations = true;
    OctoMotion.enabled.value = true;
  });
  if (prefs != null) {
    await AppSettings.load();
  } else if (mode != AppMode.everything) {
    await AppSettings.setMode(mode);
  }
  LibraryStore.inMemory = true;
  Art.debugDisableNetwork = true;
  useSurface(tester, size);
  final music = FakeMusicRepository();
  final watchRepo = watch ?? FakeWatchRepository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        musicRepositoryProvider.overrideWithValue(music),
        playerActionsProvider.overrideWithValue(FakePlayerActions()),
        nowPlayingStreamProvider.overrideWith((ref) => Stream.value(nowPlaying)),
        positionProvider.overrideWith((ref) => Stream.value(Duration.zero)),
        playbackErrorsProvider.overrideWith((ref) => const Stream<String>.empty()),
        artworkColorsLoaderProvider.overrideWithValue((_) => SynchronousFuture(ArtworkColors.fallback)),
        watchRepositoryProvider.overrideWithValue(watchRepo),
      ],
      child: const OctoApp(showIntro: false),
    ),
  );
  await pumpFor(tester, const Duration(milliseconds: 600));
  return ShellHarness(tester, music, watchRepo);
}

/// Reads and drives the shell of a pumped app.
class ShellHarness {
  ShellHarness(this.tester, this.music, this.watch);

  final WidgetTester tester;
  final FakeMusicRepository music;
  final FakeWatchRepository watch;

  OctoShell get _shell => tester.widget<OctoShell>(find.byType(OctoShell));
  StatefulNavigationShell get shell => _shell.shell;
  BranchStacks get stacks => _shell.stacks;

  /// The open go_router branch.
  int get branch => shell.currentIndex;

  NavPill get pill => tester.widget<NavPill>(find.byType(NavPill));
  List<String> get tabLabels => [for (final t in pill.tabs) t.label];

  ModeIsland get island => tester.widget<ModeIsland>(find.byType(ModeIsland));
  ModeIslandState get islandState => tester.state<ModeIslandState>(find.byType(ModeIsland));

  /// The nav pill's glass bar.
  Rect get pillGlass =>
      tester.getRect(find.descendant(of: find.byType(NavPill), matching: find.byType(ChromeGlass)).first);

  /// The island's touch target and its glass.
  Rect get islandHitBox => tester.getRect(find.byKey(ModeIsland.capsuleKey));
  Rect get islandGlass =>
      tester.getRect(find.descendant(of: find.byKey(ModeIsland.capsuleKey), matching: find.byType(ChromeGlass)).first);

  /// The island's opacity while it shows or hides.
  double get islandOpacity => tester
      .widget<AnimatedOpacity>(find.descendant(of: find.byType(ModeIsland), matching: find.byType(AnimatedOpacity)).first)
      .opacity;

  Offset slotCenter(int slot) {
    final r = pillGlass;
    const pad = OctoSizes.navRowPadding;
    final w = (r.width - pad * 2) / pill.tabs.length;
    return Offset(r.left + pad + w * (slot + 0.5), r.center.dy);
  }

  /// Taps nav pill slot [slot] and lets the tab switch settle.
  Future<void> tapSlot(int slot, {Duration settle = const Duration(milliseconds: 700)}) async {
    await tester.tapAt(slotCenter(slot));
    await pumpFor(tester, settle);
  }

  Future<void> openIsland() async {
    await tester.tap(find.byKey(ModeIsland.capsuleKey));
    await pumpFor(tester, const Duration(milliseconds: 700));
  }

  /// The context of the root page of [type], to push pages on its tab's Navigator.
  BuildContext rootContext(Type type) => tester.element(find.byType(type));
}
