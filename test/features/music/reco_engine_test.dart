import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/music/reco/reco_cache.dart';
import 'package:octo/features/music/reco/reco_engine.dart';
import 'package:octo/music/models.dart';

final now = DateTime(2026, 11, 15, 12);

SongItem song(String id, String artist, {String? title, String? artistId, bool video = false}) => SongItem(
      id: id,
      title: title ?? 'Song $id',
      artists: [ArtistRef(artist, artistId ?? 'UC$artist')],
      isVideo: video,
      thumbnail: 'https://lh3.googleusercontent.com/$id=w120-h120-l90-rj',
    );

RecoListen listen(SongItem s, Duration ago, {int ms = 180000}) => RecoListen(s, now.subtract(ago), ms);

void main() {
  group('affinity', () {
    test('a listen loses half its weight every 14 days', () {
      final a = song('a', 'Alpha');
      final b = song('b', 'Beta');
      final model = buildAffinity(
        RecoSignals(history: [listen(a, Duration.zero), listen(b, const Duration(days: 14))]),
        now,
      );
      final alpha = model.artists['alpha']!.score;
      final beta = model.artists['beta']!.score;
      expect(alpha, closeTo(3.0, 1e-9), reason: '3 minutes played now');
      expect(beta, closeTo(alpha / 2, 1e-9));
      expect(recencyDecay(const Duration(days: 28), const Duration(days: 14)), closeTo(0.25, 1e-9));
    });

    test('played time weighs the listen, between a quarter minute and 8 minutes', () {
      expect(playedWeight(30000), 0.5);
      expect(playedWeight(1000), 0.25);
      expect(playedWeight(60 * 60000), 8);
      final model = buildAffinity(
        RecoSignals(history: [
          listen(song('a', 'Alpha'), Duration.zero, ms: 30000),
          listen(song('b', 'Beta'), Duration.zero, ms: 240000),
        ]),
        now,
      );
      expect(model.artists['beta']!.score, greaterThan(model.artists['alpha']!.score * 7));
    });

    test('featured artists get half of a listen', () {
      final s = SongItem(id: 'x', title: 'X', artists: const [ArtistRef('Lead', 'UC1'), ArtistRef('Guest', 'UC2')]);
      final model = buildAffinity(RecoSignals(history: [listen(s, Duration.zero, ms: 120000)]), now);
      expect(model.artists['lead']!.score, closeTo(2, 1e-9));
      expect(model.artists['guest']!.score, closeTo(1, 1e-9));
    });

    test('liked songs add 3 to each of their artists, follows add 5', () {
      final liked = SongItem(id: 'l', title: 'L', artists: const [ArtistRef('One', 'UC1'), ArtistRef('Two', 'UC2')]);
      final model = buildAffinity(
        RecoSignals(
          liked: [liked],
          followed: const [ArtistItem(id: 'UC3', title: 'Three', thumbnail: 'https://x/3')],
        ),
        now,
      );
      expect(model.artists['one']!.score, 3);
      expect(model.artists['two']!.score, 3);
      expect(model.artists['three']!.score, 5);
      expect(model.artists['three']!.followed, isTrue);
      expect(model.artists['three']!.thumbnail, 'https://x/3');
      expect(model.songs['l']!.liked, isTrue);
      expect(model.songs['l']!.score, 3);
    });

    test('a credit with and without a channel id is the same artist', () {
      final model = buildAffinity(
        RecoSignals(history: [
          listen(const SongItem(id: '1', title: 'A', artists: [ArtistRef('Daft Punk')]), Duration.zero),
          listen(const SongItem(id: '2', title: 'B', artists: [ArtistRef('DAFT PUNK', 'UCdp')]), Duration.zero),
        ]),
        now,
      );
      expect(model.artists.length, 1);
      expect(model.artists['daftpunk']!.id, 'UCdp');
      expect(model.artists['daftpunk']!.score, closeTo(6, 1e-9));
    });

    test('seeds: top 3 songs and top 4 artists with a channel id', () {
      final history = [
        for (var i = 0; i < 6; i++)
          for (var n = 0; n <= i; n++) listen(song('s$i', 'Artist$i'), Duration(hours: n)),
        for (var n = 0; n < 3; n++)
          listen(const SongItem(id: 'noid', title: 'N', artists: [ArtistRef('Nameless')]), Duration.zero, ms: 20 * 60000),
      ];
      final seeds = pickSeeds(buildAffinity(RecoSignals(history: history), now));
      expect(seeds.songs.map((s) => s.song.id), ['noid', 's5', 's4']);
      expect(seeds.songs.first.weight, 1);
      expect(seeds.artists.length, 4);
      expect(seeds.artists.every((a) => a.artist.id != null), isTrue);
      expect(seeds.artists.map((a) => a.artist.name), isNot(contains('Nameless')));
    });
  });

  group('scoring', () {
    test('played in the last 24 h costs 2.0 plus the 7 day 0.8; never played earns the novelty bonus', () {
      const w = RecoWeights();
      final today = song('today', 'Gamma');
      final week = song('week', 'Gamma');
      final old = song('old', 'Gamma');
      final fresh = song('fresh', 'Gamma');
      final model = buildAffinity(
        RecoSignals(history: [
          listen(today, const Duration(hours: 3)),
          listen(week, const Duration(days: 3)),
          listen(old, const Duration(days: 40)),
        ]),
        now,
      );
      final base = w.affinityBonus; // Gamma is the only artist, so its affinity is the top one
      expect(candidatePenalty(today, model, now), closeTo(base - 2.0 - 0.8, 1e-9));
      expect(candidatePenalty(week, model, now), closeTo(base - 0.8, 1e-9));
      expect(candidatePenalty(old, model, now), closeTo(base, 1e-9));
      expect(candidatePenalty(fresh, model, now), closeTo(base + w.noveltyBonus, 1e-9));
    });

    test('score sums source weight x seed weight over every source and seed', () {
      final seedA = song('seedA', 'Seed');
      final target = song('t', 'Other');
      final model = buildAffinity(RecoSignals(history: [listen(seedA, const Duration(days: 60))]), now);
      final seeds = pickSeeds(model);
      final page = ArtistPage(
        artist: const ArtistItem(id: 'UCSeed', title: 'Seed'),
        sections: [HomeSection(title: 'Top songs', items: [target])],
      );
      final picks = scoreCandidates(
        affinity: model,
        seeds: seeds,
        pool: RecoPool(
          radios: {'seedA': [seedA, target]},
          artistPages: {'seed': page},
          home: HomePage(sections: [HomeSection(title: 'Quick picks', items: [target])]),
        ),
        now: now,
      );
      final t = picks.singleWhere((p) => p.song.id == 't');
      // radio 1.0 + artist top 0.5 + home 0.45 (first section), seed weights 1, unknown artist,
      // never played
      expect(t.score, closeTo(1.0 + 0.5 + 0.45 + 0.3, 1e-9));
      expect(t.sources, {RecoSource.radio, RecoSource.artistTop, RecoSource.home});
      expect(t.reason?.artistName, 'Seed');
      expect(picks.any((p) => p.song.id == 'seedA' && p.sources.contains(RecoSource.radio)), isFalse,
          reason: 'a seed is not its own radio pick');
    });

    test('a song just played ranks below one never played from the same radio', () {
      final seed = song('seed', 'Seed');
      final played = song('played', 'Other');
      final unplayed = song('unplayed', 'Other2');
      final model = buildAffinity(
        RecoSignals(history: [listen(seed, const Duration(days: 2)), listen(played, const Duration(hours: 1))]),
        now,
      );
      final picks = scoreCandidates(
        affinity: model,
        seeds: RecoSeeds(songs: [SongSeed(model.songs['seed']!, 1)]),
        pool: RecoPool(radios: {'seed': [seed, played, unplayed]}),
        now: now,
      );
      expect(picks.map((p) => p.song.id).toList(), ['unplayed', 'played']);
    });
  });

  group('diversify', () {
    test('no artist has more than 2 songs in any 5 in a row', () {
      final ranked = [
        for (var i = 0; i < 12; i++) song('a$i', 'A'),
        for (var i = 0; i < 4; i++) song('b$i', 'B'),
        for (var i = 0; i < 4; i++) song('c$i', 'C'),
      ];
      final out = diversify(ranked, primaryArtistKey);
      for (var i = 0; i + 5 <= out.length; i++) {
        final window = out.sublist(i, i + 5);
        final counts = <String, int>{};
        for (final s in window) {
          counts.update(primaryArtistKey(s), (n) => n + 1, ifAbsent: () => 1);
        }
        expect(counts.values.every((n) => n <= 2), isTrue, reason: 'window at $i: ${window.map((s) => s.id)}');
      }
      expect(out.first.id, 'a0', reason: 'the best song still leads');
      expect(out.where((s) => primaryArtistKey(s) == 'b').length, 4, reason: 'other artists all fit');
    });

    test('keeps the ranked order when it is already diverse', () {
      final ranked = [song('1', 'A'), song('2', 'B'), song('3', 'A'), song('4', 'C'), song('5', 'B')];
      expect(diversify(ranked, primaryArtistKey).map((s) => s.id), ['1', '2', '3', '4', '5']);
    });

    test('ranking output respects the window too', () {
      final seed = song('seed', 'Seed');
      final radio = [seed, for (var i = 0; i < 10; i++) song('x$i', 'Same'), song('y', 'Else')];
      final model = buildAffinity(RecoSignals(history: [listen(seed, const Duration(days: 9))]), now);
      final ranked = rankRecommendations(
        affinity: model,
        seeds: pickSeeds(model),
        pool: RecoPool(radios: {'seed': radio}),
        now: now,
      );
      final firstFive = ranked.take(5).map((p) => primaryArtistKey(p.song)).toList();
      expect(firstFive.where((k) => k == 'same').length, lessThanOrEqualTo(2));
      expect(ranked.map((p) => p.song.id), contains('y'));
    });
  });

  group('dedupe', () {
    test('merges the same id from two sources and the same title and artist across uploads', () {
      final seed = song('seed', 'Seed');
      final audio = song('audio', 'Daft Punk', title: 'One More Time');
      final video = song('video', 'DAFT PUNK', title: 'One More Time (Official Video)', video: true);
      final remaster = song('remaster', 'Daft Punk', title: 'One More Time [Remastered 2021]');
      final model = buildAffinity(RecoSignals(history: [listen(seed, const Duration(days: 20))]), now);
      final picks = scoreCandidates(
        affinity: model,
        seeds: pickSeeds(model),
        pool: RecoPool(
          radios: {'seed': [seed, video, audio, audio, remaster]},
          home: HomePage(sections: [HomeSection(title: 'Mix', items: [audio])]),
        ),
        now: now,
      );
      expect(picks.length, 1);
      expect(picks.single.song.id, 'audio', reason: 'the audio upload is preferred over the video');
      expect(picks.single.score, closeTo(1.0 + 0.45 + 0.3, 1e-9), reason: 'one radio contribution, one home one');
    });

    test('title keys ignore brackets and features', () {
      expect(normalizeTitle('Get Lucky (feat. Pharrell Williams)'), 'getlucky');
      expect(normalizeTitle('Get Lucky [Official Audio]'), 'getlucky');
      expect(normalizeTitle('Get Lucky ft. Pharrell'), 'getlucky');
      expect(normalizeTitle('(Intro)'), 'intro');
    });
  });

  group('shelves', () {
    test('a fresh install falls back to YouTube home and followed artists only', () {
      const followed = ArtistItem(id: 'UCf', title: 'Followed');
      const signals = RecoSignals(followed: [followed]);
      final model = buildAffinity(signals, now);
      final home = HomePage(sections: [
        HomeSection(title: 'Listen again', items: [
          const PlaylistItem(id: 'PL1', title: 'P1', thumbnail: 'https://x/1'),
          const PlaylistItem(id: 'PL2', title: 'P2'),
        ]),
      ]);
      final reco = buildRecoShelves(
        signals: signals,
        affinity: model,
        seeds: RecoSeeds.none,
        pool: RecoPool(home: home),
        now: now,
      );
      expect(reco.fresh, isTrue);
      expect(reco.quickPicks, isEmpty);
      expect(reco.becauseYouLike, isEmpty);
      expect(reco.mixedForYou, isEmpty);
      expect(reco.hero.map((h) => h.item.id), ['PL1'], reason: 'only items with a picture lead the hero');
      expect(reco.hero.single.label, 'Listen again');

      final local = buildLocalShelves(signals: signals, affinity: model, now: now);
      expect(local.yourArtists.map((a) => a.id), ['UCf']);
      expect(local.recentlyPlayed, isEmpty);
      expect(local.forgottenFavorites, isEmpty);
    });

    test('quick picks, because you like, mixed for you and the hero from the ranking', () {
      final seed = song('seed', 'Seed', artistId: 'UCseed');
      final radio = [seed, for (var i = 0; i < 30; i++) song('r$i', 'Artist${i % 10}')];
      final page = ArtistPage(
        artist: const ArtistItem(id: 'UCseed', title: 'Seed', thumbnail: 'https://x/seed'),
        sections: [
          HomeSection(title: 'Top songs', items: [for (var i = 0; i < 5; i++) song('top$i', 'Seed', artistId: 'UCseed')]),
          const HomeSection(title: 'Albums', items: [AlbumItem(id: 'MPREb_1', title: 'Album')]),
          const HomeSection(title: 'Fans might also like', items: [ArtistItem(id: 'UCrel', title: 'Related')]),
        ],
      );
      final signals = RecoSignals(history: [listen(seed, const Duration(days: 1, hours: 2))]);
      final model = buildAffinity(signals, now);
      final seeds = pickSeeds(model);
      final shelves = buildRecoShelves(
        signals: signals,
        affinity: model,
        seeds: seeds,
        pool: RecoPool(radios: {'seed': radio}, artistPages: {'seed': page}),
        now: now,
      );
      expect(shelves.fresh, isFalse);
      expect(shelves.quickPicks.length, quickPicksCount);
      expect(shelves.hero.length, heroCount);
      expect(shelves.hero.first.label, heroReasonLabel);
      expect(shelves.hero.first.subject, 'Seed');
      expect(shelves.becauseYouLike.single.title, 'Because you like Seed');
      final because = shelves.becauseYouLike.single.items;
      expect(because.whereType<AlbumItem>(), isNotEmpty);
      expect(because.whereType<ArtistItem>().map((a) => a.id), ['UCrel']);
      final shown = {for (final s in shelves.quickPicks) s.id};
      expect(shelves.mixedForYou.any((s) => shown.contains(s.id)), isFalse);
      expect(because.whereType<SongItem>().any((s) => shown.contains(s.id)), isFalse);
    });

    test('recently played is distinct and forgotten favorites skip the last 30 days', () {
      final a = song('a', 'A');
      final b = song('b', 'B');
      final c = song('c', 'C');
      final signals = RecoSignals(
        history: [
          listen(a, const Duration(hours: 1)),
          listen(b, const Duration(days: 2)),
          listen(a, const Duration(days: 3)),
          for (var i = 0; i < 4; i++) listen(c, Duration(days: 40 + i)),
        ],
        liked: [b],
      );
      final model = buildAffinity(signals, now);
      final local = buildLocalShelves(signals: signals, affinity: model, now: now);
      expect(local.recentlyPlayed.map((s) => s.id), ['a', 'b', 'c']);
      expect(local.forgottenFavorites.map((s) => s.id), ['c']);
      expect(local.liked.map((s) => s.id), ['b']);
      expect(local.yourArtists.map((x) => x.id), containsAll(['UCA', 'UCB', 'UCC']));
    });
  });

  group('cache', () {
    test('keeps a source 30 minutes, shares a request in flight and forgets failures', () async {
      var t = now;
      final cache = RecoCache(clock: () => t);
      var calls = 0;
      Future<int> fetch() async => ++calls;

      final first = cache.get('k', fetch);
      final shared = cache.get('k', fetch);
      expect(await first, 1);
      expect(await shared, 1);
      t = t.add(const Duration(minutes: 29));
      expect(await cache.get('k', fetch), 1);
      t = t.add(const Duration(minutes: 2));
      expect(await cache.get('k', fetch), 2);

      await expectLater(cache.get<int>('bad', () async => throw StateError('no')), throwsStateError);
      expect(cache.contains('bad'), isFalse);
      cache.clear();
      expect(await cache.get('k', fetch), 3);
    });
  });

  group('skips, old listens and familiar songs (Mochy HomeRecommender)', () {
    final at = DateTime(2026, 6, 1, 12);
    SongItem by(String id, String artist) =>
        SongItem(id: id, title: 'Title $id', artists: [ArtistRef(artist, null)]);

    test('a skipped song and an artist skipped three times are never recommended', () {
      final seed = by('seed', 'Seed');
      RecoSkip skip(String id, String artist, int daysAgo) =>
          RecoSkip(id, [artist], at.subtract(Duration(days: daysAgo)));
      final model = buildAffinity(
        RecoSignals(
          history: [RecoListen(seed, at.subtract(const Duration(days: 1)), 200000)],
          skips: [skip('x', 'Solo', 1), skip('b1', 'Bore', 1), skip('b2', 'Bore', 2), skip('b3', 'Bore', 3), skip('old', 'Past', 20)],
        ),
        at,
      );
      expect(model.avoidSongs, containsAll(['x', 'b1', 'b2', 'b3']));
      expect(model.avoidSongs, isNot(contains('old')), reason: 'skips are forgotten after two weeks');
      expect(model.avoidArtists, {'bore'});
      final picks = scoreCandidates(
        affinity: model,
        seeds: pickSeeds(model),
        pool: RecoPool(radios: {
          'seed': [by('x', 'Solo'), by('b9', 'Bore'), by('ok', 'Solo'), by('old', 'Past')],
        }),
        now: at,
      );
      expect([for (final p in picks) p.song.id], unorderedEquals(['ok', 'old']));
    });

    test('a listen older than 90 days adds nothing to the scores but stays a play', () {
      final old = by('old', 'Old');
      final model = buildAffinity(
        RecoSignals(history: [RecoListen(old, at.subtract(const Duration(days: 120)), 200000)]),
        at,
      );
      expect(model.songs['old']!.score, 0);
      expect(model.songs['old']!.plays, 1);
      expect(pickSeeds(model).songs, isEmpty);
    });

    test('song seeds are one per artist', () {
      final model = buildAffinity(
        RecoSignals(history: [
          for (final s in [by('a1', 'A'), by('a2', 'A'), by('b1', 'B'), by('c1', 'C')])
            RecoListen(s, at.subtract(const Duration(hours: 2)), 200000),
        ]),
        at,
      );
      final seeds = pickSeeds(model);
      expect({for (final s in seeds.songs) primaryArtistKey(s.song)}, {'a', 'b', 'c'});
    });

    test('an artist radio brings other artists only', () {
      final seed = SongItem(id: 'seed', title: 'Seed song', artists: const [ArtistRef('Seed', 'UCSeed')]);
      final model = buildAffinity(
        RecoSignals(history: [RecoListen(seed, at.subtract(const Duration(days: 1)), 200000)]),
        at,
      );
      final picks = scoreCandidates(
        affinity: model,
        seeds: pickSeeds(model),
        pool: RecoPool(artistRadios: {
          'seed': [by('own', 'Seed'), by('other', 'Else')],
        }),
        now: at,
      );
      expect([for (final p in picks) p.song.id], ['other']);
      expect(picks.single.sources, {RecoSource.artistRadio});
    });

    test('mostlyNew keeps heard songs to a quarter and uses the rest only to fill up', () {
      final ranked = ['h1', 'h2', 'h3', 'n1', 'n2', 'n3', 'n4', 'n5', 'n6', 'n7'];
      bool heard(String s) => s.startsWith('h');
      expect(mostlyNew(ranked, 8, heard), ['h1', 'h2', 'n1', 'n2', 'n3', 'n4', 'n5', 'n6']);
      expect(mostlyNew(['h1', 'h2', 'h3', 'n1'], 4, heard), ['h1', 'n1', 'h2', 'h3']);
    });
  });
}
