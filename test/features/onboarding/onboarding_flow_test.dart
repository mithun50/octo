import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/onboarding/onboarding_design.dart';
import 'package:octo/features/onboarding/onboarding_flow.dart';
import 'package:octo/features/onboarding/onboarding_store.dart';
import 'package:octo/music/models.dart';
import 'package:octo/watch/models.dart';

const _profileTitle = "Let's create your profile!";
const _tapAnywhere = 'Tap anywhere to continue';
const _artistsTitle = 'Who do you listen to?';
const _providersTitle = 'Download providers';

/// Pumps real frames for [total]. The pages run tickers that never settle, so pumpAndSettle
/// would time out, and one long pump is a single frame, which a frame clock can't measure.
Future<void> _pumpFor(WidgetTester tester, Duration total) async {
  const step = Duration(milliseconds: 50);
  var elapsed = Duration.zero;
  while (elapsed < total) {
    await tester.pump(step);
    elapsed += step;
  }
}

void _useLargeSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

Finder _button(String text) => find.widgetWithText(OnbButton, text);

Future<void> _start(
  WidgetTester tester, {
  required bool laggy,
  required void Function(OnboardingResult) onComplete,
  Future<List<ManifestEntry>> Function(String source)? loadProviders,
  Future<List<ArtistItem>> Function(String query)? searchArtists,
  Future<List<ArtistItem>> Function()? suggestedArtists,
}) async {
  _useLargeSurface(tester);
  await tester.pumpWidget(MaterialApp(
    home: OnboardingFlow(
      onComplete: onComplete,
      blurVerdictOverride: laggy,
      loadProviders: loadProviders,
      searchArtists: searchArtists,
      suggestedArtists: suggestedArtists,
    ),
  ));
  // the sheet slides up over 450 ms
  await _pumpFor(tester, const Duration(milliseconds: 600));
  expect(find.text(_tapAnywhere), findsOneWidget);
}

/// From the welcome page to the Hello card, with [name] as the username.
Future<void> _toHello(WidgetTester tester, String name) async {
  await tester.tap(find.text(_tapAnywhere));
  await _pumpFor(tester, const Duration(seconds: 1));
  expect(find.text(_profileTitle), findsOneWidget);

  // Next stays off while the username is blank
  expect(tester.widget<OnbButton>(_button('Next')).enabled, isFalse);
  await tester.tap(_button('Next'));
  await _pumpFor(tester, const Duration(milliseconds: 500));
  expect(find.text(_profileTitle), findsOneWidget);
  expect(find.text('Hello!'), findsNothing);

  await tester.enterText(find.byType(TextField), '   ');
  await tester.pump();
  expect(tester.widget<OnbButton>(_button('Next')).enabled, isFalse);

  await tester.enterText(find.byType(TextField), name);
  await tester.pump();
  expect(tester.widget<OnbButton>(_button('Next')).enabled, isTrue);
  await tester.tap(_button('Next'));
  await _pumpFor(tester, const Duration(seconds: 1));
  expect(find.text('Hello!'), findsOneWidget);
}

