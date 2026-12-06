/// One video playback session over a provider's stream list (design.md
/// section 19.2, Requirement 24).
///
/// [VideoSession] opens streams with video_player, fails over between them
/// with [VideoFailover], saves progress with [VideoProgressStore] and keeps
/// the screen on while playing. It does not pause music: the player page
/// calls `PlayerActions.pause()` when it opens (Requirement 24.8).
library;

import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../watch/models.dart';
import 'video_failover.dart';
import 'video_progress_store.dart';

/// Creates the controller for a stream. Tests and later players (DRM,
/// downloads) can supply their own.
typedef VideoControllerFactory =
    VideoPlayerController Function(VideoStream stream);

/// video_player's format hint for a provider stream type: `m3u8` is HLS,
/// `mpd` or `dash` is DASH, anything else is left to detection
/// (progressive files).
VideoFormat? videoFormatFor(String type) =>
    switch (type.trim().toLowerCase()) {
      'm3u8' => VideoFormat.hls,
      'mpd' || 'dash' => VideoFormat.dash,
      _ => null,
    };

/// Why [stream] cannot be played by video_player at all, or null.
///
/// video_player has no DRM support, so DRM streams are reported as
/// unsupported (ClearKey and Widevine come with a DRM-capable player in
/// M2/M3). Only http(s) links are opened.
String? unsupportedVideoReason(VideoStream stream) {
  final drm = stream.drm;
  if (drm != null && drm.isNotEmpty) {
    return 'DRM-protected streams are not supported yet';
  }
  final uri = Uri.tryParse(stream.link.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return 'The stream link is not an http(s) URL';
  }
  return null;
}

/// The default controller: a network source with the stream's headers.
VideoPlayerController networkVideoController(VideoStream stream) =>
    VideoPlayerController.networkUrl(
      Uri.parse(stream.link.trim()),
      httpHeaders: stream.headers,
      formatHint: videoFormatFor(stream.type),
    );

@immutable
class VideoSessionState {
  const VideoSessionState({
    this.index = 0,
    this.controller,
    this.error,
    this.retrying = false,
    this.exhausted = false,
    this.switchedFrom,
    this.autoSwitches = 0,
    this.refreshing = false,
    this.refreshes = 0,
  });

  /// Every server failed and the provider is being asked for new links (they often expire).
  final bool refreshing;

  /// How many times new links were fetched and played.
  final int refreshes;

  /// The stream being played or opened.
  final int index;

  /// The initialized controller, or null while a stream is opening or after
  /// every stream failed.
  final VideoPlayerController? controller;

  /// The last error: shown while retrying or switching, and as the final
  /// message once [exhausted].
  final String? error;

  /// Reopening the same stream after an error.
  final bool retrying;

  /// Every stream failed ("No working server").
  final bool exhausted;

  /// The stream that failed when the session last moved on to another one by
  /// itself; null when the user picked the stream or nothing failed yet.
  final int? switchedFrom;

  /// How many times the session moved on to another stream by itself. The
  /// player shows a note each time this grows (vega-app's "Video could not be
  /// played, Trying next server").
  final int autoSwitches;

  bool get opening => controller == null && !exhausted;

  @override
  String toString() =>
      'VideoSessionState($index, controller: ${controller != null}, '
      'error: $error, retrying: $retrying, exhausted: $exhausted, '
      'switchedFrom: $switchedFrom, autoSwitches: $autoSwitches)';
}

class VideoSession {
  VideoSession({
    this._progress,
    VideoControllerFactory? createController,
    Future<void> Function(bool enable)? setWakelock,
    this.saveInterval = const Duration(seconds: 5),
  }) : _createController = createController ?? networkVideoController,
       _setWakelock =
           setWakelock ?? ((enable) => WakelockPlus.toggle(enable: enable));

  final VideoProgressStore? _progress;
  final VideoControllerFactory _createController;
  final Future<void> Function(bool enable) _setWakelock;
  final Duration saveInterval;

  final ValueNotifier<VideoSessionState> _state = ValueNotifier(
    const VideoSessionState(),
  );

  ValueListenable<VideoSessionState> get state => _state;

