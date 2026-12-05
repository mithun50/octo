/// Parsers that turn decoded InnerTube JSON into the models in
/// `models.dart`.
///
/// Each renderer-level parser is a port of the matching Kotlin in
/// mochy:providers/innertube/src/main/kotlin/com/music/innertube/pages/ and
/// its JSON paths are quoted in the doc comments. The Kotlin parsers return
/// null whenever a field they declared non-null is missing; these keep the
/// fields Octo really needs (id and title) mandatory and treat the rest as
/// optional, so a missing thumbnail or menu does not hide a playable song.
///
/// Every item parser is wrapped so that an unexpected shape drops that one
/// item instead of throwing: a page never fails because of a single entry.
library;

import 'dart:convert' show base64;

import '../models.dart';
import 'json_path.dart';

typedef Json = Map<String, dynamic>;

// ---------------------------------------------------------------------------
// Runs, separators, durations

/// The separator run between segments of a subtitle ("Song", " • ", "Artist").
const String runSeparator = ' \u2022 ';

const String _pageTypeAlbum = 'MUSIC_PAGE_TYPE_ALBUM';
const String _pageTypeAudiobook = 'MUSIC_PAGE_TYPE_AUDIOBOOK';
const String _pageTypePlaylist = 'MUSIC_PAGE_TYPE_PLAYLIST';
const String _pageTypeArtist = 'MUSIC_PAGE_TYPE_ARTIST';
const String _pageTypeLibraryArtist = 'MUSIC_PAGE_TYPE_LIBRARY_ARTIST';
const String _videoTypeAtv = 'MUSIC_VIDEO_TYPE_ATV';
const String _explicitBadge = 'MUSIC_EXPLICIT_BADGE';

/// Podcasts are not music: shows and episodes are dropped wherever they turn up (home shelves,
/// quick picks, search, queues). Shows open `MPSP...` pages, episodes `MPED...` pages and play
/// as `MUSIC_VIDEO_TYPE_PODCAST_EPISODE` (seen in home_podcasts.json and search_summary.json).
const Set<String> _podcastPageTypes = {
  'MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE',
  'MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE',
};
const String _videoTypePodcastEpisode = 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE';

/// Titles Mochy uses when YouTube sends a shelf without one
/// (YouTubeConstants.kt).
const String defaultTopResultTitle = 'Top result';
const String defaultOtherResultsTitle = 'Other';

final RegExp _durationPattern = RegExp(r'^(?:(\d+)[:.])?(\d+)[:.](\d{2})$');
final RegExp _timestampPattern = RegExp(r'^\d{1,2}[:.]\d{2}([:.]\d{2})?$');
final RegExp _cleanPattern = RegExp('[&,]');
final RegExp _yearPattern = RegExp(r'^\d{4}$');

/// Parses "3:45", "1:02:03" or "3.45" (some locales use a dot) to seconds
/// (mochy:.../utils/Utils.kt `String.parseTime`). Only ASCII digits are
/// accepted.
int? parseDuration(String? text) {
  if (text == null) return null;
  final m = _durationPattern.firstMatch(text.trim());
  if (m == null) return null;
  final hours = int.tryParse(m.group(1) ?? '') ?? 0;
  final minutes = int.tryParse(m.group(2)!);
  final seconds = int.tryParse(m.group(3)!);
  if (minutes == null || seconds == null) return null;
  return hours * 3600 + minutes * 60 + seconds;
}

/// Whether [text] reads like a duration (Runs.kt `looksLikeTimestamp`).
bool looksLikeTimestamp(String text) =>
    _timestampPattern.hasMatch(text.trim());

/// The `runs` of a `Runs` object (`{runs: [...]}`), map entries only.
List<Json> runsOf(Object? runsObject) =>
    jMaps(runsObject, const ['runs']).toList();

String? _runText(Json run) => jStr(run, const ['text']);

String? _firstText(Object? runsObject) {
  final runs = runsOf(runsObject);
  return runs.isEmpty ? null : _runText(runs.first);
}

String? _lastText(Object? runsObject) {
  final runs = runsOf(runsObject);
  return runs.isEmpty ? null : _runText(runs.last);
}

String? _joinedText(Object? runsObject) {
  final runs = runsOf(runsObject);
  if (runs.isEmpty) return null;
  return runs.map((r) => _runText(r) ?? '').join();
}

/// Splits runs at the " • " separators (Runs.kt `splitBySeparator`). Always
/// returns at least one (possibly empty) segment.
List<List<Json>> splitBySeparator(List<Json> runs) {
  final res = <List<Json>>[];
  var tmp = <Json>[];
  for (final run in runs) {
    if (_runText(run) == runSeparator) {
      res.add(tmp);
      tmp = <Json>[];
    } else {
      tmp.add(run);
    }
  }
  res.add(tmp);
  return res;
}

/// Drops a leading type label ("Song", "Video") from the segments, keeping
/// them when the first run links somewhere or lists several names
/// (Runs.kt `clean`).
List<List<Json>> _clean(List<List<Json>> segments) {
  if (segments.isEmpty || segments.first.isEmpty) return segments;
  final first = segments.first.first;
  if (first['navigationEndpoint'] != null) return segments;
  final text = _runText(first);
  if (text == null || text.contains(_cleanPattern)) return segments;
  return segments.sublist(1);
}

/// Every other element starting at the first: the names between " & " and
/// ", " runs (Runs.kt `oddElements`).
List<T> oddElements<T>(List<T> list) => [
  for (var i = 0; i < list.length; i += 2) list[i],
];

List<Json> _segment(List<List<Json>> segments, int index) =>
    index >= 0 && index < segments.length ? segments[index] : const [];

// ---------------------------------------------------------------------------
// Endpoints, thumbnails, badges

Json? _browseEndpoint(Object? nav) => jMap(nav, const ['browseEndpoint']);

String? _browseId(Object? nav) => jStr(nav, const ['browseEndpoint', 'browseId']);

String? _pageType(Object? nav) => jStr(nav, const [
  'browseEndpoint',
  'browseEndpointContextSupportedConfigs',
  'browseEndpointContextMusicConfig',
  'pageType',
]);

Json? _anyWatchEndpoint(Object? nav) =>
    jMap(nav, const ['watchEndpoint']) ??
    jMap(nav, const ['watchPlaylistEndpoint']);

String? _musicVideoType(Object? nav) =>
    jStr(_anyWatchEndpoint(nav), const [
      'watchEndpointMusicSupportedConfigs',
      'watchEndpointMusicConfig',
      'musicVideoType',
    ]);

/// YTItem.kt `isVideoSong`: anything with a video type other than ATV.
bool _isVideoType(String? type) => type != null && type != _videoTypeAtv;

bool _isArtistPage(String? pageType) =>
    pageType == _pageTypeArtist || pageType == _pageTypeLibraryArtist;

bool _isAlbumPage(String? pageType) =>
    pageType == _pageTypeAlbum || pageType == _pageTypeAudiobook;

/// Whether the endpoint [nav] opens or plays a podcast show or episode.
bool _isPodcastEndpoint(Object? nav) {
  if (nav == null) return false;
  if (_podcastPageTypes.contains(_pageType(nav))) return true;
  final browseId = _browseId(nav) ?? '';
  if (browseId.startsWith('MPSP') || browseId.startsWith('MPED')) return true;
  return _musicVideoType(nav) == _videoTypePodcastEpisode;
}

/// The play button endpoint inside a thumbnail overlay, under either overlay key.
Object? _overlayPlayEndpoint(Json r) =>
    jAt(r, const [
      'overlay',
      'musicItemThumbnailOverlayRenderer',
      'content',
      'musicPlayButtonRenderer',
      'playNavigationEndpoint',
    ]) ??
    jAt(r, const [
      'thumbnailOverlay',
      'musicItemThumbnailOverlayRenderer',
      'content',
      'musicPlayButtonRenderer',
      'playNavigationEndpoint',
    ]);

/// Whether a shelf entry (any renderer) is a podcast show or episode: by where it goes, where
/// its play button goes, or where its title links.
bool isPodcastEntry(Json entry) {
  for (final r in entry.values) {
    if (r is! Map) continue;
    final m = r.cast<String, dynamic>();
    if (_isPodcastEndpoint(m['navigationEndpoint']) ||
        _isPodcastEndpoint(m['onTap']) ||
        _isPodcastEndpoint(_overlayPlayEndpoint(m))) {
      return true;
    }
    for (final run in runsOf(m['title'])) {
      if (_isPodcastEndpoint(run['navigationEndpoint'])) return true;
    }
    for (final col in _flexColumns(m)) {
      for (final run in runsOf(col['text'])) {
        if (_isPodcastEndpoint(run['navigationEndpoint'])) return true;
      }
    }
  }
  return false;
}

