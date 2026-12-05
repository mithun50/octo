/// Validation of provider results (design.md section 17, Requirement 20.3
/// and 20.4).
///
/// The required fields follow the zod schemas in vega-providers
/// `tests/test-providers.js`, extended with `drm` and `skip` from
/// `providers/types.ts`. Invalid list items are dropped and reported as
/// [ValidationIssue]s; an [Info] without a title, type or linkList fails the
/// call. Optional fields of the wrong type are ignored, not fatal.
///
/// vega-app@9ccc0c8 has no DRM support (there is no `streamDrm.ts` at that
/// commit), so [validateDrm] implements the rules of Requirement 20.4 and
/// the `StreamDrm` type of vega-providers `providers/types.ts` directly.
///
/// Issue reasons never contain field values, so DRM keys, license URLs and
/// tokens in links cannot reach the log (Requirement 27.3).
library;

import 'json_util.dart';
import 'models.dart';
import 'watch_errors.dart';

/// Why one item (or one field of an item) was dropped.
class ValidationIssue {
  const ValidationIssue(this.path, this.reason);

  /// For example `[3].link` or `linkList[0].directLinks[2]`.
  final String path;
  final String reason;

  @override
  String toString() => '$path: $reason';
}

/// Valid items plus the issues found while validating.
class Validated<T> {
  const Validated(this.value, this.issues);

  final T value;
  final List<ValidationIssue> issues;
}

/// `Provider X op returned T, expected an array` unless [raw] is a list
/// (Requirement 20.2).
List<dynamic> requireArray(Object? raw, String providerValue, String operation) {
  if (raw is List) {
    return raw;
  }
  throw WatchFailure(
    WatchFailure.invalidResult,
    'Provider $providerValue $operation returned ${jsTypeOf(raw)}, expected an array',
  );
}

/// The JavaScript `typeof` name of a decoded JSON value (`null` for null).
String jsTypeOf(Object? value) => switch (value) {
  null => 'null',
  String() => 'string',
  num() => 'number',
  bool() => 'boolean',
  _ => 'object',
};

bool _isNonEmptyString(Object? value) => value is String && value.isNotEmpty;

String? _missing(Map<String, dynamic> map, List<String> fields) {
  for (final field in fields) {
    if (!_isNonEmptyString(map[field])) {
      return field;
    }
  }
  return null;
}

String _describe(Object? value, String field) =>
    value == null ? '$field is missing' : '$field must be a non-empty string';

/// Validates a list of posts. Each needs a non-empty title, link and image.
/// [providerValue], when given, is set as every post's `provider`.
Validated<List<Post>> validatePosts(List<dynamic> raw, {String? providerValue}) {
  final issues = <ValidationIssue>[];
  final posts = <Post>[];
  for (var i = 0; i < raw.length; i++) {
    final map = jsonMap(raw[i]);
    if (map == null) {
      issues.add(ValidationIssue('[$i]', 'not an object'));
      continue;
    }
    final missing = _missing(map, const ['title', 'link', 'image']);
    if (missing != null) {
      issues.add(ValidationIssue('[$i].$missing', _describe(map[missing], missing)));
      continue;
    }
    final post = Post.fromJson(map);
    posts.add(
      providerValue == null
          ? post
          : Post(
              title: post.title,
              link: post.link,
              image: post.image,
              provider: providerValue,
              tag: post.tag,
              cornerTag: post.cornerTag,
              aspectRatio: post.aspectRatio,
              borderRadius: post.borderRadius,
            ),
    );
  }
  return Validated(posts, issues);
}

/// Validates catalog rows or genres: a non-empty title and a string filter.
Validated<List<Catalog>> validateCatalog(List<dynamic> raw) {
  final issues = <ValidationIssue>[];
  final out = <Catalog>[];
  for (var i = 0; i < raw.length; i++) {
    final map = jsonMap(raw[i]);
    if (map == null) {
      issues.add(ValidationIssue('[$i]', 'not an object'));
      continue;
    }
    final title = jsonLooseString(map['title']);
    if (title == null) {
      issues.add(ValidationIssue('[$i].title', _describe(map['title'], 'title')));
      continue;
    }
    if (map['filter'] is! String) {
      issues.add(ValidationIssue('[$i].filter', 'filter must be a string'));
      continue;
    }
    out.add(Catalog(title: title, filter: map['filter'] as String));
  }
  return Validated(out, issues);
}

