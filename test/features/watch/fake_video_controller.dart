import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:octo/watch/models.dart';

/// A video_player controller without a platform: [initialize] fails when [failInit] is set,
/// otherwise reports a 90 minute video; the test drives the value.
class FakeVideoController extends ValueNotifier<VideoPlayerValue> implements VideoPlayerController {
  FakeVideoController(this.stream, {this.failInit = false}) : super(const VideoPlayerValue(duration: Duration.zero));

  final VideoStream stream;
  final bool failInit;
  bool disposed = false;
  Duration? seekedTo;
  ClosedCaptionFile? captionFile;
  int captionCalls = 0;

  @override
  int get playerId => VideoPlayerController.kUninitializedPlayerId;

  @override
  Map<String, String> get httpHeaders => stream.headers;

  @override
  Future<void> initialize() async {
    if (failInit) throw PlatformException(code: 'VideoError', message: 'Source error');
    value = value.copyWith(isInitialized: true, duration: const Duration(minutes: 90), size: const Size(1920, 1080));
  }

  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);

  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);

  @override
  Future<void> seekTo(Duration position) async {
    seekedTo = position;
    value = value.copyWith(position: position);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async => value = value.copyWith(playbackSpeed: speed);

  @override
  Future<void> setClosedCaptionFile(Future<ClosedCaptionFile>? closedCaptionFile) async {
    captionCalls++;
    captionFile = closedCaptionFile == null ? null : await closedCaptionFile;
    value = value.copyWith(caption: Caption.none);
  }

  /// Shows the caption of [captionFile] that covers [at], as the real controller does on each
  /// position update.
  void showCaptionAt(Duration at) {
    final captions = captionFile?.captions ?? const <Caption>[];
    final hit = captions.where((c) => c.start <= at && at <= c.end);
    value = value.copyWith(position: at, caption: hit.isEmpty ? Caption.none : hit.first);
  }

  void fail(String description) => value = value.copyWith(errorDescription: description);

  /// Tracks the platform reports; empty lists mean track selection is not supported.
  List<VideoAudioTrack> audioTracks = const [];
  List<VideoTrack> videoTracks = const [];
  VideoTrack? selectedVideoTrack;

  @override
  bool isAudioTrackSupportAvailable() => audioTracks.isNotEmpty;

  @override
  Future<List<VideoAudioTrack>> getAudioTracks() async => audioTracks;

  @override
  Future<void> selectAudioTrack(String trackId) async {
    audioTracks = [
      for (final t in audioTracks)
        VideoAudioTrack(id: t.id, isSelected: t.id == trackId, label: t.label, language: t.language),
    ];
  }

  @override
  bool isVideoTrackSupportAvailable() => videoTracks.isNotEmpty;

  @override
  Future<List<VideoTrack>> getVideoTracks() async => videoTracks;

  @override
  Future<void> selectVideoTrack(VideoTrack? track) async => selectedVideoTrack = track;

  @override
  Future<void> dispose() async {
    disposed = true;
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
