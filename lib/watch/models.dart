/// Watch models: provider results, manifest entries, sources and installed
/// providers.
///
/// Plain hand-written classes (no code generation). `fromJson` never throws:
/// missing or mistyped fields fall back to empty values. Provider results are
/// checked by `validation.dart` before they become models.
library;

import 'json_util.dart';
import 'sources/versions.dart';

/// A home row or genre: [filter] is passed back to `posts(filter, page)`.
class Catalog {
  const Catalog({required this.title, required this.filter});

  factory Catalog.fromJson(Map<String, dynamic> json) => Catalog(
    title: jsonLooseString(json['title']) ?? '',
    filter: jsonString(json['filter']) ?? '',
  );

  final String title;
  final String filter;

  Map<String, dynamic> toJson() => {'title': title, 'filter': filter};

  @override
  bool operator ==(Object other) =>
      other is Catalog && other.title == title && other.filter == filter;

  @override
  int get hashCode => Object.hash(title, filter);

  @override
  String toString() => 'Catalog($title, $filter)';
}

/// Parses `aspectRatio`: a number, or a `"w/h"` (or `"w:h"`) string. Returns
/// width divided by height, or null when it is not a positive finite number.
double? parseAspectRatio(Object? value) {
  double? ratio;
  if (value is num) {
    ratio = value.toDouble();
  } else if (value is String) {
    final text = value.trim();
    final match = RegExp(
      r'^(\d+(?:\.\d+)?)\s*[/:]\s*(\d+(?:\.\d+)?)$',
    ).firstMatch(text);
    if (match != null) {
      final w = double.parse(match.group(1)!);
      final h = double.parse(match.group(2)!);
      ratio = h == 0 ? null : w / h;
    } else {
      ratio = double.tryParse(text);
    }
  }
  if (ratio == null || !ratio.isFinite || ratio <= 0) {
    return null;
  }
  return ratio;
}

/// A skip range (intro, recap, credits) in seconds.
class SkipInterval {
  const SkipInterval({this.title, required this.from, required this.to});

  /// Null unless [json] has numeric `from` < `to`, both >= 0.
  static SkipInterval? tryParse(Object? json) {
    final map = jsonMap(json);
    if (map == null) {
      return null;
    }
    final from = jsonDouble(map['from']);
    final to = jsonDouble(map['to']);
    if (from == null || to == null || from < 0 || to <= from) {
      return null;
    }
    return SkipInterval(title: jsonLooseString(map['title']), from: from, to: to);
  }

  static List<SkipInterval> listFrom(Object? json) => [
    for (final item in jsonList(json) ?? const []) ?tryParse(item),
  ];

  final String? title;
  final double from;
  final double to;

  Map<String, dynamic> toJson() => {
    if (title != null) 'title': title,
    'from': from,
    'to': to,
  };
}

/// A poster card from `getPosts` or `getSearchPosts`.
class Post {
  const Post({
    required this.title,
    required this.link,
    required this.image,
    this.provider,
    this.tag,
    this.cornerTag,
    this.aspectRatio,
    this.borderRadius,
  });

  factory Post.fromJson(Map<String, dynamic> json) => Post(
    title: jsonLooseString(json['title']) ?? '',
    link: jsonString(json['link']) ?? '',
    image: jsonString(json['image']) ?? '',
    provider: jsonLooseString(json['provider']),
    tag: jsonLooseString(json['tag']),
    cornerTag: jsonLooseString(json['cornerTag']),
    aspectRatio: parseAspectRatio(json['aspectRatio']),
    borderRadius: jsonDouble(json['borderRadius']),
  );

  final String title;
  final String link;
  final String image;
  final String? provider;
  final String? tag;
  final String? cornerTag;

  /// Width divided by height.
  final double? aspectRatio;
  final double? borderRadius;

  Map<String, dynamic> toJson() => {
    'title': title,
    'link': link,
    'image': image,
    if (provider != null) 'provider': provider,
    if (tag != null) 'tag': tag,
    if (cornerTag != null) 'cornerTag': cornerTag,
    if (aspectRatio != null) 'aspectRatio': aspectRatio,
    if (borderRadius != null) 'borderRadius': borderRadius,
  };

