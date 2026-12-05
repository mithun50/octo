import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/artwork_color.dart';
import 'package:octo/core/design/theme.dart';
import 'package:octo/features/music/widgets/accent.dart';
import 'package:octo/features/music/widgets/art.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/innertube/innertube.dart';
import 'package:octo/music/innertube/parsers.dart';
import 'package:octo/music/models.dart';
import 'package:octo/music/music_providers.dart';
import 'package:octo/music/music_repository.dart';
import 'package:octo/playback/playback_providers.dart';

import '../../music/fixture_loader.dart';

final _json = <String, Map<String, dynamic>>{};

/// A recorded InnerTube answer from test/music/fixtures, decoded once per run.
Map<String, dynamic> fixture(String name) => _json.putIfAbsent(name, () => loadFixture(name));

/// A [MusicRepository] that answers from the recorded fixtures and logs every call.
class FakeMusicRepository extends MusicRepository {
  FakeMusicRepository() : super(InnerTube(dio: Dio()));

  final calls = <String>[];

  /// Every call fails as if there were no connection.
  bool offline = false;

  /// Calls that fail as if there were no connection, by the logged name prefix.
  final failing = <String>{};

  /// Songs continuations answer with this token (null ends the list).
  String? songsContinuationToken = 'next-songs';

  void _log(String call) {
    calls.add(call);
    if (offline || failing.any(call.startsWith)) {
      throw DioException(requestOptions: RequestOptions(path: '/'), type: DioExceptionType.connectionError);
    }
  }

  @override
  Future<HomePage> home({String? continuation, String? params}) async {
    if (continuation != null) {
      _log('home:continuation');
      final page = parseHomeContinuation(fixture('home_continuation.json'));
      return HomePage(sections: page.sections);
    }
    if (params != null) {
      _log('home:chip:$params');
      final base = parseHome(fixture('home.json'));
      return HomePage(sections: [HomeSection(title: 'Chip mix', items: base.sections.first.items)]);
    }
    _log('home');
    return parseHome(fixture('home.json'));
  }

  @override
  Future<List<HomeSection>> charts() async {
    _log('charts');
    return parseCharts(fixture('charts.json'));
  }

  @override
  Future<List<String>> suggestions(String query) async {
    _log('suggestions:$query');
    return parseSuggestions(fixture('suggestions.json'));
  }

  @override
  Future<SearchSummary> searchSummary(String query) async {
    _log('summary:$query');
    return parseSearchSummary(fixture('search_summary.json'));
  }

  @override
  Future<SearchPage> search(String query, SearchFilter filter, {String? continuation}) async {
    if (continuation != null) {
      _log('search:${filter.name}:continuation');
      final page = parseSearchContinuation(fixture('search_songs_continuation.json'));
      return SearchPage(items: page.items, continuation: songsContinuationToken);
    }
    _log('search:${filter.name}');
    final name = switch (filter) {
      SearchFilter.songs => 'search_songs.json',
      SearchFilter.videos => 'search_videos.json',
      SearchFilter.albums => 'search_albums.json',
      SearchFilter.artists => 'search_artists.json',
      SearchFilter.featuredPlaylists || SearchFilter.communityPlaylists => 'search_playlists.json',
    };
    return parseSearch(fixture(name));
  }

  @override
  Future<AlbumPage> album(String browseId) async {
    _log('album:$browseId');
    return parseAlbum(fixture('album.json'), browseId);
  }

  @override
  Future<PlaylistPage> playlist(String playlistId, {String? continuation}) async {
    if (continuation != null) {
      _log('playlist:$playlistId:continuation');
      return parsePlaylistContinuation(fixture('playlist_continuation.json'), playlistId);
    }
    _log('playlist:$playlistId');
    return parsePlaylist(fixture('playlist.json'), playlistId);
  }

  @override
  Future<ArtistPage> artist(String channelId) async {
    _log('artist:$channelId');
    return parseArtist(fixture('artist.json'), channelId);
  }

  @override
  Future<NextResult> next(String videoId, {String? playlistId, String? params, String? continuation}) async {
    _log('next:$videoId');
    return parseNext(fixture('next.json')).result;
  }
}

/// Records what the pages ask the player to do.
class FakePlayerActions implements PlayerActions {
  final calls = <String>[];
  List<SongItem>? queue;
  int? index;
  SongItem? radio;
  bool? shuffle;
  final queued = <SongItem>[];
  final playNext = <SongItem>[];

  @override
  Future<void> playQueue(List<SongItem> songs, int index) async {
    calls.add('playQueue');
    queue = songs;
    this.index = index;
  }

  @override
  Future<void> playRadio(SongItem seed) async {
    calls.add('playRadio');
    radio = seed;
  }

  @override
  Future<void> setShuffle(bool enabled) async {
    calls.add('setShuffle');
    shuffle = enabled;
  }

  @override
  Future<bool> addNext(SongItem song) async {
    calls.add('addNext');
    playNext.add(song);
    return true;
  }

  @override
  Future<bool> addToQueue(SongItem song) async {
    calls.add('addToQueue');
    queued.add(song);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A phone-sized surface (the reference device: 1080x2400 at 2.625).
void usePhoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

/// Pumps [page] with the fakes, an in-memory library ([library] can fill it first) and no
/// network images. Returns the container to read providers from.
Future<ProviderContainer> pumpMusicPage(
  WidgetTester tester,
  Widget page, {
  FakeMusicRepository? repo,
  FakePlayerActions? player,
  void Function(LibraryStore store)? library,
  List<Override> overrides = const [],
}) async {
  LibraryStore.inMemory = true;
  Art.debugDisableNetwork = true;
  usePhoneSurface(tester);
  final container = ProviderContainer(
    overrides: [
      musicRepositoryProvider.overrideWithValue(repo ?? FakeMusicRepository()),
      playerActionsProvider.overrideWithValue(player ?? FakePlayerActions()),
      nowPlayingStreamProvider.overrideWith((ref) => Stream.value(NowPlaying.idle)),
      artworkColorsLoaderProvider.overrideWithValue((_) => SynchronousFuture(ArtworkColors.fallback)),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  library?.call(container.read(libraryProvider.notifier));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: octoTheme(),
        home: Scaffold(backgroundColor: Colors.black, body: page),
      ),
    ),
  );
  return container;
}

/// Pumps frames for [total], in 50 ms steps (pages run tickers, so pumpAndSettle would wait on
/// the bones' wave forever).
Future<void> pumpFor(WidgetTester tester, Duration total) async {
  const step = Duration(milliseconds: 50);
  var elapsed = Duration.zero;
  while (elapsed < total) {
    await tester.pump(step);
    elapsed += step;
  }
}

/// A few songs from the recorded radio, for filling the library.
List<SongItem> fixtureSongs() => parseNext(fixture('next.json')).result.items;
