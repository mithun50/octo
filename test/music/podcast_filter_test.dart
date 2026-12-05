import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/innertube/innertube.dart';
import 'package:octo/music/innertube/json_path.dart';
import 'package:octo/music/innertube/parsers.dart';
import 'package:octo/music/models.dart';
import 'package:octo/music/music_repository.dart';

import 'fixture_loader.dart';
import 'fixture_transport.dart';

Map<String, dynamic> _copy(Map<String, dynamic> json) => jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

/// The section list of a browse answer (home layout).
Map<String, dynamic> _sectionList(Map<String, dynamic> json) => jMap(json, const [
  'contents',
  'singleColumnBrowseResultsRenderer',
  'tabs',
  0,
  'tabRenderer',
  'content',
  'sectionListRenderer',
])!;

/// A home answer holding just [carousels].
Map<String, dynamic> _homeWith(List<Map<String, dynamic>> carousels) => {
  'contents': {
    'singleColumnBrowseResultsRenderer': {
      'tabs': [
        {
          'tabRenderer': {
            'content': {
              'sectionListRenderer': {
                'contents': [
                  for (final c in carousels) {'musicCarouselShelfRenderer': c},
                ],
              },
            },
          },
        },
      ],
    },
  },
};

Map<String, dynamic> _carousel(String title, List<Map<String, dynamic>> contents) => {
  'header': {
    'musicCarouselShelfBasicHeaderRenderer': {
      'title': {
        'runs': [
          {'text': title},
        ],
      },
    },
  },
  'contents': contents,
};

/// The real podcast episodes of home_podcasts.json (the Podcasts chip feed).
List<Map<String, dynamic>> _episodes() => [
  for (final c in jMaps(_sectionList(loadFixture('home_podcasts.json')), const ['contents']))
    for (final e in jMaps(c, const ['musicCarouselShelfRenderer', 'contents']))
      ?jMap(e, const ['musicMultiRowListItemRenderer']),
];

/// A real episode laid out as a carousel tile, the way YouTube sends episodes in mixed shelves.
Map<String, dynamic> _episodeTile(Map<String, dynamic> episode) => {
  'musicTwoRowItemRenderer': {
    'title': {
      'runs': [
        {'text': jStr(episode, const ['title', 'runs', 0, 'text'])},
      ],
    },
    'subtitle': episode['secondTitle'],
    'navigationEndpoint': episode['onTap'],
    'thumbnailRenderer': episode['thumbnail'],
  },
};

/// A real podcast show tile: a playlist tile of home.json pointed at a show page.
Map<String, dynamic> _showTile(Map<String, dynamic> playlistTile, int n) {
  final tile = _copy(playlistTile);
  final browse = jMap(tile, const ['musicTwoRowItemRenderer', 'navigationEndpoint', 'browseEndpoint'])!;
  browse['browseId'] = 'MPSPPLshow$n';
  jMap(browse, const ['browseEndpointContextSupportedConfigs', 'browseEndpointContextMusicConfig'])!['pageType'] =
      'MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE';
  return tile;
}

List<Map<String, dynamic>> _homePlaylistTiles() => [
  for (final e in jMaps(_sectionList(loadFixture('home.json')), const [
    'contents',
    0,
    'musicCarouselShelfRenderer',
    'contents',
  ]))
    e,
];

