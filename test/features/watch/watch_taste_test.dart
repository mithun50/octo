import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/watch/watch_taste.dart';
import 'package:octo/watch/models.dart';

import 'fake_watch_repository.dart';

void main() {
  final now = DateTime(2026, 12, 1);
  final alpha = fakeProvider('alpha');
  final beta = fakeProvider('beta');

  test('only tags that name a genre count', () {
    expect(genreOf('Action'), 'Action');
    expect(genreOf('Science Fiction'), 'Sci-Fi');
    expect(genreOf('sci-fi'), 'Sci-Fi');
    expect(genreOf('2021'), isNull);
    expect(genreOf('Hindi dubbed'), isNull);
    expect(genreOf('1080p'), isNull);
  });

  test('plays weigh more than opens, and one open is not a taste yet', () {
    var taste = const WatchTaste();
    taste = taste.record(tags: ['Comedy', '2020'], providerId: alpha.id, weight: WatchTaste.opened, now: now);
    expect(taste.topGenres(now), isEmpty);
    taste = taste.record(tags: ['Action', 'Thriller'], providerId: beta.id, weight: WatchTaste.played, now: now);
    taste = taste.record(tags: ['Comedy'], providerId: alpha.id, weight: WatchTaste.opened, now: now);
    expect(taste.topGenres(now), ['Action', 'Thriller', 'Comedy']);
    expect(taste.genres.keys, isNot(contains('2020')));
  });

  test('scores halve every 30 days, so a new phase overtakes an old one', () {
    var taste = const WatchTaste().record(
      tags: ['Horror'],
      providerId: alpha.id,
      weight: 6,
      now: now.subtract(const Duration(days: 60)),
    );
    expect(taste.genres['Horror']!.valueAt(now), closeTo(1.5, 0.01));
    taste = taste.record(tags: ['Drama'], providerId: alpha.id, weight: WatchTaste.played, now: now);
    expect(taste.topGenres(now), ['Drama']);
  });

  test('the providers watched most come first; the rest keep their order', () {
    final gamma = fakeProvider('gamma');
    final taste = const WatchTaste()
        .record(tags: const [], providerId: gamma.id, weight: 3, now: now)
        .record(tags: const [], providerId: beta.id, weight: 1, now: now);
    expect([for (final p in taste.orderProviders([alpha, beta, gamma], now)) p.value], ['gamma', 'beta', 'alpha']);
    expect(const WatchTaste().orderProviders([alpha, beta], now), [alpha, beta]);
  });

  test('picks: a row per liked genre, from the first provider that lists it', () {
    final taste = const WatchTaste()
        .record(tags: ['Action'], providerId: alpha.id, weight: 5, now: now)
        .record(tags: ['Romance'], providerId: alpha.id, weight: 4, now: now)
        .record(tags: ['Comedy'], providerId: alpha.id, weight: 3, now: now);
    final picks = taste.picks([
      (alpha, const Catalog(title: 'Comedy', filter: 'c')),
      (beta, const Catalog(title: 'Action Movies', filter: 'x')),
      (alpha, const Catalog(title: 'action', filter: 'a')),
    ], now);
    // "Action Movies" is not a genre name; Romance has no row
    expect([for (final p in picks) '${p.genre}:${p.provider.value}:${p.catalog.filter}'], ['Action:alpha:a', 'Comedy:alpha:c']);
  });

  test('survives JSON, and unreadable JSON starts over', () {
    final taste = const WatchTaste().record(tags: ['War'], providerId: alpha.id, weight: 2, now: now);
    final back = WatchTaste.fromJson(taste.toJson());
    expect(back.genres['War']!.score, 2);
    expect(back.genres['War']!.at, now);
    expect(back.providerScore(alpha.id, now), 2);
    expect(WatchTaste.fromJson('nope').isEmpty, isTrue);
    expect(WatchTaste.fromJson({'genres': {'War': 'x'}}).isEmpty, isTrue);
  });
}