/// [isPodcastEntry] for a renderer already unwrapped (`musicResponsiveListItemRenderer`...).
bool _isPodcastRenderer(Json r) => isPodcastEntry({'r': r});

bool _hasExplicitBadge(Object? badges) => jMaps(badges).any(
  (b) =>
      jStr(b, const ['musicInlineBadgeRenderer', 'icon', 'iconType']) ==
      _explicitBadge,
);

/// The last (largest) url of a `Thumbnails` object (`{thumbnails: [...]}`).
String? _lastThumbnailUrl(Object? thumbnails) {
  final list = jMaps(thumbnails, const ['thumbnails']).toList();
  for (var i = list.length - 1; i >= 0; i--) {
    final url = jStr(list[i], const ['url']);
    if (url != null && url.isNotEmpty) {
      return url.startsWith('//') ? 'https:$url' : url;
    }
  }
  return null;
}

/// ThumbnailRenderer.kt `musicThumbnailRenderer.getThumbnailUrl()`, which
/// also accepts `croppedSquareThumbnailRenderer`.
String? _thumbnailOf(Object? thumbnailRenderer) {
  final r =
      jMap(thumbnailRenderer, const ['musicThumbnailRenderer']) ??
      jMap(thumbnailRenderer, const ['croppedSquareThumbnailRenderer']);
  return _lastThumbnailUrl(jAt(r, const ['thumbnail']));
}

ArtistRef? _artistRef(Json run) {
  final name = _runText(run);
  if (name == null || name.trim().isEmpty) return null;
  return ArtistRef(name, _browseId(run['navigationEndpoint']));
}

List<ArtistRef> _artistRefs(Iterable<Json> runs) => [
  for (final r in runs) ?_artistRef(r),
];

AlbumRef? _albumRefIfLinked(Json? run) {
  if (run == null) return null;
  final id = _browseId(run['navigationEndpoint']);
  final name = _runText(run);
  if (id == null || id.isEmpty || name == null) return null;
  return AlbumRef(name, id);
}

String? _yearOf(String? text) {
  if (text == null) return null;
  final t = text.trim();
  return _yearPattern.hasMatch(t) ? t : null;
}

String _stripVl(String id) => id.startsWith('VL') ? id.substring(2) : id;

bool _nonEmpty(String? s) => s != null && s.isNotEmpty;

/// Runs [parse] and turns any exception or type error into null, so one odd
/// item never breaks a page.
T? _safe<T>(T? Function() parse) {
  try {
    return parse();
  } catch (_) {
    return null;
  }
}

List<T> _distinctById<T extends YTItem>(Iterable<T> items) {
  final seen = <String>{};
  return [
    for (final item in items)
      if (seen.add(item.id)) item,
  ];
}

// ---------------------------------------------------------------------------
// Continuations

/// `continuations[0].nextContinuationData.continuation` (also
/// `nextRadioContinuationData`), Continuation.kt `getContinuation`.
String? continuationFrom(Object? continuations) {
  final first = jMap(continuations, const [0]);
  final token =
      jStr(first, const ['nextContinuationData', 'continuation']) ??
      jStr(first, const ['nextRadioContinuationData', 'continuation']);
  return _nonEmpty(token) ? token : null;
}

/// The token of the first `continuationItemRenderer` in a contents list,
/// MusicShelfRenderer.kt `List<Content>.getContinuation`.
String? continuationItemToken(Object? contents) {
  for (final c in jMaps(contents)) {
    final cir = jMap(c, const ['continuationItemRenderer']);
    if (cir == null) continue;
    final token = jStr(cir, const [
      'continuationEndpoint',
      'continuationCommand',
      'token',
    ]);
    if (_nonEmpty(token)) return token;
  }
  return null;
}

// ---------------------------------------------------------------------------
// musicResponsiveListItemRenderer

/// The flex columns' inner renderers (`musicResponsiveListItemFlexColumnRenderer`).
List<Json> _flexColumns(Json r) => [
  for (final c in jMaps(r, const ['flexColumns']))
    jMap(c, const ['musicResponsiveListItemFlexColumnRenderer']) ??
        jMap(c, const ['musicResponsiveListItemFixedColumnRenderer']) ??
        const <String, dynamic>{},
];

/// The fixed columns, read under either renderer name (Mochy's FlexColumn
/// has `@JsonNames("musicResponsiveListItemFixedColumnRenderer")`).
List<Json> _fixedColumns(Json r) => [
  for (final c in jMaps(r, const ['fixedColumns']))
    jMap(c, const ['musicResponsiveListItemFixedColumnRenderer']) ??
        jMap(c, const ['musicResponsiveListItemFlexColumnRenderer']) ??
        const <String, dynamic>{},
];

Object? _flexText(Json r, int index) {
  final cols = _flexColumns(r);
  if (index < 0) index = cols.length + index;
  if (index < 0 || index >= cols.length) return null;
  return cols[index]['text'];
}

String? _listItemTitle(Json r) => _firstText(_flexText(r, 0));

String? _listItemVideoId(Json r) =>
    jStr(r, const ['playlistItemData', 'videoId']);

Object? _listItemPlayEndpoint(Json r) => jAt(r, const [
  'overlay',
  'musicItemThumbnailOverlayRenderer',
  'content',
  'musicPlayButtonRenderer',
  'playNavigationEndpoint',
]);

/// MusicResponsiveListItemRenderer.kt `musicVideoType`.
String? _listItemVideoType(Json r) =>
    _musicVideoType(_listItemPlayEndpoint(r)) ??
    _musicVideoType(r['navigationEndpoint']);

/// MusicResponsiveListItemRenderer.kt `isSong`: no navigation endpoint, or a
/// watch endpoint.
bool _listItemIsSong(Json r) {
  final nav = r['navigationEndpoint'];
  if (nav == null) return true;
  return jMap(nav, const ['watchEndpoint']) != null ||
      jMap(nav, const ['watchPlaylistEndpoint']) != null;
}

String? _listItemDuration(Json r) {
  final fixed = _fixedColumns(r);
  return fixed.isEmpty ? null : _firstText(fixed.first['text']);
}

/// PageHelper.kt `extractRuns`: runs anywhere in the flex columns whose
/// video type or page type contains [typeLike].
List<Json> _extractRuns(Json r, String typeLike) {
  final out = <Json>[];
  for (final col in _flexColumns(r)) {
    for (final run in runsOf(col['text'])) {
      final nav = run['navigationEndpoint'];
      final type = jStr(nav, const [
            'watchEndpoint',
            'watchEndpointMusicSupportedConfigs',
            'watchEndpointMusicConfig',
            'musicVideoType',
          ]) ??
          _pageType(nav);
      if (type != null && type.contains(typeLike)) out.add(run);
    }
  }
  return out;
}

/// SearchSummaryPage.kt `songArtists`: the segment that links to an artist
/// (never a timestamp), or the card's own artist when there is none.
List<ArtistRef> _songArtists(
  List<List<Json>> segments,
  ArtistRef? fallback,
) {
  List<Json>? linked;
  for (final seg in segments) {
    if (seg.any((run) => _isArtistPage(_pageType(run['navigationEndpoint'])))) {
      linked = seg;
      break;
    }
  }
  if (linked == null && fallback != null) return [fallback];
  final segment = linked ?? (segments.isEmpty ? const <Json>[] : segments.first);
  return _artistRefs(
    oddElements(segment).where((run) => !looksLikeTimestamp(_runText(run) ?? '')),
  );
}

