import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/onboarding/onboarding_design.dart';
import 'package:octo/features/onboarding/providers_step.dart';
import 'package:octo/watch/models.dart';

ManifestEntry _entry(String value, {String type = 'global', String? name, bool disabled = false}) =>
    ManifestEntry(value: value, displayName: name ?? value, version: '1.4', type: type, disabled: disabled);

/// The Zenda-Cross manifest's shape: general providers first, the two live ones last.
final _manifest = [
  for (final v in ['vega', 'autoEmbed', 'drive', '4khdhub', '1cinevood', 'world4u', 'katmovies', 'mod']) _entry(v),
  _entry('anikoto', type: 'anime', name: 'Anikoto'),
  _entry('off', disabled: true),
  _entry('durbinLive', name: 'DurbinLive'),
  _entry('liveTgTv', name: 'LiveTG TV'),
];

void main() {
  test('the live TV and sports providers are ticked wherever the manifest lists them', () {
    final providers = downloadableProviders(_manifest);
    expect(providers.map((e) => e.value), isNot(contains('off')));
    final selected = defaultProviderSelection(providers);
    expect(selected, {'vega', 'autoEmbed', 'drive', '4khdhub', '1cinevood', 'world4u', 'durbinLive', 'liveTgTv'});
    expect(selected, hasLength(providersPreselected + 2));
    // a source without live providers just gets the first ones
    expect(defaultProviderSelection([_entry('a'), _entry('b')]), {'a', 'b'});
  });

  testWidgets('the Providers page puts the live providers last, under their own heading, switched on', (tester) async {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final providers = downloadableProviders(_manifest);
    final selected = defaultProviderSelection(providers);
    await tester.pumpWidget(MaterialApp(
      home: ProvidersPage(
        source: defaultProviderSource,
        providers: providers,
        selected: selected,
        onToggle: (_) {},
        onSelectMany: (_, _) {},
        onDownload: () {},
        onSkip: () {},
        onOtherSource: () {},
        onRetry: () {},
      ),
    ));
    await tester.pump(const Duration(milliseconds: 500));

    bool switchedOn(String name) => tester
        .widget<OnbSwitch>(find.descendant(
          of: find.ancestor(of: find.text(name), matching: find.byType(OnbCard)),
          matching: find.byType(OnbSwitch),
        ))
        .checked;

    expect(find.text('${selected.length} of ${providers.length} selected'), findsOneWidget);
    expect(find.text('Download ${selected.length}'), findsOneWidget);
    expect(find.text(liveProvidersLabel), findsOneWidget);
    final heading = tester.getTopLeft(find.text(liveProvidersLabel)).dy;
    for (final name in ['DurbinLive', 'LiveTG TV']) {
      expect(switchedOn(name), isTrue, reason: name);
      expect(tester.getTopLeft(find.text(name)).dy, greaterThan(heading), reason: '$name sits under the heading');
    }
    for (final name in ['vega', 'mod', 'Anikoto']) {
      expect(tester.getTopLeft(find.text(name)).dy, lessThan(heading), reason: '$name comes before the live ones');
    }
    expect(switchedOn('vega'), isTrue);
    expect(switchedOn('katmovies'), isFalse, reason: 'past the first $providersPreselected');
    // the live cards say what they are instead of the manifest type ("global")
    expect(find.text('v1.4 \u00B7 $liveProvidersLabel'), findsNWidgets(2));
  });
}
