/// Turns a video id into a playable, validated audio stream URL
/// (design.md section 9, milestone M1).
///
/// A port of the client walk in mochy:app/.../utils/YTPlayerUtils.kt
/// (`resolvePlaybackData`, `selectAudioFormatCandidates`, `validateStatus`),
/// without PoTokens or signature deciphering: formats that only come with a
/// `signatureCipher` are skipped.
library;

import 'dart:developer' as developer;

import 'package:dio/dio.dart';

import '../innertube/failures.dart';
import '../innertube/http.dart';
import '../innertube/innertube.dart';
import '../innertube/json_path.dart';

/// The user's audio quality setting.
enum AudioQuality { auto, low, medium, high }

/// A stream URL that answered a probe for its last byte.
class ResolvedStream {
  const ResolvedStream({
    required this.url,
    required this.headers,
    required this.expiresAt,
    required this.itag,
    required this.mimeType,
    required this.bitrate,
    required this.client,
    this.contentLength,
    this.loudnessDb,
    this.sampleRate,
  });

  final Uri url;

  /// Headers the player must send with every request for [url]
  /// ([YouTubeClient.streamHeaders] of the client that served it).
  final Map<String, String> headers;

  /// When googlevideo stops accepting [url] (`streamingData.expiresInSeconds`
  /// after the player answer).
  final DateTime expiresAt;
  final int itag;

  /// For example `audio/webm; codecs="opus"`.
  final String mimeType;
  final int bitrate;
  final int? contentLength;

  /// How many dB the track is louder than YouTube's reference level
  /// ([loudnessDbOf]), for loudness normalization.
  final double? loudnessDb;

  /// The serving client's label ([YouTubeClient.label]), e.g. "visionOS".
  final String client;
  final int? sampleRate;

  /// The codec in [mimeType], or null.
  String? get codec => codecOf(mimeType);

  /// "OPUS", "AAC", or the codec name in capitals.
  String get codecLabel {
    final c = (codec ?? '').toLowerCase();
    if (c.contains('opus')) return 'OPUS';
    if (c.contains('mp4a')) return 'AAC';
    if (c.isEmpty) {
      final sub = mimeType.split(';').first.split('/').last.trim();
      return sub.toUpperCase();
    }
    return c.split('.').first.toUpperCase();
  }

  bool isExpiredAt(DateTime now) => !expiresAt.isAfter(now);

  @override
  String toString() =>
      'ResolvedStream($client itag $itag $codecLabel ${bitrate ~/ 1000}k, '
      'expires $expiresAt)';
}

/// One line of the playback log shown in the stream diagnostics screen.
class PlaybackLogEntry {
  const PlaybackLogEntry({
    required this.at,
    required this.level,
    required this.message,
  });

  final DateTime at;

  /// DEBUG, INFO, WARNING, BOT or ERROR (Mochy's PlaybackLogLevel).
  final String level;
  final String message;

  @override
  String toString() => '${at.toIso8601String()} $level $message';
}

/// Why no stream could be resolved. [attempts] lists what each client said,
/// in the order they were asked.
sealed class StreamFailure implements Exception {
  const StreamFailure([this.attempts = const []]);

  final List<String> attempts;

  String get message;

  @override
  String toString() => message;
}

/// YouTube answered 429. Nothing else is asked: every client goes to the
/// same host, and more requests only keep the limit in place.
final class RateLimited extends StreamFailure {
  const RateLimited([super.attempts]);

  @override
  String get message =>
      'YouTube is limiting requests from this network. Try again in a few minutes.';
}

/// "Sign in to confirm you're not a bot": YouTube doubts this network.
final class BotCheck extends StreamFailure {
  const BotCheck(this.detail, [super.attempts]);

  final String detail;

  @override
  String get message => 'YouTube wants a bot check from this network ($detail)';
}

/// The song is only streamed to YouTube Music Premium members.
final class PremiumOnly extends StreamFailure {
  const PremiumOnly(this.detail, [super.attempts]);

  final String detail;