void main() {
  testWidgets('walks welcome, profile, hello, sources, last one and done', (tester) async {
    final results = <OnboardingResult>[];
    await _start(tester, laggy: false, onComplete: results.add);
    await _toHello(tester, '  Mithun ');

    // Hello runs three seconds, then the probe's verdict (overridden to fine) skips the warning;
    // with no artist callbacks there is no Artists page, and with no loadProviders Sources only
    // hands the source on
    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(find.text('Warning'), findsNothing);
    expect(find.text(_artistsTitle), findsNothing);
    expect(find.text('Movies and shows'), findsOneWidget);
    expect(_button('Add source'), findsOneWidget);
    expect(_button('Find providers'), findsNothing);

    await tester.tap(_button('Skip'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Last one'), findsOneWidget);
    expect(results, isEmpty);

    await tester.tap(_button('next'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text("You're good to go"), findsOneWidget);
    expect(find.textContaining('in the background'), findsNothing);
    expect(results, isEmpty);

    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(results, hasLength(1));
    final result = results.single;
    expect(result.username, 'Mithun');
    expect(result.providerSource, isNull);
    expect(result.providers, isEmpty);
    expect(result.artists, isEmpty);
    expect(result.photoPath, isNull);
    expect(result.disableBlur, isFalse);
    expect(result.pureBlack, isFalse);
    expect(result.reduceMotion, isFalse);
    expect(result.cardNumber, matches(RegExp(r'^[1-9][0-9]{10}$')));

    // Done can't be left with back, and finishing again does nothing
    await tester.binding.handlePopRoute();
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text("You're good to go"), findsOneWidget);
    expect(results, hasLength(1));
  });

  testWidgets('a laggy probe shows the blur warning before sources', (tester) async {
    final results = <OnboardingResult>[];
    await _start(tester, laggy: true, onComplete: results.add);
    await _toHello(tester, 'Mithun');

    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(find.text('Warning'), findsOneWidget);
    expect(find.text('Disable Blur'), findsOneWidget);
    expect(find.text('Movies and shows'), findsNothing);

    // turning blur off changes the button's wording, as on Mochy
    expect(_button('no, continue'), findsOneWidget);
    await tester.tap(find.text('Disable Blur'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(_button('continue'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Movies and shows'), findsOneWidget);

    // a source is handed back, and the toggles on the last page come back too
    await tester.enterText(find.byType(TextField), ' alice ');
    await tester.pump();
    await tester.tap(_button('Add source'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Last one'), findsOneWidget);
    await tester.tap(find.text('Animations'));
    await tester.tap(find.text('Pure black'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(_button('next'));
    await _pumpFor(tester, const Duration(milliseconds: 4500));

    expect(results, hasLength(1));
    final result = results.single;
    expect(result.disableBlur, isTrue);
    expect(result.providerSource, 'alice');
    expect(result.providers, isEmpty);
    expect(result.reduceMotion, isTrue);
    expect(result.pureBlack, isTrue);
  });

  testWidgets('back pops the history but never returns to an auto step', (tester) async {
    await _start(tester, laggy: false, onComplete: (_) {});

    // a second tap while welcome is leaving is ignored
    await tester.tap(find.text(_tapAnywhere));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text(_tapAnywhere), warnIfMissed: false);
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text(_profileTitle), findsOneWidget);

    // system back from the profile goes to welcome, and welcome can be left again
    await tester.binding.handlePopRoute();
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text(_tapAnywhere), findsOneWidget);
    expect(find.text(_profileTitle), findsNothing);

    // back on the first page stays there
    await tester.binding.handlePopRoute();
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text(_tapAnywhere), findsOneWidget);

    await tester.tap(find.text(_tapAnywhere));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text(_profileTitle), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Mithun');
    await tester.pump();
    // two taps before the page can rebuild must not push Hello twice
    await tester.tap(_button('Next'));
    await tester.tap(_button('Next'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Hello!'), findsOneWidget);

    // Hello plays to the end whatever back says
    await tester.binding.handlePopRoute();
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text('Hello!'), findsOneWidget);
    expect(find.text(_profileTitle), findsNothing);

    await _pumpFor(tester, const Duration(seconds: 3));
    expect(find.text('Movies and shows'), findsOneWidget);

    // Hello was replaced by sources, so back from sources lands on the profile, name kept
    await tester.binding.handlePopRoute();
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text(_profileTitle), findsOneWidget);
    expect(find.text('Hello!'), findsNothing);
    expect(find.text('Mithun'), findsWidgets);
  });

  testWidgets('the artists step hands two picked artists to onComplete', (tester) async {
    final results = <OnboardingResult>[];
    await _start(tester, laggy: false, onComplete: results.add, suggestedArtists: () async => _artists);
    await _toHello(tester, 'Mithun');

    // Hello leads to the Artists page; with no search callback there is no search field
    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(find.text(_artistsTitle), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Artist Five'), findsOneWidget);
    expect(_button('Continue'), findsOneWidget);

    await tester.tap(find.text('Artist One'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Artist Three'));
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(_button('Continue with 2'), findsOneWidget);
    // each pick shows as a chip above the grid as well as on its bubble
    expect(find.text('Artist One'), findsNWidgets(2));
    expect(find.text('Artist Three'), findsNWidgets(2));

    // the chip comes first in the page and takes the pick away; the bubble puts it back
    await tester.tap(find.text('Artist Three').first);
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(_button('Continue with 1'), findsOneWidget);
    expect(find.text('Artist Three'), findsOneWidget);
    await tester.tap(find.text('Artist Three'));
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(_button('Continue with 2'), findsOneWidget);

    await tester.tap(_button('Continue with 2'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Movies and shows'), findsOneWidget);

    // back from Sources returns to the picks
    await tester.binding.handlePopRoute();
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text(_artistsTitle), findsOneWidget);
    expect(_button('Continue with 2'), findsOneWidget);
    await tester.tap(_button('Continue with 2'));
    await _pumpFor(tester, const Duration(seconds: 1));

    await tester.tap(_button('Skip'));
    await _pumpFor(tester, const Duration(seconds: 1));
    await tester.tap(_button('next'));
    await _pumpFor(tester, const Duration(milliseconds: 4500));

    expect(results, hasLength(1));
    expect([for (final a in results.single.artists) a.id], ['a1', 'a3']);
    expect(results.single.providers, isEmpty);
  });

  testWidgets('artists: a failed load retries, search waits 300 ms, and Skip drops the picks', (tester) async {
    final results = <OnboardingResult>[];
    var suggestionCalls = 0;
    final queries = <String>[];
    await _start(
      tester,
      laggy: false,
      onComplete: results.add,
      suggestedArtists: () async {
        suggestionCalls++;
        if (suggestionCalls == 1) throw Exception('offline');
        return _artists;
      },
      searchArtists: (query) async {
        queries.add(query);
        return const [ArtistItem(id: 'r1', title: 'Radiohead')];
      },
    );
    await _toHello(tester, 'Mithun');
    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(find.text(_artistsTitle), findsOneWidget);

    expect(find.text("Couldn't load artists. offline"), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(suggestionCalls, 2);
    expect(find.text('Artist One'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'radio');
    await tester.pump(const Duration(milliseconds: 200));
    expect(queries, isEmpty);
    await tester.pump(const Duration(milliseconds: 150));
    expect(queries, ['radio']);
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Radiohead'), findsOneWidget);
    expect(find.text('Artist One'), findsNothing);

    await tester.tap(find.text('Radiohead'));
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(_button('Continue with 1'), findsOneWidget);

    // clearing the field brings the suggestions back at once; the pick stays as a chip
    await tester.enterText(find.byType(TextField), '');
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(suggestionCalls, 3);
    expect(queries, ['radio']);
    expect(find.text('Artist One'), findsOneWidget);
    expect(find.text('Radiohead'), findsOneWidget);

    await tester.tap(_button('Skip'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Movies and shows'), findsOneWidget);
    await tester.tap(_button('Skip'));
    await _pumpFor(tester, const Duration(seconds: 1));
    await tester.tap(_button('next'));
    await _pumpFor(tester, const Duration(milliseconds: 4500));

    expect(results, hasLength(1));
    expect(results.single.artists, isEmpty);
  });

  testWidgets('the built-in source loads on its own and Download hands its picks on', (tester) async {
    final results = <OnboardingResult>[];
    final sources = <String>[];
    await _start(
      tester,
      laggy: false,
      onComplete: results.add,
      suggestedArtists: () async => _artists,
      loadProviders: (source) async {
        sources.add(source);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return _manifest;
      },
    );
    await _toHello(tester, 'Mithun');
    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(find.text(_artistsTitle), findsOneWidget);
    expect(sources, isEmpty);

    // Artists leads straight to the Providers page, which starts loading the built-in source
    await tester.tap(_button('Continue'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(sources, [defaultProviderSource]);
    expect(defaultProviderSource, 'Zenda-Cross');
    await _pumpFor(tester, const Duration(milliseconds: 100));
    expect(find.text(_providersTitle), findsOneWidget);
    expect(find.text('Movies and shows'), findsNothing);
    // placeholder cards while it loads, and nothing to download yet
    expect(find.bySemanticsLabel('Loading providers'), findsOneWidget);
    expect(find.text('Provider 0'), findsNothing);
    expect(tester.widget<OnbButton>(_button('Download 0')).enabled, isFalse);
    expect(_button('Skip for now'), findsOneWidget);

    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.bySemanticsLabel('Loading providers'), findsNothing);
    expect(find.textContaining('Octo comes with Zenda-Cross.'), findsOneWidget);
    expect(find.text('Use another source'), findsOneWidget);
    // disabled entries are hidden and the six others start ticked
    expect(find.text('Provider 3'), findsNothing);
    expect(find.text('Provider 6'), findsNothing);
    expect(find.text('v1.0 \u00B7 global'), findsOneWidget);
    expect(tester.widget<OnbButton>(_button('Download 6')).enabled, isTrue);

    // the type chips filter the list
    await tester.tap(find.text('Anime'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Provider 0'), findsNothing);
    expect(find.text('Provider 1'), findsOneWidget);
    await tester.tap(find.text('All'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Provider 0'), findsOneWidget);

    await tester.tap(find.text('Select none'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<OnbButton>(_button('Download 0')).enabled, isFalse);
    expect(find.text('Select all'), findsOneWidget);

    await tester.tap(find.text('Provider 0'));
    await tester.tap(find.text('Provider 2'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<OnbButton>(_button('Download 2')).enabled, isTrue);

    // back goes to the Artists page; coming back keeps the list and the picks, with no reload
    await tester.binding.handlePopRoute();
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text(_artistsTitle), findsOneWidget);
    await tester.tap(_button('Continue'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text(_providersTitle), findsOneWidget);
    expect(_button('Download 2'), findsOneWidget);
    expect(sources, [defaultProviderSource]);

    await tester.tap(_button('Download 2'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Last one'), findsOneWidget);
    await tester.tap(_button('next'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text("You're good to go"), findsOneWidget);
    expect(find.text('Downloading 2 providers in the background'), findsOneWidget);

    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(results, hasLength(1));
    final result = results.single;
    expect(result.providerSource, 'Zenda-Cross');
    expect(result.providers, [_manifest[0], _manifest[2]]);
    expect(result.artists, isEmpty);
  });

  testWidgets('Skip for now hands on the built-in source with no providers', (tester) async {
    final results = <OnboardingResult>[];
    final sources = <String>[];
    await _start(
      tester,
      laggy: false,
      onComplete: results.add,
      loadProviders: (source) async {
        sources.add(source);
        await Future<void>.delayed(const Duration(seconds: 2));
        return _manifest;
      },
    );
    await _toHello(tester, 'Mithun');

    // with no artist callbacks Hello leads straight to the Providers page
    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(find.text(_artistsTitle), findsNothing);
    expect(find.text(_providersTitle), findsOneWidget);
    expect(find.bySemanticsLabel('Loading providers'), findsOneWidget);
    expect(sources, ['Zenda-Cross']);

    // Skip works while the list loads, and leaving drops that load
    await tester.tap(_button('Skip for now'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Last one'), findsOneWidget);

    // coming back loads the list again, since none had landed; the dropped load's answer,
    // due a second later, does not land in its place
    await tester.binding.handlePopRoute();
    await _pumpFor(tester, const Duration(milliseconds: 100));
    expect(sources, ['Zenda-Cross', 'Zenda-Cross']);
    expect(find.bySemanticsLabel('Loading providers'), findsOneWidget);
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.bySemanticsLabel('Loading providers'), findsOneWidget);
    expect(find.text('Provider 0'), findsNothing);
    await _pumpFor(tester, const Duration(milliseconds: 1500));
    expect(_button('Download 6'), findsOneWidget);

    await tester.tap(_button('Skip for now'));
    await _pumpFor(tester, const Duration(seconds: 1));
    await tester.tap(_button('next'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text("You're good to go"), findsOneWidget);
    expect(find.textContaining('in the background'), findsNothing);

    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(results, hasLength(1));
    expect(results.single.providerSource, 'Zenda-Cross');
    expect(results.single.providers, isEmpty);
  });

  testWidgets('a failed built-in load shows the error, and Retry loads it', (tester) async {
    final results = <OnboardingResult>[];
    var calls = 0;
    await _start(
      tester,
      laggy: false,
      onComplete: results.add,
      loadProviders: (source) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (calls == 1) throw Exception('offline');
        return _manifest;
      },
    );
    await _toHello(tester, 'Mithun');
    await _pumpFor(tester, const Duration(milliseconds: 3500));
    await _pumpFor(tester, const Duration(milliseconds: 300));

    expect(find.text(_providersTitle), findsOneWidget);
    expect(find.text("Couldn't load providers. offline"), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.bySemanticsLabel('Loading providers'), findsNothing);
    expect(tester.widget<OnbButton>(_button('Download 0')).enabled, isFalse);
    expect(find.text('Use another source'), findsOneWidget);
    expect(calls, 1);

    await tester.tap(find.text('Retry'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(calls, 2);
    expect(find.bySemanticsLabel('Loading providers'), findsOneWidget);
    expect(find.text("Couldn't load providers. offline"), findsNothing);
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Provider 0'), findsOneWidget);
    expect(tester.widget<OnbButton>(_button('Download 6')).enabled, isTrue);

    await tester.tap(_button('Download 6'));
    await _pumpFor(tester, const Duration(seconds: 1));
    await tester.tap(_button('next'));
    await _pumpFor(tester, const Duration(milliseconds: 4500));
    expect(results, hasLength(1));
    expect(results.single.providerSource, 'Zenda-Cross');
    expect(results.single.providers, hasLength(6));
  });

  testWidgets('Use another source swaps the list, and back from Providers goes to Artists', (tester) async {
    final results = <OnboardingResult>[];
    final sources = <String>[];
    await _start(
      tester,
      laggy: false,
      onComplete: results.add,
      suggestedArtists: () async => _artists,
      loadProviders: (source) async {
        sources.add(source);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return switch (source) {
          'Zenda-Cross' => _manifest,
          'alice' => _aliceManifest,
          _ => throw Exception('No manifest found for $source'),
        };
      },
    );
    await _toHello(tester, 'Mithun');
    await _pumpFor(tester, const Duration(milliseconds: 3500));
    await tester.tap(_button('Continue'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(_button('Download 6'), findsOneWidget);
    await tester.tap(find.text('Provider 0'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_button('Download 5'), findsOneWidget);

    // the link opens the Sources page; going back from it keeps the list as it was
    await tester.tap(find.text('Use another source'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Another source'), findsOneWidget);
    expect(find.text(_providersTitle), findsNothing);
    expect(tester.widget<OnbButton>(_button('Find providers')).enabled, isFalse);
    await tester.tap(_button('hell nah, go back'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text(_providersTitle), findsOneWidget);
    expect(_button('Download 5'), findsOneWidget);
    expect(sources, ['Zenda-Cross']);

    // a source that fails shows why under the field; system back still returns to the list
    await tester.tap(find.text('Use another source'));
    await _pumpFor(tester, const Duration(seconds: 1));
    await tester.enterText(find.byType(TextField), 'nope');
    await tester.pump();
    await tester.tap(_button('Find providers'));
    await _pumpFor(tester, const Duration(milliseconds: 500));
    expect(find.text('No manifest found for nope'), findsOneWidget);
    expect(find.text('Another source'), findsOneWidget);
    expect(tester.widget<OnbButton>(_button('Find providers')).loading, isFalse);
    // editing the source clears the message
    await tester.enterText(find.byType(TextField), 'nope2');
    await tester.pump();
    expect(find.text('No manifest found for nope'), findsNothing);
    await tester.binding.handlePopRoute();
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text(_providersTitle), findsOneWidget);
    expect(_button('Download 5'), findsOneWidget);

    // a source that works replaces the list, with its own first ones ticked
    await tester.tap(find.text('Use another source'));
    await _pumpFor(tester, const Duration(seconds: 1));
    await tester.enterText(find.byType(TextField), ' alice ');
    await tester.pump();
    await tester.tap(_button('Find providers'));
    await tester.pump(const Duration(milliseconds: 50));
    // the button spins while the source loads, and a second tap does nothing
    expect(tester.widget<OnbButton>(_button('Find providers')).loading, isTrue);
    await tester.tap(_button('Find providers'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(sources, ['Zenda-Cross', 'nope', 'alice']);
    expect(find.text(_providersTitle), findsOneWidget);
    expect(find.textContaining('download from alice.'), findsOneWidget);
    expect(find.text('Alice One'), findsOneWidget);
    expect(find.text('Provider 0'), findsNothing);
    expect(_button('Download 2'), findsOneWidget);

    // Sources left the history: back from this list goes to the Artists page
    await tester.binding.handlePopRoute();
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text(_artistsTitle), findsOneWidget);
    await tester.tap(_button('Continue'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Alice One'), findsOneWidget);
    expect(sources, ['Zenda-Cross', 'nope', 'alice']);

    await tester.tap(_button('Download 2'));
    await _pumpFor(tester, const Duration(seconds: 1));
    await tester.tap(_button('next'));
    await _pumpFor(tester, const Duration(milliseconds: 4500));
    expect(results, hasLength(1));
    expect(results.single.providerSource, 'alice');
    expect(results.single.providers, _aliceManifest);
  });

  testWidgets('a slow built-in load never overwrites a newer source', (tester) async {
    final results = <OnboardingResult>[];
    final slow = Completer<List<ManifestEntry>>();
    await _start(
      tester,
      laggy: false,
      onComplete: results.add,
      loadProviders: (source) {
        if (source == defaultProviderSource) return slow.future;
        return Future.value(_aliceManifest);
      },
    );
    await _toHello(tester, 'Mithun');
    await _pumpFor(tester, const Duration(milliseconds: 3500));
    expect(find.bySemanticsLabel('Loading providers'), findsOneWidget);

    await tester.tap(find.text('Use another source'));
    await _pumpFor(tester, const Duration(seconds: 1));
    await tester.enterText(find.byType(TextField), 'alice');
    await tester.pump();
    await tester.tap(_button('Find providers'));
    await _pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Alice One'), findsOneWidget);

    // the built-in answer arrives late and is dropped
    slow.complete(_manifest);
    await _pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Alice One'), findsOneWidget);
    expect(find.text('Provider 0'), findsNothing);
    expect(find.bySemanticsLabel('Loading providers'), findsNothing);

    await tester.tap(_button('Download 2'));
    await _pumpFor(tester, const Duration(seconds: 1));
    await tester.tap(_button('next'));
    await _pumpFor(tester, const Duration(milliseconds: 4500));
    expect(results.single.providerSource, 'alice');
    expect(results.single.providers, _aliceManifest);
  });
}

const _artists = [
  ArtistItem(id: 'a1', title: 'Artist One'),
  ArtistItem(id: 'a2', title: 'Artist Two'),
  ArtistItem(id: 'a3', title: 'Artist Three'),
  ArtistItem(id: 'a4', title: 'Artist Four'),
  ArtistItem(id: 'a5', title: 'Artist Five'),
];

/// Eight providers, two of them disabled; even ones are global, odd ones anime.
final _manifest = [
  for (var i = 0; i < 8; i++)
    ManifestEntry(
      value: 'p$i',
      displayName: 'Provider $i',
      version: '1.$i',
      type: i.isEven ? 'global' : 'anime',
      disabled: i == 3 || i == 6,
    ),
];

/// A second source: two providers of one type, so no type chips.
final _aliceManifest = [
  for (final name in ['One', 'Two'])
    ManifestEntry(value: 'alice-$name', displayName: 'Alice $name', version: '2.0', type: 'global'),
];
