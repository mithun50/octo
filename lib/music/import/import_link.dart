/// Recognises the links people paste into the import page.
library;

enum ImportLinkKind {
  spotifyPlaylist,
  spotifyAlbum,
  spotifyTrack,

  /// `open.spotify.com/collection/tracks`: the same link for everyone, only
  /// its owner can open it.
  spotifyLiked,

  /// A `spotify.link` address that has to be opened to learn the real one.
  spotifyShort,
  youTubePlaylist,
}

class ImportLink {
  const ImportLink(this.kind, this.id);

  final ImportLinkKind kind;

  /// The playlist, album or track id; the whole URL for a short link.
  final String id;

  static final RegExp _spotifyUrl = RegExp(
    r'open\.spotify\.com/(?:intl-[a-z-]+/)?(?:embed/)?(?:user/[^/\s]+/)?(playlist|album|track)/([A-Za-z0-9]{22})(?![A-Za-z0-9])',
  );
  static final RegExp _spotifyUri = RegExp(
    r'spotify:(?:user:[^:\s]+:)?(playlist|album|track):([A-Za-z0-9]{22})(?![A-Za-z0-9])',
  );
  static final RegExp _spotifyLiked = RegExp(
    r'open\.spotify\.com/(?:intl-[a-z-]+/)?collection/tracks|spotify:(?:user:[^:\s]+:)?collection',
  );
  static final RegExp _spotifyShort = RegExp(
    r'https?://(?:spotify\.link|spotify\.app\.link)/[A-Za-z0-9_-]+',
  );
  static final RegExp _youTube = RegExp(
    r'(?:youtube\.com|youtu\.be)/[^\s]*[?&]list=([A-Za-z0-9_-]+)',
  );

  /// The first link in [text] (share sheets add words around it), or null.
  static ImportLink? parse(String text) {
    final s = _spotifyUrl.firstMatch(text) ?? _spotifyUri.firstMatch(text);
    if (s != null) {
      return ImportLink(switch (s.group(1)) {
        'playlist' => ImportLinkKind.spotifyPlaylist,
        'album' => ImportLinkKind.spotifyAlbum,
        _ => ImportLinkKind.spotifyTrack,
      }, s.group(2)!);
    }
    if (_spotifyLiked.hasMatch(text)) {
      return const ImportLink(ImportLinkKind.spotifyLiked, '');
    }
    final short = _spotifyShort.firstMatch(text);
    if (short != null) {
      return ImportLink(ImportLinkKind.spotifyShort, short.group(0)!);
    }
    final yt = _youTube.firstMatch(text);
    if (yt != null) return ImportLink(ImportLinkKind.youTubePlaylist, yt.group(1)!);
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is ImportLink && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  @override
  String toString() => 'ImportLink(${kind.name}, $id)';
}