  @override
  String get message =>
      'This song is only for YouTube Music Premium members ($detail)';
}

/// An age or content gate (`AGE_CHECK_REQUIRED`, `LOGIN_REQUIRED`, ...).
final class Restricted extends StreamFailure {
  const Restricted(this.status, this.reason, [super.attempts]);

  final String status;
  final String? reason;

  @override
  String get message =>
      'YouTube restricts this song ($status${reason == null ? '' : ': $reason'})';
}

/// No client produced a URL that serves the whole file.
final class Unavailable extends StreamFailure {
  const Unavailable(super.attempts);

  @override
  String get message {
    if (attempts.isEmpty) return "YouTube didn't return a playable stream";
    final others = attempts.length - 1;
    return others > 0
        ? "YouTube wouldn't stream this song (${attempts.first}; $others other attempts failed too)"
        : "YouTube wouldn't stream this song (${attempts.first})";
  }
}

/// Nothing reached YouTube: no player request got an answer, or every
/// stream probe lost the connection.
final class NetworkFailure extends StreamFailure {
  const NetworkFailure(this.detail, [super.attempts]);

  final String detail;

  @override
  String get message => "Couldn't reach YouTube ($detail)";
}

/// Playability statuses that mean "this client may not serve it, another
/// one might" (YTPlayerUtils.kt `RESTRICTED_STATUSES`).
const List<String> restrictedStatuses = [
  'AGE_CHECK_REQUIRED',
  'AGE_VERIFICATION_REQUIRED',
  'LOGIN_REQUIRED',
  'CONTENT_CHECK_REQUIRED',
];

final RegExp _codecsPattern = RegExp(r'codecs="([^"]+)"');

/// The first codec named in a format's `mimeType`
/// (YTPlayerUtils.kt `extractCodec`).
String? codecOf(String mimeType) {
  final m = _codecsPattern.firstMatch(mimeType);
  if (m == null) return null;
  final first = m.group(1)!.split(',').first.trim();
  return first.isEmpty ? null : first;
}

/// YouTube's reference level, the same -14 LUFS Spotify plays at by default.
const double referenceLoudnessLkfs = -14;

/// How many dB louder than [referenceLoudnessLkfs] a player answer's
/// `playerConfig.audioConfig` says the track is, or null.
///
/// `loudnessDb` is that difference already, but visionOS and iPadOS leave it
/// out and only send the absolute level (`trackAbsoluteLoudnessLkfs`, and
/// `perceptualLoudnessDb` with the same value): -10.6 there means 3.4 dB too
/// loud, not 10.6 dB too quiet.
double? loudnessDbOf(Map<String, dynamic>? audioConfig) {
  final relative = jDouble(audioConfig, const ['loudnessDb']);
  if (relative != null) return relative;
  final absolute =
      jDouble(audioConfig, const ['trackAbsoluteLoudnessLkfs']) ??
      jDouble(audioConfig, const ['perceptualLoudnessDb']);
  return absolute == null ? null : absolute - referenceLoudnessLkfs;
}

int _codecRank(String? codec) {
  if (codec == null || codec.trim().isEmpty) return 0;
  final c = codec.toLowerCase();
  if (c.contains('opus')) return 3;
  if (c.contains('mp4a')) return 2;
  return 1;
}

int _audioQualityRank(String? label) => switch (label) {
  'AUDIO_QUALITY_HIGH' => 3,
  'AUDIO_QUALITY_MEDIUM' => 2,
  'AUDIO_QUALITY_LOW' => 1,
  _ => 0,
};

bool _hasText(Object? v) => v is String && v.isNotEmpty;

bool _hasDirectUrl(Map<String, dynamic> f) => _hasText(f['url']);

int _bitrateOf(Map<String, dynamic> f) => jInt(f, const ['bitrate']) ?? 0;

String _mimeOf(Map<String, dynamic> f) => jStr(f, const ['mimeType']) ?? '';

