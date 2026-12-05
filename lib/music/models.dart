/// Music models shared by the InnerTube parsers, the repository and the UI.
///
/// Plain hand-written classes (no code generation). Field sets follow
/// design.md section 8.4, trimmed to what Octo uses in M1.
library;

/// An artist credit. [id] is the artist's channel id (`UC...`) when the
/// credit links somewhere, null for plain text credits.
class ArtistRef {
  const ArtistRef(this.name, [this.id]);

  final String name;
  final String? id;

  @override
  bool operator ==(Object other) =>
      other is ArtistRef && other.name == name && other.id == id;

  @override
  int get hashCode => Object.hash(name, id);

  @override
  String toString() => 'ArtistRef($name, $id)';
}

/// An album credit. [id] is the album browse id (`MPREb_...`).
class AlbumRef {
  const AlbumRef(this.name, this.id);

  final String name;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is AlbumRef && other.name == name && other.id == id;

  @override
  int get hashCode => Object.hash(name, id);

  @override
  String toString() => 'AlbumRef($name, $id)';
}

/// Anything a shelf can hold: a song or video, an album, an artist or a
/// playlist.
sealed class YTItem {
  const YTItem();

  String get id;
  String get title;
  String? get thumbnail;
}

/// A song or a music video. [id] is the video id.
class SongItem extends YTItem {
  const SongItem({
    required this.id,
    required this.title,
    this.artists = const [],
    this.album,
    this.durationSec,
    this.thumbnail,
    this.explicit = false,
    this.isVideo = false,
    this.setVideoId,
  });

  @override
  final String id;
  @override
  final String title;
  final List<ArtistRef> artists;
  final AlbumRef? album;
  final int? durationSec;
  @override
  final String? thumbnail;
  final bool explicit;

  /// True for music videos and user uploads (any `musicVideoType` other than
  /// `MUSIC_VIDEO_TYPE_ATV`), false for audio-only songs.
  final bool isVideo;

  /// The playlist entry id, present on playlist tracks. Needed later to edit
  /// or reorder a playlist.
  final String? setVideoId;

  /// Artist names joined the way YouTube Music shows them: "A, B & C".
  String get artistsText {
    final names = [for (final a in artists) a.name];
    if (names.isEmpty) return '';
    if (names.length == 1) return names.first;
    return '${names.sublist(0, names.length - 1).join(', ')} & ${names.last}';
  }

  @override
  String toString() => 'SongItem($id, $title, $artistsText)';
}

/// An album, single or EP. [id] is the browse id (`MPREb_...`).
class AlbumItem extends YTItem {
  const AlbumItem({
    required this.id,
    required this.title,
    this.playlistId,
    this.artists = const [],
    this.year,
    this.thumbnail,
    this.explicit = false,
  });

  @override
  final String id;
  @override
  final String title;

  /// The album's audio playlist (`OLAK5uy_...`), used to play it.
  final String? playlistId;
  final List<ArtistRef> artists;
  final String? year;
  @override
  final String? thumbnail;
  final bool explicit;

  String get browseId => id;

  @override
  String toString() => 'AlbumItem($id, $title)';
}

/// An artist. [id] is the channel id (`UC...`).
class ArtistItem extends YTItem {
  const ArtistItem({required this.id, required this.title, this.thumbnail});

  @override
  final String id;
  @override
  final String title;
  @override
  final String? thumbnail;

  @override
  String toString() => 'ArtistItem($id, $title)';
}

/// A playlist. [id] is the playlist id without the `VL` browse prefix.
class PlaylistItem extends YTItem {
  const PlaylistItem({
    required this.id,
    required this.title,
    this.author,
    this.songCountText,
    this.thumbnail,
  });

  @override
  final String id;
  @override
  final String title;
  final String? author;
  final String? songCountText;
  @override
  final String? thumbnail;

  @override
  String toString() => 'PlaylistItem($id, $title)';
}

/// A home feed chip ("Energize", "Relax"...). [params] goes back to
/// `MusicRepository.home(params:)`.
class HomeChip {
  const HomeChip({required this.title, this.params});

  final String title;
  final String? params;

  @override
  String toString() => 'HomeChip($title)';
}

/// One carousel shelf.
class HomeSection {
  const HomeSection({
    required this.title,
    this.label,
    this.thumbnail,
    this.items = const [],
  });

  final String title;

  /// The strapline above the title, for example the listener's name.
  final String? label;
  final String? thumbnail;
  final List<YTItem> items;

  @override
  String toString() => 'HomeSection($title, ${items.length} items)';
}

class HomePage {
  const HomePage({
    this.chips = const [],
    this.sections = const [],
    this.continuation,
  });

  final List<HomeChip> chips;
  final List<HomeSection> sections;
  final String? continuation;
}

class SearchShelf {
  const SearchShelf({required this.title, this.items = const []});

  final String title;
  final List<YTItem> items;

  @override
  String toString() => 'SearchShelf($title, ${items.length} items)';
}