/// SearchSummaryPage.kt `fromMusicResponsiveListItemRenderer`: list items in
/// the search summary, where the second line starts with the item type
/// ("Song • Daft Punk • Random Access Memories • 5:37").
///
/// Paths: `flexColumns[0..2].musicResponsiveListItemFlexColumnRenderer.text.runs`,
/// `playlistItemData.videoId`, `navigationEndpoint.browseEndpoint.browseId`,
/// `overlay.musicItemThumbnailOverlayRenderer.content.musicPlayButtonRenderer.playNavigationEndpoint`,
/// `thumbnail.musicThumbnailRenderer.thumbnail.thumbnails[-1].url`, `badges`.
YTItem? summaryListItem(Json r, {ArtistRef? fallbackArtist}) => _safe(() {
  if (_isPodcastRenderer(r)) return null;
  final second = _flexText(r, 1);
  if (second == null) return null;
  final secondaryLine = splitBySeparator(runsOf(second));
  final third = _flexText(r, 2);
  final thirdLine = third == null
      ? const <List<Json>>[]
      : splitBySeparator(runsOf(third));
  final listRun = _clean([...secondaryLine, ...thirdLine]);
  final title = _listItemTitle(r);
  if (!_nonEmpty(title)) return null;
  final nav = r['navigationEndpoint'];
  final pageType = _pageType(nav);
  final thumbnail = _thumbnailOf(r['thumbnail']);

  if (_listItemIsSong(r)) {
    final id = _listItemVideoId(r);
    if (!_nonEmpty(id)) return null;
    final videoType = _listItemVideoType(r);
    return SongItem(
      id: id!,
      title: title!,
      artists: _songArtists(listRun, fallbackArtist),
      album: _albumRefIfLinked(
        listRun.length > 1 && listRun[1].isNotEmpty ? listRun[1].first : null,
      ),
      durationSec: parseDuration(
        secondaryLine.last.isEmpty ? null : _runText(secondaryLine.last.first),
      ),
      thumbnail: thumbnail,
      explicit: _hasExplicitBadge(r['badges']),
      isVideo: _isVideoType(videoType),
    );
  }
  if (_isArtistPage(pageType)) {
    final id = _browseId(nav);
    if (!_nonEmpty(id)) return null;
    return ArtistItem(id: id!, title: title!, thumbnail: thumbnail);
  }
  if (_isAlbumPage(pageType)) {
    final id = _browseId(nav);
    if (!_nonEmpty(id)) return null;
    final year = _segment(secondaryLine, 2);
    return AlbumItem(
      id: id!,
      title: title!,
      playlistId: jStr(_listItemPlayEndpoint(r), const [
        'watchPlaylistEndpoint',
        'playlistId',
      ]),
      artists: _artistRefs(oddElements(_segment(secondaryLine, 1))),
      year: _yearOf(year.isEmpty ? null : _runText(year.first)),
      thumbnail: thumbnail,
      explicit: _hasExplicitBadge(r['badges']),
    );
  }
  if (pageType == _pageTypePlaylist) {
    final id = _browseId(nav);
    if (!_nonEmpty(id)) return null;
    final author = _segment(secondaryLine, 1);
    return PlaylistItem(
      id: _stripVl(id!),
      title: title!,
      author: author.isEmpty ? null : _runText(author.first),
      songCountText: _lastText(second),
      thumbnail: thumbnail,
    );
  }
  return null;
});

/// SearchPage.kt `toYTItem`: list items of a filtered search, whose second
/// line has no type label ("Daft Punk • Random Access Memories • 5:37").
YTItem? filteredSearchItem(Json r) => _safe(() {
  if (_isPodcastRenderer(r)) return null;
  final second = _flexText(r, 1);
  if (second == null) return null;
  final secondaryLine = splitBySeparator(runsOf(second));
  final title = _listItemTitle(r);
  if (!_nonEmpty(title)) return null;
  final nav = r['navigationEndpoint'];
  final pageType = _pageType(nav);
  final thumbnail = _thumbnailOf(r['thumbnail']);

  if (_listItemIsSong(r)) {
    final id = _listItemVideoId(r);
    if (!_nonEmpty(id)) return null;
    final albumSeg = _segment(secondaryLine, 1);
    return SongItem(
      id: id!,
      title: title!,
      artists: _artistRefs(oddElements(secondaryLine.first)),
      album: _albumRefIfLinked(albumSeg.isEmpty ? null : albumSeg.first),
      durationSec: parseDuration(
        secondaryLine.last.isEmpty ? null : _runText(secondaryLine.last.first),
      ),
      thumbnail: thumbnail,
      explicit: _hasExplicitBadge(r['badges']),
      isVideo: _isVideoType(_listItemVideoType(r)),
    );
  }
  if (_isArtistPage(pageType)) {
    final id = _browseId(nav);
    if (!_nonEmpty(id)) return null;
    return ArtistItem(id: id!, title: title!, thumbnail: thumbnail);
  }
  if (_isAlbumPage(pageType)) {
    final id = _browseId(nav);
    if (!_nonEmpty(id)) return null;
    final year = _segment(secondaryLine, 2);
    return AlbumItem(
      id: id!,
      title: title!,
      playlistId: jStr(
        _anyWatchEndpoint(_listItemPlayEndpoint(r)),
        const ['playlistId'],
      ),
      artists: _artistRefs(oddElements(_segment(secondaryLine, 1))),
      year: _yearOf(year.isEmpty ? null : _runText(year.first)),
      thumbnail: thumbnail,
      explicit: _hasExplicitBadge(r['badges']),
    );
  }
  if (pageType == _pageTypePlaylist) {
    final id = _browseId(nav);
    if (!_nonEmpty(id)) return null;
    final author = secondaryLine.first;
    return PlaylistItem(
      id: _stripVl(id!),
      title: title!,
      author: author.isEmpty ? null : _runText(author.first),
      songCountText: _lastText(second),
      thumbnail: thumbnail,
    );
  }
  return null;
});

/// AlbumPage.kt `getSong`: an album track. The title is the run that links
/// to a video, the artists are the runs that link to artist pages (falling
/// back to the album's), and the duration is `fixedColumns[0]`.
SongItem? albumTrack(Json r, AlbumItem? album) => _safe(() {
  final id = _listItemVideoId(r);
  if (!_nonEmpty(id)) return null;
  final titleRuns = _extractRuns(r, 'MUSIC_VIDEO');
  final title = titleRuns.isNotEmpty
      ? _runText(titleRuns.first)
      : _listItemTitle(r);
  if (!_nonEmpty(title)) return null;
  var artists = _artistRefs(_extractRuns(r, _pageTypeArtist));
  if (artists.isEmpty) artists = album?.artists ?? const [];
  AlbumRef? albumRef;
  if (album != null) {
    albumRef = AlbumRef(album.title, album.id);
  } else {
    final runs = runsOf(_flexText(r, 2));
    albumRef = _albumRefIfLinked(runs.isEmpty ? null : runs.first);
  }
  return SongItem(
    id: id!,
    title: title!,
    artists: artists,
    album: albumRef,
    durationSec: parseDuration(_listItemDuration(r)),
    thumbnail: _thumbnailOf(r['thumbnail']) ?? album?.thumbnail,
    explicit: _hasExplicitBadge(r['badges']),
    isVideo: _isVideoType(_listItemVideoType(r)),
  );
});

/// PlaylistPage.kt `fromMusicResponsiveListItemRenderer`: a playlist track.
/// Artists are the first segment of `flexColumns[1]`, the album is the first
/// run of `flexColumns[2]` when it links somewhere, the duration is
/// `fixedColumns[0]` and `playlistItemData.playlistSetVideoId` is kept.
SongItem? playlistTrack(Json r) => _safe(() {
  if (_isPodcastRenderer(r)) return null;
  final id = _listItemVideoId(r);
  if (!_nonEmpty(id)) return null;
  final title = _listItemTitle(r);
  if (!_nonEmpty(title)) return null;
  final secondary = splitBySeparator(runsOf(_flexText(r, 1)));
  final albumRuns = runsOf(_flexText(r, 2));
  return SongItem(
    id: id!,
    title: title!,
    artists: _artistRefs(
      oddElements(secondary.first),
    ).where((a) => !looksLikeTimestamp(a.name)).toList(),
    album: _albumRefIfLinked(albumRuns.isEmpty ? null : albumRuns.first),
    durationSec: parseDuration(_listItemDuration(r)),
    thumbnail: _thumbnailOf(r['thumbnail']),
    explicit: _hasExplicitBadge(r['badges']),
    isVideo: _isVideoType(_listItemVideoType(r)),
    setVideoId: jStr(r, const ['playlistItemData', 'playlistSetVideoId']),
  );
});

/// ArtistPage.kt `fromMusicResponsiveListItemRenderer`: an artist's top
/// songs. The album is the first run of the last flex column.
SongItem? artistTrack(Json r) => _safe(() {
  final id = _listItemVideoId(r);
  if (!_nonEmpty(id)) return null;
  final title = _listItemTitle(r);
  if (!_nonEmpty(title)) return null;
  final secondary = splitBySeparator(runsOf(_flexText(r, 1)));
  final albumRuns = runsOf(_flexText(r, -1));
  return SongItem(
    id: id!,
    title: title!,
    artists: _artistRefs(oddElements(secondary.first)),
    album: _flexColumns(r).length > 1
        ? _albumRefIfLinked(albumRuns.isEmpty ? null : albumRuns.first)
        : null,
    durationSec: parseDuration(_listItemDuration(r)),
    thumbnail: _thumbnailOf(r['thumbnail']),
    explicit: _hasExplicitBadge(r['badges']),
    isVideo: _isVideoType(_listItemVideoType(r)),
  );
});