/// Validates `getMeta`. Throws [WatchFailure] (`invalid_result`) when the
/// result is not an object or lacks a title, type or linkList array; bad
/// links and direct links are dropped.
Validated<Info> validateInfo(Object? raw, {String providerValue = 'provider'}) {
  final map = jsonMap(raw);
  if (map == null) {
    throw WatchFailure(
      WatchFailure.invalidResult,
      'Provider $providerValue getMeta returned ${jsTypeOf(raw)}, expected an object',
    );
  }
  final missing = _missing(map, const ['title', 'type']);
  if (missing != null) {
    throw WatchFailure(
      WatchFailure.invalidResult,
      'Provider $providerValue getMeta returned no $missing',
    );
  }
  final rawLinks = map['linkList'];
  if (rawLinks is! List) {
    throw WatchFailure(
      WatchFailure.invalidResult,
      'Provider $providerValue getMeta returned no linkList',
    );
  }
  final issues = <ValidationIssue>[];
  final links = <LinkGroup>[];
  for (var i = 0; i < rawLinks.length; i++) {
    final link = jsonMap(rawLinks[i]);
    if (link == null) {
      issues.add(ValidationIssue('linkList[$i]', 'not an object'));
      continue;
    }
    if (!_isNonEmptyString(link['title'])) {
      issues.add(
        ValidationIssue('linkList[$i].title', _describe(link['title'], 'title')),
      );
      continue;
    }
    final directLinks = <DirectLink>[];
    final rawDirect = link['directLinks'];
    if (rawDirect != null && rawDirect is! List) {
      issues.add(ValidationIssue('linkList[$i].directLinks', 'not an array'));
    }
    if (rawDirect is List) {
      for (var j = 0; j < rawDirect.length; j++) {
        final direct = jsonMap(rawDirect[j]);
        final path = 'linkList[$i].directLinks[$j]';
        if (direct == null) {
          issues.add(ValidationIssue(path, 'not an object'));
          continue;
        }
        final missingField = _missing(direct, const ['title', 'link']);
        if (missingField != null) {
          issues.add(
            ValidationIssue(
              '$path.$missingField',
              _describe(direct[missingField], missingField),
            ),
          );
          continue;
        }
        final parsed = DirectLink.fromJson(direct);
        final type = parsed.type;
        directLinks.add(
          type == null || type == 'movie' || type == 'series'
              ? parsed
              : DirectLink(
                  title: parsed.title,
                  link: parsed.link,
                  image: parsed.image,
                  description: parsed.description,
                  skip: parsed.skip,
                ),
        );
      }
    }
    links.add(
      LinkGroup(
        title: link['title'] as String,
        quality: jsonLooseString(link['quality']),
        episodesLink: jsonNonEmptyString(link['episodesLink']),
        directLinks: directLinks,
      ),
    );
  }
  final base = Info.fromJson(map);
  final info = Info(
    title: base.title,
    type: base.type,
    image: base.image,
    synopsis: base.synopsis,
    poster: base.poster,
    logo: base.logo,
    imdbId: base.imdbId,
    tmdbId: base.tmdbId,
    rating: base.rating,
    webUrl: base.webUrl,
    tags: base.tags,
    cast: base.cast,
    linkList: links,
  );
  return Validated(info, issues);
}

/// Validates `getEpisodes`: each episode needs a non-empty title and link.
Validated<List<EpisodeLink>> validateEpisodes(List<dynamic> raw) {
  final issues = <ValidationIssue>[];
  final out = <EpisodeLink>[];
  for (var i = 0; i < raw.length; i++) {
    final map = jsonMap(raw[i]);
    if (map == null) {
      issues.add(ValidationIssue('[$i]', 'not an object'));
      continue;
    }
    final missing = _missing(map, const ['title', 'link']);
    if (missing != null) {
      issues.add(ValidationIssue('[$i].$missing', _describe(map[missing], missing)));
      continue;
    }
    out.add(EpisodeLink.fromJson(map));
  }
  return Validated(out, issues);
}

/// Validates `getStream`: each stream needs a non-empty server, link and
/// type. Streams with an invalid `drm` are dropped (Requirement 20.4), and so
/// are all DRM streams when [forDownload] is true (Requirement 20.5).
/// Subtitle tracks without a `uri` are dropped.
Validated<List<VideoStream>> validateStreams(
  List<dynamic> raw, {
  bool forDownload = false,
}) {
  final issues = <ValidationIssue>[];
  final out = <VideoStream>[];
  for (var i = 0; i < raw.length; i++) {
    final map = jsonMap(raw[i]);
    if (map == null) {
      issues.add(ValidationIssue('[$i]', 'not an object'));
      continue;
    }
    final missing = _missing(map, const ['server', 'link', 'type']);
    if (missing != null) {
      issues.add(ValidationIssue('[$i].$missing', _describe(map[missing], missing)));
      continue;
    }
    Map<String, dynamic>? drm;
    if (map['drm'] != null) {
      final checked = validateDrm(map['drm']);
      if (checked.error != null) {
        issues.add(ValidationIssue('[$i].drm', checked.error!));
        continue;
      }
      drm = checked.drm;
      if (forDownload) {
        issues.add(ValidationIssue('[$i].drm', 'DRM streams cannot be downloaded'));
        continue;
      }
    }
    final subtitles = <SubtitleTrack>[];
    final rawSubs = jsonList(map['subtitles']) ?? const [];
    for (var j = 0; j < rawSubs.length; j++) {
      final sub = jsonMap(rawSubs[j]);
      if (sub == null || !_isNonEmptyString(sub['uri'])) {
        issues.add(ValidationIssue('[$i].subtitles[$j]', 'uri is missing'));
        continue;
      }
      subtitles.add(SubtitleTrack.fromJson(sub));
    }
    final stream = VideoStream.fromJson(map);
    out.add(
      VideoStream(
        server: stream.server,
        link: stream.link,
        type: stream.type,
        quality: stream.quality,
        tag: stream.tag,
        tags: stream.tags,
        headers: {
          for (final e in stream.headers.entries)
            if (!_hasLineBreak(e.key) && !_hasLineBreak(e.value)) e.key: e.value,
        },
        subtitles: subtitles,
        drm: drm,
        skip: stream.skip,
      ),
    );
  }
  return Validated(out, issues);
}

