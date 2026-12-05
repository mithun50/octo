import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/innertube/innertube.dart';
import 'package:octo/music/innertube/parsers.dart';
import 'package:octo/music/models.dart';

import 'fixture_loader.dart';

/// Every item has a non-empty id and title.
void expectWellFormed(Iterable<YTItem> items) {
  expect(items, isNotEmpty);
  for (final item in items) {
    expect(item.id, isNotEmpty, reason: '$item has no id');
    expect(item.title.trim(), isNotEmpty, reason: '$item has no title');
    if (item is SongItem) {
      for (final a in item.artists) {
        expect(a.name.trim(), isNotEmpty, reason: '$item has a blank artist');
      }
    }
    if (item is PlaylistItem) {
      expect(item.id.startsWith('VL'), isFalse, reason: '$item keeps VL');
    }
  }
}

Map<String, dynamic> deepCopy(Map<String, dynamic> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

void main() {
  group('helpers', () {
    test('parseDuration', () {
      expect(parseDuration('3:45'), 225);
      expect(parseDuration(' 0:07 '), 7);
      expect(parseDuration('1:02:03'), 3723);
      expect(parseDuration('3.45'), 225);
      expect(parseDuration('12:5'), isNull);
      expect(parseDuration('1.2M views'), isNull);
      expect(parseDuration(null), isNull);
    });

    test('looksLikeTimestamp', () {
      expect(looksLikeTimestamp('3:02'), isTrue);
      expect(looksLikeTimestamp('1:02:03'), isTrue);
      expect(looksLikeTimestamp('Daft Punk'), isFalse);
    });

    test('splitBySeparator and oddElements', () {
      final runs = [
        {'text': 'A'},
        {'text': ' & '},
        {'text': 'B'},
        {'text': runSeparator},
        {'text': 'Album'},
        {'text': runSeparator},
        {'text': '3:00'},
      ];
      final segments = splitBySeparator(runs);
      expect(segments.length, 3);
      expect(oddElements(segments[0]).map((r) => r['text']), ['A', 'B']);
      expect(segments[2].single['text'], '3:00');
      expect(splitBySeparator(const []), [isEmpty]);
    });

    test('continuations in both shapes', () {
      expect(
        continuationFrom([
          {
            'nextContinuationData': {'continuation': 'abc'},
          },
        ]),
        'abc',
      );
      expect(
        continuationFrom([
          {
            'nextRadioContinuationData': {'continuation': 'radio'},
          },
        ]),
        'radio',
      );
      expect(
        continuationItemToken([
          {'musicResponsiveListItemRenderer': <String, dynamic>{}},
          {
            'continuationItemRenderer': {
              'continuationEndpoint': {
                'continuationCommand': {'token': 'tok'},
              },
            },
          },
        ]),
        'tok',
      );
      expect(continuationFrom(null), isNull);
      expect(continuationItemToken('nonsense'), isNull);
    });
  });

  group('home', () {
    test('home.json: chips, carousel sections, continuation', () {
      final page = parseHome(loadFixture('home.json'));
      expect(page.chips, isNotEmpty);
      for (final c in page.chips) {
        expect(c.title, isNotEmpty);
      }
      expect(page.chips.where((c) => c.params != null), isNotEmpty);
      expect(page.sections, isNotEmpty);
      for (final s in page.sections) {
        expect(s.title, isNotEmpty);
        expectWellFormed(s.items);
      }
      expect(page.continuation, isNotNull);
    });

    test('home_continuation.json: more sections and a continuation', () {
      final page = parseHomeContinuation(loadFixture('home_continuation.json'));
      expect(page.chips, isEmpty);
      expect(page.sections, isNotEmpty);
      for (final s in page.sections) {
        expect(s.title, isNotEmpty);
        expectWellFormed(s.items);
      }
      expect(page.continuation, isNotNull);
    });

    test('quick picks rows (musicResponsiveListItemRenderer) are kept', () {
      final json = deepCopy(loadFixture('search_songs.json'));
      final rows = (json['contents']['tabbedSearchResultsRenderer']['tabs'][0]
          ['tabRenderer']['content']['sectionListRenderer']['contents'][0]
          ['musicShelfRenderer']['contents'] as List);
      final home = {
        'contents': {
          'singleColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'musicCarouselShelfRenderer': {
                            'header': {
                              'musicCarouselShelfBasicHeaderRenderer': {
                                'title': {
                                  'runs': [
                                    {'text': 'Quick picks'},
                                  ],
                                },
                              },
                            },
                            'contents': rows.take(4).toList(),
                          },
                        },
                      ],
                    },
                  },
                },
              },
            ],
          },
        },
      };
      final page = parseHome(home);
      expect(page.sections.single.title, 'Quick picks');
      expect(page.sections.single.items.length, 4);
      expect(page.sections.single.items, everyElement(isA<SongItem>()));
    });
  });

  group('search', () {
    test('search_summary.json: top result card, grouped shelves', () {
      final summary = parseSearchSummary(loadFixture('search_summary.json'));
      expect(summary.shelves, isNotEmpty);
      for (final shelf in summary.shelves) {
        expect(shelf.title, isNotEmpty);
        expectWellFormed(shelf.items);
        final ids = shelf.items.map((i) => i.id).toList();
        expect(ids.toSet().length, ids.length, reason: 'duplicates in $shelf');
      }
      final titles = summary.shelves.map((s) => s.title).toList();
      // The fixture's card has no header, so Mochy's default title is used.
      expect(titles.first, defaultTopResultTitle);
      expect(titles, contains('Songs'));
      final songs = summary.shelves
          .firstWhere((s) => s.title == 'Songs')
          .items
          .cast<SongItem>();
      expect(songs.every((s) => !s.isVideo), isTrue);
      // summary rows carry a play count where filtered results carry the duration
      expect(songs.where((s) => s.artists.isNotEmpty), isNotEmpty);
    });

    test('search_songs.json: songs with durations and a continuation', () {
      final page = parseSearch(loadFixture('search_songs.json'));
      expectWellFormed(page.items);
      expect(page.items, everyElement(isA<SongItem>()));
      final songs = page.items.cast<SongItem>();
      for (final s in songs) {
        expect(s.durationSec, isNotNull, reason: '$s has no duration');
        expect(s.durationSec, greaterThan(0));
        expect(s.artists, isNotEmpty, reason: '$s has no artists');
        expect(s.thumbnail, isNotNull);
      }
      expect(songs.where((s) => s.album != null), isNotEmpty);
      expect(songs.where((s) => !s.isVideo).length, songs.length);
      expect(page.continuation, isNotNull);
    });

    test('search_songs_continuation.json', () {
      final page = parseSearchContinuation(
        loadFixture('search_songs_continuation.json'),
      );
      expectWellFormed(page.items);
      for (final s in page.items.cast<SongItem>()) {
        expect(s.durationSec, isNotNull);
      }
      expect(page.continuation, isNotNull);
    });

    test('search_videos.json: videos', () {
      final page = parseSearch(loadFixture('search_videos.json'));
      expectWellFormed(page.items);
      final videos = page.items.cast<SongItem>();
      expect(videos.where((v) => v.isVideo).length, videos.length);
      expect(videos.where((v) => v.durationSec != null).length, videos.length);
      expect(page.continuation, isNotNull);
    });

    test('search_albums.json: albums', () {
      final page = parseSearch(loadFixture('search_albums.json'));
      expectWellFormed(page.items);
      final albums = page.items.cast<AlbumItem>();
      for (final a in albums) {
        expect(a.id, startsWith('MPRE'));
        expect(a.artists, isNotEmpty, reason: '$a has no artists');
      }
      expect(albums.where((a) => a.playlistId != null), isNotEmpty);
      expect(albums.where((a) => a.year != null), isNotEmpty);
      expect(page.continuation, isNotNull);
    });

    test('search_artists.json: artists', () {
      final page = parseSearch(loadFixture('search_artists.json'));
      expectWellFormed(page.items);
      for (final a in page.items.cast<ArtistItem>()) {
        expect(a.id, startsWith('UC'));
        expect(a.thumbnail, isNotNull);
      }
    });

    test('search_playlists.json: playlists', () {
      final page = parseSearch(loadFixture('search_playlists.json'));
      expectWellFormed(page.items);
      final playlists = page.items.cast<PlaylistItem>();
      expect(playlists.where((p) => p.author != null), isNotEmpty);
      expect(playlists.where((p) => p.songCountText != null), isNotEmpty);
    });

    test('suggestions.json', () {
      final list = parseSuggestions(loadFixture('suggestions.json'));
      expect(list, isNotEmpty);
      expect(list, contains('daft punk'));
      for (final s in list) {
        expect(s.trim(), isNotEmpty);
      }
    });
  });

  group('album', () {
    test('album.json: header, tracks with durations', () {
      final page = parseAlbum(loadFixture('album.json'), 'MPREb_test');
      final album = page.album;
      expect(album.id, 'MPREb_test');
      expect(album.title, isNotEmpty);
      expect(album.artists, isNotEmpty);
      expect(album.artists.first.id, startsWith('UC'));
      expect(album.playlistId, startsWith('OLAK5uy_'));
      expect(album.year, matches(RegExp(r'^\d{4}$')));
      expect(album.thumbnail, isNotNull);
      expect(page.description, isNotNull);
      expectWellFormed(page.songs);
      for (final s in page.songs) {
        expect(s.durationSec, isNotNull, reason: '$s has no duration');
        expect(s.album, AlbumRef(album.title, album.id));
        expect(s.artists, isNotEmpty);
      }
    });
  });

  group('playlist', () {
    test('playlist.json: header, tracks, songs continuation', () {
      final page = parsePlaylist(loadFixture('playlist.json'), 'PLtest');
      expect(page.playlist.id, 'PLtest');
      expect(page.playlist.title, isNotEmpty);
      expect(page.playlist.songCountText, isNotNull);
      expect(page.playlist.author, isNotNull);
      expect(page.playlist.thumbnail, isNotNull);
      expectWellFormed(page.songs);
      expect(page.songs.length, 100);
      expect(
        page.songs.where((s) => s.durationSec != null).length,
        greaterThan(90),
      );
      expect(page.songs.where((s) => s.setVideoId != null).length, 100);
      expect(page.songs.where((s) => s.artists.isNotEmpty), isNotEmpty);
      expect(page.continuation, isNotNull);
    });

    test('playlist_continuation.json: appended tracks', () {
      final page = parsePlaylistContinuation(
        loadFixture('playlist_continuation.json'),
        'PLtest',
      );
      expect(page.playlist.id, 'PLtest');
      expectWellFormed(page.songs);
      for (final s in page.songs) {
        expect(s.durationSec, isNotNull);
      }
    });
  });

  group('artist', () {
    test('artist.json: header, subscribers, sections', () {
      final page = parseArtist(loadFixture('artist.json'), 'UCtest');
      expect(page.artist.id, 'UCtest');
      expect(page.artist.title, isNotEmpty);
      expect(page.artist.thumbnail, isNotNull);
      expect(page.description, isNotNull);
      expect(page.subscribers, isNotNull);
      expect(page.sections, isNotEmpty);
      for (final s in page.sections) {
        expectWellFormed(s.items);
      }
      final top = page.sections.first;
      expect(top.items, everyElement(isA<SongItem>()));
      expect(
        page.sections.expand((s) => s.items).whereType<AlbumItem>(),
        isNotEmpty,
      );
    });
  });

  group('next', () {
    test('next.json: queue, current index, continuation, lyrics tab', () {
      final parsed = parseNext(loadFixture('next.json'));
      final next = parsed.result;
      expectWellFormed(next.items);
      expect(next.items.length, greaterThan(20));
      expect(next.currentIndex, isNotNull);
      expect(next.currentIndex, inInclusiveRange(0, next.items.length - 1));
      expect(next.continuation, isNotNull);
      expect(next.lyricsBrowseId, startsWith('MPLYt'));
      expect(next.relatedBrowseId, startsWith('MPTRt'));
      expect(next.title, isNotNull);
      expect(
        next.items.where((s) => s.durationSec != null).length,
        next.items.length,
      );
      expect(next.items.where((s) => s.artists.isNotEmpty), isNotEmpty);
    });

    test('next_continuation.json', () {
      final next = parseNext(loadFixture('next_continuation.json')).result;
      expectWellFormed(next.items);
      expect(next.continuation, isNotNull);
      expect(next.lyricsBrowseId, isNull);
    });

    test('automix preview endpoint is reported', () {
      final json = deepCopy(loadFixture('next.json'));
      final panel = json['contents']['singleColumnMusicWatchNextResultsRenderer']
          ['tabbedRenderer']['watchNextTabbedResultsRenderer']['tabs'][0]
          ['tabRenderer']['content']['musicQueueRenderer']['content']
          ['playlistPanelRenderer'];
      (panel['contents'] as List).add({
        'automixPreviewVideoRenderer': {
          'content': {
            'automixPlaylistVideoRenderer': {
              'navigationEndpoint': {
                'watchPlaylistEndpoint': {
                  'playlistId': 'RDAMVMmix',
                  'params': 'p',
                },
              },
            },
          },
        },
      });
      final parsed = parseNext(json);
      expect(parsed.automix?.playlistId, 'RDAMVMmix');
      expect(parsed.automix?.params, 'p');
    });
  });

  test('lyrics.json', () {
    final text = parseLyrics(loadFixture('lyrics.json'));
    expect(text, isNotNull);
    expect(text!.trim(), isNotEmpty);
  });

  test('sw_js_data.txt holds a visitor id', () {
    final v = InnerTube.parseSwJsData(loadFixtureText('sw_js_data.txt'));
    expect(v, startsWith('Cg'));
  });

  group('defensive', () {
    test('empty and malformed answers give empty pages, never throw', () {
      final odd = <Map<String, dynamic>>[
        {},
        {'contents': 'nonsense'},
        {
          'contents': {
            'tabbedSearchResultsRenderer': {'tabs': 42},
          },
        },
        {'continuationContents': []},
      ];
      for (final json in odd) {
        expect(parseHome(json).sections, isEmpty);
        expect(parseHomeContinuation(json).sections, isEmpty);
        expect(parseSearchSummary(json).shelves, isEmpty);
        expect(parseSearch(json).items, isEmpty);
        expect(parseSearchContinuation(json).items, isEmpty);
        expect(parseSuggestions(json), isEmpty);
        expect(parseNext(json).result.items, isEmpty);
        expect(parseLyrics(json), isNull);
        expect(parsePlaylistContinuation(json, 'x').songs, isEmpty);
      }
    });

    test('pages without a title fail with a FormatException', () {
      expect(() => parseAlbum({}, 'MPREb_x'), throwsFormatException);
      expect(() => parsePlaylist({}, 'PLx'), throwsFormatException);
      expect(() => parseArtist({}, 'UCx'), throwsFormatException);
    });

    test('one bad item is dropped, the rest of the page survives', () {
      final json = deepCopy(loadFixture('search_songs.json'));
      final rows = json['contents']['tabbedSearchResultsRenderer']['tabs'][0]
          ['tabRenderer']['content']['sectionListRenderer']['contents'][0]
          ['musicShelfRenderer']['contents'] as List;
      final before = parseSearch(json).items.length;
      rows[0]['musicResponsiveListItemRenderer']['flexColumns'] = 'broken';
      rows[1]['musicResponsiveListItemRenderer']['playlistItemData'] = 7;
      rows.insert(2, 'not a map');
      rows.insert(3, {'musicResponsiveListItemRenderer': 'not a map'});
      final after = parseSearch(json).items.length;
      expect(after, before - 2);
    });

    test('a broken queue entry does not hide the others', () {
      final json = deepCopy(loadFixture('next.json'));
      final panel = json['contents']['singleColumnMusicWatchNextResultsRenderer']
          ['tabbedRenderer']['watchNextTabbedResultsRenderer']['tabs'][0]
          ['tabRenderer']['content']['musicQueueRenderer']['content']
          ['playlistPanelRenderer'];
      final contents = panel['contents'] as List;
      final before = parseNext(json).result.items.length;
      contents[1]['playlistPanelVideoRenderer']['title'] = {'runs': 'x'};
      expect(parseNext(json).result.items.length, before - 1);
    });
  });
}
