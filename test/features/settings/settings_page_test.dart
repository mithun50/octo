import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/chrome_glass.dart';
import 'package:octo/features/onboarding/profile_id_card.dart';
import 'package:octo/features/settings/diagnostics_page.dart';
import 'package:octo/features/settings/settings_page.dart';
import 'package:octo/features/settings/settings_widgets.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../watch/fake_watch_repository.dart';

void main() {
  setUpAll(() => LibraryStore.inMemory = true);

  setUp(() {
    GlassSettings.blur.value = true;
    GlassSettings.highQuality.value = false;
    GlassSettings.pureBlack.value = false;
    SharedPreferences.setMockInitialValues({
      'setupCompleted': true,
      'username': 'Mithun',
      'profileCardNumber': '12345678901',
      'profileJoinedMs': DateTime(2026, 11, 15).millisecondsSinceEpoch,
    });
  });

  tearDown(() => GlassSettings.blur.value = true);

  testWidgets('renders the profile, listening time and version, and toggles blur', (tester) async {
    usePhoneSurface(tester);
    final repo = FakeWatchRepository()..installedList.add(fakeProvider('demo'));
    await tester.pumpWidget(watchTestApp(repo, const SettingsPage()));
    await pumpFor(tester, const Duration(milliseconds: 300));

    expect(find.text('Hello again, Mithun!'), findsOneWidget);
    expect(find.byType(ProfileIdCard), findsOneWidget);
    expect(find.text('PROFILE USR#12345678901'), findsOneWidget);
    expect(find.text('Total Listening\ntime'), findsOneWidget);
    expect(find.text(octoVersion), findsOneWidget);
    expect(find.text('About app'), findsOneWidget);

    // 3 h 5 min of listening reads "3h | 5m"
    final container = ProviderScope.containerOf(tester.element(find.byType(SettingsPage)));
    container
        .read(libraryProvider.notifier)
        .recordListen(const SongItem(id: 'a', title: 'A'), const Duration(hours: 3, minutes: 5, seconds: 20).inMilliseconds);
    await pumpFor(tester, const Duration(milliseconds: 100));
    expect(find.text('3'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('1 installed'), 300, scrollable: find.byType(Scrollable).first);
    await pumpFor(tester, const Duration(milliseconds: 100));
    expect(find.text('Appearance'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('settings.blur')));
    await pumpFor(tester, const Duration(milliseconds: 100));
    expect(GlassSettings.blur.value, isTrue);
    expect(tester.widget<AppSwitch>(find.byKey(const ValueKey('settings.blur'))).value, isTrue);
    await tester.tap(find.byKey(const ValueKey('settings.blur')));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(GlassSettings.blur.value, isFalse);
    expect(tester.widget<AppSwitch>(find.byKey(const ValueKey('settings.blur'))).value, isFalse);
    // high quality blur depends on blur
    expect(tester.widget<AppSwitch>(find.byKey(const ValueKey('settings.blurHigh'))).onChanged, isNull);

    // tapping the row's title flips it back
    await tester.tap(find.text('Blur'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(GlassSettings.blur.value, isTrue);
  });

  testWidgets('About shows the disclaimer', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(watchTestApp(FakeWatchRepository(), const SettingsPage()));
    await pumpFor(tester, const Duration(milliseconds: 300));

    await tester.tap(find.text('About app'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text(octoDisclaimer), findsOneWidget);
    expect(find.text('Licenses'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text(octoDisclaimer), findsNothing);
  });

  test('listening time splits into hours and minutes', () {
    expect(splitListenTime(0), (hours: 0, minutes: 0));
    expect(splitListenTime(const Duration(hours: 3, minutes: 5, seconds: 59).inMilliseconds), (hours: 3, minutes: 5));
    expect(splitListenTime(const Duration(hours: 120, minutes: 1).inMilliseconds), (hours: 120, minutes: 1));
  });

  test('log lines lose query strings and secrets', () {
    expect(
      redactLogLine('GET https://cdn.example.com/v.m3u8?token=abc&exp=1 ok'),
      'GET https://cdn.example.com/v.m3u8?<redacted> ok',
    );
    expect(redactLogLine('Cookie: session=xyz; other'), 'Cookie: <redacted>; other');
    expect(redactLogLine('alice/demo getPosts 120 ms ok 20'), 'alice/demo getPosts 120 ms ok 20');
  });
}