  List<VideoStream> _streams = const [];
  List<VideoStream> get streams => _streams;

  VideoFailover? _failover;
  VideoPlayerController? _controller;
  String? _progressKey;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Timer? _saveTimer;
  int _gen = 0;
  bool _wakelockOn = false;
  bool _errorHandled = false;
  bool _disposed = false;
  int? _switchedFrom;
  int _autoSwitches = 0;
  Future<List<VideoStream>> Function()? _refresh;
  bool _refreshTried = false;
  int _refreshes = 0;

  /// Plays [streams], starting with [startIndex] (the server remembered for
  /// this provider, else 0).
  ///
  /// [progressKey] is the item's stream-level link (the link passed to
  /// `getStream`); progress is saved under it every 5 s and on dispose, and
  /// read back to resume when [resumeAt] is not given. Without it nothing
  /// is saved.
  Future<void> start(
    List<VideoStream> streams, {
    Duration? resumeAt,
    int startIndex = 0,
    String? progressKey,
    Future<List<VideoStream>> Function()? refresh,
  }) async {
    if (_disposed) return;
    _refresh = refresh;
    _refreshTried = false;
    _refreshes = 0;
    final gen = ++_gen;
    await _closeController();
    if (gen != _gen || _disposed) return;
    _streams = List.unmodifiable(streams);
    _progressKey = progressKey;
    _duration = Duration.zero;
    _switchedFrom = null;
    _autoSwitches = 0;
    if (streams.isEmpty) {
      _failover = null;
      _state.value = const VideoSessionState(
        error: 'The provider returned no servers',
        exhausted: true,
      );
      return;
    }
    final failover = VideoFailover(
      streamCount: streams.length,
      startIndex: startIndex,
    );
    _failover = failover;
    final saved = progressKey == null
        ? null
        : _progress?.resumePositionFor(progressKey);
    _position = resumeAt ?? saved ?? Duration.zero;
    _saveTimer ??= Timer.periodic(saveInterval, (_) => _saveProgress());
    await _open(failover.index, at: _position);
  }

  /// Switches to stream [index] at the current position (the server pill).
  Future<void> switchTo(int index) async {
    final failover = _failover;
    // while new links are being fetched the list is about to be replaced
    if (_disposed || failover == null || _state.value.refreshing) return;
    if (index < 0 || index >= _streams.length) {
      throw RangeError.index(index, _streams, 'index');
    }
    failover.select(index);
    _switchedFrom = null;
    await _open(index, at: _position);
  }