bool _hasLineBreak(String s) => s.contains('\r') || s.contains('\n');

/// DRM systems a stream may declare.
const drmTypes = {'widevine', 'playready', 'clearkey', 'fairplay'};

final _hex32 = RegExp(r'^[0-9a-fA-F]{32}$');

bool _isHttpUrl(Object? value) {
  if (value is! String || value.trim().isEmpty) return false;
  final uri = Uri.tryParse(value.trim());
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

/// Checks a stream's `drm` object (Requirement 20.4):
///
/// - `type` is one of [drmTypes]
/// - `clearKeys` is allowed only for `clearkey`; every key id and key is 32
///   hex digits, there is at least one pair, and there is no license server
/// - otherwise `licenseServer` is an http(s) URL
/// - `headers` (license request headers) is a string map without CR or LF
/// - `certificateUrl`, when present, is an http(s) URL
///
/// Returns the normalised configuration with only known keys, or an error
/// that names the rule (never a value).
({Map<String, dynamic>? drm, String? error}) validateDrm(Object? raw) {
  final map = jsonMap(raw);
  if (map == null) {
    return (drm: null, error: 'drm must be an object');
  }
  final type = jsonString(map['type'])?.trim().toLowerCase();
  if (type == null || !drmTypes.contains(type)) {
    return (drm: null, error: 'drm type is not supported');
  }

  final headers = <String, String>{};
  if (map['headers'] != null) {
    final rawHeaders = jsonMap(map['headers']);
    if (rawHeaders == null) {
      return (drm: null, error: 'drm headers must be an object');
    }
    for (final e in rawHeaders.entries) {
      final v = e.value;
      if (v is! String || _hasLineBreak(e.key) || _hasLineBreak(v)) {
        return (drm: null, error: 'drm headers must be strings without line breaks');
      }
      headers[e.key] = v;
    }
  }

  final licenseServer = jsonString(map['licenseServer'])?.trim() ?? '';
  final out = <String, dynamic>{'type': type};

  if (map['clearKeys'] != null) {
    if (type != 'clearkey') {
      return (drm: null, error: 'drm clearKeys are only allowed for clearkey');
    }
    final keys = jsonMap(map['clearKeys']);
    if (keys == null || keys.isEmpty) {
      return (drm: null, error: 'drm clearKeys must be a non-empty object');
    }
    for (final e in keys.entries) {
      final v = e.value;
      if (!_hex32.hasMatch(e.key) || v is! String || !_hex32.hasMatch(v)) {
        return (drm: null, error: 'drm clearKeys must map 32-hex-digit ids to 32-hex-digit keys');
      }
    }
    if (licenseServer.isNotEmpty) {
      return (drm: null, error: 'drm clearKeys cannot be combined with a licenseServer');
    }
    out['clearKeys'] = {
      for (final e in keys.entries) e.key.toLowerCase(): (e.value as String).toLowerCase(),
    };
  } else {
    if (!_isHttpUrl(licenseServer)) {
      return (drm: null, error: 'drm licenseServer must be an http(s) URL');
    }
    out['licenseServer'] = licenseServer;
  }

  if (headers.isNotEmpty) {
    out['headers'] = headers;
  }
  if (map['certificateUrl'] != null) {
    if (!_isHttpUrl(map['certificateUrl'])) {
      return (drm: null, error: 'drm certificateUrl must be an http(s) URL');
    }
    out['certificateUrl'] = (map['certificateUrl'] as String).trim();
  }
  if (map['multiDrm'] is bool) {
    out['multiDrm'] = map['multiDrm'];
  }
  if (jsonNonEmptyString(map['contentId']) case final contentId?) {
    out['contentId'] = contentId;
  }
  if (map['base64Certificate'] is bool) {
    out['base64Certificate'] = map['base64Certificate'];
  }
  return (drm: out, error: null);
}