  @override
  String toString() => 'Post($title, $link)';
}

/// A playable item inside a [LinkGroup] (a movie, or an episode of a season).
class DirectLink {
  const DirectLink({
    required this.title,
    required this.link,
    this.type,
    this.image,
    this.description,
    this.skip = const [],
  });

  factory DirectLink.fromJson(Map<String, dynamic> json) => DirectLink(
    title: jsonLooseString(json['title']) ?? '',
    link: jsonString(json['link']) ?? '',
    type: jsonString(json['type']),
    image: jsonString(json['image']),
    description: jsonString(json['description']),
    skip: SkipInterval.listFrom(json['skip']),
  );

  final String title;
  final String link;

  /// `movie` or `series` when the provider says so.
  final String? type;
  final String? image;
  final String? description;
  final List<SkipInterval> skip;

  Map<String, dynamic> toJson() => {
    'title': title,
    'link': link,
    if (type != null) 'type': type,
    if (image != null) 'image': image,
    if (description != null) 'description': description,
    if (skip.isNotEmpty) 'skip': [for (final s in skip) s.toJson()],
  };
}

/// One entry of `Info.linkList`: a quality of a movie or a season of a show.
/// Either [directLinks] holds the playable items, or [episodesLink] is passed
/// to `episodes()`.
class LinkGroup {
  const LinkGroup({
    required this.title,
    this.quality,
    this.episodesLink,
    this.directLinks = const [],
  });

  factory LinkGroup.fromJson(Map<String, dynamic> json) => LinkGroup(
    title: jsonLooseString(json['title']) ?? '',
    quality: jsonLooseString(json['quality']),
    episodesLink: jsonString(json['episodesLink']),
    directLinks: [
      for (final item in jsonList(json['directLinks']) ?? const [])
        if (jsonMap(item) case final map?) DirectLink.fromJson(map),
    ],
  );

  final String title;
  final String? quality;
  final String? episodesLink;
  final List<DirectLink> directLinks;

  Map<String, dynamic> toJson() => {
    'title': title,
    if (quality != null) 'quality': quality,
    if (episodesLink != null) 'episodesLink': episodesLink,
    'directLinks': [for (final d in directLinks) d.toJson()],
  };
}

/// The details page from `getMeta`.
class Info {
  const Info({
    required this.title,
    required this.type,
    this.image = '',
    this.synopsis = '',
    this.poster,
    this.logo,
    this.imdbId,
    this.tmdbId,
    this.rating,
    this.webUrl,
    this.tags = const [],
    this.cast = const [],
    this.linkList = const [],
  });

  factory Info.fromJson(Map<String, dynamic> json) => Info(
    title: jsonLooseString(json['title']) ?? '',
    type: jsonString(json['type']) ?? '',
    image: jsonString(json['image']) ?? '',
    synopsis: jsonString(json['synopsis']) ?? '',
    poster: jsonNonEmptyString(json['poster']),
    logo: jsonNonEmptyString(json['logo']),
    imdbId: jsonLooseString(json['imdbId']),
    tmdbId: jsonLooseString(json['tmdbId']),
    rating: jsonLooseString(json['rating']),
    webUrl: jsonNonEmptyString(json['webUrl']),
    tags: jsonStringList(json['tags']),
    cast: jsonStringList(json['cast']),
    linkList: [
      for (final item in jsonList(json['linkList']) ?? const [])
        if (jsonMap(item) case final map?) LinkGroup.fromJson(map),
    ],
  );

  final String title;
  final String image;
  final String synopsis;

  /// `movie` or `series` for vega providers; any non-empty string is kept.
  final String type;
  final String? poster;
  final String? logo;
  final String? imdbId;
  final String? tmdbId;
  final String? rating;
  final String? webUrl;
  final List<String> tags;
  final List<String> cast;
  final List<LinkGroup> linkList;

