import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/chrome_glass.dart';
import 'package:octo/features/settings/diagnostics_page.dart';
import 'package:octo/features/settings/settings_page.dart';
import 'package:octo/library/library_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../responsive_test_support.dart';
import '../watch/fake_watch_repository.dart';

/// Settings and its sub pages at every size of the matrix.
void main() {
  setUpAll(() => LibraryStore.inMemory = true);

  setUp(() {
    GlassSettings.blur.value = true;
    SharedPreferences.setMockInitialValues({
      'setupCompleted': true,
      'username': 'Mithun with a really long username',
      'profileCardNumber': '12345678901',
      'profileJoinedMs': DateTime(2026, 11, 15).millisecondsSinceEpoch,
    });
  });

  testAtSizes('Settings', (tester, size, probe) async {
    final repo = FakeWatchRepository()..installedList.add(fakeProvider('demo'));
    await tester.pumpWidget(watchTestApp(repo, const SettingsPage()));
    await pumpSteps(tester, const Duration(milliseconds: 400));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'settings');
  });

  testAtSizes('Settings, About dialog', (tester, size, probe) async {
    await tester.pumpWidget(watchTestApp(FakeWatchRepository(), const SettingsPage()));
    await pumpSteps(tester, const Duration(milliseconds: 400));
    await tester.scrollUntilVisible(find.text('About app'), 200, scrollable: find.byType(Scrollable).first);
    await tester.pump();
    await tester.tap(find.text('About app'));
    await pumpSteps(tester, const Duration(milliseconds: 400));
    expect(find.text(octoDisclaimer), findsOneWidget);
    probe.check('about');
    expect(onScreen(tester.getRect(find.text('Close')), size), isTrue);
  });

  testAtSizes('Settings, Reset onboarding confirm', (tester, size, probe) async {
    await tester.pumpWidget(watchTestApp(FakeWatchRepository(), const SettingsPage()));
    await pumpSteps(tester, const Duration(milliseconds: 400));
    await tester.scrollUntilVisible(find.text('Reset onboarding'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Reset onboarding'));
    await pumpSteps(tester, const Duration(milliseconds: 400));
    probe.check('confirm');
  });

  testAtSizes('Logs page', (tester, size, probe) async {
    await tester.pumpWidget(watchTestApp(FakeWatchRepository(), const DiagnosticsPage()));
    await pumpSteps(tester, const Duration(milliseconds: 400));
    probe.check('loaded');
    await scrollThrough(tester, probe, 'logs');
  });
}