class SearchSummary {
  const SearchSummary({this.shelves = const []});

  final List<SearchShelf> shelves;
}

/// Search filters. [params] values are from
/// mochy:providers/innertube/.../YouTube.kt:1533-1538.
enum SearchFilter {
  songs('EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D'),
  videos('EgWKAQIQAWoKEAkQChAFEAMQBA%3D%3D'),
  albums('EgWKAQIYAWoKEAkQChAFEAMQBA%3D%3D'),
  artists('EgWKAQIgAWoKEAkQChAFEAMQBA%3D%3D'),
  featuredPlaylists('EgeKAQQoADgBagwQDhAKEAMQBRAJEAQ%3D'),
  communityPlaylists('EgeKAQQoAEABagoQAxAEEAoQCRAF');

  const SearchFilter(this.params);

  final String params;
}

class SearchPage {
  const SearchPage({this.items = const [], this.continuation});

  final List<YTItem> items;
  final String? continuation;
}

class AlbumPage {
  const AlbumPage({
    required this.album,
    this.songs = const [],
    this.description,
  });

  final AlbumItem album;
  final List<SongItem> songs;
  final String? description;
}

class PlaylistPage {
  const PlaylistPage({
    required this.playlist,
    this.songs = const [],
    this.continuation,
  });

  /// On a continuation page only [PlaylistItem.id] is meaningful: the
  /// continuation response carries no header.
  final PlaylistItem playlist;
  final List<SongItem> songs;
  final String? continuation;
}

class ArtistPage {
  const ArtistPage({
    required this.artist,
    this.description,
    this.subscribers,
    this.sections = const [],
  });

  final ArtistItem artist;
  final String? description;
  final String? subscribers;
  final List<HomeSection> sections;
}

/// The watch queue returned by `next`.
class NextResult {
  const NextResult({
    this.title,
    this.items = const [],
    this.currentIndex,
    this.continuation,
    this.lyricsBrowseId,
    this.lyricsParams,
    this.relatedBrowseId,
  });

  final String? title;
  final List<SongItem> items;

  /// Index in [items] of the selected (now playing) entry.
  final int? currentIndex;
  final String? continuation;

  /// Browse endpoint of the lyrics tab (`MPLYt...`), for
  /// `MusicRepository.lyricsPlain`.
  final String? lyricsBrowseId;
  final String? lyricsParams;

  /// Browse endpoint of the related tab (`MPTRt...`).
  final String? relatedBrowseId;
}

final RegExp _gucSuffix = RegExp(r'^(w\d+-h\d+|s\d+)(.*)$');
final RegExp _ytimgPath = RegExp(
  r'^/(vi|vi_webp)/([^/]+)/[a-z0-9_]+\.(jpg|webp)$',
);

/// Rewrites a YouTube/googleusercontent thumbnail URL to about [size] px.
///
/// - `lh3.googleusercontent.com/...=w60-h60-l90-rj` becomes `=w{size}-h{size}-l90-rj`
///   (the options after the size are kept). A bare `lhN.googleusercontent.com`
///   URL gets `=w{size}-h{size}-p-l90-rj`, like Mochy's `String.resize`.
/// - `...=s88-c-k-c0x00ffffff-no-rj` (yt3.ggpht.com, yt3.googleusercontent.com)
///   becomes `=s{size}-c-k-c0x00ffffff-no-rj`.
/// - `i.ytimg.com/vi/{id}/{name}.jpg` becomes `mqdefault` (up to 320),
///   `hqdefault` (up to 1199) or `maxresdefault` (1200 and up), without the
///   signed query string.
///
/// Anything else is returned unchanged.
String thumbnailAt(String url, int size) {
  if (size <= 0) return url;
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasAuthority) return url;
  final host = uri.host;

  if (host.endsWith('ytimg.com')) {
    final m = _ytimgPath.firstMatch(uri.path);
    if (m == null) return url;
    final quality = size <= 320
        ? 'mqdefault'
        : size >= 1200
        ? 'maxresdefault'
        : 'hqdefault';
    return 'https://i.ytimg.com/vi/${m.group(2)}/$quality.jpg';
  }

  if (host.endsWith('googleusercontent.com') || host.endsWith('ggpht.com')) {
    final slash = url.lastIndexOf('/');
    final eq = url.lastIndexOf('=');
    if (eq > slash && eq > 0) {
      final base = url.substring(0, eq);
      final suffix = url.substring(eq + 1);
      final m = _gucSuffix.firstMatch(suffix);
      if (m == null) return url;
      final rest = m.group(2) ?? '';
      final sized = m.group(1)!.startsWith('s') ? 's$size' : 'w$size-h$size';
      return '$base=$sized$rest';
    }
    if (RegExp(r'^lh\d\.googleusercontent\.com$').hasMatch(host)) {
      return '$url=w$size-h$size-p-l90-rj';
    }
  }
  return url;
}
