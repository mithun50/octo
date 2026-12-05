/// Side-loaded subtitles for the video player: fetching a provider's
/// subtitle file and parsing it into video_player captions.
///
/// vega-app@9ccc0c8 hands subtitle URIs to react-native-video, which loads
/// them with the stream's request headers. Octo fetches the file itself
/// (video_player only takes parsed captions), with the playing stream's
/// headers minus its `Cookie` when the subtitle is on another host, so the
/// jar cookies of one site never go to another.
library;

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:video_player/video_player.dart';

import '../watch/host/url_guard.dart';
import '../watch/models.dart';
import '../watch/stream_rules.dart';
import '../watch/watch_errors.dart';

/// Downloads a subtitle file as text.
typedef SubtitleFetcher =
    Future<String> Function(Uri uri, Map<String, String> headers);

/// Subtitle files larger than this are refused.
const subtitleMaxBytes = 5 * 1024 * 1024;

/// How long a subtitle download may take (vega-app's provider request
/// timeout).
const subtitleTimeout = Duration(seconds: 30);

/// The headers for fetching [subtitleUri] while [stream] plays: the stream's
/// headers, without `Cookie` unless the subtitle is on the stream's host.
Map<String, String> subtitleHeaders(VideoStream? stream, String subtitleUri) {
  if (stream == null) return const {};
  final streamHost = Uri.tryParse(stream.link.trim())?.host.toLowerCase();
  final subtitleHost = Uri.tryParse(subtitleUri.trim())?.host.toLowerCase();
  final sameHost = streamHost != null && streamHost.isNotEmpty && streamHost == subtitleHost;
  return {
    for (final e in stream.headers.entries)
      if (sameHost || e.key.toLowerCase() != 'cookie') e.key: e.value,
  };
}

/// A [SubtitleFetcher] on [dio]: http(s) only, no private hosts, at most
/// [subtitleMaxBytes], [subtitleTimeout] overall. The text is read as UTF-8
/// with malformed bytes replaced, since providers serve Latin-1 files too.
SubtitleFetcher dioSubtitleFetcher(Dio dio) => (uri, headers) async {
  final url = validateProviderUrl(uri.toString());
  final cancelToken = CancelToken();
  var tooLarge = false;
  try {
    final response = await dio
        .getUri<List<int>>(
          url,
          cancelToken: cancelToken,
          options: Options(
            headers: headers,
            responseType: ResponseType.bytes,
            validateStatus: (_) => true,
            receiveTimeout: subtitleTimeout,
            sendTimeout: subtitleTimeout,
          ),
          onReceiveProgress: (received, total) {
            if (received > subtitleMaxBytes || total > subtitleMaxBytes) {
              tooLarge = true;
              cancelToken.cancel('too large');
            }
          },
        )
        .timeout(subtitleTimeout);
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw WatchFailure(
        WatchFailure.network,
        'The subtitle file could not be loaded (HTTP $status)',
      );
    }
    final data = response.data ?? const <int>[];
    if (data.length > subtitleMaxBytes) {
      throw const WatchFailure(WatchFailure.invalidResult, 'The subtitle file is too large');
    }
    return utf8.decode(data, allowMalformed: true);
  } on DioException catch (e) {
    if (tooLarge) {
      throw const WatchFailure(WatchFailure.invalidResult, 'The subtitle file is too large');
    }
    throw WatchFailure(WatchFailure.network, 'Could not reach ${url.host} (${e.type.name})');
  }
};

/// Fetches [track] with [headers] and parses it. Throws [WatchFailure] for
/// TTML (video_player has no TTML parser), for files without cues and for
/// download errors.
Future<ClosedCaptionFile> loadCaptionFile(
  SubtitleTrack track, {
  required Map<String, String> headers,
  required SubtitleFetcher fetch,
}) async {
  if (subtitleFormatOf(track) == SubtitleFormat.unsupported) {
    throw const WatchFailure(WatchFailure.invalidResult, 'This subtitle format is not supported yet');
  }
  final uri = Uri.tryParse(track.uri.trim());
  if (uri == null) {
    throw const WatchFailure(WatchFailure.blockedUrl, 'The subtitle link is not valid');
  }
  final text = await fetch(uri, headers);
  final ClosedCaptionFile file;
  try {
    file = switch (subtitleFormatOf(track, content: text)) {
      SubtitleFormat.webVtt => WebVTTCaptionFile(text),
      SubtitleFormat.subRip => SubRipCaptionFile(text),
      _ => throw const WatchFailure(WatchFailure.invalidResult, 'This subtitle format is not supported yet'),
    };
  } on WatchFailure {
    rethrow;
  } on Object {
    throw const WatchFailure(WatchFailure.invalidResult, 'The subtitle file could not be read');
  }
  if (file.captions.isEmpty) {
    throw const WatchFailure(WatchFailure.invalidResult, 'The subtitle file has no lines');
  }
  return file;
}
