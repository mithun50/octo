// Logic follows vega-app@9ccc0c8 src/lib/hooks/useStream.ts (Apache-2.0).
/// What happens to a provider's stream list between `getStream` and the
/// player, and which subtitle track starts on.
///
/// vega-app keeps the provider's order (no sorting). It hides the qualities
/// the user excluded, but never all of them: when every stream would be
/// hidden the full list is kept (useStream.ts:480-487, and the same rule for
/// a movie's link groups in `src/screens/home/Info.tsx:193-203`). Subtitle
/// tracks of every server are offered for whichever server plays
/// (useStream.ts:551-590).
library;

import 'models.dart';

/// The qualities the user can hide (vega-app `Preference.tsx` offers the
/// same three).
const excludableQualities = ['360p', '480p', '720p'];

final _digits = RegExp(r'^\d+$');

/// A quality as the exclusion list names it: `720` and `720p` are both
/// `720p`; other labels are trimmed and lowercased; null when empty.
String? qualityLabel(String? quality) {
  final q = quality?.trim().toLowerCase() ?? '';
  if (q.isEmpty) return null;
  return _digits.hasMatch(q) ? '${q}p' : q;
}

/// [streams] without the [excluded] qualities, in provider order; all of
/// [streams] when that would leave none.
List<VideoStream> withoutExcludedQualities(
  List<VideoStream> streams,
  Set<String> excluded,
) {
  if (excluded.isEmpty) return streams;
  final kept = [
    for (final s in streams)
      if (!excluded.contains(qualityLabel(s.quality))) s,
  ];
  return kept.isEmpty ? streams : kept;
}

/// A movie's link groups without the [excluded] qualities; groups without a
/// quality always stay, and all groups stay when none would be left.
List<LinkGroup> linkGroupsWithoutExcluded(
  List<LinkGroup> groups,
  Set<String> excluded,
) {
  if (excluded.isEmpty) return groups;
  final kept = [
    for (final g in groups)
      if (qualityLabel(g.quality) == null ||
          !excluded.contains(qualityLabel(g.quality)))
        g,
  ];
  return kept.isEmpty ? groups : kept;
}

bool _isHttpUri(String uri) {
  final parsed = Uri.tryParse(uri);
  if (parsed == null || parsed.host.isEmpty) return false;
  final scheme = parsed.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https';
}

/// The subtitle tracks of every stream, in order, each URI once.
///
/// URIs are trimmed. vega-app also accepts `file://` and `content://`
/// tracks of downloaded files; Octo has no downloads, so only http(s)
/// tracks are kept.
List<SubtitleTrack> subtitlesOf(Iterable<VideoStream> streams) {
  final seen = <String>{};
  final out = <SubtitleTrack>[];
  for (final stream in streams) {
    for (final track in stream.subtitles) {
      final uri = track.uri.trim();
      if (uri.isEmpty || !_isHttpUri(uri) || !seen.add(uri)) continue;
      out.add(
        uri == track.uri
            ? track
            : SubtitleTrack(
                title: track.title,
                language: track.language,
                type: track.type,
                uri: uri,
              ),
      );
    }
  }
  return out;
}

/// Subtitle file formats.
enum SubtitleFormat { webVtt, subRip, unsupported }

/// The format of [track] from its MIME type, else its file extension, else
/// the start of [content] (`WEBVTT`, or `<` for XML formats such as TTML).
/// video_player reads WebVTT and SubRip; TTML is reported as unsupported.
/// Null when only the content could tell and [content] is not given.
SubtitleFormat? subtitleFormatOf(SubtitleTrack track, {String? content}) {
  final type = track.type.trim().toLowerCase();
  if (type.contains('vtt')) return SubtitleFormat.webVtt;
  if (type.contains('subrip') || type.contains('srt')) {
    return SubtitleFormat.subRip;
  }
  if (type.contains('ttml') || type.contains('dfxp')) {
    return SubtitleFormat.unsupported;
  }
  final path = (Uri.tryParse(track.uri.trim())?.path ?? '').toLowerCase();
  if (path.endsWith('.vtt')) return SubtitleFormat.webVtt;
  if (path.endsWith('.srt')) return SubtitleFormat.subRip;
  if (path.endsWith('.ttml') || path.endsWith('.dfxp') || path.endsWith('.xml')) {
    return SubtitleFormat.unsupported;
  }
  if (content == null) return null;
  final text = content.replaceFirst('\uFEFF', '').trimLeft();
  if (text.startsWith('WEBVTT')) return SubtitleFormat.webVtt;
  if (text.startsWith('<')) return SubtitleFormat.unsupported;
  // providers often serve SubRip as text/plain without an extension
  return SubtitleFormat.subRip;
}

/// The track to turn on by itself: the first whose language or title
/// matches [remembered] (case-insensitive), or null when nothing is
/// remembered or nothing matches. Subtitles start off otherwise, as in
/// vega-app@9ccc0c8 `src/screens/home/Player.tsx:2054-2082`.
int? rememberedSubtitleIndex(List<SubtitleTrack> tracks, String? remembered) {
  final want = remembered?.trim().toLowerCase() ?? '';
  if (want.isEmpty) return null;
  for (var i = 0; i < tracks.length; i++) {
    if (tracks[i].language.trim().toLowerCase() == want ||
        tracks[i].title.trim().toLowerCase() == want) {
      return i;
    }
  }
  return null;
}

/// What to remember for [track]: its language, else its title (vega-app
/// stores `track.language`).
String subtitleMemoryOf(SubtitleTrack track) {
  final language = track.language.trim();
  return language.isNotEmpty ? language : track.title.trim();
}

/// A label for [track] in the subtitle list.
String subtitleLabel(SubtitleTrack track, int index) {
  final title = track.title.trim();
  final language = track.language.trim();
  if (title.isNotEmpty && language.isNotEmpty && title.toLowerCase() != language.toLowerCase()) {
    return '$title ($language)';
  }
  if (title.isNotEmpty) return title;
  if (language.isNotEmpty) return language;
  return 'Track ${index + 1}';
}