  Map<String, dynamic> toJson() => {
    'title': title,
    'image': image,
    'synopsis': synopsis,
    'type': type,
    if (poster != null) 'poster': poster,
    if (logo != null) 'logo': logo,
    if (imdbId != null) 'imdbId': imdbId,
    if (tmdbId != null) 'tmdbId': tmdbId,
    if (rating != null) 'rating': rating,
    if (webUrl != null) 'webUrl': webUrl,
    'tags': tags,
    'cast': cast,
    'linkList': [for (final l in linkList) l.toJson()],
  };
}

/// An episode from `getEpisodes`.
class EpisodeLink {
  const EpisodeLink({
    required this.title,
    required this.link,
    this.image,
    this.description,
    this.skip = const [],
  });

  factory EpisodeLink.fromJson(Map<String, dynamic> json) => EpisodeLink(
    title: jsonLooseString(json['title']) ?? '',
    link: jsonString(json['link']) ?? '',
    image: jsonNonEmptyString(json['image']),
    description: jsonNonEmptyString(json['description']),
    skip: SkipInterval.listFrom(json['skip']),
  );

  final String title;
  final String link;
  final String? image;
  final String? description;
  final List<SkipInterval> skip;

  Map<String, dynamic> toJson() => {
    'title': title,
    'link': link,
    if (image != null) 'image': image,
    if (description != null) 'description': description,
    if (skip.isNotEmpty) 'skip': [for (final s in skip) s.toJson()],
  };
}

/// A side-loaded subtitle track of a [VideoStream].
class SubtitleTrack {
  const SubtitleTrack({
    required this.title,
    required this.language,
    required this.type,
    required this.uri,
  });

  factory SubtitleTrack.fromJson(Map<String, dynamic> json) => SubtitleTrack(
    title: jsonLooseString(json['title']) ?? '',
    language: jsonLooseString(json['language']) ?? '',
    type: jsonString(json['type']) ?? '',
    uri: jsonString(json['uri']) ?? '',
  );

  final String title;
  final String language;

  /// MIME type: `text/vtt`, `application/x-subrip` or `application/ttml+xml`.
  final String type;
  final String uri;

  Map<String, dynamic> toJson() => {
    'title': title,
    'language': language,
    'type': type,
    'uri': uri,
  };
}

/// A playable stream from `getStream`.
class VideoStream {
  const VideoStream({
    required this.server,
    required this.link,
    required this.type,
    this.quality,
    this.tag,
    this.tags = const [],
    this.headers = const {},
    this.subtitles = const [],
    this.drm,
    this.skip = const [],
  });

  factory VideoStream.fromJson(Map<String, dynamic> json) => VideoStream(
    server: jsonLooseString(json['server']) ?? '',
    link: jsonString(json['link']) ?? '',
    type: jsonString(json['type']) ?? '',
    quality: jsonLooseString(json['quality']),
    tag: jsonLooseString(json['tag']),
    tags: jsonStringList(json['tags']),
    headers: jsonStringMap(json['headers']),
    subtitles: [
      for (final item in jsonList(json['subtitles']) ?? const [])
        if (jsonMap(item) case final map?) SubtitleTrack.fromJson(map),
    ],
    drm: jsonMap(json['drm']),
    skip: SkipInterval.listFrom(json['skip']),
  );

  final String server;
  final String link;

  /// `m3u8`, `mpd`, `mp4`, `mkv` and so on, as the provider names it.
  final String type;
  final String? quality;
  final String? tag;
  final List<String> tags;

  /// Request headers for the media and manifest requests.
  final Map<String, String> headers;
  final List<SubtitleTrack> subtitles;

  /// Validated DRM configuration (`validateDrm` in `validation.dart`), or null.
  final Map<String, dynamic>? drm;
  final List<SkipInterval> skip;

  VideoStream copyWith({Map<String, String>? headers}) => VideoStream(
    server: server,
    link: link,
    type: type,
    quality: quality,
    tag: tag,
    tags: tags,
    headers: headers ?? this.headers,
    subtitles: subtitles,
    drm: drm,
    skip: skip,
  );

