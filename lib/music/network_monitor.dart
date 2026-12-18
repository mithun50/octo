/// Notices when the connection comes back after a request failed for lack
/// of one, so pages reload and the player resumes by themselves.
///
/// Mochy registers a ConnectivityManager network callback
/// (utils/NetworkConnectivityObserver.kt). Octo has no connectivity plugin,
/// and a plugin only says that a network is up, not that YouTube answers.
/// So this monitor learns about going offline from failed requests
/// ([reportOffline]) and then asks `music.youtube.com/generate_204` with a
/// growing pause until it answers. It only asks while someone listens to
/// [changes], and never while the connection is fine.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';

import 'innertube/http.dart';

/// Whether the connection works: true when an HTTP answer came back.
typedef ConnectionProbe = Future<bool> Function();

class NetworkMonitor {
  NetworkMonitor({this.probe, List<Duration>? probeDelays})
    : probeDelays = probeDelays ?? defaultProbeDelays;

  /// The app's monitor, shared by the pages and the audio handler. Under
  /// `flutter test` it never probes (tests inject their own monitor).
  static final NetworkMonitor shared = NetworkMonitor(
    probe: Platform.environment['FLUTTER_TEST'] == 'true' ? null : youTubeProbe(),
  );

  /// Pauses before each probe while offline: 2, 3, 5, then every 8 s. The
  /// probe is an empty answer and stops with the wait, so asking often costs
  /// next to nothing, while a long pause keeps the music silent after the
  /// connection is back.
  static const List<Duration> defaultProbeDelays = [
    Duration(seconds: 2),
    Duration(seconds: 3),
    Duration(seconds: 5),
    Duration(seconds: 8),
  ];

  /// Going offline again sooner than this after coming back continues the
  /// pauses where they were instead of starting over, so a network that
  /// answers the probe but fails real requests is not asked every 2 s.
  static const Duration stableAfter = Duration(seconds: 30);

  /// Null: never probes; only [reportOnline] brings it back.
  final ConnectionProbe? probe;
  final List<Duration> probeDelays;

  bool _offline = false;
  int _step = 0;
  DateTime? _onlineSince;
  Timer? _timer;
  bool _probing = false;
  bool _listened = false;
  bool _disposed = false;

  late final StreamController<bool> _changes = StreamController<bool>.broadcast(
    onListen: () {
      _listened = true;
      _schedule();
    },
    onCancel: () {
      _listened = false;
      _timer?.cancel();
      _timer = null;
    },
  );

  /// Whether a request failed for lack of a connection and no probe has
  /// answered since.
  bool get offline => _offline;

  /// false when going offline, true when the connection is back. Listening
  /// keeps the probes going while offline.
  Stream<bool> get changes => _changes.stream;

  /// A request failed without an HTTP answer.
  void reportOffline() {
    if (_disposed || _offline) return;
    final since = _onlineSince;
    _step = since != null && clock.now().difference(since) < stableAfter
        ? (_step + 1).clamp(0, probeDelays.length - 1)
        : 0;
    _offline = true;
    _changes.add(false);
    _schedule();
  }

  /// Asks once, now, whether the connection works, without changing
  /// [offline]. True without a [probe].
  Future<bool> check() async {
    final ask = probe;
    if (ask == null) return true;
    try {
      return await ask();
    } on Object {
      return false;
    }
  }

  /// A request got an answer.
  void reportOnline() {
    if (_disposed || !_offline) return;
    _offline = false;
    _onlineSince = clock.now();
    _timer?.cancel();
    _timer = null;
    _changes.add(true);
  }

  void _schedule() {
    final ask = probe;
    if (!_offline || !_listened || ask == null || _timer != null || _probing) {
      return;
    }
    _timer = Timer(probeDelays[_step], () => _probeNow(ask));
  }

  Future<void> _probeNow(ConnectionProbe ask) async {
    _timer = null;
    _probing = true;
    bool ok;
    try {
      ok = await ask();
    } on Object {
      ok = false;
    }
    _probing = false;
    if (_disposed || !_offline) return;
    if (ok) {
      reportOnline();
      return;
    }
    _step = (_step + 1).clamp(0, probeDelays.length - 1);
    _schedule();
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    await _changes.close();
  }
}

/// Asks `https://music.youtube.com/generate_204` (an empty 204 answer, the
/// host every InnerTube call goes to). Any HTTP status counts as connected.
ConnectionProbe youTubeProbe({Dio? dio}) {
  final client =
      dio ??
      createMusicDio(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      );
  return () async {
    try {
      final resp = await client.get<String>(
        'https://music.youtube.com/generate_204',
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
          headers: const {'Cache-Control': 'no-cache'},
        ),
      );
      return resp.statusCode != null;
    } on DioException {
      return false;
    }
  };
}