// ---------------------------------------------------------------------------
// musicTwoRowItemRenderer

/// MusicTwoRowItemRenderer.kt `musicVideoType`.
String? _twoRowVideoType(Json r) =>
    _musicVideoType(
      jAt(r, const [
        'thumbnailOverlay',
        'musicItemThumbnailOverlayRenderer',
        'content',
        'musicPlayButtonRenderer',
        'playNavigationEndpoint',
      ]),
    ) ??
    _musicVideoType(r['navigationEndpoint']);

/// A carousel tile. Port of HomePage.kt / ArtistPage.kt
/// `fromMusicTwoRowItemRenderer` (the two differ only in how a song's
/// artists are picked, see [artistPage]).
///
/// Paths: `title.runs`, `subtitle.runs`, `subtitleBadges`,
/// `navigationEndpoint.watchEndpoint.videoId` / `.browseEndpoint.browseId`,
/// `thumbnailRenderer.musicThumbnailRenderer.thumbnail.thumbnails[-1].url`,
/// `thumbnailOverlay.musicItemThumbnailOverlayRenderer.content.musicPlayButtonRenderer.playNavigationEndpoint.watchPlaylistEndpoint.playlistId`.
YTItem? twoRowItem(Json r, {bool artistPage = false}) => _safe(() {
  if (_isPodcastRenderer(r)) return null;
  final nav = r['navigationEndpoint'];
  final title = _firstText(r['title']);
  if (!_nonEmpty(title)) return null;
  final thumbnail = _thumbnailOf(r['thumbnailRenderer']);
  final subtitleRuns = runsOf(r['subtitle']);
  final explicit = _hasExplicitBadge(r['subtitleBadges']);

  if (_anyWatchEndpoint(nav) != null) {
    final id = jStr(nav, const ['watchEndpoint', 'videoId']);
    if (!_nonEmpty(id)) return null;
    final odd = oddElements(subtitleRuns);
    final artistRuns = odd.where((run) {
      final be = _browseEndpoint(run['navigationEndpoint']);
      if (be == null) return false;
      final bid = jStr(be, const ['browseId']) ?? '';
      if (artistPage) return true;
      return bid.startsWith('UC') || !bid.startsWith('MPREb_');
    }).toList();
    var artists = _artistRefs(artistRuns);
    if (artists.isEmpty && odd.isNotEmpty) {
      final name = _runText(odd.first);
      if (_nonEmpty(name)) artists = [ArtistRef(name!)];
    }
    AlbumRef? album;
    if (!artistPage) {
      for (final run in odd) {
        final bid = _browseId(run['navigationEndpoint']);
        if (bid != null && bid.startsWith('MPREb_')) {
          album = _albumRefIfLinked(run);
          break;
        }
      }
    }
    return SongItem(
      id: id!,
      title: title!,
      artists: artists,
      album: album,
      thumbnail: thumbnail,
      explicit: explicit,
      isVideo: _isVideoType(_twoRowVideoType(r)),
    );
  }

  final pageType = _pageType(nav);
  final browseId = _browseId(nav);
  if (!_nonEmpty(browseId)) return null;

  if (_isAlbumPage(pageType)) {
    final play = jAt(r, const [
      'thumbnailOverlay',
      'musicItemThumbnailOverlayRenderer',
      'content',
      'musicPlayButtonRenderer',
      'playNavigationEndpoint',
    ]);
    return AlbumItem(
      id: browseId!,
      title: title!,
      playlistId: jStr(_anyWatchEndpoint(play), const ['playlistId']),
      // HomePage.kt drops the type label ("Album", "Single") in front.
      artists: artistPage
          ? const []
          : _artistRefs(oddElements(subtitleRuns).skip(1)),
      year: _yearOf(_lastText(r['subtitle'])),
      thumbnail: thumbnail,
      explicit: explicit,
    );
  }
  if (pageType == _pageTypePlaylist) {
    return PlaylistItem(
      id: _stripVl(browseId!),
      title: title!,
      author: _firstText(r['subtitle']),
      thumbnail: thumbnail,
    );
  }
  if (pageType == _pageTypeArtist) {
    return ArtistItem(
      id: browseId!,
      title: _lastText(r['title']) ?? title!,
      thumbnail: thumbnail,
    );
  }
  return null;
});

// ---------------------------------------------------------------------------
// playlistPanelVideoRenderer

/// NextPage.kt `fromPlaylistPanelVideoRenderer`: a queue entry.
///
/// Paths: `videoId`, `title.runs[0].text`, `longBylineText.runs` (artists •
/// album • year), `lengthText.runs[0].text`, `thumbnail.thumbnails[-1].url`,
/// `navigationEndpoint.watchEndpoint...musicVideoType`, `badges`.
SongItem? panelVideo(Json r) => _safe(() {
  if (_isPodcastEndpoint(r['navigationEndpoint'])) return null;
  final id = jStr(r, const ['videoId']) ??
      jStr(r, const ['navigationEndpoint', 'watchEndpoint', 'videoId']);
  if (!_nonEmpty(id)) return null;
  final title = _firstText(r['title']);
  if (!_nonEmpty(title)) return null;
  final byline = splitBySeparator(runsOf(r['longBylineText']));
  final albumSeg = _segment(byline, 1);
  return SongItem(
    id: id!,
    title: title!,
    artists: _artistRefs(
      oddElements(byline.first),
    ).where((a) => !looksLikeTimestamp(a.name)).toList(),
    album: _albumRefIfLinked(albumSeg.isEmpty ? null : albumSeg.first),
    durationSec: parseDuration(_firstText(r['lengthText'])),
    thumbnail: _lastThumbnailUrl(r['thumbnail']),
    explicit: _hasExplicitBadge(r['badges']),
    isVideo: _isVideoType(_musicVideoType(r['navigationEndpoint'])),
    setVideoId: jStr(r, const ['playlistSetVideoId']),
  );
});

/// The `playlistPanelVideoRenderer` of a panel entry, also inside a
/// `playlistPanelVideoWrapperRenderer` (songs that have a video
/// counterpart).
Json? _panelVideoRendererOf(Json content) =>
    jMap(content, const ['playlistPanelVideoRenderer']) ??
    jMap(content, const [
      'playlistPanelVideoWrapperRenderer',
      'primaryRenderer',
      'playlistPanelVideoRenderer',
    ]);

// ---------------------------------------------------------------------------
// musicCardShelfRenderer

/// SearchSummaryPage.kt `fromMusicCardShelfRenderer`: the top result card.
///
/// Paths: `onTap.watchEndpoint.videoId` / `onTap.browseEndpoint`,
/// `title.runs[0].text`, `subtitle.runs` (type • artists • album •
/// duration), `thumbnail.musicThumbnailRenderer`,
/// `buttons[0].buttonRenderer.command.watchPlaylistEndpoint.playlistId`.
YTItem? cardShelfItem(Json card) => _safe(() {
  if (_isPodcastEndpoint(card['onTap'])) return null;
  final onTap = card['onTap'];
  final subtitle = splitBySeparator(runsOf(card['subtitle']));
  final title = _firstText(card['title']);
  final thumbnail = _thumbnailOf(card['thumbnail']);
  final explicit = _hasExplicitBadge(card['subtitleBadges']);
  final watch = jMap(onTap, const ['watchEndpoint']);
  if (watch != null) {
    final id = jStr(watch, const ['videoId']);
    if (!_nonEmpty(id) || !_nonEmpty(title)) return null;
    final albumSeg = _segment(subtitle, 2);
    final last = subtitle.last;
    return SongItem(
      id: id!,
      title: title!,
      artists: _artistRefs(oddElements(_segment(subtitle, 1))),
      album: _albumRefIfLinked(albumSeg.isEmpty ? null : albumSeg.first),
      durationSec: parseDuration(last.isEmpty ? null : _runText(last.first)),
      thumbnail: thumbnail,
      explicit: explicit,
      isVideo: _isVideoType(_musicVideoType(onTap)),
    );
  }
  final pageType = _pageType(onTap);
  final browseId = _browseId(onTap);
  if (!_nonEmpty(browseId)) return null;
  if (pageType == _pageTypeArtist) {
    if (!_nonEmpty(title)) return null;
    return ArtistItem(id: browseId!, title: title!, thumbnail: thumbnail);
  }
  if (_isAlbumPage(pageType)) {
    if (!_nonEmpty(title)) return null;
    final buttons = jMaps(card, const ['buttons']).toList();
    final command = buttons.isEmpty
        ? null
        : jAt(buttons.first, const ['buttonRenderer', 'command']);
    return AlbumItem(
      id: browseId!,
      title: title!,
      playlistId: jStr(_anyWatchEndpoint(command), const ['playlistId']),
      artists: _artistRefs(oddElements(_segment(subtitle, 1))),
      thumbnail: thumbnail,
      explicit: explicit,
    );
  }
  if (pageType == _pageTypePlaylist) {
    final headerTitle = _joinedText(
      jAt(card, const ['header', 'musicCardShelfHeaderBasicRenderer', 'title']),
    );
    final name = _nonEmpty(title) ? title : headerTitle;
    if (!_nonEmpty(name)) return null;
    final author = _segment(subtitle, 1);
    return PlaylistItem(
      id: _stripVl(browseId!),
      title: name!,
      author: author.isNotEmpty
          ? author.map((r) => _runText(r) ?? '').join()
          : _joinedText(card['subtitle']),
      thumbnail: thumbnail,
    );
  }
  return null;
});