  /// Saves progress, releases the controller and the wakelock.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _gen++;
    _saveTimer?.cancel();
    _saveTimer = null;
    _state.value = VideoSessionState(index: _state.value.index);
    await _closeController();
    await _wakelock(false);
    _state.dispose();
  }

  Future<void> _open(
    int index, {
    required Duration at,
    bool retrying = false,
    String? error,
  }) async {
    final gen = ++_gen;
    // The UI drops the old controller before it is disposed.
    _state.value = VideoSessionState(
      index: index,
      error: error,
      retrying: retrying,
      switchedFrom: _switchedFrom,
      autoSwitches: _autoSwitches,
      refreshes: _refreshes,
    );
    await _closeController();
    if (gen != _gen || _disposed) return;

    final stream = _streams[index];
    final unsupported = unsupportedVideoReason(stream);
    if (unsupported != null) {
      _onError('$unsupported (${stream.server})', retryable: false);
      return;
    }

    final controller = _createController(stream);
    try {
      await controller.initialize();
    } on Object catch (e) {
      await _disposeQuietly(controller);
      if (gen != _gen || _disposed) return;
      _onError(_describe(e, stream));
      return;
    }
    if (gen != _gen || _disposed) {
      await _disposeQuietly(controller);
      return;
    }
    _duration = controller.value.duration;
    if (at > Duration.zero && at < _duration) {
      await controller.seekTo(at);
    }
    if (gen != _gen || _disposed) {
      await _disposeQuietly(controller);
      return;
    }
    _controller = controller;
    _errorHandled = false;
    _failover?.resetProgressTracking();
    controller.addListener(_onValue);
    _state.value = VideoSessionState(
      index: index,
      controller: controller,
      switchedFrom: _switchedFrom,
      autoSwitches: _autoSwitches,
      refreshes: _refreshes,
    );
    try {
      await controller.play();
    } on Object catch (e) {
      _log('play: $e');
    }
  }

  void _onValue() {
    final controller = _controller;
    if (controller == null) return;
    final value = controller.value;
    if (value.hasError) {
      if (!_errorHandled) {
        _errorHandled = true;
        _onError(
          '${value.errorDescription} (${_streams[_state.value.index].server})',
        );
      }
      return;
    }
    if (value.isInitialized) {
      _position = value.position;
      if (value.duration > Duration.zero) _duration = value.duration;
    }
    if (value.isPlaying && !value.isBuffering) {
      _failover?.onProgress(value.position);
    }
    unawaited(_wakelock(value.isPlaying));
  }

  void _onError(String message, {bool retryable = true}) {
    final failover = _failover;
    if (failover == null || _disposed) return;
    _log('Stream ${failover.index} failed: $message');
    final at = _position;
    final from = failover.index;
    switch (failover.onError(retryable: retryable)) {
      case RetrySameStream(:final index):
        unawaited(_open(index, at: at, retrying: true, error: message));
      case SwitchStream(:final index):
        _switchedFrom = from;
        _autoSwitches++;
        unawaited(_open(index, at: at, error: message));
      case NoWorkingStream():
        unawaited(_giveUp(message));
    }
  }

  /// Every server failed. Links often expire, so the provider is asked for new ones once
  /// ([start]'s `refresh`, as vega-app's "Getting a new link"); they play from where the old
  /// ones stopped. Only when that brings nothing is the session over.
  Future<void> _giveUp(String message) async {
    final refresh = _refresh;
    if (refresh != null && !_refreshTried) {
      _refreshTried = true;
      final gen = ++_gen;
      _state.value = VideoSessionState(
        index: _failover?.index ?? 0,
        error: message,
        refreshing: true,
        switchedFrom: _switchedFrom,
        autoSwitches: _autoSwitches,
        refreshes: _refreshes,
      );
      await _closeController();
      var fresh = const <VideoStream>[];
      try {
        fresh = await refresh();
      } on Object catch (e) {
        _log('Getting new links failed: $e');
      }
      if (gen != _gen || _disposed) return;
      if (fresh.isNotEmpty) {
        _streams = List.unmodifiable(fresh);
        _failover = VideoFailover(streamCount: fresh.length);
        _switchedFrom = null;
        _refreshes++;
        await _open(0, at: _position);
        return;
      }
    }
    final gen = ++_gen;
    _state.value = VideoSessionState(
      index: _failover?.index ?? 0,
      error: 'No working server. Last error: $message',
      exhausted: true,
      switchedFrom: _switchedFrom,
      autoSwitches: _autoSwitches,
      refreshes: _refreshes,
    );
    await _closeController();
    if (gen != _gen) return;
    await _wakelock(false);
  }

  /// Saves progress and disposes the current controller, if any.
  Future<void> _closeController() async {
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    controller.removeListener(_onValue);
    await _saveProgress();
    await _disposeQuietly(controller);
  }

  Future<void> _saveProgress() async {
    final key = _progressKey;
    final store = _progress;
    if (key == null || store == null || _duration <= Duration.zero) return;
    try {
      await store.save(key, _position, _duration);
    } on Object catch (e) {
      _log('Saving progress failed: $e');
    }
  }

  Future<void> _wakelock(bool enable) async {
    if (_wakelockOn == enable) return;
    _wakelockOn = enable;
    try {
      await _setWakelock(enable);
    } on Object catch (e) {
      _log('Wakelock: $e');
    }
  }

  Future<void> _disposeQuietly(VideoPlayerController controller) async {
    try {
      await controller.dispose();
    } on Object catch (e) {
      _log('dispose: $e');
    }
  }

  static String _describe(Object error, VideoStream stream) {
    final what = error is PlatformException
        ? (error.message ?? error.code)
        : error.toString();
    return '$what (${stream.server})';
  }

  static void _log(String message) =>
      developer.log(message, name: 'VideoSession');
}
