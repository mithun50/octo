import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/onboarding/onboarding_design.dart';
import 'package:octo/features/onboarding/onboarding_flow.dart';
import 'package:octo/music/models.dart';
import 'package:octo/watch/models.dart';

import '../responsive_test_support.dart';

const _artists = [
  ArtistItem(id: 'a1', title: 'Artist One'),
  ArtistItem(id: 'a2', title: 'A. R. Rahman'),
  ArtistItem(id: 'a3', title: 'Christina Aguilera and the Philharmonic Orchestra'),
  ArtistItem(id: 'a4', title: 'Daft Punk'),
  ArtistItem(id: 'a5', title: 'Shankar-Ehsaan-Loy'),
  ArtistItem(id: 'a6', title: 'The Weeknd'),
  ArtistItem(id: 'a7', title: 'Arijit Singh'),
  ArtistItem(id: 'a8', title: 'Taylor Swift'),
  ArtistItem(id: 'a9', title: 'Billie Eilish'),
];

final _manifest = [
  for (var i = 0; i < 8; i++)
    ManifestEntry(
      value: 'p$i',
      displayName: i == 2 ? 'Provider with a very long display name $i' : 'Provider $i',
      version: '1.$i',
      type: i.isEven ? 'global' : 'anime',
    ),
];

Finder _button(String text) => find.widgetWithText(OnbButton, text);

/// Scrolls [finder] to the middle of its page (the top edge is the sheet's handle, which takes
/// touches of its own).
Future<void> reveal(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pump();
}

/// Every onboarding step at every size of the matrix. Each step's main button must be on
/// screen and work, so the walk itself checks nothing is clipped out of reach.
void main() {
  Future<void> start(
    WidgetTester tester, {
    required bool laggy,
    bool withLookups = false,
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: OnboardingFlow(
        onComplete: (_) {},
        blurVerdictOverride: laggy,
        suggestedArtists: withLookups ? () async => _artists : null,
        searchArtists: withLookups ? (q) async => _artists.take(2).toList() : null,
        loadProviders: withLookups ? (source) async => _manifest : null,
      ),
    ));
    await pumpSteps(tester, const Duration(milliseconds: 600));
  }

  /// Taps [finder] after checking it is fully on screen.
  Future<void> press(WidgetTester tester, ScreenSize size, Finder finder, {Duration wait = const Duration(seconds: 1)}) async {
    expect(finder, findsOneWidget);
    final box = tester.getRect(finder);
    expect(onScreen(box, size), isTrue, reason: '$finder at $box');
    await tester.tap(finder);
    await pumpSteps(tester, wait);
  }

  Future<void> toHello(WidgetTester tester, ScreenSize size, LayoutProbe probe) async {
    probe.check('welcome');
    await press(tester, size, find.text('Tap anywhere to continue'));
    expect(find.text("Let's create your profile!"), findsOneWidget);
    probe.check('profile');
    await tester.enterText(find.byType(TextField), 'Mithun Gowda the Magnificent');
    await tester.pump();
    probe.check('profile, named');
    await press(tester, size, _button('Next'));
    expect(find.text('Hello!'), findsOneWidget);
    await pumpSteps(tester, const Duration(milliseconds: 1500));
    probe.check('hello');
    await pumpSteps(tester, const Duration(milliseconds: 2000));
  }

  testAtSizes('onboarding: welcome, profile, hello, blur warning, sources, last one, done', (tester, size, probe) async {
    await start(tester, laggy: true);
    await toHello(tester, size, probe);
    expect(find.text('Warning'), findsOneWidget);
    probe.check('blur warning');
    await press(tester, size, _button('no, continue'));
    expect(find.text('Movies and shows'), findsOneWidget);
    probe.check('sources');
    await tester.enterText(find.byType(TextField), 'alice');
    await tester.pump();
    await press(tester, size, _button('Add source'));
    expect(find.text('Last one'), findsOneWidget);
    probe.check('last one');
    await press(tester, size, _button('next'));
    expect(find.text("You're good to go"), findsOneWidget);
    probe.check('done');
    await pumpSteps(tester, const Duration(milliseconds: 3500));
  });

  testAtSizes('onboarding: artists, providers and another source', (tester, size, probe) async {
    await start(tester, laggy: false, withLookups: true);
    await toHello(tester, size, probe);
    expect(find.text('Who do you listen to?'), findsOneWidget);
    probe.check('artists');
    for (final name in ['Artist One', 'Christina Aguilera and the Philharmonic Orchestra']) {
      await reveal(tester, find.text(name));
      await tester.pump();
      await tester.tap(find.text(name));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await pumpSteps(tester, const Duration(milliseconds: 500));
    probe.check('artists, two picked');
    await press(tester, size, _button('Continue with 2'));
    expect(find.text('Download providers'), findsOneWidget);
    probe.check('providers');
    await scrollThrough(tester, probe, 'providers');
    await reveal(tester, find.text('Use another source'));
    await tester.pump();
    await press(tester, size, find.text('Use another source'));
    expect(find.text('Another source'), findsOneWidget);
    probe.check('another source');
    await press(tester, size, _button('hell nah, go back'));
    expect(find.text('Download providers'), findsOneWidget);
    await press(tester, size, find.byWidgetPredicate((w) => w is OnbButton && w.text.startsWith('Download ')));
    expect(find.text('Last one'), findsOneWidget);
    await press(tester, size, _button('next'));
    expect(find.textContaining('in the background'), findsOneWidget);
    probe.check('done with downloads');
    await pumpSteps(tester, const Duration(milliseconds: 3500));
  });
}