void main() {
  group('home chips', () {
    test('home.json: the Podcasts chip is dropped, every mood chip stays', () {
      final raw = jMaps(_sectionList(loadFixture('home.json')), const ['header', 'chipCloudRenderer', 'chips']);
      expect(raw.length, 11, reason: 'the fixture has Podcasts and ten moods');
      final page = parseHome(loadFixture('home.json'));
      expect(page.chips.map((c) => c.title), isNot(contains('Podcasts')));
      expect(page.chips.map((c) => c.title), [
        'Romance',
        'Feel good',
        'Relax',
        'Energize',
        'Party',
        'Workout',
        'Commute',
        'Sad',
        'Focus',
        'Sleep',
      ]);
    });

    test('the chip is matched by its params, whatever its title says', () {
      final json = _copy(loadFixture('home.json'));
      final chips = jList(_sectionList(json), const ['header', 'chipCloudRenderer', 'chips']);
      // the German feed calls it "Podcasts" too, Hindi "पॉडकास्ट": rename it to something no word list knows
      final podcast = jMap(chips.first, const ['chipCloudChipRenderer', 'text', 'runs', 0])!;
      expect(podcast['text'], 'Podcasts');
      podcast['text'] = 'Xyz';
      final page = parseHome(json);
      expect(page.chips.map((c) => c.title), isNot(contains('Xyz')));
      expect(page.chips, hasLength(10));
    });

    test('homeChipCategory reads the selected category from the chip params', () {
      final chips = jMaps(_sectionList(loadFixture('home.json')), const ['header', 'chipCloudRenderer', 'chips']);
      final byTitle = {
        for (final c in chips)
          jStr(c, const ['chipCloudChipRenderer', 'text', 'runs', 0, 'text']): homeChipCategory(
            jStr(c, const ['chipCloudChipRenderer', 'navigationEndpoint', 'browseEndpoint', 'params']),
          ),
      };
      expect(byTitle['Podcasts'], podcastChipCategory);
      expect(byTitle['Feel good'], 8);
      expect(byTitle['Romance'], 13);
      expect(byTitle.values.where((v) => v == podcastChipCategory), hasLength(1));
      expect(homeChipCategory(null), isNull);
      expect(homeChipCategory('not base64 at all!'), isNull);
      expect(homeChipCategory(''), isNull);
    });

    test('a chip without params falls back to its title', () {
      expect(isPodcastChip(const HomeChip(title: 'Podcasts')), isTrue);
      expect(isPodcastChip(const HomeChip(title: 'ポッドキャスト')), isTrue);
      expect(isPodcastChip(const HomeChip(title: 'Relax')), isFalse);
    });

    test('home_podcasts.json (the live Podcasts feed): no chip, no section survives', () {
      final page = parseHome(loadFixture('home_podcasts.json'));
      expect(page.chips.map((c) => c.title), isNot(contains('Podcasts')));
      expect(page.chips, hasLength(10));
      expect(page.sections, isEmpty);
    });
  });

  group('home sections', () {
    test('podcast episodes laid out as tiles are dropped', () {
      final episodes = _episodes();
      expect(episodes.length, greaterThanOrEqualTo(4));
      final page = parseHome(_homeWith([
        _carousel('Popular episodes', [for (final e in episodes.take(4)) _episodeTile(e)]),
      ]));
      expect(page.sections, isEmpty);
    });

    test('a shelf that is mostly podcasts is dropped whole', () {
      final tiles = _homePlaylistTiles();
      final page = parseHome(_homeWith([
        _carousel('Podcasts for you', [
          tiles.first,
          for (var i = 0; i < 3; i++) _showTile(tiles.first, i),
        ]),
        _carousel('Easy Evenings', tiles.take(3).toList()),
      ]));
      expect(page.sections.map((s) => s.title), ['Easy Evenings']);
    });

    test('one podcast in a music shelf is dropped, the music stays', () {
      final tiles = _homePlaylistTiles();
      final episode = _episodeTile(_episodes().first);
      final page = parseHome(_homeWith([
        _carousel('Mixed', [...tiles.take(3), episode]),
      ]));
      final section = page.sections.single;
      expect(section.items, hasLength(3));
      expect(section.items, everyElement(isA<PlaylistItem>()));
    });

    test('quick picks rows that are episodes are dropped', () {
      final json = _copy(loadFixture('search_summary.json'));
      final rows = [
        for (final c in jMaps(json, const [
          'contents',
          'tabbedSearchResultsRenderer',
          'tabs',
          0,
          'tabRenderer',
          'content',
          'sectionListRenderer',
          'contents',
        ]))
          for (final r in jMaps(c, const ['itemSectionRenderer', 'contents'])) r,
      ];
      final songIds = ['4D7u5KF7SP8', 'AuTRLEWSfTo', 'l4L78W66kCI'];
      String? idOf(Map<String, dynamic> r) =>
          jStr(r, const ['musicResponsiveListItemRenderer', 'playlistItemData', 'videoId']);
      final songs = [for (final id in songIds) rows.firstWhere((r) => idOf(r) == id)];
      final episodes = rows.where((r) => idOf(r) == 'GMKkPLUwWO4');
      expect(episodes, hasLength(1));
      final page = parseHome(_homeWith([
        _carousel('Quick picks', [...songs.take(2), ...episodes, songs.last]),
      ]));
      expect(page.sections.single.items.map((i) => i.id), songIds);
    });
  });

  group('search', () {
    const episodeIds = {'GMKkPLUwWO4', 'iwia59imUKY', 'jJaaupE9mtc'};

    test('search_summary.json: no episode or show in any shelf', () {
      final summary = parseSearchSummary(loadFixture('search_summary.json'));
      for (final shelf in summary.shelves) {
        for (final item in shelf.items) {
          expect(episodeIds, isNot(contains(item.id)), reason: '${shelf.title} holds the episode $item');
          expect(item.id, isNot(startsWith('MPSP')), reason: '${shelf.title} holds the show $item');
        }
      }
      // the real videos are still there
      final videos = summary.shelves.firstWhere((s) => s.title == 'Videos').items;
      expect(videos.map((v) => v.id), containsAll(['yydNF8tuVmU', 'K0HSD_i2DvA']));
    });

    test('a filtered search drops episodes', () {
      final json = _copy(loadFixture('search_summary.json'));
      final contents = jList(json, const [
        'contents',
        'tabbedSearchResultsRenderer',
        'tabs',
        0,
        'tabRenderer',
        'content',
        'sectionListRenderer',
        'contents',
      ]);
      final rows = [
        for (final c in contents)
          for (final r in jMaps(c, const ['itemSectionRenderer', 'contents'])) r,
      ];
      contents
        ..clear()
        ..add({
          'musicShelfRenderer': {'contents': rows},
        });
      final page = parseSearch(json);
      expect(page.items, isNotEmpty);
      for (final item in page.items) {
        expect(episodeIds, isNot(contains(item.id)));
      }
    });

    test('suggestions that ask for podcasts are dropped', () {
      final json = _copy(loadFixture('suggestions.json'));
      final section = jMap(json, const ['contents', 0, 'searchSuggestionsSectionRenderer'])!;
      final first = jMap(section, const ['contents', 0])!;
      final extra = _copy(first);
      jMap(extra, const ['searchSuggestionRenderer'])!['suggestion'] = {
        'runs': [
          {'text': 'daft punk'},
          {'text': ' podcast'},
        ],
      };
      (section['contents'] as List).add(extra);
      final list = parseSuggestions(json);
      expect(list, contains('daft punk'));
      expect(list, isNot(contains('daft punk podcast')));
    });

    test('no search filter asks for podcasts, episodes or profiles', () {
      // the filter is field 17 of the params: field 9 is episodes, 10 podcasts, 11 profiles
      // (search_summary.json's own chips: Episodes EgWKAQJIAW..., Podcasts EgWKAQJQAW...)
      Set<int> kindsOf(String params) {
        final b = base64.decode(base64.normalize(Uri.decodeComponent(params)));
        // 0x12 len (field 2) then 0x8a 0x01 len (field 17), then varint fields
        expect(b[0], 0x12);
        expect([b[2], b[3]], [0x8a, 0x01]);
        final end = 5 + b[4];
        final kinds = <int>{};
        for (var i = 5; i < end; i += 2) {
          if (b[i] & 7 == 0 && b[i + 1] != 0) kinds.add(b[i] >> 3);
        }
        return kinds;
      }

      expect(kindsOf('EgWKAQJQAWoSEAUQCRADEAoQBBAOEBAQFRAR'), {10}, reason: 'the Podcasts chip of the fixture');
      expect(kindsOf('EgWKAQJIAWoSEAUQCRADEAoQBBAOEBAQFRAR'), {9}, reason: 'the Episodes chip of the fixture');
      for (final f in SearchFilter.values) {
        expect(kindsOf(f.params).intersection({9, 10, 11}), isEmpty, reason: f.name);
      }
    });
  });

  group('MusicRepository', () {
    test('home() never hands out the Podcasts chip', () async {
      final transport = FixtureTransport({'browse': ['home.json']});
      final repo = MusicRepository(InnerTube(dio: transport.dio)..visitorData = 'CgtVisitor');
      final page = await repo.home();
      expect(page.chips, hasLength(10));
      expect(page.chips.any((c) => c.title == 'Podcasts'), isFalse);
      expect(transport.paths, ['/youtubei/v1/browse']);
    });

    test('a chip feed answers without the Podcasts chip too', () async {
      final transport = FixtureTransport({'browse': ['home_podcasts.json']});
      final repo = MusicRepository(InnerTube(dio: transport.dio)..visitorData = 'CgtVisitor');
      final page = await repo.home(params: 'ggNCSgQIDBADSgQ');
      expect(page.chips.map((c) => c.title), isNot(contains('Podcasts')));
      expect(page.chips, hasLength(10));
      expect(page.sections, isEmpty);
    });
  });

  test('the transport helper fails loudly on unexpected calls', () async {
    final transport = FixtureTransport({});
    final it = InnerTube(dio: transport.dio)..visitorData = 'CgtVisitor';
    await expectLater(it.browse(browseId: 'FEmusic_home'), throwsA(isA<DioException>()));
  });
}