/// PlayerResponse.kt `isAudio` (no width), and not a video mime type.
bool _isAudioFormat(Map<String, dynamic> f) =>
    f['width'] == null && !_mimeOf(f).startsWith('video/');

/// PlayerResponse.kt `isOriginal`: not an auto-dubbed track.
bool _isOriginal(Map<String, dynamic> f) =>
    jAt(f, const ['audioTrack', 'isAutoDubbed']) == null;

List<T> _stableSorted<T>(List<T> items, int Function(T a, T b) compare) {
  final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
  indexed.sort((a, b) {
    final c = compare(a.$2, b.$2);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// The quality [quality] stands for on this network: AUTO is MEDIUM on a
/// metered network and HIGH otherwise.
AudioQuality effectiveAudioQuality(
  AudioQuality quality, {
  required bool metered,
}) => switch (quality) {
  AudioQuality.auto => metered ? AudioQuality.medium : AudioQuality.high,
  _ => quality,
};

/// Orders a player answer's `streamingData.adaptiveFormats` for [quality],
/// best candidate first (YTPlayerUtils.kt `selectAudioFormatCandidates`).
///
/// 1. Keeps audio formats with a bitrate and a `url` or a cipher, preferring
///    original (not auto-dubbed) tracks when there are any.
/// 2. Target bitrate: LOW 70,000, MEDIUM 135,000, HIGH none.
/// 3. "Higher" order, all descending: direct URL first, `audioQuality`
///    label, channels (default 2), bitrate, codec (opus, mp4a, other),
///    sample rate.
/// 4. With a target: formats at or below it in "higher" order, then the ones
///    above it by ascending bitrate.
List<Map<String, dynamic>> rankAudioFormats(
  List<Map<String, dynamic>> adaptiveFormats,
  AudioQuality quality, {
  required bool metered,
}) {
  final audio = [
    for (final f in adaptiveFormats)
      if (_isAudioFormat(f) &&
          _bitrateOf(f) > 0 &&
          (_hasDirectUrl(f) ||
              _hasText(f['signatureCipher']) ||
              _hasText(f['cipher'])))
        f,
  ];
  if (audio.isEmpty) return [];
  final original = audio.where(_isOriginal).toList();
  final usable = original.isNotEmpty ? original : audio;

  final target = switch (effectiveAudioQuality(quality, metered: metered)) {
    AudioQuality.low => 70000,
    AudioQuality.medium => 135000,
    _ => null,
  };

  int direct(Map<String, dynamic> f) => _hasDirectUrl(f) ? 1 : 0;
  int codec(Map<String, dynamic> f) => _codecRank(codecOf(_mimeOf(f)));
  int sampleRate(Map<String, dynamic> f) =>
      jInt(f, const ['audioSampleRate']) ?? 0;

  int preferHigher(Map<String, dynamic> a, Map<String, dynamic> b) {
    var c = direct(b).compareTo(direct(a));
    if (c != 0) return c;
    c = _audioQualityRank(
      jStr(b, const ['audioQuality']),
    ).compareTo(_audioQualityRank(jStr(a, const ['audioQuality'])));
    if (c != 0) return c;
    c = (jInt(b, const ['audioChannels']) ?? 2).compareTo(
      jInt(a, const ['audioChannels']) ?? 2,
    );
    if (c != 0) return c;
    c = _bitrateOf(b).compareTo(_bitrateOf(a));
    if (c != 0) return c;
    c = codec(b).compareTo(codec(a));
    if (c != 0) return c;
    return sampleRate(b).compareTo(sampleRate(a));
  }

  int preferLowerAboveTarget(Map<String, dynamic> a, Map<String, dynamic> b) {
    var c = direct(b).compareTo(direct(a));
    if (c != 0) return c;
    c = _bitrateOf(a).compareTo(_bitrateOf(b));
    if (c != 0) return c;
    c = codec(b).compareTo(codec(a));
    if (c != 0) return c;
    return sampleRate(b).compareTo(sampleRate(a));
  }

  if (target == null) return _stableSorted(usable, preferHigher);
  return [
    ..._stableSorted(
      usable.where((f) => _bitrateOf(f) <= target).toList(),
      preferHigher,
    ),
    ..._stableSorted(
      usable.where((f) => _bitrateOf(f) > target).toList(),
      preferLowerAboveTarget,
    ),
  ];
}

class _CacheEntry {
  const _CacheEntry(this.stream, this.quality, this.metered);

  final ResolvedStream stream;
  final AudioQuality quality;
  final bool metered;
}

/// What the walk learned so far, for the final error.
class _Walk {
  final List<String> failures = [];
  bool botChecked = false;
  bool premiumOnly = false;
  String? restrictedStatus;
  String? restrictedReason;

  /// Player requests that got an answer (any status, or a broken body).
  int httpAnswers = 0;

  /// Player requests that got no answer at all.
  int transportErrors = 0;

  /// Stream probes that got an HTTP status, and ones that got nothing.
  int probeAnswers = 0;
  int probeTransportErrors = 0;

  /// The connection dropped while asking the main client or probing its
  /// stream. The fallback clients are often refused (a bot check, HTTP 403)
  /// where the main one is not, so their refusals then say nothing about
  /// the song.
  bool mainUnreached = false;

  /// The last stream probe was answered with HTTP 403.
  bool streamRefused = false;

  /// Nothing reached YouTube or googlevideo: every player request, or every
  /// stream probe of the answers that came back, failed without an answer.
  bool get lostConnection =>
      mainUnreached ||
      (httpAnswers == 0 && transportErrors > 0) ||
      (probeAnswers == 0 && probeTransportErrors > 0);
}

class _ProbeResult {
  const _ProbeResult(this.ok, {this.status, this.error});

  final bool ok;
  final int? status;
  final String? error;

  String get describe => status != null ? 'probe HTTP $status' : 'probe $error';
}

/// Resolves video ids to validated stream URLs by walking the M1 clients.
class StreamResolver {
  StreamResolver(this._it, {Dio? probeDio, DateTime Function()? clock})
    : _probeDio =
          probeDio ??
          createMusicDio(
            // together the 12 s a probe may take (the Android adapter adds them)
            connectTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 7),
          ),
      _clock = clock ?? DateTime.now;

  final InnerTube _it;
  final Dio _probeDio;
  final DateTime Function() _clock;

  /// Asked first: the only client measured to serve whole files without a
  /// PoToken (YTPlayerUtils.kt `MAIN_CLIENT`).
  static const YouTubeClient mainClient = YouTubeClient.VISIONOS;

  /// Asked after [mainClient], in Mochy's `STREAM_FALLBACK_CLIENTS` order
  /// with the clients M1 can't use (PoToken or cipher) left out. Their URLs
  /// often stop at about 786 KB, which the probe catches.
  static const List<YouTubeClient> fallbackClients = [
    YouTubeClient.IPADOS,
    YouTubeClient.ANDROID_VR_1_43_32,
    YouTubeClient.ANDROID_VR_1_61_48,
    YouTubeClient.ANDROID_VR_1_65_10,
    YouTubeClient.ANDROID_VR_NO_AUTH,
  ];

  /// How long [mainClient] is left alone after two bot checks in a row.
  static const Duration botCheckRest = Duration(minutes: 30);

  /// How often [mainClient] gets a new visitor id when googlevideo refuses its
  /// stream. Measured 2026-12-18: 8 of 26 fresh ids were refused (HTTP 403)
  /// for every song and stayed so, the others played everything. Five more
  /// tries of about 0.7 s leave 1 failure in 1000, and a good id is kept.
  static const int maxVisitorRenewals = 5;

  /// Probed when a format has no `contentLength`: just past the ~786 KB an
  /// untokened URL serves.
  static const int untokenedWindowProbeByte = 1048576;

  /// A cached URL is handed out only while it has at least this long left.
  static const Duration expiryMargin = Duration(seconds: 30);

  static const int maxLogEntries = 300;

  final Map<String, _CacheEntry> _cache = {};
  final Map<String, Future<ResolvedStream>> _inflight = {};
  final List<PlaybackLogEntry> _log = [];
  DateTime? _mainRestingUntil;

  /// The most recent [maxLogEntries] log lines, oldest first.
  List<PlaybackLogEntry> get log => List.unmodifiable(_log);

  /// Until when [mainClient] is skipped after repeated bot checks, if it is.
  DateTime? get mainClientRestingUntil {
    final until = _mainRestingUntil;
    return until != null && _clock().isBefore(until) ? until : null;
  }

  /// Drops the cached URL for [videoId], for example after the player got a
  /// 403 from it.
  void invalidate(String videoId) {
    if (_cache.remove(videoId) != null) {
      _add('DEBUG', 'Dropped cached stream for $videoId');
    }
  }

  void clearLog() => _log.clear();

  /// Adds a line to the playback log, for the player's own events (errors,
  /// retries, skips) next to the resolver's.
  void note(String level, String message) => _add(level, message);

  /// Returns a stream URL for [videoId] that answered a probe for its last
  /// byte. Throws a [StreamFailure] when no client produced one.
  Future<ResolvedStream> resolve(
    String videoId, {
    AudioQuality quality = AudioQuality.auto,
    bool metered = false,
  }) {
    final cached = _cache[videoId];
    if (cached != null &&
        cached.quality == quality &&
        cached.metered == metered &&
        cached.stream.expiresAt.isAfter(_clock().add(expiryMargin))) {
      _add('DEBUG', 'Cached stream for $videoId (${cached.stream.client})');
      return Future.value(cached.stream);
    }
    final key = '$videoId|${quality.name}|$metered';
    final running = _inflight[key];
    if (running != null) return running;
    final future = _resolve(videoId, quality, metered);
    _inflight[key] = future;
    return future.whenComplete(() => _inflight.remove(key));
  }

  Future<ResolvedStream> _resolve(
    String videoId,
    AudioQuality quality,
    bool metered,
  ) async {
    _add(
      'INFO',
      'Resolving $videoId (${quality.name}${metered ? ', metered' : ''})',
    );
    final walk = _Walk();
    final clients = <YouTubeClient>[];
    final resting = mainClientRestingUntil;
    if (resting != null) {
      _add(
        'BOT',
        'Skipping ${mainClient.label}: resting after a bot check until '
            '${resting.toIso8601String()}',
      );
      walk.botChecked = true;
    } else {
      clients.add(mainClient);
    }
    clients.addAll(fallbackClients);
    // Resting only moves the main client to the end: the others rarely serve
    // a whole song, so leaving it out would stop all playback.
    if (resting != null) clients.add(mainClient);

    var visitorAsked = false;
    for (final client in clients) {
      // Every client lives on the same Google hosts: when the main one can't
      // be reached, the rest only make the listener wait. The player tries
      // again by itself once the connection is back.
      if (walk.httpAnswers == 0 &&
          (walk.mainUnreached || walk.transportErrors >= 2)) {
        _add('WARNING', 'No connection: not asking the other clients');
        break;
      }
      // IPADOS and ANDROID_VR send the web player's visitor id; the main
      // client has its own, so it does not wait for this.
      if (!client.ownVisitorId && !visitorAsked) {
        visitorAsked = true;
        await _ensureVisitor();
      }
      _add('DEBUG', 'Trying ${client.label}');
      final answer = await _playerFor(client, videoId, walk);
      if (answer == null) continue;
      var stream = await _streamFrom(client, answer, quality, metered, walk);
      for (
        var i = 0;
        i < maxVisitorRenewals &&
            stream == null &&
            walk.streamRefused &&
            client == mainClient;
        i++
      ) {
        _add(
          'WARNING',
          '${client.label} streams are refused for this visitor id: asking '
              'again with a fresh one',
        );
        if (!await _renewVisitor(client)) break;
        final again = await _ask(client, videoId, walk);
        if (again == null) break;
        stream = await _streamFrom(client, again, quality, metered, walk);
      }
      if (stream != null) {
        _cache[videoId] = _CacheEntry(stream, quality, metered);
        _add(
          'INFO',
          'Stream validated: client=${stream.client} itag=${stream.itag} '
              '${stream.codecLabel} ${stream.bitrate ~/ 1000}k '
              'bytes=${stream.contentLength ?? 0}',
        );
        return stream;
      }
    }

    final failure = _failureOf(walk);
    _add('ERROR', 'Playback failed for $videoId: ${failure.message}');
    throw failure;
  }

  Future<void> _ensureVisitor() async {
    final visitor = _it.visitorData;
    if (visitor != null && visitor.isNotEmpty) return;
    try {
      await _it.ensureVisitorData().timeout(InnerTube.playerTimeout);
    } on Exception catch (e) {
      _add('WARNING', 'Could not fetch visitorData: ${_shortReason(e)}');
    }
  }

  Future<bool> _renewVisitor(YouTubeClient client) async {
    try {
      await _it.visitorId(client);
      return true;
    } on Exception catch (e) {
      _add('WARNING', 'Could not mint a fresh visitor id: ${_shortReason(e)}');
      return false;
    }
  }

  /// The connection came back, perhaps through another network (Wi-Fi to
  /// mobile data): a bot check against the old one no longer counts.
  void networkChanged() {
    if (_mainRestingUntil == null) return;
    _mainRestingUntil = null;
    _add('INFO', 'Connection back: ${mainClient.label} is asked first again');
  }

  /// Asks [client] for the player answer. For [mainClient] a bot check gets
  /// one fresh visitor id and one more ask; a second bot check rests it.
  Future<Map<String, dynamic>?> _playerFor(
    YouTubeClient client,
    String videoId,
    _Walk walk,
  ) async {
    var answer = await _ask(client, videoId, walk);
    if (answer == null || client != mainClient || !_isBotCheck(answer)) {
      if (answer != null && client == mainClient) _mainRestingUntil = null;
      return answer;
    }
    // Already resting: one ask was enough.
    if (mainClientRestingUntil != null) return answer;
    _add(
      'BOT',
      'Bot check from ${client.label} (${_reasonOf(answer)}): minting a '
          'fresh visitor id and asking once more',
    );
    await _renewVisitor(client);
    answer = await _ask(client, videoId, walk);
    if (answer != null && _isBotCheck(answer)) {
      _mainRestingUntil = _clock().add(botCheckRest);
      _add(
        'BOT',
        'Bot check again: leaving ${client.label} alone for '
            '${botCheckRest.inMinutes} minutes',
      );
    }
    return answer;
  }

  Future<Map<String, dynamic>?> _ask(
    YouTubeClient client,
    String videoId,
    _Walk walk,
  ) async {
    try {
      final answer = await _it.player(client, videoId);
      walk.httpAnswers++;
      return answer;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 429) {
        walk.failures.add('${client.label}: HTTP 429');
        _add('ERROR', 'HTTP 429 from ${client.label}: rate limited');
        throw RateLimited(List.unmodifiable(walk.failures));
      }
      // A broken body is an answer too: only a missing one is the network.
      if (status != null || !isTransportFailure(e)) {
        walk.httpAnswers++;
      } else {
        walk.transportErrors++;
        if (client == mainClient) walk.mainUnreached = true;
      }
      final why = _shortReason(e);
      walk.failures.add('${client.label}: $why');
      _add('WARNING', 'Client failed: ${client.label} ($why)');
      return null;
    } on InnerTubeFormatException catch (e) {
      walk.httpAnswers++;
      walk.failures.add('${client.label}: ${e.message}');
      _add('WARNING', 'Client failed: ${client.label} (${e.message})');
      return null;
    } on FormatException catch (e) {
      walk.httpAnswers++;
      walk.failures.add('${client.label}: broken answer');
      _add('WARNING', 'Client failed: ${client.label} (broken answer: ${e.message})');
      return null;
    }
  }

  /// Picks and probes a format from [client]'s player answer.
  Future<ResolvedStream?> _streamFrom(
    YouTubeClient client,
    Map<String, dynamic> answer,
    AudioQuality quality,
    bool metered,
    _Walk walk,
  ) async {
    walk.streamRefused = false;
    final status = jStr(answer, const ['playabilityStatus', 'status']) ?? 'UNKNOWN';
    final reason = jStr(answer, const ['playabilityStatus', 'reason']);
    if (status != 'OK') {
      walk.failures.add(
        '${client.label}: $status${reason == null ? '' : ' ($reason)'}',
      );
      if (_isBotCheck(answer)) {
        walk.botChecked = true;
        _add('BOT', 'Client failed: ${client.label} ($status: $reason)');
      } else {
        _add('WARNING', 'Client failed: ${client.label} ($status: $reason)');
        if (_isPremiumOnly(answer)) {
          walk.premiumOnly = true;
        } else if (restrictedStatuses.contains(status)) {
          walk.restrictedStatus ??= status;
          walk.restrictedReason ??= reason;
        }
      }
      return null;
    }

    final answeredAt = _clock();
    final streaming = jMap(answer, const ['streamingData']);
    final ranked = rankAudioFormats(
      jMaps(streaming, const ['adaptiveFormats']).toList(),
      quality,
      metered: metered,
    );
    if (ranked.isEmpty) {
      walk.failures.add('${client.label}: no audio formats');
      _add('WARNING', '${client.label} answered OK without audio formats');
      return null;
    }
    final expiresIn = jInt(streaming, const ['expiresInSeconds']);
    if (expiresIn == null || expiresIn <= 0) {
      walk.failures.add('${client.label}: no expiry');
      _add('WARNING', '${client.label} answered without expiresInSeconds');
      return null;
    }
    final audioConfig = jMap(answer, const ['playerConfig', 'audioConfig']);
    final loudness = loudnessDbOf(audioConfig);
    final headers = client.streamHeaders;

    var direct = 0;
    for (final format in ranked) {
      final url = jStr(format, const ['url']);
      // Ciphered formats need the player script; M3.
      if (url == null || url.isEmpty) continue;
      final uri = Uri.tryParse(url);
      if (uri == null) continue;
      direct++;
      final itag = jInt(format, const ['itag']) ?? 0;
      final length = jInt(format, const ['contentLength']);
      final probe = await _probe(url, headers, length);
      walk.streamRefused = probe.status == 403;
      if (probe.status != null) {
        walk.probeAnswers++;
      } else {
        walk.probeTransportErrors++;
        if (client == mainClient) walk.mainUnreached = true;
      }
      if (probe.ok) {
        return ResolvedStream(
          url: uri,
          headers: headers,
          expiresAt: answeredAt.add(Duration(seconds: expiresIn)),
          itag: itag,
          mimeType: _mimeOf(format),
          bitrate: _bitrateOf(format),
          contentLength: length,
          loudnessDb: loudness,
          client: client.label,
          sampleRate: jInt(format, const ['audioSampleRate']),
        );
      }
      walk.failures.add('${client.label}: itag $itag ${probe.describe}');
      _add(
        'WARNING',
        'Stream rejected: ${client.label} itag $itag (${probe.describe})',
      );
      // A 403 is googlevideo refusing this client's untokened URLs, which
      // every format of the answer shares, and no answer at all is the
      // connection; other failures may be per format.
      if (probe.status == 403 || probe.status == null) break;
    }
    if (direct == 0) {
      walk.failures.add('${client.label}: only ciphered formats');
      _add('WARNING', '${client.label} offered only ciphered formats');
    }
    return null;
  }

  /// YTPlayerUtils.kt `validateStatus`: a ranged GET of the last byte (or of
  /// byte 1,048,576 when the length is unknown) with the client's stream
  /// headers. HEAD is not used: googlevideo answers it with 403.
  Future<_ProbeResult> _probe(
    String url,
    Map<String, String> headers,
    int? contentLength,
  ) async {
    final offset = contentLength != null && contentLength > 1
        ? contentLength - 1
        : untokenedWindowProbeByte;
    try {
      final resp = await _probeDio.get<ResponseBody>(
        url,
        options: Options(
          headers: {...headers, 'Range': 'bytes=$offset-$offset'},
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
      );
      final code = resp.statusCode ?? 0;
      await _discard(resp.data);
      final ok =
          (code >= 200 && code < 300) || (code == 416 && contentLength == null);
      _add('DEBUG', 'Probe at byte $offset: HTTP $code');
      return _ProbeResult(ok, status: code);
    } on DioException catch (e) {
      final why = _shortReason(e);
      _add('DEBUG', 'Probe at byte $offset failed: $why');
      return _ProbeResult(false, error: why);
    }
  }

  static Future<void> _discard(ResponseBody? body) async {
    if (body == null) return;
    try {
      await body.stream.listen((_) {}).cancel();
    } on Exception {
      // Nothing to do: the status is all the probe needs.
    }
  }

  /// The failure class: a premium-only answer is about the song whatever
  /// else happened. Then a lost connection, which the player waits out: what
  /// the other clients refused may well play once visionOS can be reached.
  /// Then a bot check, an age or sign-in gate, and "YouTube would not stream
  /// it".
  StreamFailure _failureOf(_Walk walk) {
    final attempts = List<String>.unmodifiable(walk.failures);
    final summary = attempts.isEmpty ? 'no client answered' : attempts.first;
    if (walk.premiumOnly) return PremiumOnly(summary, attempts);
    if (walk.lostConnection) return NetworkFailure(summary, attempts);
    if (walk.botChecked) return BotCheck(summary, attempts);
    final restricted = walk.restrictedStatus;
    if (restricted != null) {
      return Restricted(restricted, walk.restrictedReason, attempts);
    }
    return Unavailable(attempts);
  }

  static bool _isBotCheck(Map<String, dynamic> answer) {
    final status = jStr(answer, const ['playabilityStatus', 'status']);
    final reason = jStr(answer, const ['playabilityStatus', 'reason']) ?? '';
    return status == 'LOGIN_REQUIRED' && reason.toLowerCase().contains('bot');
  }

  static bool _isPremiumOnly(Map<String, dynamic> answer) {
    final status = jStr(answer, const ['playabilityStatus', 'status']);
    final reason = jStr(answer, const ['playabilityStatus', 'reason']) ?? '';
    return status != 'OK' && reason.toLowerCase().contains('premium');
  }

  static String _reasonOf(Map<String, dynamic> answer) =>
      '${jStr(answer, const ['playabilityStatus', 'status'])}: '
      '${jStr(answer, const ['playabilityStatus', 'reason'])}';

  /// Short: Dio's own message carries the whole request URL.
  static String _shortReason(Object e) {
    if (e is DioException) {
      final status = e.response?.statusCode;
      if (status != null) return 'HTTP $status';
      if (isTimeoutFailure(e)) return 'timed out';
      if (isTransportFailure(e)) return 'no connection';
      return switch (e.type) {
        DioExceptionType.badCertificate => 'bad certificate',
        DioExceptionType.cancel => 'cancelled',
        _ when e.error is FormatException => 'broken answer',
        _ => e.error?.runtimeType.toString() ?? 'network error',
      };
    }
    if (e is InnerTubeFormatException) return e.message;
    return e.runtimeType.toString();
  }

  void _add(String level, String message) {
    _log.add(PlaybackLogEntry(at: _clock(), level: level, message: message));
    if (_log.length > maxLogEntries) {
      _log.removeRange(0, _log.length - maxLogEntries);
    }
    developer.log(message, name: 'StreamResolver', level: _levelValue(level));
  }

  static int _levelValue(String level) => switch (level) {
    'ERROR' => 1000,
    'WARNING' || 'BOT' => 900,
    'INFO' => 800,
    _ => 500,
  };
}