// ---------------------------------------------------------------------------
// Section lists

Json? _carouselOf(Json content) =>
    jMap(content, const ['musicCarouselShelfRenderer']) ??
    jMap(content, const ['musicImmersiveCarouselShelfRenderer']);

/// HomePage.kt `Section.fromMusicCarouselShelfRenderer`. Items come from
/// `musicTwoRowItemRenderer` tiles and `musicResponsiveListItemRenderer`
/// rows (the "Quick picks" grid); sections without a title or items are
/// dropped, and so are sections where half the entries or more are podcast shows or episodes
/// (the podcast entries of any other section are dropped one by one).
///
/// Paths: `header.musicCarouselShelfBasicHeaderRenderer.{title,strapline,thumbnail}`,
/// `contents[].musicTwoRowItemRenderer`, `contents[].musicResponsiveListItemRenderer`.
HomeSection? carouselSection(Json carousel, {bool artistPage = false}) =>
    _safe(() {
      final header = jMap(carousel, const [
        'header',
        'musicCarouselShelfBasicHeaderRenderer',
      ]);
      final title = _firstText(header?['title']);
      if (!_nonEmpty(title)) return null;
      final entries = jMaps(carousel, const ['contents']).toList();
      // a shelf that is mostly podcasts ("Podcasts for you", "Popular episodes") goes whole,
      // rather than as a stray music tile or two
      final podcasts = entries.where(isPodcastEntry).length;
      if (podcasts > 0 && podcasts * 2 >= entries.length) return null;
      final items = <YTItem>[];
      for (final c in entries) {
        final twoRow = jMap(c, const ['musicTwoRowItemRenderer']);
        final listItem = jMap(c, const ['musicResponsiveListItemRenderer']);
        final YTItem? item;
        if (twoRow != null) {
          item = twoRowItem(twoRow, artistPage: artistPage);
        } else if (listItem != null) {
          item = artistPage ? artistTrack(listItem) : summaryListItem(listItem);
        } else {
          item = null;
        }
        if (item != null) items.add(item);
      }
      if (items.isEmpty) return null;
      return HomeSection(
        title: title!,
        label: _firstText(header?['strapline']),
        thumbnail: _thumbnailOf(header?['thumbnail']),
        items: items,
      );
    });

/// `contents.singleColumnBrowseResultsRenderer.tabs[0].tabRenderer.content.sectionListRenderer`.
Json? _singleColumnSectionList(Json json) => jMap(json, const [
  'contents',
  'singleColumnBrowseResultsRenderer',
  'tabs',
  0,
  'tabRenderer',
  'content',
  'sectionListRenderer',
]);

/// The first tab's section list in either browse layout.
Json? _firstTabSectionList(Json json) =>
    _singleColumnSectionList(json) ??
    jMap(json, const [
      'contents',
      'twoColumnBrowseResultsRenderer',
      'tabs',
      0,
      'tabRenderer',
      'content',
      'sectionListRenderer',
    ]);

Json? _secondarySectionList(Json json) => jMap(json, const [
  'contents',
  'twoColumnBrowseResultsRenderer',
  'secondaryContents',
  'sectionListRenderer',
]);

// ---------------------------------------------------------------------------
// Home

/// YouTube.kt `home`: `browse FEmusic_home`.
///
/// Sections: `contents.singleColumnBrowseResultsRenderer.tabs[0].tabRenderer.content.sectionListRenderer.contents[].musicCarouselShelfRenderer`.
/// Chips: `...sectionListRenderer.header.chipCloudRenderer.chips[].chipCloudChipRenderer`,
/// without the Podcasts chip ([isPodcastChip]).
/// Continuation: `...sectionListRenderer.continuations`.
///
/// Podcast shows and episodes are left out of every section, and a section that is mostly
/// podcasts is left out whole ([carouselSection]).
HomePage parseHome(Json json) {
  final list = _singleColumnSectionList(json);
  final chips = <HomeChip>[];
  for (final chip in jMaps(list, const [
    'header',
    'chipCloudRenderer',
    'chips',
  ])) {
    final c = _safe(() {
      final r = jMap(chip, const ['chipCloudChipRenderer']);
      final title = _firstText(r?['text']);
      if (!_nonEmpty(title)) return null;
      return HomeChip(
        title: title!,
        params: jStr(r, const ['navigationEndpoint', 'browseEndpoint', 'params']),
      );
    });
    if (c != null && !isPodcastChip(c)) chips.add(c);
  }
  return HomePage(
    chips: chips,
    sections: _carouselSections(jList(list, const ['contents'])),
    continuation: continuationFrom(jAt(list, const ['continuations'])),
  );
}

/// YouTube.kt `homeContinuation`:
/// `continuationContents.sectionListContinuation.{contents,continuations}`.
HomePage parseHomeContinuation(Json json) {
  final cont = jMap(json, const [
    'continuationContents',
    'sectionListContinuation',
  ]);
  return HomePage(
    sections: _carouselSections(jList(cont, const ['contents'])),
    continuation: continuationFrom(jAt(cont, const ['continuations'])),
  );
}

List<HomeSection> _carouselSections(List<Object?> contents) => [
  for (final c in jMaps(contents))
    if (_carouselOf(c) case final carousel?) ?carouselSection(carousel),
];

// ---------------------------------------------------------------------------
// Home chips

/// The home feed category a chip's params select when it is the Podcasts chip. Checked on the
/// live feed in English, German, Hindi, Japanese and Portuguese: the title changes, the
/// category does not.
const int podcastChipCategory = 12;

/// The protobuf state of the category a chip selects (unselected ones are 1).
const int _chipSelected = 3;

final RegExp _podcastWord = RegExp(
  r'podcast|podkast|pódcast|पॉडकास्ट|ポッドキャスト|팟캐스트|播客|подкаст',
  caseSensitive: false,
);

/// One field of a protobuf message: its number, its wire type, and its value (an int for
/// varints, the bytes for length-delimited fields).
typedef _ProtoField = ({int number, int wire, Object value});

/// The top-level fields of the protobuf [bytes]. Throws [FormatException] on bytes that are not
/// one (only varint, 64-bit, length-delimited and 32-bit fields are known).
List<_ProtoField> _protoFields(List<int> bytes) {
  final out = <_ProtoField>[];
  var i = 0;
  int varint() {
    var result = 0;
    var shift = 0;
    while (true) {
      if (i >= bytes.length || shift > 63) throw const FormatException('truncated varint');
      final b = bytes[i++];
      result |= (b & 0x7f) << shift;
      if (b & 0x80 == 0) return result;
      shift += 7;
    }
  }

  while (i < bytes.length) {
    final key = varint();
    final number = key >> 3;
    final wire = key & 7;
    switch (wire) {
      case 0:
        out.add((number: number, wire: wire, value: varint()));
      case 1 || 5:
        final size = wire == 1 ? 8 : 4;
        if (i + size > bytes.length) throw const FormatException('truncated fixed field');
        i += size;
      case 2:
        final length = varint();
        if (length < 0 || i + length > bytes.length) throw const FormatException('truncated field');
        out.add((number: number, wire: wire, value: bytes.sublist(i, i + length)));
        i += length;
      default:
        throw FormatException('unknown wire type $wire');
    }
  }
  return out;
}

