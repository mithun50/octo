import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'clients.dart';
import 'failures.dart';
import 'http.dart';
import 'json_path.dart';

export 'clients.dart';

/// Thrown when an InnerTube answer is missing something the caller needs
/// (for example `visitor_id` without a `visitorData`).
class InnerTubeFormatException implements Exception {
  const InnerTubeFormatException(this.message);

  final String message;

  @override
  String toString() => 'InnerTubeFormatException: $message';
}

/// Transport for the InnerTube API, a Dart port of
/// mochy:providers/innertube/.../InnerTube.kt limited to the calls Octo uses.
///
/// Every call returns the decoded JSON map; parsing lives in `parsers.dart`.
/// HTTP errors surface as [DioException] (Dio rejects non-2xx answers), an
/// answer that is not a JSON object as [InnerTubeFormatException].
class InnerTube {
  InnerTube({
    Dio? dio,
    this.gl = 'US',
    this.hl = 'en',
    this.retryDelay = initialRetryDelay,
  }) : _dio = dio ?? createMusicDio();

  final Dio _dio;

  /// The first pause before a retry; it doubles each time. Tests pass zero.
  final Duration retryDelay;

  /// Content country, sent as `context.client.gl`.
  String gl;

  /// Content language, sent as `context.client.hl`.
  String hl;

  /// The web player's visitor id (`Cgt...`/`Cgs...`), sent with every call
  /// except those from clients that mint their own.
  String? visitorData;

  final Map<String, String> _ownVisitorIds = {};
  Future<String>? _visitorFetch;

  /// Number of attempts for transient failures, with a [retryDelay] pause
  /// doubling each time (InnerTube.kt `withRetry`: 3 attempts, 500 ms).
  static const int maxAttempts = 3;
  static const Duration initialRetryDelay = Duration(milliseconds: 500);

  /// How long one `player` request may take, and how often it is tried. A
  /// tap on a song waits for this, so it is far shorter than the catalogue's
  /// 90 s: a Wi-Fi that is connected but passes nothing must show within
  /// seconds. Dio's own timeouts stay as the outer limit.
  static const Duration playerTimeout = Duration(seconds: 12);
  static const int playerAttempts = 2;

  static const String _swJsDataUrl = 'https://music.youtube.com/sw.js_data';
  static final RegExp _visitorDataPattern = RegExp(r'^Cg[t|s]');

  Dio get dio => _dio;

  void close({bool force = false}) => _dio.close(force: force);

  /// Returns [visitorData], fetching it from `sw.js_data` first when empty.
  /// Concurrent callers share one request.
  Future<String> ensureVisitorData() async {
    final current = visitorData;
    if (current != null && current.isNotEmpty) return current;
    return refreshVisitorData();
  }

  /// Fetches a new visitor id from `sw.js_data` and stores it in
  /// [visitorData].
  Future<String> refreshVisitorData() {
    return _visitorFetch ??= () async {
      try {
        final resp = await _withRetry(
          () => _dio.get<String>(
            _swJsDataUrl,
            options: Options(
              responseType: ResponseType.plain,
              headers: const {
                'Accept': 'application/json',
                'Accept-Language': 'en-US,en;q=0.9',
                'Cache-Control': 'no-cache',
                'User-Agent': USER_AGENT_WEB,
              },
            ),
          ),
        );
        final v = parseSwJsData(resp.data ?? '');
        visitorData = v;
        return v;
      } finally {
        _visitorFetch = null;
      }
    }();
  }

  /// Extracts the visitor id from a `sw.js_data` body: drop the 5-character
  /// `)]}'\n` guard, parse, and take the first string in `[0][2]` matching
  /// `^Cg[t|s]` (YouTube.kt `visitorData()`).
  static String parseSwJsData(String body) {
    if (body.length <= 5) {
      throw const InnerTubeFormatException('sw.js_data body too short');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(body.substring(5));
    } on FormatException catch (e) {
      throw InnerTubeFormatException('sw.js_data is not JSON: ${e.message}');
    }
    for (final v in jList(decoded, [0, 2])) {
      if (v is String && _visitorDataPattern.hasMatch(v)) return v;
    }
    throw const InnerTubeFormatException('no visitorData in sw.js_data');
  }

  /// Mints a fresh visitor id as [client] with
  /// `POST {apiOrigin}/youtubei/v1/visitor_id` and remembers it for that
  /// client's player requests.
  Future<String> visitorId(YouTubeClient client) async {
    final json = await _post(
      '${client.apiOrigin}/youtubei/v1/visitor_id',
      client,
      {'context': client.toContext(gl: gl, hl: hl)},
      visitor: null,
      attempts: 1,
      timeout: playerTimeout,
    );
    final v = jStr(json, ['responseContext', 'visitorData']);
    if (v == null || v.isEmpty) {
      throw const InnerTubeFormatException(
        'YouTube answered visitor_id without a visitorData',
      );
    }
    _ownVisitorIds[client.clientName] = v;
    return v;
  }

