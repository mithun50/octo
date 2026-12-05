import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/chrome_glass.dart';
import 'package:octo/features/onboarding/profile_id_card.dart';
import 'package:octo/features/settings/settings_page.dart';
import 'package:octo/library/library_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../watch/fake_watch_repository.dart';

void main() {
  setUpAll(() => LibraryStore.inMemory = true);

  setUp(() {
    GlassSettings.blur.value = true;
    SharedPreferences.setMockInitialValues({
      'setupCompleted': true,
      'username': 'mithun',
      'profileCardNumber': '12345678901',
      'profileJoinedMs': DateTime(2026, 11, 15).millisecondsSinceEpoch,
    });
  });

  testWidgets("the Settings profile card shows the name's first letter when there is no photo", (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(watchTestApp(FakeWatchRepository(), const SettingsPage()));
    await pumpFor(tester, const Duration(milliseconds: 300));

    final card = find.byType(ProfileIdCard);
    expect(card, findsOneWidget);
    final letter = find.descendant(of: card, matching: find.byKey(const ValueKey('profileIdCard.initial')));
    expect(letter, findsOneWidget);
    expect(tester.widget<Text>(letter).data, 'M');
    // nobody edits the photo from Settings: no add badge
    expect(find.descendant(of: card, matching: find.byIcon(Icons.add_rounded)), findsNothing);
  });
}