/// The category a home chip's browse [params] select, or null when they can't be read.
///
/// The params of `FEmusic_home` chips are a protobuf (base64, URL-encoded) whose field 48
/// lists every category as `{1: id, 2: state}` in field 9; the chip's own category is the one
/// in state 3 (home.json: Podcasts is `ggNCSgQIDBAD...`, category 12 selected).
int? homeChipCategory(String? params) {
  if (params == null || params.isEmpty) return null;
  try {
    final bytes = base64.decode(base64.normalize(Uri.decodeComponent(params)));
    for (final outer in _protoFields(bytes)) {
      if (outer.number != 48 || outer.value is! List<int>) continue;
      for (final category in _protoFields(outer.value as List<int>)) {
        if (category.number != 9 || category.value is! List<int>) continue;
        int? id;
        int? state;
        for (final f in _protoFields(category.value as List<int>)) {
          if (f.wire != 0) continue;
          if (f.number == 1) id = f.value as int;
          if (f.number == 2) state = f.value as int;
        }
        if (state == _chipSelected && id != null) return id;
      }
    }
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
  return null;
}

/// Whether [chip] is YouTube Music's Podcasts chip: by the category its params select, or by
/// its title when the params can't be read.
bool isPodcastChip(HomeChip chip) {
  final category = homeChipCategory(chip.params);
  if (category != null) return category == podcastChipCategory;
  return _podcastWord.hasMatch(chip.title);
}

// ---------------------------------------------------------------------------
// Charts

/// YouTube.kt `getChartsPage`: `browse FEmusic_charts`. The carousel shelves
/// ("Video charts", "Top artists"...) of the first tab; the country picker
/// shelf (`musicShelfRenderer`) is skipped.
List<HomeSection> parseCharts(Json json) =>
    _carouselSections(jList(_singleColumnSectionList(json), const ['contents']));

/// The artists of the charts' artist shelf (titled "Top artists" in English),
/// in chart order. Falls back to every artist on the page when no shelf holds
/// only artists.
List<ArtistItem> chartArtists(List<HomeSection> sections) {
  for (final s in sections) {
    if (s.items.isNotEmpty && s.items.every((i) => i is ArtistItem)) {
      return s.items.cast<ArtistItem>();
    }
  }
  return [for (final s in sections) ...s.items.whereType<ArtistItem>()];
}

// ---------------------------------------------------------------------------
// Search

Json? _searchSectionList(Json json) => jMap(json, const [
  'contents',
  'tabbedSearchResultsRenderer',
  'tabs',
  0,
  'tabRenderer',
  'content',
  'sectionListRenderer',
]);

/// YouTube.kt `searchSummary`: the unfiltered search.
///
/// From `contents.tabbedSearchResultsRenderer.tabs[0].tabRenderer.content.sectionListRenderer.contents`:
/// a `musicCardShelfRenderer` (top result plus its rows), `musicShelfRenderer`
/// shelves, and loose `itemSectionRenderer` rows, which are grouped into
/// Songs, Videos, Albums, Artists and Playlists shelves after the others.
SearchSummary parseSearchSummary(Json json) {
  final contents = jMaps(_searchSectionList(json), const ['contents']).toList();
  final shelves = <SearchShelf>[];
  for (final c in contents) {
    final card = jMap(c, const ['musicCardShelfRenderer']);
    final shelf = jMap(c, const ['musicShelfRenderer']);
    if (card != null) {
      final s = _safe(() {
        final onTap = card['onTap'];
        ArtistRef? cardArtist;
        if (_pageType(onTap) == _pageTypeArtist) {
          final name = _firstText(card['title']);
          if (_nonEmpty(name)) cardArtist = ArtistRef(name!, _browseId(onTap));
        }
        final items = _distinctById<YTItem>([
          ?cardShelfItem(card),
          for (final row in jMaps(card, const ['contents']))
            if (jMap(row, const ['musicResponsiveListItemRenderer'])
                case final r?)
              ?summaryListItem(r, fallbackArtist: cardArtist),
        ]);
        if (items.isEmpty) return null;
        return SearchShelf(
          title:
              _firstText(
                jAt(card, const [
                  'header',
                  'musicCardShelfHeaderBasicRenderer',
                  'title',
                ]),
              ) ??
              defaultTopResultTitle,
          items: items,
        );
      });
      if (s != null) shelves.add(s);
    } else if (shelf != null) {
      final items = _distinctById<YTItem>([
        for (final row in jMaps(shelf, const ['contents']))
          if (jMap(row, const ['musicResponsiveListItemRenderer'])
              case final r?)
            ?summaryListItem(r),
      ]);
      if (items.isEmpty) continue;
      shelves.add(
        SearchShelf(
          title: _firstText(shelf['title']) ?? defaultOtherResultsTitle,
          items: items,
        ),
      );
    }
  }

  final flat = <YTItem>[
    for (final c in contents)
      for (final row in jMaps(c, const ['itemSectionRenderer', 'contents']))
        if (jMap(row, const ['musicResponsiveListItemRenderer']) case final r?)
          ?summaryListItem(r),
  ];
  void group(String title, bool Function(YTItem) test) {
    final items = flat.where(test).toList();
    if (items.isNotEmpty) shelves.add(SearchShelf(title: title, items: items));
  }

  group('Songs', (i) => i is SongItem && !i.isVideo);
  group('Videos', (i) => i is SongItem && i.isVideo);
  group('Albums', (i) => i is AlbumItem);
  group('Artists', (i) => i is ArtistItem);
  group('Playlists', (i) => i is PlaylistItem);
  return SearchSummary(shelves: shelves);
}

/// YouTube.kt `search`: the first `musicShelfRenderer` of a filtered search
/// and its `continuations` (or a trailing `continuationItemRenderer`).
SearchPage parseSearch(Json json) {
  Json? shelf;
  for (final c in jMaps(_searchSectionList(json), const ['contents'])) {
    shelf = jMap(c, const ['musicShelfRenderer']);
    if (shelf != null) break;
  }
  if (shelf == null) return const SearchPage();
  final contents = jList(shelf, const ['contents']);
  return SearchPage(
    items: [
      for (final row in jMaps(contents))
        if (jMap(row, const ['musicResponsiveListItemRenderer']) case final r?)
          ?filteredSearchItem(r),
    ],
    continuation:
        continuationFrom(shelf['continuations']) ??
        continuationItemToken(contents),
  );
}

/// YouTube.kt `searchContinuation`:
/// `continuationContents.musicShelfContinuation.{contents,continuations}`;
/// no continuation once a page comes back empty.
SearchPage parseSearchContinuation(Json json) {
  final cont = jMap(json, const [
    'continuationContents',
    'musicShelfContinuation',
  ]);
  final contents = jList(cont, const ['contents']);
  final items = <YTItem>[
    for (final row in jMaps(contents))
      if (jMap(row, const ['musicResponsiveListItemRenderer']) case final r?)
        ?filteredSearchItem(r),
  ];
  return SearchPage(
    items: items,
    continuation: items.isEmpty
        ? null
        : continuationFrom(cont?['continuations']) ??
              continuationItemToken(contents),
  );
}

/// YouTube.kt `searchSuggestions`: the query suggestions in
/// `contents[0].searchSuggestionsSectionRenderer.contents[].searchSuggestionRenderer.suggestion.runs`,
/// each joined into one string. Suggestions naming podcasts are left out.
List<String> parseSuggestions(Json json) {
  final out = <String>[];
  for (final section in jMaps(json, const ['contents'])) {
    for (final c in jMaps(section, const [
      'searchSuggestionsSectionRenderer',
      'contents',
    ])) {
      final text = _joinedText(
        jAt(c, const ['searchSuggestionRenderer', 'suggestion']),
      );
      if (!_nonEmpty(text) || out.contains(text)) continue;
      // podcasts are not music: no "... podcast" suggestions either
      if (_podcastWord.hasMatch(text!)) continue;
      out.add(text);
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// Album

/// The album's description: a `musicDescriptionShelfRenderer` in the tabs,
/// then the header renderers (YouTube.kt `album` description sequence). The
/// header's `description` is read both as plain runs and wrapped in a
/// `musicDescriptionShelfRenderer`, which is how YouTube sends it now.
String? _descriptionOf(Json json, Json? responsiveHeader) {
  final candidates = <Object?>[
    for (final list in [_firstTabSectionList(json), _secondarySectionList(json)])
      for (final c in jMaps(list, const ['contents']))
        jAt(c, const ['musicDescriptionShelfRenderer', 'description']),
    jAt(json, const ['header', 'musicDetailHeaderRenderer', 'description']),
    jAt(json, const ['header', 'musicImmersiveHeaderRenderer', 'description']),
    jAt(responsiveHeader, const ['description']),
    jAt(responsiveHeader, const [
      'description',
      'musicDescriptionShelfRenderer',
      'description',
    ]),
  ];
  for (final runs in candidates) {
    final text = _joinedText(runs);
    if (_nonEmpty(text)) return text;
  }
  return null;
}

Json? _responsiveHeaderOf(Json json) {
  final first = jMap(_firstTabSectionList(json), const ['contents', 0]);
  return jMap(first, const ['musicResponsiveHeaderRenderer']) ??
      jMap(first, const [
        'musicEditablePlaylistDetailHeaderRenderer',
        'header',
        'musicResponsiveHeaderRenderer',
      ]);
}

/// YouTube.kt `album` with AlbumPage.kt helpers: `browse MPREb_...`.
///
/// - header: `contents.twoColumnBrowseResultsRenderer.tabs[0].tabRenderer.content.sectionListRenderer.contents[0].musicResponsiveHeaderRenderer`
///   (`title`, `straplineTextOne` artists, `subtitle` last run is the year,
///   `thumbnail`), falling back to `header.musicDetailHeaderRenderer`.
/// - playlist id: the last `=` part of `microformat.microformatDataRenderer.urlCanonical`.
/// - songs: the first tab's or `secondaryContents`' first `musicShelfRenderer`.
///
/// Throws [FormatException] when the album has no title.
AlbumPage parseAlbum(Json json, String browseId) {
  final header = _responsiveHeaderOf(json);
  final detail = jMap(json, const ['header', 'musicDetailHeaderRenderer']);
  final title = _firstText(header?['title']) ?? _firstText(detail?['title']);
  if (!_nonEmpty(title)) {
    throw const FormatException('album response has no title');
  }

  var playlistId = jStr(json, const [
    'microformat',
    'microformatDataRenderer',
    'urlCanonical',
  ]);
  if (playlistId != null && playlistId.contains('=')) {
    playlistId = playlistId.substring(playlistId.lastIndexOf('=') + 1);
  } else {
    playlistId = null;
  }
  playlistId ??= jStr(detail, const [
    'menu',
    'menuRenderer',
    'topLevelButtons',
    0,
    'buttonRenderer',
    'navigationEndpoint',
    'watchPlaylistEndpoint',
    'playlistId',
  ]);

  var artists = _artistRefs(oddElements(runsOf(header?['straplineTextOne'])));
  if (artists.isEmpty) {
    artists = _artistRefs(
      oddElements(_segment(splitBySeparator(runsOf(detail?['subtitle'])), 1)),
    );
  }

  final album = AlbumItem(
    id: browseId,
    title: title!,
    playlistId: playlistId,
    artists: artists,
    year: _yearOf(_lastText(header?['subtitle'] ?? detail?['subtitle'])),
    thumbnail:
        _thumbnailOf(header?['thumbnail']) ??
        _thumbnailOf(json['background']) ??
        _thumbnailOf(detail?['thumbnail']),
    explicit: _hasExplicitBadge(header?['subtitleBadge']),
  );

  Json? shelf;
  for (final list in [_firstTabSectionList(json), _secondarySectionList(json)]) {
    for (final c in jMaps(list, const ['contents'])) {
      shelf =
          jMap(c, const ['musicShelfRenderer']) ??
          jMap(c, const ['musicPlaylistShelfRenderer']);
      if (shelf != null) break;
    }
    if (shelf != null) break;
  }
  final songs = albumTracksFrom(jList(shelf, const ['contents']), album);
  return AlbumPage(
    album: album,
    songs: songs,
    description: _descriptionOf(json, header),
  );
}

/// The album tracks in a shelf's contents, for [parseAlbum] and for the
/// `VL{playlistId}` fallback in YouTube.kt `albumSongs`.
List<SongItem> albumTracksFrom(List<Object?> contents, AlbumItem? album) => [
  for (final row in jMaps(contents))
    if (jMap(row, const ['musicResponsiveListItemRenderer']) case final r?)
      ?albumTrack(r, album),
];

// ---------------------------------------------------------------------------
// Playlist

Json? _playlistShelfOf(Json json) {
  for (final c in jMaps(_secondarySectionList(json), const ['contents'])) {
    final shelf = jMap(c, const ['musicPlaylistShelfRenderer']);
    if (shelf != null) return shelf;
  }
  for (final c in jMaps(_firstTabSectionList(json), const ['contents'])) {
    final shelf = jMap(c, const ['musicPlaylistShelfRenderer']);
    if (shelf != null) return shelf;
  }
  return null;
}

/// YouTube.kt `playlist`: `browse VL{playlistId}`.
///
/// - header: `contents.twoColumnBrowseResultsRenderer.tabs[0].tabRenderer.content.sectionListRenderer.contents[0]`
///   `.musicResponsiveHeaderRenderer` (or inside
///   `musicEditablePlaylistDetailHeaderRenderer.header`): `title`,
///   `straplineTextOne` (or `facepile.avatarStackViewModel.text.content`) as
///   the author, `secondSubtitle.runs[0]` as the song count, `thumbnail`.
/// - songs: `contents.twoColumnBrowseResultsRenderer.secondaryContents.sectionListRenderer.contents[0].musicPlaylistShelfRenderer.contents`.
/// - continuation: the shelf's trailing `continuationItemRenderer`, or its
///   `continuations`. This pages the songs; the section list's own
///   continuation (related shelves) is not used.
PlaylistPage parsePlaylist(Json json, String playlistId) {
  final header = _responsiveHeaderOf(json);
  final title =
      _firstText(header?['title']) ??
      _firstText(jAt(json, const ['header', 'musicDetailHeaderRenderer', 'title']));
  if (!_nonEmpty(title)) {
    throw const FormatException('playlist response has no title');
  }
  final shelf = _playlistShelfOf(json);
  final contents = jList(shelf, const ['contents']);
  return PlaylistPage(
    playlist: PlaylistItem(
      id: playlistId,
      title: title!,
      author:
          _firstText(header?['straplineTextOne']) ??
          jStr(header, const [
            'facepile',
            'avatarStackViewModel',
            'text',
            'content',
          ]),
      songCountText: _firstText(header?['secondSubtitle']),
      thumbnail: _thumbnailOf(header?['thumbnail']),
    ),
    songs: _playlistTracksFrom(contents),
    continuation:
        continuationItemToken(contents) ??
        continuationFrom(shelf?['continuations']),
  );
}

List<SongItem> _playlistTracksFrom(List<Object?> contents) => [
  for (final row in jMaps(contents))
    if (jMap(row, const ['musicResponsiveListItemRenderer']) case final r?)
      ?playlistTrack(r),
];

/// YouTube.kt `playlistContinuation`. Songs come from
/// `onResponseReceivedActions[0].appendContinuationItemsAction.continuationItems`,
/// `continuationContents.musicPlaylistShelfContinuation.contents` and
/// `continuationContents.sectionListContinuation.contents[].musicPlaylistShelfRenderer.contents`.
/// The next token is the first song continuation found among them; there is
/// none when the page has no songs.
PlaylistPage parsePlaylistContinuation(Json json, String playlistId) {
  final appended = jList(json, const [
    'onResponseReceivedActions',
    0,
    'appendContinuationItemsAction',
    'continuationItems',
  ]);
  final shelfCont = jMap(json, const [
    'continuationContents',
    'musicPlaylistShelfContinuation',
  ]);
  final shelfContents = jList(shelfCont, const ['contents']);
  final sectionShelves = [
    for (final c in jMaps(json, const [
      'continuationContents',
      'sectionListContinuation',
      'contents',
    ]))
      ?jMap(c, const ['musicPlaylistShelfRenderer']),
  ];
  final songs = [
    for (final shelf in sectionShelves)
      ..._playlistTracksFrom(jList(shelf, const ['contents'])),
    ..._playlistTracksFrom(shelfContents),
    ..._playlistTracksFrom(appended),
  ];
  String? next;
  if (songs.isNotEmpty) {
    next =
        continuationItemToken(appended) ??
        continuationFrom(shelfCont?['continuations']) ??
        continuationItemToken(shelfContents) ??
        continuationFrom(
          jAt(json, const [
            'continuationContents',
            'musicShelfContinuation',
            'continuations',
          ]),
        );
    for (final shelf in sectionShelves) {
      next ??=
          continuationItemToken(shelf['contents']) ??
          continuationFrom(shelf['continuations']);
    }
  }
  return PlaylistPage(
    playlist: PlaylistItem(id: playlistId, title: ''),
    songs: songs,
    continuation: next,
  );
}

// ---------------------------------------------------------------------------
// Artist

/// YouTube.kt `artist`: `browse UC...`.
///
/// - name: `header.musicImmersiveHeaderRenderer.title` (or
///   `musicVisualHeaderRenderer` / `musicHeaderRenderer`).
/// - picture: `header.musicImmersiveHeaderRenderer.thumbnail` (or
///   `musicVisualHeaderRenderer.foregroundThumbnail`).
/// - description: the first `musicDescriptionShelfRenderer`, else the
///   header's `description`.
/// - subscribers: `subscriptionButton2...subscriberCountWithSubscribeText`,
///   `subscriptionButton...longSubscriberCountText`, then
///   `shortSubscriberCountText`.
/// - sections: `contents.singleColumnBrowseResultsRenderer.tabs[0].tabRenderer.content.sectionListRenderer.contents`
///   `musicShelfRenderer` (top songs) and `musicCarouselShelfRenderer`.
ArtistPage parseArtist(Json json, String channelId) {
  final header = jMap(json, const ['header']);
  final immersive = jMap(header, const ['musicImmersiveHeaderRenderer']);
  final visual = jMap(header, const ['musicVisualHeaderRenderer']);
  final title =
      _firstText(immersive?['title']) ??
      _firstText(visual?['title']) ??
      _firstText(jAt(header, const ['musicHeaderRenderer', 'title']));
  if (!_nonEmpty(title)) {
    throw const FormatException('artist response has no name');
  }

  final list =
      jMap(json, const ['contents', 'sectionListRenderer']) ??
      _singleColumnSectionList(json);
  String? description;
  for (final c in jMaps(list, const ['contents'])) {
    description = _joinedText(
      jAt(c, const ['musicDescriptionShelfRenderer', 'description']),
    );
    if (_nonEmpty(description)) break;
  }
  if (!_nonEmpty(description)) {
    description = _joinedText(immersive?['description']);
  }

  final subscribers =
      _firstText(
        jAt(immersive, const [
          'subscriptionButton2',
          'subscribeButtonRenderer',
          'subscriberCountWithSubscribeText',
        ]),
      ) ??
      _firstText(
        jAt(immersive, const [
          'subscriptionButton',
          'subscribeButtonRenderer',
          'longSubscriberCountText',
        ]),
      ) ??
      _firstText(
        jAt(immersive, const [
          'subscriptionButton',
          'subscribeButtonRenderer',
          'shortSubscriberCountText',
        ]),
      );

  final sections = <HomeSection>[];
  for (final c in jMaps(_singleColumnSectionList(json), const ['contents'])) {
    final shelf = jMap(c, const ['musicShelfRenderer']);
    final carousel = _carouselOf(c);
    HomeSection? section;
    if (shelf != null) {
      section = _safe(() {
        final items = <YTItem>[
          for (final row in jMaps(shelf, const ['contents']))
            if (jMap(row, const ['musicResponsiveListItemRenderer'])
                case final r?)
              ?artistTrack(r),
        ];
        if (items.isEmpty) return null;
        return HomeSection(title: _firstText(shelf['title']) ?? '', items: items);
      });
    } else if (carousel != null) {
      section = carouselSection(carousel, artistPage: true);
    }
    if (section != null) sections.add(section);
  }

  return ArtistPage(
    artist: ArtistItem(
      id: channelId,
      title: title!,
      thumbnail:
          _thumbnailOf(immersive?['thumbnail']) ??
          _thumbnailOf(visual?['foregroundThumbnail']) ??
          _thumbnailOf(jAt(header, const ['musicDetailHeaderRenderer', 'thumbnail'])),
    ),
    description: _nonEmpty(description) ? description : null,
    subscribers: subscribers,
    sections: sections,
  );
}

// ---------------------------------------------------------------------------
// Next and lyrics

/// The automix endpoint at the end of a watch queue
/// (`playlistPanelRenderer.contents[-1].automixPreviewVideoRenderer.content.automixPlaylistVideoRenderer.navigationEndpoint.watchPlaylistEndpoint`).
class AutomixEndpoint {
  const AutomixEndpoint({this.videoId, this.playlistId, this.params});

  final String? videoId;
  final String? playlistId;
  final String? params;
}

/// A parsed `next` answer plus the automix endpoint Mochy follows.
class NextParse {
  const NextParse(this.result, {this.automix});

  final NextResult result;
  final AutomixEndpoint? automix;
}

/// YouTube.kt `next`.
///
/// - queue: `continuationContents.playlistPanelContinuation`, else
///   `contents.singleColumnMusicWatchNextResultsRenderer.tabbedRenderer.watchNextTabbedResultsRenderer.tabs[0].tabRenderer.content.musicQueueRenderer.content.playlistPanelRenderer`.
/// - title: `...musicQueueRenderer.header.musicQueueHeaderRenderer.subtitle.runs[0].text`.
/// - current index: the entry with `selected: true`.
/// - lyrics / related: `tabs[1]` / `tabs[2]` `.tabRenderer.endpoint.browseEndpoint`.
/// - continuation: `playlistPanelRenderer.continuations` (`nextRadioContinuationData` for radios).
NextParse parseNext(Json json) {
  final tabs = jList(json, const [
    'contents',
    'singleColumnMusicWatchNextResultsRenderer',
    'tabbedRenderer',
    'watchNextTabbedResultsRenderer',
    'tabs',
  ]);
  final queue = jMap(tabs, const [
    0,
    'tabRenderer',
    'content',
    'musicQueueRenderer',
  ]);
  final panel =
      jMap(json, const ['continuationContents', 'playlistPanelContinuation']) ??
      jMap(queue, const ['content', 'playlistPanelRenderer']);

  final items = <SongItem>[];
  int? currentIndex;
  final contents = jMaps(panel, const ['contents']).toList();
  for (final c in contents) {
    final r = _panelVideoRendererOf(c);
    if (r == null) continue;
    final song = panelVideo(r);
    if (song == null) continue;
    if (currentIndex == null && r['selected'] == true) {
      currentIndex = items.length;
    }
    items.add(song);
  }

  AutomixEndpoint? automix;
  if (contents.isNotEmpty) {
    final wpe = jMap(contents.last, const [
      'automixPreviewVideoRenderer',
      'content',
      'automixPlaylistVideoRenderer',
      'navigationEndpoint',
      'watchPlaylistEndpoint',
    ]);
    if (wpe != null) {
      automix = AutomixEndpoint(
        videoId: jStr(wpe, const ['videoId']),
        playlistId: jStr(wpe, const ['playlistId']),
        params: jStr(wpe, const ['params']),
      );
    }
  }

  // the lyrics and related tabs are found by their browse id, not their position: a Comments tab
  // can sit between them
  Json? tabEndpoint(String prefix) {
    for (final t in jMaps(tabs, const [])) {
      final e = jMap(t, const ['tabRenderer', 'endpoint', 'browseEndpoint']);
      if (jStr(e, const ['browseId'])?.startsWith(prefix) ?? false) return e;
    }
    return null;
  }

  final lyrics = tabEndpoint('MPLY');
  final related = tabEndpoint('MPTR');
  return NextParse(
    NextResult(
      title: _firstText(
        jAt(queue, const ['header', 'musicQueueHeaderRenderer', 'subtitle']),
      ),
      items: items,
      currentIndex: currentIndex,
      continuation: continuationFrom(panel?['continuations']),
      lyricsBrowseId: jStr(lyrics, const ['browseId']),
      lyricsParams: jStr(lyrics, const ['params']),
      relatedBrowseId: jStr(related, const ['browseId']),
    ),
    automix: automix,
  );
}

/// YouTube.kt `lyrics`: the first
/// `contents.sectionListRenderer.contents[].musicDescriptionShelfRenderer.description.runs`,
/// joined. Null when the song has no lyrics.
String? parseLyrics(Json json) {
  for (final c in jMaps(json, const [
    'contents',
    'sectionListRenderer',
    'contents',
  ])) {
    final text = _joinedText(
      jAt(c, const ['musicDescriptionShelfRenderer', 'description']),
    );
    if (text != null) return text;
  }
  return null;
}
