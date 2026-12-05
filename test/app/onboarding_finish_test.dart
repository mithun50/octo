import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/app/onboarding_finish.dart';
import 'package:octo/features/onboarding/onboarding_store.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/watch_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/watch/fake_watch_repository.dart';

/// A repository whose addSource always fails, as when the phone went offline after onboarding
/// looked the source up.
class _OfflineRepository extends FakeWatchRepository {
  @override
  Future<ProviderSource> addSource(String input) async {
    calls.add('addSource $input');
    throw Exception('offline');
  }
}

final _entries = [
  for (var i = 0; i < 3; i++) ManifestEntry(value: 'p$i', displayName: 'Provider $i', version: '1.$i', type: 'global'),
];

OnboardingResult _result({String? source, List<ManifestEntry> providers = const []}) => OnboardingResult(
      username: 'Mithun',
      providerSource: source,
      providers: providers,
      cardNumber: '12345678901',
      joined: DateTime(2024),
    );

/// Runs [finishOnboarding] with [repo] as the watch repository and lets its background work end.
Future<void> _finish(WidgetTester tester, FakeWatchRepository repo, OnboardingResult result) async {
  late WidgetRef widgetRef;
  await tester.pumpWidget(ProviderScope(
    overrides: [watchRepositoryProvider.overrideWithValue(repo)],
    child: Consumer(builder: (context, ref, _) {
      widgetRef = ref;
      return const SizedBox();
    }),
  ));
  finishOnboarding(widgetRef, result);
  await tester.pump();
  await tester.pump();
}

void main() {
  setUp(() => providerInstallProgress.value = const ProviderInstallProgress());

  FakeWatchRepository repoWithManifest(FakeWatchRepository repo) => repo..manifestsByAuthor['Zenda-Cross'] = _entries;

  testWidgets('no source still adds the built-in one, and installs nothing', (tester) async {
    final repo = repoWithManifest(FakeWatchRepository());
    await _finish(tester, repo, _result());
    expect(repo.calls, ['addSource Zenda-Cross']);
    expect([for (final s in repo.sourceList) s.author], ['Zenda-Cross']);
    expect(providerInstallProgress.value.total, 0);
    expect(providerInstallProgress.value.failed, isEmpty);
  });

  testWidgets('the built-in source with nothing chosen is added and nothing installed', (tester) async {
    final repo = repoWithManifest(FakeWatchRepository());
    await _finish(tester, repo, _result(source: 'Zenda-Cross'));
    expect(repo.calls, ['addSource Zenda-Cross']);
    expect(providerInstallProgress.value.total, 0);
  });

  testWidgets('the built-in source installs exactly the chosen providers', (tester) async {
    final repo = repoWithManifest(FakeWatchRepository());
    await _finish(tester, repo, _result(source: ' Zenda-Cross ', providers: [_entries[0], _entries[2]]));
    expect(repo.calls, ['addSource Zenda-Cross', 'install Zenda-Cross/p0', 'install Zenda-Cross/p2']);
    final progress = providerInstallProgress.value;
    expect(progress.total, 2);
    expect(progress.done, 2);
    expect(progress.running, isFalse);
    expect(progress.failed, isEmpty);
  });

  testWidgets('another source installs from it and the built-in one is added too', (tester) async {
    final repo = FakeWatchRepository();
    await _finish(tester, repo, _result(source: 'alice', providers: [_entries[1]]));
    expect(repo.calls, containsAll(['addSource Zenda-Cross', 'addSource alice', 'install alice/p1']));
    expect(repo.count('install Zenda-Cross'), 0);
    expect({for (final s in repo.sourceList) s.author}, {'Zenda-Cross', 'alice'});
  });

  testWidgets('a failing addSource still installs when the source is already stored', (tester) async {
    final repo = _OfflineRepository()..sourceList.add(ProviderSource.parse('Zenda-Cross'));
    await _finish(tester, repo, _result(source: 'Zenda-Cross', providers: [_entries[0]]));
    expect(repo.calls, ['addSource Zenda-Cross', 'install Zenda-Cross/p0']);
    expect(providerInstallProgress.value.done, 1);
    expect(providerInstallProgress.value.failed, isEmpty);
  });

  testWidgets('a failing addSource for a source never stored reports it as failed', (tester) async {
    final repo = _OfflineRepository();
    await _finish(tester, repo, _result(source: 'Zenda-Cross', providers: [_entries[0]]));
    expect(repo.calls, ['addSource Zenda-Cross']);
    expect(providerInstallProgress.value.failed, ['Zenda-Cross']);
  });

  testWidgets('every provider of the built-in source is installed once, and not again after', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = repoWithManifest(FakeWatchRepository());
    late WidgetRef widgetRef;
    await tester.pumpWidget(ProviderScope(
      overrides: [watchRepositoryProvider.overrideWithValue(repo)],
      child: Consumer(builder: (context, ref, _) {
        widgetRef = ref;
        return const SizedBox();
      }),
    ));
    await tester.runAsync(() => installDefaultProviders(widgetRef));
    List<String> installs() => [for (final c in repo.calls) if (c.startsWith('install ')) c];
    expect(installs(), unorderedEquals(['install Zenda-Cross/p0', 'install Zenda-Cross/p1', 'install Zenda-Cross/p2']));
    expect(providerInstallProgress.value.done, 3);
    expect(providerInstallProgress.value.running, isFalse);

    // the user removes one: the next start leaves it removed
    await repo.uninstall(repo.installedList.first);
    await tester.runAsync(() => installDefaultProviders(widgetRef));
    expect(installs(), hasLength(3));
  });
}
