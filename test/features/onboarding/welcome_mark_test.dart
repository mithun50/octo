import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/brand/octo_mark.dart';
import 'package:octo/features/onboarding/welcome_step.dart';

void main() {
  testWidgets('the welcome page draws the mark once its images are in', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);

    // images decode on the engine, outside the test's fake clock
    final assets = await tester.runAsync(() => OctoMarkAssets.load().timeout(const Duration(seconds: 30)));
    expect(assets, isNotNull);

    var taps = 0;
    await tester.pumpWidget(MaterialApp(home: WelcomeStep(onNext: () => taps++)));
    // the mark rises in on a spring, then dances; the shine runs for 1.6 s
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);

    // a tap moves on once, 400 ms later, however many taps follow
    await tester.tap(find.text('Tap anywhere to continue'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Tap anywhere to continue'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 200));
    expect(taps, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(taps, 1);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  test('the phone layout puts a large mark between the title and the closing lines', () {
    final layout = WelcomeLayout.of(const Size(411.4, 870));
    expect(layout.mark.width, closeTo(411.4 * 0.86, 0.01));
    expect(layout.mark.width / layout.mark.height, closeTo(WelcomeLayout.markAspect, 1e-9));
    expect(layout.mark.top, greaterThan(layout.titleTop + 98 * layout.unit - 1));
    expect(layout.mark.bottom, lessThan(870 - 100 * layout.unit));
    expect(layout.wordsSize, closeTo(128 * layout.unit, 1e-9));
  });

  test('the wide layout keeps the mark on the right half', () {
    final layout = WelcomeLayout.of(const Size(1280, 760));
    expect(layout.mark.left, greaterThanOrEqualTo(1280 * 0.4));
    expect(layout.mark.right, lessThanOrEqualTo(1280));
    expect(layout.mark.height, lessThanOrEqualTo(760 * 0.62 + 1e-9));
  });
}