  Map<String, dynamic> toJson() => {
    'server': server,
    'link': link,
    'type': type,
    if (quality != null) 'quality': quality,
    if (tag != null) 'tag': tag,
    'tags': tags,
    'headers': headers,
    'subtitles': [for (final s in subtitles) s.toJson()],
    if (drm != null) 'drm': drm,
    if (skip.isNotEmpty) 'skip': [for (final s in skip) s.toJson()],
  };

  @override
  String toString() => 'VideoStream($server, $type)';
}

/// The provider types a manifest uses (Requirement 16.6).
const providerTypes = ['global', 'english', 'india', 'italy', 'anime', 'drama'];

/// One provider in a source's `manifest.json`.
class ManifestEntry {
  const ManifestEntry({
    required this.value,
    required this.displayName,
    required this.version,
    this.icon = '',
    this.type = 'global',
    this.disabled = false,
    this.hasSettings = false,
    this.path,
  });

  /// Parses a manifest item; null when `value` or `version` is missing or not
  /// usable as a folder name, or when `path` is present but invalid.
  static ManifestEntry? tryParse(Object? json) {
    final map = jsonMap(json);
    if (map == null) {
      return null;
    }
    final value = jsonString(map['value'])?.trim();
    final version = jsonLooseString(map['version'])?.trim();
    if (value == null ||
        version == null ||
        !isValidProviderValue(value) ||
        !isValidProviderVersion(version)) {
      return null;
    }
    String? path;
    final rawPath = map['path'];
    if (rawPath != null) {
      if (rawPath is! String || !isValidProviderPath(rawPath)) {
        return null;
      }
      path = rawPath.trim();
    }
    final type = jsonNonEmptyString(map['type']) ?? 'global';
    return ManifestEntry(
      value: value,
      displayName:
          jsonNonEmptyString(map['display_name']) ??
          jsonNonEmptyString(map['displayName']) ??
          value,
      version: version,
      icon: jsonString(map['icon']) ?? '',
      type: type,
      disabled: jsonBool(map['disabled']),
      hasSettings: jsonBool(map['hasSettings']),
      path: path,
    );
  }

  final String value;
  final String displayName;
  final String version;
  final String icon;

  /// One of [providerTypes] for well-formed manifests.
  final String type;
  final bool disabled;
  final bool hasSettings;

  /// Folder of the modules relative to the source base URL; null means
  /// `dist/<value>`.
  final String? path;

  Map<String, dynamic> toJson() => {
    'value': value,
    'display_name': displayName,
    'version': version,
    'icon': icon,
    'type': type,
    'disabled': disabled,
    'hasSettings': hasSettings,
    if (path != null) 'path': path,
  };

  @override
  bool operator ==(Object other) =>
      other is ManifestEntry &&
      other.value == value &&
      other.displayName == displayName &&
      other.version == version &&
      other.icon == icon &&
      other.type == type &&
      other.disabled == disabled &&
      other.hasSettings == hasSettings &&
      other.path == path;

  @override
  int get hashCode => Object.hash(
    value,
    displayName,
    version,
    icon,
    type,
    disabled,
    hasSettings,
    path,
  );

  @override
  String toString() => 'ManifestEntry($value $version)';
}

/// A provider source: where a manifest and its modules live.
///
/// Ports `createProviderSource` from vega-app@9ccc0c8 `src/lib/utils/helpers.ts`
/// for GitHub, and adds the Codeberg, Bitbucket, GitLab and custom manifest
/// forms of design.md section 14.1.
class ProviderSource {
  const ProviderSource({
    required this.author,
    required this.baseUrl,
    required this.manifestUrl,
  });

  static ProviderSource? tryFromJson(Object? json) {
    final map = jsonMap(json);
    final author = jsonNonEmptyString(map?['author']);
    final base = Uri.tryParse(jsonString(map?['baseUrl']) ?? '');
    final manifest = Uri.tryParse(jsonString(map?['manifestUrl']) ?? '');
    if (author == null ||
        base == null ||
        manifest == null ||
        !base.hasAuthority ||
        !manifest.hasAuthority) {
      return null;
    }
    return ProviderSource(author: author, baseUrl: base, manifestUrl: manifest);
  }

