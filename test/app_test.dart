import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/app/app.dart';
import 'package:octo/app/shell/nav_pill.dart';
import 'package:octo/core/design/artwork_color.dart';
import 'package:octo/features/music/widgets/accent.dart';
import 'package:octo/features/music/widgets/art.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/music_providers.dart';
import 'package:octo/playback/playback_providers.dart';
import 'package:octo/watch/watch_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'features/music/music_test_support.dart';
import 'features/watch/fake_watch_repository.dart' show FakeWatchRepository;

/// The whole app, with the music, player and watch layers faked.
Future<FakeMusicRepository> _pumpApp(WidgetTester tester, {bool onboarded = true}) async {
  SharedPreferences.setMockInitialValues({});
  LibraryStore.inMemory = true;
  Art.debugDisableNetwork = true;
  usePhoneSurface(tester);
  final repo = FakeMusicRepository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        musicRepositoryProvider.overrideWithValue(repo),
        playerActionsProvider.overrideWithValue(FakePlayerActions()),
        nowPlayingStreamProvider.overrideWith((ref) => Stream.value(NowPlaying.idle)),
        positionProvider.overrideWith((ref) => Stream.value(Duration.zero)),
        playbackErrorsProvider.overrideWith((ref) => const Stream<String>.empty()),
        artworkColorsLoaderProvider.overrideWithValue((_) => SynchronousFuture(ArtworkColors.fallback)),
        watchRepositoryProvider.overrideWithValue(FakeWatchRepository()),
      ],
      child: OctoApp(showIntro: false, onboarded: onboarded),
    ),
  );
  await pumpFor(tester, const Duration(milliseconds: 600));
  return repo;
}

void main() {
  testWidgets('the shell shows five tabs and the home feed loads', (tester) async {
    final repo = await _pumpApp(tester);

    for (final label in ['Home', 'Watch', 'Search', 'Library', 'Settings']) {
      expect(find.bySemanticsLabel(label), findsWidgets, reason: label);
    }
    expect(repo.calls, contains('home'));
  });

  testWidgets('tapping each tab switches to its page', (tester) async {
    await _pumpApp(tester);

    // regression: zero-size overlay children once shrank the shell's Stack, putting the nav
    // pill off screen at 0 px wide
    final pill = tester.getRect(find.byType(NavPill));
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(pill.width, closeTo(screen.width, 0.5));
    expect(pill.bottom, lessThanOrEqualTo(screen.height));
    expect(pill.top, greaterThan(screen.height / 2));

    for (final (i, label) in ['Library', 'Settings', 'Watch', 'Home'].indexed) {
      await tester.tap(find.bySemanticsLabel(label).last);
      await pumpFor(tester, const Duration(milliseconds: 700));
      expect(tester.takeException(), isNull, reason: label);
      expect(tester.widget<NavPill>(find.byType(NavPill)).selected, [3, 4, 1, 0][i], reason: label);
    }
  });

  // Regression: onboarding sits above the router's Navigator, so tapping its username field
  // threw "Null check operator used on a null value" in Overlay.of (no Overlay for the
  // selection handles).
  testWidgets('typing a username in onboarding inside the app does not throw', (tester) async {
    await _pumpApp(tester, onboarded: false);

    await tester.tapAt(tester.getCenter(find.byType(MaterialApp)));
    await pumpFor(tester, const Duration(milliseconds: 800));
    final field = find.byType(EditableText);
    expect(field, findsOneWidget);

    await tester.tap(field);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.enterText(field, 'Mithun');
    await tester.tap(field);
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('Mithun'), findsWidgets);
  });
}
