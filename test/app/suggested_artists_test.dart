import 'package:flutter_test/flutter_test.dart';
import 'package:octo/app/onboarding_finish.dart';
import 'package:octo/music/innertube/parsers.dart';
import 'package:octo/music/models.dart';

import '../features/music/music_test_support.dart';

/// Answers a search for "top artists" with a channel named "Top Artists", as YouTube Music does.
class _TopArtistsChannelRepo extends FakeMusicRepository {
  @override
  Future<SearchPage> search(String query, SearchFilter filter, {String? continuation}) async {
    calls.add('search:$query');
    return const SearchPage(items: [ArtistItem(id: 'UCtopartistschannel', title: 'Top Artists')]);
  }
}

void main() {
  test('the charts fixture yields its 40 top artists, in chart order', () {
    final artists = chartArtists(parseCharts(fixture('charts.json')));
    expect(artists, hasLength(40));
    expect(artists.take(3).map((a) => a.title), ['Alka Yagnik', 'Udit Narayan', 'Arijit Singh']);
    for (final a in artists) {
      expect(a.id, startsWith('UC'), reason: a.title);
      expect(a.title.trim(), isNotEmpty);
      expect(a.thumbnail, isNotNull, reason: a.title);
    }
  });

  // Regression: suggestions came from a search for "top artists", which answers with one
  // channel called "Top Artists" instead of real artists.
  test('onboarding suggestions are real chart artists, not a "Top Artists" channel', () async {
    final repo = _TopArtistsChannelRepo();
    final artists = await onboardingSuggestedArtists(repo);

    expect(artists.map((a) => a.title), isNot(contains('Top Artists')));
    expect(artists.first.title, 'Alka Yagnik');
    expect(artists.length, greaterThanOrEqualTo(20));
    expect(artists.map((a) => a.id).toSet().length, artists.length, reason: 'no repeats');
    expect(repo.calls, contains('charts'));
  });

  test('suggestions still come from the home feed when the charts fail', () async {
    final repo = FakeMusicRepository()..failing.add('charts');
    final home = [
      for (final s in parseHome(fixture('home.json')).sections) ...s.items.whereType<ArtistItem>(),
    ];
    if (home.isEmpty) {
      await expectLater(onboardingSuggestedArtists(repo), throwsStateError);
    } else {
      expect((await onboardingSuggestedArtists(repo)).first.id, home.first.id);
    }
  });
}