  /// Short names resolve to this repository and branch (Requirement 16.1).
  static const defaultRepo = 'vega-providers';
  static const defaultBranch = 'main';

  /// Identifies the source; also the key of its installed providers, cookie
  /// jar and key-value data.
  final String author;

  /// Folder that holds `manifest.json` and `dist/`.
  final Uri baseUrl;
  final Uri manifestUrl;

  /// Folder of a provider's modules: `{baseUrl}/{path}` when the manifest
  /// entry has a valid `path`, otherwise `{baseUrl}/dist/{value}`.
  Uri filesUrl(String value, {String? path}) {
    final extra = path != null && isValidProviderPath(path)
        ? providerPathSegments(path)
        : ['dist', value];
    return baseUrl.replace(pathSegments: [...baseUrl.pathSegments, ...extra]);
  }

  /// Parses user input. Throws [FormatException] when it is not a source.
  ///
  /// | input | author | baseUrl |
  /// |---|---|---|
  /// | `alice` | `alice` | `https://raw.githubusercontent.com/alice/vega-providers/main` |
  /// | `alice@cb` | `alice@cb` | `https://codeberg.org/alice/vega-providers/raw/branch/main` |
  /// | `alice@bb` | `alice@bb` | `https://bitbucket.org/alice/vega-providers/raw/main` |
  /// | `alice@gl` | `alice@gl` | `https://gitlab.com/alice/vega-providers/-/raw/main` |
  /// | repo, tree or raw URL of those hosts | owner plus host suffix | that repo's raw base |
  /// | `https://host/folder/manifest.json?x` | `host/folder` | `https://host/folder` |
  static ProviderSource parse(String input) {
    final text = input.trim();
    if (text.isEmpty) {
      throw const FormatException('Provider source value is required');
    }
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(text)) {
      return _parseUrl(text);
    }
    return _parseShortName(text);
  }

  static final _ownerPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$');

  static ProviderSource _parseShortName(String text) {
    var name = text.startsWith('@') ? text.substring(1).trim() : text;
    var host = _GitHost.github;
    final at = name.lastIndexOf('@');
    if (at > 0) {
      final suffix = name.substring(at + 1).toLowerCase();
      final parsedHost = _GitHost.fromSuffix(suffix);
      if (parsedHost == null) {
        throw FormatException('Unknown source host suffix "@$suffix"');
      }
      host = parsedHost;
      name = name.substring(0, at);
    }
    if (!_ownerPattern.hasMatch(name)) {
      throw const FormatException('Invalid author name');
    }
    return host.source(name, defaultRepo, [defaultBranch]);
  }

  static ProviderSource _parseUrl(String text) {
    final Uri uri;
    try {
      uri = Uri.parse(text);
    } on FormatException {
      throw const FormatException('Invalid provider source URL');
    }
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      throw const FormatException('Invalid provider source URL');
    }
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final repoSegments =
        segments.isNotEmpty && segments.last.toLowerCase() == 'manifest.json'
        ? segments.sublist(0, segments.length - 1)
        : segments;

    final gitSource = _parseGitHostUrl(host, repoSegments);
    if (gitSource != null) {
      return gitSource;
    }
    if (_GitHost.isGitHost(host)) {
      throw const FormatException('Not a repository URL');
    }
    return _customSource(uri, host, segments);
  }

  static ProviderSource? _parseGitHostUrl(String host, List<String> segs) {
    List<String> after(int index) =>
        index < segs.length ? segs.sublist(index) : const [];

    switch (host) {
      case 'raw.githubusercontent.com':
        if (segs.length < 2) return null;
        final rest = after(2);
        final List<String> branch;
        if (rest.length > 2 && rest[0] == 'refs' && rest[1] == 'heads') {
          branch = rest.sublist(2);
        } else {
          branch = rest.isEmpty ? [defaultBranch] : [rest.first];
        }
        return _GitHost.github.source(segs[0], _repo(segs[1]), branch);
      case 'github.com' || 'www.github.com':
        if (segs.length < 2) return null;
        final rest = after(2);
        var branch = [defaultBranch];
        if (rest.length > 1 && rest[0] == 'tree') {
          branch = rest.sublist(1);
        } else if (rest.length > 1 && (rest[0] == 'blob' || rest[0] == 'raw')) {
          branch = [rest[1]];
        }
        return _GitHost.github.source(segs[0], _repo(segs[1]), branch);
      case 'codeberg.org':
        if (segs.length < 2) return null;
        final rest = after(2);
        var branch = [defaultBranch];
        if (rest.length > 2 &&
            (rest[0] == 'src' || rest[0] == 'raw') &&
            rest[1] == 'branch') {
          branch = rest[0] == 'src' ? rest.sublist(2) : [rest[2]];
        }
        return _GitHost.codeberg.source(segs[0], _repo(segs[1]), branch);
      case 'bitbucket.org':
        if (segs.length < 2) return null;
        final rest = after(2);
        var branch = [defaultBranch];
        if (rest.length > 1 && (rest[0] == 'src' || rest[0] == 'raw')) {
          branch = [rest[1]];
        }
        return _GitHost.bitbucket.source(segs[0], _repo(segs[1]), branch);
      case 'gitlab.com':
        final dash = segs.indexOf('-');
        final projectEnd = dash >= 0 ? dash : segs.length;
        if (projectEnd < 2) return null;
        final owner = segs.sublist(0, projectEnd - 1).join('/');
        final repo = _repo(segs[projectEnd - 1]);
        final rest = dash >= 0 ? after(dash + 1) : const <String>[];
        var branch = [defaultBranch];
        if (rest.length > 1 && rest[0] == 'tree') {
          branch = rest.sublist(1);
        } else if (rest.length > 1 && (rest[0] == 'raw' || rest[0] == 'blob')) {
          branch = [rest[1]];
        }
        return _GitHost.gitlab.source(owner, repo, branch);
    }
    return null;
  }

  static String _repo(String segment) => segment.toLowerCase().endsWith('.git')
      ? segment.substring(0, segment.length - 4)
      : segment;

  static ProviderSource _customSource(
    Uri uri,
    String host,
    List<String> segments,
  ) {
    final hasFile =
        segments.isNotEmpty && segments.last.toLowerCase().endsWith('.json');
    final folder = hasFile
        ? segments.sublist(0, segments.length - 1)
        : segments;
    final scheme = uri.scheme.toLowerCase();
    final base = Uri(
      scheme: scheme,
      host: host,
      port: uri.hasPort ? uri.port : null,
      pathSegments: folder,
    );
    final manifest = hasFile
        ? uri.replace(scheme: scheme, host: host, fragment: null)
        : base.replace(pathSegments: [...folder, 'manifest.json']);
    final hostPart = uri.hasPort ? '$host:${uri.port}' : host;
    final author = folder.isEmpty ? hostPart : '$hostPart/${folder.join('/')}';
    return ProviderSource(
      author: author,
      baseUrl: _withoutEmptyPath(base),
      manifestUrl: _withoutFragment(manifest),
    );
  }

  static Uri _withoutEmptyPath(Uri uri) =>
      uri.path == '/' ? uri.replace(path: '') : uri;

  static Uri _withoutFragment(Uri uri) =>
      uri.hasFragment ? uri.removeFragment() : uri;

  Map<String, dynamic> toJson() => {
    'author': author,
    'baseUrl': baseUrl.toString(),
    'manifestUrl': manifestUrl.toString(),
  };

  @override
  bool operator ==(Object other) =>
      other is ProviderSource &&
      other.author == author &&
      other.baseUrl == baseUrl &&
      other.manifestUrl == manifestUrl;

  @override
  int get hashCode => Object.hash(author, baseUrl, manifestUrl);

  @override
  String toString() => 'ProviderSource($author, $baseUrl)';
}

