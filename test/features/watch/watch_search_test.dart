import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/watch/watch_common.dart';
import 'package:octo/features/watch/watch_search.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_watch_repository.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('one failing and one working provider each get a row; the failed one retries', (tester) async {
    usePhoneSurface(tester);
    var alphaCalls = 0;
    final repo = FakeWatchRepository()
      ..installedList.addAll([
        fakeProvider('alpha', displayName: 'Alpha'),
        fakeProvider('beta', displayName: 'Beta'),
      ])
      ..onSearch = (p, query) async {
        if (p.value == 'alpha') {
          alphaCalls++;
          if (alphaCalls == 1) throw const WatchFailure(WatchFailure.providerError, 'Alpha is down');
          return [fakePost('Alpha result')];
        }
        return [fakePost('Found it'), fakePost('Found it twice', link: 'link-Found it')];
      };
    await tester.pumpWidget(watchTestApp(repo, const WatchSearchResults(query: ' matrix ')));
    await pumpFor(tester, const Duration(milliseconds: 400));

    expect(repo.calls, containsAll(['search alpha matrix', 'search beta matrix']));
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Alpha is down'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Found it'), findsOneWidget);
    // duplicates by (provider, link) are dropped
    expect(find.text('Found it twice'), findsNothing);

    await tester.tap(find.text('Retry'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(alphaCalls, 2);
    expect(find.text('Alpha is down'), findsNothing);
    expect(find.text('Alpha result'), findsOneWidget);
  });

  testWidgets('a provider that never answers fails after 25 s while the others show', (tester) async {
    usePhoneSurface(tester);
    final never = Completer<Never>();
    final repo = FakeWatchRepository()
      ..installedList.addAll([
        fakeProvider('slow', displayName: 'Slow'),
        fakeProvider('fast', displayName: 'Fast'),
      ])
      ..onSearch = (p, query) => p.value == 'slow' ? never.future : Future.value([fakePost('Quick one')]);
    await tester.pumpWidget(watchTestApp(repo, const WatchSearchResults(query: 'x')));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text('Quick one'), findsOneWidget);
    expect(find.text('Slow did not answer within 25 s'), findsNothing);

    await tester.pump(const Duration(seconds: 25));
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(find.text('Slow did not answer within 25 s'), findsOneWidget);
  });

  testWidgets('with no providers it points to the provider picker', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(watchTestApp(FakeWatchRepository(), const WatchSearchResults(query: 'x')));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Install a provider to search movies and shows.'), findsOneWidget);
    expect(find.text('Providers'), findsOneWidget);
  });

  testWidgets('when every provider found nothing the page says so once', (tester) async {
    usePhoneSurface(tester);
    final gate = Completer<List<Post>>();
    final repo = FakeWatchRepository()
      ..installedList.addAll([
        fakeProvider('alpha', displayName: 'Alpha'),
        fakeProvider('beta', displayName: 'Beta'),
      ])
      ..onSearch = (p, query) => p.value == 'alpha' ? Future.value(const <Post>[]) : gate.future;
    await tester.pumpWidget(watchTestApp(repo, const WatchSearchResults(query: 'nothing')));
    await pumpFor(tester, const Duration(milliseconds: 300));
    // Beta is still searching
    expect(find.text('No results for "nothing"'), findsNothing);
    gate.complete(const []);
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('No results for "nothing"'), findsOneWidget);
    expect(find.text('No results'), findsNWidgets(2));
  });

  group('CallPool', () {
    test('runs at most two tasks at once, in arrival order', () async {
      final pool = CallPool(2);
      final gates = List.generate(4, (_) => Completer<void>());
      final started = <int>[];
      final done = [
        for (var i = 0; i < 4; i++)
          pool.run(() async {
            started.add(i);
            await gates[i].future;
            return i;
          }),
      ];
      await Future<void>.delayed(Duration.zero);
      expect(started, [0, 1]);
      expect(pool.running, 2);
      expect(pool.waiting, 2);

      gates[1].complete();
      await done[1];
      await Future<void>.delayed(Duration.zero);
      expect(started, [0, 1, 2]);

      gates[0].complete();
      gates[2].complete();
      gates[3].complete();
      expect(await Future.wait(done), [0, 1, 2, 3]);
      expect(pool.running, 0);
    });

    test('a waiting task that is cancelled leaves the queue', () async {
      final pool = CallPool(1);
      final gate = Completer<void>();
      final first = pool.run(() => gate.future);
      final cancel = WatchCancel();
      var ran = false;
      final second = pool.run(() async => ran = true, cancel: cancel);
      expect(pool.waiting, 1);
      cancel.cancel();
      await expectLater(second, throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.cancelled)));
      expect(pool.waiting, 0);
      gate.complete();
      await first;
      expect(ran, isFalse);
      expect(pool.running, 0);
    });
  });

  test('uniquePosts drops empty links and repeats', () {
    final posts = uniquePosts([fakePost('a'), fakePost('b', link: ''), fakePost('c', link: 'link-a')], 'demo');
    expect([for (final p in posts) p.title], ['a']);
  });
}