  /// The visitor id [client] minted earlier, if any.
  String? ownVisitorIdOf(YouTubeClient client) =>
      _ownVisitorIds[client.clientName];

  Future<String?> _ownVisitorId(YouTubeClient client) async {
    final known = _ownVisitorIds[client.clientName];
    if (known != null) return known;
    try {
      return await visitorId(client);
    } on Exception catch (e) {
      // No connection: the player request would only wait for it again.
      if (isTransportFailure(e)) rethrow;
      // Mochy sends the request without one when YouTube won't mint.
      return null;
    }
  }

  /// `browse`: home, album (`MPRE...`), playlist (`VL...`), artist (`UC...`),
  /// lyrics (`MPLYt...`), or a continuation token.
  Future<Map<String, dynamic>> browse({
    String? browseId,
    String? params,
    String? continuation,
    YouTubeClient client = YouTubeClient.WEB_REMIX,
  }) {
    return _post('${API_URL_YOUTUBE_MUSIC}browse', client, {
      'context': client.toContext(gl: gl, hl: hl, visitorData: visitorData),
      'browseId': ?browseId,
      'params': ?params,
      'continuation': ?continuation,
    }, visitor: visitorData);
  }

  /// `search`, with an optional filter [params]. A continuation goes in the
  /// query string as both `continuation` and `ctoken`.
  Future<Map<String, dynamic>> search({
    String? query,
    String? params,
    String? continuation,
    YouTubeClient client = YouTubeClient.WEB_REMIX,
  }) {
    return _post(
      '${API_URL_YOUTUBE_MUSIC}search',
      client,
      {
        'context': client.toContext(gl: gl, hl: hl, visitorData: visitorData),
        'query': ?query,
        'params': ?params,
      },
      visitor: visitorData,
      query: {'continuation': ?continuation, 'ctoken': ?continuation},
    );
  }

  /// `next`: the watch queue, radio, and the lyrics/related tab endpoints.
  Future<Map<String, dynamic>> next({
    String? videoId,
    String? playlistId,
    String? playlistSetVideoId,
    int? index,
    String? params,
    String? continuation,
    YouTubeClient client = YouTubeClient.WEB_REMIX,
  }) {
    return _post('${API_URL_YOUTUBE_MUSIC}next', client, {
      'context': client.toContext(gl: gl, hl: hl, visitorData: visitorData),
      'videoId': ?videoId,
      'playlistId': ?playlistId,
      'playlistSetVideoId': ?playlistSetVideoId,
      'index': ?index,
      'params': ?params,
      'continuation': ?continuation,
    }, visitor: visitorData);
  }

  /// `music/get_search_suggestions`.
  Future<Map<String, dynamic>> suggestions(
    String input, {
    YouTubeClient client = YouTubeClient.WEB_REMIX,
  }) {
    return _post('${API_URL_YOUTUBE_MUSIC}music/get_search_suggestions', client, {
      'context': client.toContext(gl: gl, hl: hl, visitorData: visitorData),
      'input': input,
    }, visitor: visitorData);
  }

  /// `music/get_queue`: queue entries for up to 1000 video ids or a playlist.
  Future<Map<String, dynamic>> getQueue({
    List<String>? videoIds,
    String? playlistId,
    YouTubeClient client = YouTubeClient.WEB_REMIX,
  }) {
    return _post('${API_URL_YOUTUBE_MUSIC}music/get_queue', client, {
      'context': client.toContext(gl: gl, hl: hl, visitorData: visitorData),
      'videoIds': ?videoIds,
      'playlistId': ?playlistId,
    }, visitor: visitorData);
  }

  /// `{client.apiOrigin}/youtubei/v1/player` with `contentCheckOk` and
  /// `racyCheckOk`. Clients with [YouTubeClient.ownVisitorId] use the id they
  /// minted (minting one on first use); the others use [visitorData].
  Future<Map<String, dynamic>> player(
    YouTubeClient client,
    String videoId, {
    String? playlistId,
    int? signatureTimestamp,
    String? poToken,
  }) async {
    final visitor = client.ownVisitorId
        ? await _ownVisitorId(client)
        : visitorData;
    final body = <String, dynamic>{
      'context': client.toContext(
        gl: gl,
        hl: hl,
        visitorData: visitor,
        embedUrl: 'https://www.youtube.com/watch?v=$videoId',
      ),
      'videoId': videoId,
      'playlistId': ?playlistId,
      if (client.useSignatureTimestamp && signatureTimestamp != null)
        'playbackContext': {
          'contentPlaybackContext': {
            'signatureTimestamp': signatureTimestamp,
            'html5Preference': 'HTML5_PREF_WANTS',
          },
        },
      if (client.useWebPoTokens && poToken != null)
        'serviceIntegrityDimensions': {'poToken': poToken},
      'contentCheckOk': true,
      'racyCheckOk': true,
    };
    return _post(
      '${client.apiOrigin}/youtubei/v1/player',
      client,
      body,
      visitor: visitor,
      retryRateLimit: false,
      attempts: playerAttempts,
      timeout: playerTimeout,
    );
  }

