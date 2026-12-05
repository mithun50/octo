import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/motion.dart';
import 'package:octo/features/onboarding/profile_id_card.dart';

Widget _strip() => const Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: 40,
        height: 300,
        child: MarqueeStrip(text: 'OCTO', color: Colors.white, background: Colors.black, fontSize: 12),
      ),
    );

void main() {
  tearDown(() => OctoMotion.enabled.value = true);

  // Regression: with motion off the ticker was first created inside dispose(), which threw
  // "Looking up a deactivated widget's ancestor is unsafe".
  testWidgets('removing the strip with motion off does not throw', (tester) async {
    OctoMotion.enabled.value = false;
    await tester.pumpWidget(_strip());
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('with motion on the strip moves and disposes cleanly', (tester) async {
    OctoMotion.enabled.value = true;
    await tester.pumpWidget(_strip());
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