enum _GitHost {
  github(''),
  codeberg('cb'),
  bitbucket('bb'),
  gitlab('gl');

  const _GitHost(this.suffix);

  final String suffix;

  static _GitHost? fromSuffix(String suffix) => switch (suffix) {
    'gh' => github,
    'cb' => codeberg,
    'bb' => bitbucket,
    'gl' => gitlab,
    _ => null,
  };

  static bool isGitHost(String host) => const {
    'raw.githubusercontent.com',
    'github.com',
    'www.github.com',
    'codeberg.org',
    'bitbucket.org',
    'gitlab.com',
  }.contains(host);

  ProviderSource source(String owner, String repo, List<String> branch) {
    final ownerSegments = owner.split('/');
    final Uri base = switch (this) {
      github => Uri(
        scheme: 'https',
        host: 'raw.githubusercontent.com',
        pathSegments: [...ownerSegments, repo, ...branch],
      ),
      codeberg => Uri(
        scheme: 'https',
        host: 'codeberg.org',
        pathSegments: [...ownerSegments, repo, 'raw', 'branch', ...branch],
      ),
      bitbucket => Uri(
        scheme: 'https',
        host: 'bitbucket.org',
        pathSegments: [...ownerSegments, repo, 'raw', ...branch],
      ),
      gitlab => Uri(
        scheme: 'https',
        host: 'gitlab.com',
        pathSegments: [...ownerSegments, repo, '-', 'raw', ...branch],
      ),
    };
    final author = suffix.isEmpty ? owner : '$owner@$suffix';
    return ProviderSource(
      author: author,
      baseUrl: base,
      manifestUrl: base.replace(
        pathSegments: [...base.pathSegments, 'manifest.json'],
      ),
    );
  }
}