  /// The per-call headers of design.md 8.1 (InnerTube.kt `ytClient`).
  static Map<String, String> headersFor(
    YouTubeClient client, {
    String? visitor,
  }) {
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Accept-Language': 'en-US,en;q=0.9',
      'Cache-Control': 'no-cache',
      'X-Goog-Api-Format-Version': client.apiFormatVersion,
      'X-YouTube-Client-Name': client.clientId,
      'X-YouTube-Client-Version': client.clientVersion,
      if (!client.isNativeApp) 'X-Origin': client.apiOrigin,
      if (!client.isNativeApp) 'Referer': '${client.apiOrigin}/',
      'X-Goog-Visitor-Id': ?visitor,
      'User-Agent': client.userAgent,
    };
  }

  Future<Map<String, dynamic>> _post(
    String url,
    YouTubeClient client,
    Map<String, dynamic> body, {
    required String? visitor,
    Map<String, dynamic> query = const {},
    bool retryRateLimit = true,
    int attempts = maxAttempts,
    Duration? timeout,
  }) async {
    final resp = await _withRetry(
      () async {
        final cancel = CancelToken();
        final answer = _dio.post<Object>(
          url,
          data: body,
          queryParameters: {'prettyPrint': 'false', ...query},
          cancelToken: cancel,
          options: Options(
            headers: headersFor(client, visitor: visitor),
            responseType: ResponseType.json,
          ),
        );
        if (timeout == null) return answer;
        return answer.timeout(
          timeout,
          onTimeout: () {
            cancel.cancel();
            throw DioException.receiveTimeout(
              timeout: timeout,
              requestOptions: RequestOptions(path: url),
            );
          },
        );
      },
      retryRateLimit: retryRateLimit,
      attempts: attempts,
    );
    return _asJsonMap(resp.data);
  }

  static Map<String, dynamic> _asJsonMap(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return data.cast<String, dynamic>();
    if (data is String && data.isNotEmpty) {
      final Object? decoded;
      try {
        decoded = jsonDecode(data);
      } on FormatException catch (e) {
        throw InnerTubeFormatException('InnerTube answered with broken JSON: ${e.message}');
      }
      if (decoded is Map<String, dynamic>) return decoded;
    }
    throw const InnerTubeFormatException('InnerTube answered without a JSON object');
  }

  /// Retries [block] after transient failures, with a pause that starts at
  /// [retryDelay] and doubles: transport failures (InnerTube.kt `withRetry`
  /// retries `IOException`), 408 and 5xx answers, and 429 when
  /// [retryRateLimit] (catalogue calls only: the stream resolver stops at a
  /// 429 instead, YTPlayerUtils.kt:404). Other HTTP errors are returned at
  /// once.
  Future<T> _withRetry<T>(
    Future<T> Function() block, {
    bool retryRateLimit = true,
    int attempts = maxAttempts,
  }) async {
    var delay = retryDelay;
    for (var attempt = 1; ; attempt++) {
      try {
        return await block();
      } on DioException catch (e) {
        if (attempt >= attempts || !_retries(e, retryRateLimit)) rethrow;
        var wait = delay;
        if (httpStatusOf(e) == 429) {
          // Give the limit some room: the server's Retry-After when short,
          // else four times the usual pause.
          final after = retryAfterOf(e);
          wait = after != null && after <= maxRateLimitWait
              ? after
              : delay * 4;
        }
        await Future<void>.delayed(wait);
        delay *= 2;
      }
    }
  }

  static bool _retries(DioException e, bool retryRateLimit) {
    final status = httpStatusOf(e);
    if (status == null) return isTransportFailure(e);
    if (status == 429) return retryRateLimit;
    return isTransientStatus(status);
  }

  /// The longest `Retry-After` a catalogue call waits for before asking
  /// again; a longer one fails at once.
  static const Duration maxRateLimitWait = Duration(seconds: 5);

  /// Whether [e] is a transport failure (no HTTP answer) rather than an HTTP
  /// error status. See [isTransportFailure].
  static bool isIoFailure(DioException e) => isTransportFailure(e);
}