/// An installed provider. Identity is ([author], [value]); [version] says
/// which module folder is active.
class InstalledProvider {
  const InstalledProvider({
    required this.author,
    required this.value,
    required this.displayName,
    required this.version,
    required this.type,
    required this.icon,
    required this.hasSettings,
    this.modules = const [],
    this.installedAt,
  });

  static InstalledProvider? tryFromJson(Object? json) {
    final map = jsonMap(json);
    if (map == null) {
      return null;
    }
    final author = jsonNonEmptyString(map['author']);
    final value = jsonNonEmptyString(map['value']);
    final version = jsonNonEmptyString(map['version']);
    if (author == null ||
        value == null ||
        version == null ||
        !isValidProviderValue(value) ||
        !isValidProviderVersion(version)) {
      return null;
    }
    final installedAt = jsonInt(map['installedAt']);
    return InstalledProvider(
      author: author,
      value: value,
      displayName: jsonNonEmptyString(map['displayName']) ?? value,
      version: version,
      type: jsonNonEmptyString(map['type']) ?? 'global',
      icon: jsonString(map['icon']) ?? '',
      hasSettings: jsonBool(map['hasSettings']),
      modules: jsonStringList(map['modules']),
      installedAt: installedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(installedAt),
    );
  }

  final String author;
  final String value;
  final String displayName;
  final String version;
  final String type;
  final String icon;
  final bool hasSettings;

  /// Module names stored on disk, for example `posts`, `meta`, `episodes`.
  final List<String> modules;
  final DateTime? installedAt;

  bool get hasEpisodes => modules.contains('episodes');

  /// `author/value`, used in logs.
  String get id => '$author/$value';

  Map<String, dynamic> toJson() => {
    'author': author,
    'value': value,
    'displayName': displayName,
    'version': version,
    'type': type,
    'icon': icon,
    'hasSettings': hasSettings,
    'modules': modules,
    if (installedAt != null) 'installedAt': installedAt!.millisecondsSinceEpoch,
  };

  @override
  bool operator ==(Object other) =>
      other is InstalledProvider &&
      other.author == author &&
      other.value == value &&
      other.version == version &&
      other.displayName == displayName &&
      other.type == type &&
      other.icon == icon &&
      other.hasSettings == hasSettings;

  @override
  int get hashCode => Object.hash(
    author,
    value,
    version,
    displayName,
    type,
    icon,
    hasSettings,
  );

  @override
  String toString() => 'InstalledProvider($author/$value $version)';
}
