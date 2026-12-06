import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../../core/design/chrome_glass.dart';
import '../../core/design/motion.dart';
import '../../core/design/page_route.dart';
import '../../core/design/press.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../playback/playback_providers.dart';
import '../../playback/video_progress_store.dart';
import '../../playback/video_session.dart';
import '../../playback/video_subtitles.dart';
import '../../playback/video_tracks.dart';
import '../../watch/models.dart';
import '../../watch/provider_kinds.dart';
import '../../watch/stream_loader.dart';
import '../../watch/stream_rules.dart';
import '../../watch/watch_errors.dart';
import '../../watch/watch_providers.dart';
import '../../watch/watch_retry.dart';
import 'watch_common.dart';
import 'watch_history.dart';
import 'watch_widgets.dart';

/// Playback speeds offered by the Speed pill.
const videoSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

/// "1:05:09" or "5:09".
String formatVideoTime(Duration d) {
  final total = d.isNegative ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = (total % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

/// The format badge: quality and container, for example "1080p | M3U8".
String streamBadge(VideoStream s) {
  final quality = s.quality?.trim() ?? '';
  final q = quality.isEmpty ? '' : (RegExp(r'^\d+$').hasMatch(quality) ? '${quality}p' : quality);
  final type = s.type.trim().toUpperCase();
  return [q, type].where((p) => p.isNotEmpty).join(' | ');
}

enum _Panel { none, servers, subtitles, audio, quality, speed }

/// Creates the video controller for a stream. Tests override it with fakes.
final videoControllerFactoryProvider = Provider<VideoControllerFactory>((ref) => networkVideoController);

/// Downloads subtitle files with the Watch Dio.
final subtitleFetcherProvider = Provider<SubtitleFetcher>((ref) => dioSubtitleFetcher(ref.watch(watchDioProvider)));

/// A short note over the picture, for example after the player moved to another server.
class _Note {
  const _Note(this.text, {this.servers = false});

  final String text;

  /// Offer the server list next to the note.
  final bool servers;
}

/// Full-screen landscape player for a provider stream (Requirement 24), following how
/// vega-app@9ccc0c8 fetches and plays (`useStream.ts`, `Player.tsx`): `getStream` with a 45 s
/// deadline and two more tries, the excluded qualities hidden, then a [VideoSession] that
/// retries a failing server once, moves on to the next one with a visible note, and keeps the
/// position and saved progress under [link]. Subtitles of every server can be picked; the
/// last language picked turns on by itself. Mochy-style controls that hide after 3 s; double
/// tap the left or right third to seek 10 s. Music pauses when it opens and the screen stays
/// on while it plays.
///
/// A [live] channel (live TV and sports providers, see [liveProviderValues]) has no fixed
/// length: it never resumes, saves no progress (so nothing gets marked watched), is not added
/// to Continue watching, and shows a LIVE badge instead of the seek bar and the 10 s skips.
class VideoPlayerPage extends ConsumerStatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.provider,
    required this.link,
    required this.type,
    required this.title,
    this.subtitle,
    this.image = '',
    this.infoLink,
    this.live,
  });

  final InstalledProvider provider;

  /// The stream-level link (a movie's direct link or an episode link), also the progress key.
  final String link;

  /// `movie` or `series`, passed to `getStream`.
  final String type;
  final String title;
  final String? subtitle;

  /// The poster and the details link, kept with the item in Continue watching.
  final String image;
  final String? infoLink;

  /// A live stream; null decides by the provider ([isLiveProvider]).
  final bool? live;

  /// True when this plays a live stream.
  bool get isLive => live ?? isLiveProvider(provider);

  /// Pushes the player on the root navigator, over the nav pill and the mini player.
  static Future<void> open(
    BuildContext context, {
    required InstalledProvider provider,
    required String link,
    required String type,
    required String title,
    String? subtitle,
    String image = '',
    String? infoLink,
    bool? live,
  }) => Navigator.of(context, rootNavigator: true).push<void>(
    OctoPageRoute<void>(
      builder: (_) => VideoPlayerPage(
        provider: provider,
        link: link,
        type: type,
        title: title,
        subtitle: subtitle,
        image: image,
        infoLink: infoLink,
        live: live,
      ),
    ),
  );

  @override
  ConsumerState<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends ConsumerState<VideoPlayerPage> {
  static const _hideAfter = Duration(seconds: 3);
  static const _seekStep = Duration(seconds: 10);
  static const _noteFor = Duration(seconds: 5);

  WatchCancel _cancel = WatchCancel();
  Load<List<VideoStream>> _streams = const Loading();

  /// The `getStream` try running: 0 for the first.
  int _attempt = 0;
  VideoSession? _session;
  VideoPlayerController? _controller;
  SharedPreferences? _prefs;
  List<SubtitleTrack> _subtitles = const [];

  /// The subtitle track shown, an index into [_subtitles]; null when off.
  int? _subtitle;
  final _captions = <String, Future<ClosedCaptionFile>>{};

  /// The playing media's audio and video tracks (vega-app useVideoSettings), empty until read.
  List<VideoAudioTrack> _audio = const [];
  List<VideoTrack> _qualities = const [];

  /// The video track picked, or null for automatic quality.
  String? _qualityId;
  int _seenSwitches = 0;
  bool _refreshing = false;
  int _seenRefreshes = 0;
  _Note? _note;
  Timer? _noteTimer;
  bool _controlsVisible = true;
  Timer? _hideTimer;
  _Panel _panel = _Panel.none;
  double _speed = 1;
  Offset? _doubleTapAt;

  /// The picture fills the screen (cropped) instead of fitting inside it.
  bool _fill = false;

  /// Touches are ignored until the lock is opened, for watching without stray taps.
  bool _locked = false;
  double _volume = 1;

  /// The volume before mute, to come back to.
  double _unmuted = 1;

  /// True while a long press plays at double speed.
  bool _boosting = false;
  double? _dragVolume;

  /// A short word in the middle of the top edge ("Volume 60%", "2x"), gone after a moment.
  String? _hud;
  Timer? _hudTimer;
  final _focus = FocusNode(debugLabel: 'video player');
  int _rippleSide = 0;
  int _rippleGen = 0;
  Timer? _rippleTimer;

  @override
  void initState() {
    super.initState();
    _pauseMusic();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _start();
    _scheduleHide();
  }

  void _pauseMusic() {
    try {
      ref.read(playerActionsProvider).pause().catchError((Object _) {});
    } on Object {
      // no audio handler (tests, or the audio service failed to start): nothing to pause
    }
  }

  /// Fetches the servers again from scratch: after the fetch failed, or after every server
  /// failed (links often expire, so a fresh list can play).
  void _restart() {
    _cancel.cancel();
    _cancel = WatchCancel();
    final old = _session;
    _session = null;
    _controller = null;
    if (old != null) {
      old.state.removeListener(_onSession);
      unawaited(old.dispose());
    }
    _noteTimer?.cancel();
    setState(() {
      _streams = const Loading();
      _attempt = 0;
      _note = null;
      _panel = _Panel.none;
    });
    _start();
  }

  Future<void> _start() async {
    final cancel = _cancel;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final streams = await loadStreams(
        ref.read(watchRepositoryProvider),
        widget.provider,
        widget.link,
        widget.type,
        cancel: cancel,
        excludedQualities: WatchPrefs.readExcludedQualities(prefs),
        onRetry: (attempt, _) {
          if (mounted && identical(cancel, _cancel)) setState(() => _attempt = attempt);
        },
      );
      final store = await VideoProgressStore.open();
      if (!mounted || cancel.isCancelled) return;
      final live = widget.isLive;
      if (!live) {
        unawaited(
          WatchHistoryStore(prefs)
              .record(
                provider: widget.provider,
                link: widget.link,
                type: widget.type,
                title: widget.title,
                subtitle: widget.subtitle,
                image: widget.image,
                infoLink: widget.infoLink,
              )
              .catchError((Object _) {}),
        );
      }
      final remembered = prefs.getString(WatchPrefs.server(widget.provider));
      final index = remembered == null ? 0 : math.max(0, streams.indexWhere((s) => s.server == remembered));
      final subtitles = subtitlesOf(streams);
      final session = VideoSession(progress: store, createController: ref.read(videoControllerFactoryProvider));
      session.state.addListener(_onSession);
      setState(() {
        _prefs = prefs;
        _streams = Loaded(streams);
        _session = session;
        _seenSwitches = 0;
        _seenRefreshes = 0;
        _subtitles = subtitles;
        _subtitle = rememberedSubtitleIndex(subtitles, prefs.getString(WatchPrefs.subtitleLanguage));
      });
      // a live channel has no position worth keeping: no resume, no progress, never watched
      await session.start(
        streams,
        startIndex: index,
        progressKey: live ? null : widget.link,
        // when every server fails the links have often expired: fetch them again, once
        refresh: () async {
          final fresh = await loadStreams(
            ref.read(watchRepositoryProvider),
            widget.provider,
            widget.link,
            widget.type,
            cancel: cancel,
            excludedQualities: WatchPrefs.readExcludedQualities(prefs),
          );
          // the page takes the new list in _onSession, once the session has accepted it
          return fresh;
        },
      );
    } on Object catch (e) {
      if (!mounted || cancel.isCancelled || isCancelledError(e)) return;
      setState(() => _streams = Failed(e));
    }
  }

  List<VideoStream> get _list {
    final streams = _streams;
    return streams is Loaded<List<VideoStream>> ? streams.value : const <VideoStream>[];
  }

  void _onSession() {
    final session = _session;
    if (session == null || !mounted) return;
    final state = session.state.value;
    final controller = state.controller;
    if (!identical(controller, _controller)) {
      _controller = controller;
      // a new stream has its own tracks (vega-app resetVideoTracks)
      _audio = const [];
      _qualities = const [];
      _qualityId = null;
      if (controller != null) {
        final speed = _boosting ? 2.0 : _speed;
        if (speed != 1) controller.setPlaybackSpeed(speed).catchError((Object _) {});
        if (_volume != 1) controller.setVolume(_volume).catchError((Object _) {});
        if (_subtitle != null) unawaited(_applySubtitle(controller));
        unawaited(_loadTracks(controller));
      }
    }
    if (state.refreshes > _seenRefreshes) {
      // the session now plays new links: show the same list it plays from
      _seenRefreshes = state.refreshes;
      final fresh = session.streams;
      _streams = Loaded(fresh);
      _subtitles = subtitlesOf(fresh);
      _subtitle = rememberedSubtitleIndex(_subtitles, _prefs?.getString(WatchPrefs.subtitleLanguage));
      _panel = _Panel.none;
    }
    if (state.refreshing != _refreshing) {
      _refreshing = state.refreshing;
      if (state.refreshing) _showNote('No server could play this. Getting new links');
    }
    if (state.autoSwitches > _seenSwitches) {
      _seenSwitches = state.autoSwitches;
      final list = _list;
      String name(int? i) {
        if (i == null || i < 0 || i >= list.length) return 'the server';
        final server = list[i].server.trim();
        return server.isEmpty ? 'Server ${i + 1}' : server;
      }

      _showNote("Couldn't play ${name(state.switchedFrom)}. Trying ${name(state.index)}", servers: true);
    }
    setState(() {});
  }

  void _showNote(String text, {bool servers = false}) {
    _noteTimer?.cancel();
    setState(() => _note = _Note(text, servers: servers));
    _noteTimer = Timer(_noteFor, () {
      if (mounted) setState(() => _note = null);
    });
  }

  void _hideNote() {
    _noteTimer?.cancel();
    if (_note != null) setState(() => _note = null);
  }

  @override
  void dispose() {
    _cancel.cancel();
    _hideTimer?.cancel();
    _rippleTimer?.cancel();
    _noteTimer?.cancel();
    _hudTimer?.cancel();
    _focus.dispose();
    final session = _session;
    if (session != null) {
      session.state.removeListener(_onSession);
      unawaited(session.dispose());
    }
    SystemChrome.setPreferredOrientations(const []);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideAfter, () {
      if (mounted && _panel == _Panel.none) setState(() => _controlsVisible = false);
    });
  }

  /// Any input shows the controls and restarts the 3 s countdown.
  void _poke() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _scheduleHide();
  }

  void _toggleControls() {
    if (_panel != _Panel.none) {
      setState(() => _panel = _Panel.none);
      _scheduleHide();
      return;
    }
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  void _seekBy(Duration delta) {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final duration = c.value.duration;
    var target = c.value.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    c.seekTo(target);
  }

  void _togglePlay() {
    final c = _controller;
    if (c == null) return;
    c.value.isPlaying ? c.pause() : c.play();
    _poke();
  }

  void _showHud(String text) {
    _hudTimer?.cancel();
    setState(() => _hud = text);
    _hudTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _hud = null);
    });
  }

  void _setVolume(double volume, {bool show = true}) {
    final v = volume.clamp(0.0, 1.0);
    _volume = v;
    if (v > 0) _unmuted = v;
    _controller?.setVolume(v).catchError((Object _) {});
    if (show) _showHud(v == 0 ? 'Muted' : 'Volume ${(v * 100).round()}%');
  }

  void _toggleMute() => _setVolume(_volume > 0 ? 0 : (_unmuted > 0 ? _unmuted : 1));

  void _toggleFill() {
    setState(() => _fill = !_fill);
    _showHud(_fill ? 'Fill screen' : 'Fit to screen');
    _poke();
  }

  void _setLocked(bool locked) {
    setState(() {
      _locked = locked;
      _panel = _Panel.none;
      _controlsVisible = true;
    });
    _showHud(locked ? 'Locked' : 'Unlocked');
    _scheduleHide();
  }

  /// A long press plays at double speed until the finger lifts.
  void _boost(bool on) {
    final c = _controller;
    final ready = c != null && c.value.isInitialized;
    if (!on) {
      // always ends, also when the stream failed during the hold and there is no controller
      if (!_boosting) return;
      _boosting = false;
      if (ready) c.setPlaybackSpeed(_speed).catchError((Object _) {});
      _hudTimer?.cancel();
      setState(() => _hud = null);
      return;
    }
    if (_locked || widget.isLive || _boosting || !ready || !c.value.isPlaying) return;
    _boosting = true;
    c.setPlaybackSpeed(2).catchError((Object _) {});
    _hudTimer?.cancel();
    setState(() => _hud = '2x');
  }

  /// A vertical drag on the right half changes the volume: a full screen height is the range.
  void _onDragStart(DragStartDetails d) {
    final width = MediaQuery.sizeOf(context).width;
    _dragVolume = !_locked && d.localPosition.dx > width / 2 ? _volume : null;
  }

  void _onDragUpdate(DragUpdateDetails d) {
    final start = _dragVolume;
    final height = MediaQuery.sizeOf(context).height;
    if (start == null || height <= 0) return;
    _dragVolume = (start - d.delta.dy / (height * 0.7)).clamp(0.0, 1.0);
    _setVolume(_dragVolume!);
  }

  /// Keys for a keyboard or a remote: space or K play and pause, the arrows seek and change the
  /// volume, M mutes, F fills the screen, Escape goes back.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (_panel != _Panel.none) {
        setState(() => _panel = _Panel.none);
      } else {
        Navigator.of(context).maybePop();
      }
      return KeyEventResult.handled;
    }
    if (_locked) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK || key == LogicalKeyboardKey.mediaPlayPause) {
      if (event is KeyDownEvent) _togglePlay();
    } else if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.keyJ) {
      if (!widget.isLive) {
        _seekBy(-_seekStep);
        _showRipple(-1);
      }
    } else if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.keyL) {
      if (!widget.isLive) {
        _seekBy(_seekStep);
        _showRipple(1);
      }
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _setVolume(_volume + 0.1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _setVolume(_volume - 0.1);
    } else if (key == LogicalKeyboardKey.keyM) {
      if (event is KeyDownEvent) _toggleMute();
    } else if (key == LogicalKeyboardKey.keyF) {
      if (event is KeyDownEvent) _toggleFill();
    } else {
      return KeyEventResult.ignored;
    }
    _poke();
    return KeyEventResult.handled;
  }

  void _onDoubleTap() {
    final at = _doubleTapAt;
    final width = MediaQuery.sizeOf(context).width;
    if (at == null || width <= 0 || _locked) return;
    if (widget.isLive) {
      _togglePlay();
      return;
    }
    final third = at.dx / width;
    if (third < 1 / 3) {
      _seekBy(-_seekStep);
      _showRipple(-1);
    } else if (third > 2 / 3) {
      _seekBy(_seekStep);
      _showRipple(1);
    } else {
      _togglePlay();
    }
  }

  void _showRipple(int side) {
    _rippleTimer?.cancel();
    setState(() {
      _rippleSide = side;
      _rippleGen++;
    });
    _rippleTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _rippleSide = 0);
    });
  }

  void _pickServer(int index) {
    final session = _session;
    final list = _list;
    if (session == null || index < 0 || index >= list.length) return;
    _hideNote();
    setState(() => _panel = _Panel.none);
    _prefs?.setString(WatchPrefs.server(widget.provider), list[index].server);
    session.switchTo(index).catchError((Object _) {});
    _scheduleHide();
  }

  void _pickSpeed(double speed) {
    setState(() {
      _speed = speed;
      _panel = _Panel.none;
    });
    _controller?.setPlaybackSpeed(speed).catchError((Object _) {});
    _scheduleHide();
  }

  /// Turns subtitle track [index] on, or subtitles off for null, and remembers the choice
  /// (vega-app keeps the language in `lastTextTrack`; off stores an empty one).
  void _pickSubtitle(int? index) {
    setState(() {
      _subtitle = index;
      _panel = _Panel.none;
    });
    _prefs?.setString(WatchPrefs.subtitleLanguage, index == null ? '' : subtitleMemoryOf(_subtitles[index]));
    final controller = _controller;
    if (controller != null) unawaited(_applySubtitle(controller));
    _scheduleHide();
  }

  Future<ClosedCaptionFile> _captionFile(SubtitleTrack track) {
    final cached = _captions[track.uri];
    if (cached != null) return cached;
    final session = _session;
    final list = _list;
    final index = session?.state.value.index ?? 0;
    final stream = list.isEmpty ? null : list[index.clamp(0, list.length - 1)];
    final future = loadCaptionFile(
      track,
      headers: subtitleHeaders(stream, track.uri),
      fetch: ref.read(subtitleFetcherProvider),
    );
    _captions[track.uri] = future;
    future.catchError((Object _) {
      if (identical(_captions[track.uri], future)) _captions.remove(track.uri);
      return SubRipCaptionFile('');
    });
    return future;
  }

  /// Loads the chosen subtitle file into [controller], or clears its captions.
  Future<void> _applySubtitle(VideoPlayerController controller) async {
    final index = _subtitle;
    try {
      if (index == null || index >= _subtitles.length) {
        await controller.setClosedCaptionFile(null);
        return;
      }
      final file = await _captionFile(_subtitles[index]);
      if (!mounted || !identical(controller, _controller) || _subtitle != index) return;
      await controller.setClosedCaptionFile(Future.value(file));
    } on Object catch (e) {
      if (!mounted || _subtitle != index || index == null) return;
      setState(() => _subtitle = null);
      _showNote("Couldn't load the subtitles. ${watchErrorMessage(e)}");
    }
  }

  /// Reads the audio and video tracks of [controller] and picks the audio language chosen
  /// last, when the platform supports track selection.
  Future<void> _loadTracks(VideoPlayerController controller) async {
    var audio = const <VideoAudioTrack>[];
    var qualities = const <VideoTrack>[];
    try {
      if (controller.isAudioTrackSupportAvailable()) {
        audio = uniqueAudioTracks(await controller.getAudioTracks());
        final remembered = rememberedAudioIndex(audio, _prefs?.getString(WatchPrefs.audioLanguage));
        if (remembered != null && !audio[remembered].isSelected) {
          await controller.selectAudioTrack(audio[remembered].id);
          audio = uniqueAudioTracks(await controller.getAudioTracks());
        }
      }
    } on Object {
      audio = const [];
    }
    try {
      if (controller.isVideoTrackSupportAvailable()) {
        qualities = uniqueVideoTracks(await controller.getVideoTracks());
      }
    } on Object {
      qualities = const [];
    }
    if (!mounted || !identical(controller, _controller)) return;
    setState(() {
      _audio = audio;
      _qualities = qualities;
    });
  }

  Future<void> _pickAudio(int index) async {
    final controller = _controller;
    if (index < 0 || index >= _audio.length) return;
    final track = _audio[index];
    setState(() => _panel = _Panel.none);
    _scheduleHide();
    _prefs?.setString(WatchPrefs.audioLanguage, track.language ?? '');
    if (controller == null) return;
    try {
      await controller.selectAudioTrack(track.id);
      final audio = uniqueAudioTracks(await controller.getAudioTracks());
      if (mounted && identical(controller, _controller)) setState(() => _audio = audio);
    } on Object {
      if (mounted) _showNote("Couldn't switch the audio track");
    }
  }

  /// Picks video track [id], or automatic quality for null.
  Future<void> _pickQuality(String? id) async {
    final controller = _controller;
    setState(() => _panel = _Panel.none);
    _scheduleHide();
    if (controller == null) return;
    VideoTrack? track;
    for (final t in _qualities) {
      if (t.id == id) track = t;
    }
    try {
      await controller.selectVideoTrack(track);
      if (mounted && identical(controller, _controller)) setState(() => _qualityId = track?.id);
    } on Object {
      if (mounted) _showNote("Couldn't change the quality");
    }
  }

  String? get _audioName {
    if (_audio.length < 2) return null;
    final i = _audio.indexWhere((t) => t.isSelected);
    return i < 0 ? 'Audio' : audioTrackLabel(_audio[i], i);
  }

  String? get _qualityName {
    if (_qualities.length < 2) return null;
    final i = _qualities.indexWhere((t) => t.id == _qualityId);
    return i < 0 ? 'Auto' : videoTrackLabel(_qualities[i], i);
  }

  void _openPanel(_Panel panel) {
    _hideTimer?.cancel();
    setState(() {
      _panel = panel;
      _controlsVisible = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final sessionState = session?.state.value;
    final controller = sessionState?.controller;
    final streams = _streams;
    final list = _list;
    final current = sessionState == null || list.isEmpty ? null : list[sessionState.index.clamp(0, list.length - 1)];
    final exhausted = sessionState?.exhausted ?? false;
    final subtitle = _subtitle;
    final note = _note;
    final hud = _hud;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Material(
          color: Colors.black,
          child: BackdropGroup(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (controller != null && controller.value.isInitialized)
                  if (_fill && controller.value.size.width > 0 && controller.value.size.height > 0)
                    // cropped to cover the screen, for films narrower or wider than it
                    ClipRect(
                      child: FittedBox(
                        fit: BoxFit.cover,
                        child: SizedBox(
                          width: controller.value.size.width,
                          height: controller.value.size.height,
                          child: VideoPlayer(controller),
                        ),
                      ),
                    )
                  else
                    Center(
                      child: AspectRatio(
                        aspectRatio: controller.value.aspectRatio <= 0 ? 16 / 9 : controller.value.aspectRatio,
                        child: VideoPlayer(controller),
                      ),
                    ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleControls,
                  onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
                  onDoubleTap: _onDoubleTap,
                  onLongPressStart: (_) => _boost(true),
                  onLongPressEnd: (_) => _boost(false),
                  onLongPressCancel: () => _boost(false),
                  onVerticalDragStart: _onDragStart,
                  onVerticalDragUpdate: _onDragUpdate,
                  onVerticalDragEnd: (_) => _dragVolume = null,
                ),
                if (controller != null && !exhausted && subtitle != null)
                  Positioned(
                    left: 32,
                    right: 32,
                    bottom: _controlsVisible ? 118 : 28,
                    child: IgnorePointer(child: _Captions(controller: controller)),
                  ),
                if (_rippleSide != 0) _SeekRipple(key: ValueKey(_rippleGen), side: _rippleSide),
                if (controller != null && !exhausted) _BufferingSpinner(controller: controller),
                if (controller == null || exhausted)
                  _StatusView(
                    streams: streams,
                    attempt: _attempt,
                    state: sessionState,
                    current: current,
                    onRetry: _restart,
                    onPick: _pickServer,
                    onBack: () => Navigator.of(context).maybePop(),
                  ),
                if (_locked)
                  // only the way out is offered while locked
                  IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: AnimatedOpacity(
                      opacity: _controlsVisible ? 1 : 0,
                      duration: OctoMotion.ms(220),
                      child: SafeArea(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 20),
                            child: _GlassPill(
                              icon: Icons.lock_open_rounded,
                              label: 'Unlock',
                              onTap: () => _setLocked(false),
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: AnimatedOpacity(
                      opacity: _controlsVisible ? 1 : 0,
                      duration: OctoMotion.ms(220),
                      child: _Controls(
                        fill: _fill,
                        muted: _volume == 0,
                        onToggleFill: _toggleFill,
                        onToggleMute: () {
                          _toggleMute();
                          _poke();
                        },
                        onLock: () => _setLocked(true),
                        live: widget.isLive,
                        title: widget.title,
                        subtitle: widget.subtitle,
                        badge: current == null ? null : streamBadge(current),
                        controller: exhausted ? null : controller,
                        serverName: current?.server,
                        speed: _speed,
                        hasServers: list.isNotEmpty,
                        subtitleName: _subtitles.isEmpty
                            ? null
                            : (subtitle == null || subtitle >= _subtitles.length
                                  ? 'Off'
                                  : subtitleLabel(_subtitles[subtitle], subtitle)),
                        onBack: () => Navigator.of(context).maybePop(),
                        onTogglePlay: _togglePlay,
                        onSeekBy: (d) {
                          _seekBy(d);
                          _poke();
                        },
                        onInteract: _poke,
                        onServers: () => _openPanel(_Panel.servers),
                        onSubtitles: () => _openPanel(_Panel.subtitles),
                        audioName: _audioName,
                        onAudio: () => _openPanel(_Panel.audio),
                        qualityName: _qualityName,
                        onQuality: () => _openPanel(_Panel.quality),
                        onSpeed: () => _openPanel(_Panel.speed),
                      ),
                    ),
                  ),
                if (hud != null)
                  Positioned(
                    top: MediaQuery.paddingOf(context).top + 18,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            color: const Color(0xB3000000),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Text(
                            hud,
                            style: octoText(14, 18, weight: FontWeight.w600, color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (note != null && _panel == _Panel.none)
                  Positioned(
                    top: MediaQuery.paddingOf(context).top + 64,
                    left: 24,
                    right: 24,
                    child: Center(
                      child: _NoteBanner(
                        text: note.text,
                        onServers: note.servers && list.isNotEmpty
                            ? () {
                                _hideNote();
                                _openPanel(_Panel.servers);
                              }
                            : null,
                      ),
                    ),
                  ),
                if (_panel != _Panel.none) ...[
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      setState(() => _panel = _Panel.none);
                      _scheduleHide();
                    },
                    child: const ColoredBox(color: Color(0x4D000000)),
                  ),
                  Positioned(
                    top: 12,
                    bottom: 12,
                    right: 12,
                    width: math.min(360, MediaQuery.sizeOf(context).width - 24),
                    child: SafeArea(
                      left: false,
                      child: switch (_panel) {
                        _Panel.servers => _ServerPanel(
                          streams: list,
                          current: sessionState?.index ?? 0,
                          onPick: _pickServer,
                          onClose: () => setState(() => _panel = _Panel.none),
                        ),
                        _Panel.subtitles => _SubtitlePanel(
                          tracks: _subtitles,
                          current: subtitle,
                          onPick: _pickSubtitle,
                          onClose: () => setState(() => _panel = _Panel.none),
                        ),
                        _Panel.audio => _ChoicePanel(
                          title: 'Audio',
                          onClose: () => setState(() => _panel = _Panel.none),
                          choices: [
                            for (var i = 0; i < _audio.length; i++)
                              (
                                label: audioTrackLabel(_audio[i], i),
                                selected: _audio[i].isSelected,
                                onTap: () => _pickAudio(i),
                              ),
                          ],
                        ),
                        _Panel.quality => _ChoicePanel(
                          title: 'Quality',
                          onClose: () => setState(() => _panel = _Panel.none),
                          choices: [
                            (label: 'Auto', selected: _qualityId == null, onTap: () => _pickQuality(null)),
                            for (var i = 0; i < _qualities.length; i++)
                              (
                                label: videoTrackLabel(_qualities[i], i),
                                selected: _qualities[i].id == _qualityId,
                                onTap: () => _pickQuality(_qualities[i].id),
                              ),
                          ],
                        ),
                        _ => _SpeedPanel(
                          speed: _speed,
                          onPick: _pickSpeed,
                          onClose: () => setState(() => _panel = _Panel.none),
                        ),
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The current caption line from the controller, white on a dark rounded box.
class _Captions extends StatelessWidget {
  const _Captions({required this.controller});

  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, v, _) {
        final text = v.caption.text.trim();
        if (text.isEmpty) return const SizedBox.shrink();
        return Center(
          child: DecoratedBox(
            decoration: BoxDecoration(color: const Color(0xA6000000), borderRadius: BorderRadius.circular(8)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: octoText(17, 23, weight: FontWeight.w500, color: Colors.white),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A glass note at the top, with a Servers pill when the note is about a server.
class _NoteBanner extends StatelessWidget {
  const _NoteBanner({required this.text, this.onServers});

  final String text;
  final VoidCallback? onServers;

  @override
  Widget build(BuildContext context) {
    return ChromeGlass(
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 8, onServers == null ? 16 : 8, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.info_outline_rounded, size: 18, color: Colors.white),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: octoText(14, 19, color: Colors.white),
              ),
            ),
            if (onServers != null) ...[
              const SizedBox(width: 10),
              WatchPillButton(label: 'Servers', icon: Icons.dns_rounded, height: 34, dark: true, onTap: onServers),
            ],
          ],
        ),
      ),
    );
  }
}

/// A small spinner over the picture while it buffers.
class _BufferingSpinner extends StatelessWidget {
  const _BufferingSpinner({required this.controller});

  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, v, _) => v.isBuffering
            ? const Center(
                child: SizedBox.square(
                  dimension: 36,
                  child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

/// Finding servers (and which try), opening or retrying one, the fetch error with Retry, or
/// "No working server" with the server list and a fresh fetch.
class _StatusView extends StatelessWidget {
  const _StatusView({
    required this.streams,
    required this.attempt,
    required this.state,
    required this.current,
    required this.onRetry,
    required this.onPick,
    required this.onBack,
  });

  final Load<List<VideoStream>> streams;
  final int attempt;
  final VideoSessionState? state;
  final VideoStream? current;
  final VoidCallback onRetry;
  final ValueChanged<int> onPick;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final list = streams is Loaded<List<VideoStream>>
        ? (streams as Loaded<List<VideoStream>>).value
        : const <VideoStream>[];
    if (streams is Failed<List<VideoStream>>) {
      final failed = streams as Failed<List<VideoStream>>;
      return _message(
        title: failed.title,
        detail: failed.message,
        actions: [
          WatchPillButton(label: 'Retry', icon: Icons.refresh_rounded, filled: true, onTap: onRetry),
          WatchPillButton(label: 'Back', dark: true, onTap: onBack),
        ],
      );
    }
    if (s != null && s.exhausted) {
      return SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  'No working server',
                  textAlign: TextAlign.center,
                  style: octoText(22, 28, weight: FontWeight.w700, color: Colors.white),
                ),
                if (s.error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    s.error!,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: octoText(13, 18, color: const Color(0x99FFFFFF)),
                  ),
                ],
                const SizedBox(height: 16),
                for (var i = 0; i < list.length; i++)
                  _ServerRow(stream: list[i], selected: false, onTap: () => onPick(i)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  alignment: WrapAlignment.center,
                  children: [
                    WatchPillButton(
                      label: 'Find servers again',
                      icon: Icons.refresh_rounded,
                      filled: true,
                      onTap: onRetry,
                    ),
                    WatchPillButton(label: 'Back', dark: true, onTap: onBack),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }
    final String title;
    if (s == null) {
      title = attempt == 0
          ? 'Finding servers'
          : 'Finding servers, try ${attempt + 1} of ${WatchRetryPolicy.streams.retries + 1}';
    } else if (s.retrying) {
      title = 'Retrying ${current?.server ?? 'the server'}';
    } else {
      title = 'Opening ${current?.server ?? 'the server'}';
    }
    return IgnorePointer(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 36,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
            ),
            const SizedBox(height: 16),
            Text(title, style: octoText(15, 20, color: Colors.white)),
            if (s?.error != null) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  s!.error!,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: octoText(12, 16, color: const Color(0x8CFFFFFF)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _message({required String title, required String detail, required List<Widget> actions}) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: octoText(22, 28, weight: FontWeight.w700, color: Colors.white),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Text(
                  detail,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: octoText(13, 18, color: const Color(0x99FFFFFF)),
                ),
              ),
              const SizedBox(height: 18),
              Wrap(spacing: 12, runSpacing: 12, alignment: WrapAlignment.center, children: actions),
            ],
          ),
        ),
      ),
    );
  }
}

/// The controls overlay: back chevron, title and format badge on top; transport glyphs in
/// the middle; the seek bar and the Server and Speed glass pills at the bottom.
class _Controls extends StatelessWidget {
  const _Controls({
    this.live = false,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.controller,
    required this.serverName,
    required this.speed,
    required this.hasServers,
    required this.subtitleName,
    this.audioName,
    this.qualityName,
    required this.onBack,
    required this.onTogglePlay,
    required this.onSeekBy,
    required this.onInteract,
    required this.onServers,
    required this.onSubtitles,
    this.onAudio,
    this.onQuality,
    required this.onSpeed,
    this.fill = false,
    this.muted = false,
    this.onToggleFill,
    this.onToggleMute,
    this.onLock,
  });

  /// The picture is cropped to fill the screen.
  final bool fill;
  final bool muted;
  final VoidCallback? onToggleFill;
  final VoidCallback? onToggleMute;
  final VoidCallback? onLock;

  /// A live stream: no seek bar, no skips, a LIVE badge.
  final bool live;
  final String title;
  final String? subtitle;
  final String? badge;
  final VideoPlayerController? controller;
  final String? serverName;
  final double speed;
  final bool hasServers;

  /// The subtitle pill's label (Off or the track), or null when no server has subtitles.
  final String? subtitleName;

  /// The audio and quality pills' labels, or null when there is nothing to choose.
  final String? audioName;
  final String? qualityName;
  final VoidCallback onBack;
  final VoidCallback onTogglePlay;
  final ValueChanged<Duration> onSeekBy;
  final VoidCallback onInteract;
  final VoidCallback onServers;
  final VoidCallback onSubtitles;
  final VoidCallback? onAudio;
  final VoidCallback? onQuality;
  final VoidCallback onSpeed;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final sub = subtitle?.trim();
    final speedLabel = speed == speed.roundToDouble() ? '${speed.toInt()}x' : '${speed}x';
    return Stack(
      fit: StackFit.expand,
      children: [
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.25, 0.65, 1],
                colors: [Color(0x99000000), Color(0x00000000), Color(0x00000000), Color(0xB3000000)],
              ),
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 20, 12),
            child: Column(
              children: [
                Row(
                  children: [
                    WatchIconButton(
                      icon: Icons.chevron_left_rounded,
                      label: 'Back',
                      size: 40,
                      color: const Color(0x4D000000),
                      onTap: onBack,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: octoText(17, 22, weight: FontWeight.w700, color: Colors.white),
                          ),
                          if (sub != null && sub.isNotEmpty)
                            Text(
                              sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: octoText(13, 18, color: const Color(0xB3FFFFFF)),
                            ),
                        ],
                      ),
                    ),
                    if (badge != null && badge!.isNotEmpty && MediaQuery.sizeOf(context).width >= 400)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0x80FFFFFF)),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(badge!, style: octoText(12, 16, color: Colors.white)),
                      ),
                    if (c != null && onToggleMute != null)
                      WatchIconButton(
                        icon: muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                        label: muted ? 'Unmute' : 'Mute',
                        size: 40,
                        color: const Color(0x4D000000),
                        onTap: onToggleMute,
                      ),
                    if (c != null && onLock != null)
                      WatchIconButton(
                        icon: Icons.lock_outline_rounded,
                        label: 'Lock the screen',
                        size: 40,
                        color: const Color(0x4D000000),
                        onTap: onLock,
                      ),
                  ],
                ),
                // the transport centres in the room left, and shrinks when a short landscape
                // screen has too little
                Expanded(
                  child: c == null
                      ? const SizedBox.shrink()
                      : LayoutBuilder(
                          builder: (context, box) => Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: SizedBox(
                                width: box.maxWidth,
                                height: 72,
                                child: _Transport(
                                  controller: c,
                                  live: live,
                                  onTogglePlay: onTogglePlay,
                                  onSeekBy: onSeekBy,
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
                if (c != null && live)
                  const _LiveBar()
                else if (c != null)
                  _SeekBar(controller: c, onInteract: onInteract),
                const SizedBox(height: 8),
                // wraps onto a second line on narrow screens instead of overflowing
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 10,
                    children: [
                      if (hasServers)
                        _GlassPill(
                          icon: Icons.dns_rounded,
                          label: serverName == null || serverName!.isEmpty ? 'Server' : serverName!,
                          onTap: onServers,
                        ),
                      if (subtitleName != null)
                        _GlassPill(
                          icon: Icons.closed_caption_rounded,
                          label: subtitleName!,
                          onTap: onSubtitles,
                          semanticLabel: 'Subtitles $subtitleName',
                        ),
                      if (audioName != null && onAudio != null)
                        _GlassPill(
                          icon: Icons.audiotrack_rounded,
                          label: audioName!,
                          onTap: onAudio!,
                          semanticLabel: 'Audio $audioName',
                        ),
                      if (qualityName != null && onQuality != null)
                        _GlassPill(
                          icon: Icons.high_quality_rounded,
                          label: qualityName!,
                          onTap: onQuality!,
                          semanticLabel: 'Quality $qualityName',
                        ),
                      _GlassPill(
                        icon: Icons.speed_rounded,
                        label: speedLabel,
                        onTap: onSpeed,
                        semanticLabel: 'Speed $speedLabel',
                      ),
                      if (c != null && onToggleFill != null)
                        _GlassPill(
                          icon: fill ? Icons.fit_screen_rounded : Icons.aspect_ratio_rounded,
                          label: fill ? 'Fill' : 'Fit',
                          onTap: onToggleFill!,
                          semanticLabel: fill ? 'Picture fills the screen' : 'Picture fits the screen',
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({required this.controller, required this.onTogglePlay, required this.onSeekBy, this.live = false});

  final VideoPlayerController controller;
  final bool live;
  final VoidCallback onTogglePlay;
  final ValueChanged<Duration> onSeekBy;

  @override
  Widget build(BuildContext context) {
    // 40dp between the glyphs, less on a narrow portrait screen so the three 72dp targets fit
    return LayoutBuilder(
      builder: (context, constraints) {
        final gap = ((constraints.maxWidth - 72 * 3) / 2).clamp(0.0, 40.0);
        final play = ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: controller,
          builder: (context, v, _) => _Glyph(
            asset: v.isPlaying ? 'pause' : 'play',
            size: 46,
            label: v.isPlaying ? 'Pause' : 'Play',
            onTap: onTogglePlay,
          ),
        );
        if (live) return Center(child: play);
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _Glyph(
              asset: 'skip_previous',
              size: 30,
              label: 'Back 10 seconds',
              onTap: () => onSeekBy(const Duration(seconds: -10)),
            ),
            SizedBox(width: gap),
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, v, _) => _Glyph(
                asset: v.isPlaying ? 'pause' : 'play',
                size: 46,
                label: v.isPlaying ? 'Pause' : 'Play',
                onTap: onTogglePlay,
              ),
            ),
            SizedBox(width: gap),
            _Glyph(
              asset: 'skip_next',
              size: 30,
              label: 'Forward 10 seconds',
              onTap: () => onSeekBy(const Duration(seconds: 10)),
            ),
          ],
        );
      },
    );
  }
}

/// One of Mochy's transport glyphs (assets/icons/transport) in a 72dp touch target.
class _Glyph extends StatelessWidget {
  const _Glyph({required this.asset, required this.size, required this.label, required this.onTap});

  final String asset;
  final double size;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.85,
      semanticLabel: label,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 72,
        child: Center(
          child: SvgPicture.asset(
            'assets/icons/transport/$asset.svg',
            width: size,
            height: size,
            colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
          ),
        ),
      ),
    );
  }
}

/// In place of the seek bar for a live stream: a red dot and LIVE.
class _LiveBar extends StatelessWidget {
  const _LiveBar();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Live',
      excludeSemantics: true,
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(color: OctoColors.error, shape: BoxShape.circle),
              child: SizedBox.square(dimension: 8),
            ),
            const SizedBox(width: 8),
            Text(
              'LIVE',
              style: octoText(13, 18, weight: FontWeight.w700, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}

/// Mochy's seek bar: no thumb, white over white 24%, thin at rest and thicker while dragged;
/// the times sit under it.
class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.controller, required this.onInteract});

  final VideoPlayerController controller;
  final VoidCallback onInteract;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _drag;

  double _fractionAt(double dx, double width) => width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0);

  void _commit(double fraction) {
    final duration = widget.controller.value.duration;
    if (duration > Duration.zero) {
      widget.controller.seekTo(Duration(milliseconds: (duration.inMilliseconds * fraction).round()));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: widget.controller,
      builder: (context, v, _) {
        final duration = v.duration;
        final ms = duration.inMilliseconds;
        final played = ms <= 0 ? 0.0 : (v.position.inMilliseconds / ms).clamp(0.0, 1.0);
        var buffered = 0.0;
        for (final range in v.buffered) {
          if (ms > 0) buffered = math.max(buffered, range.end.inMilliseconds / ms);
        }
        final shown = _drag ?? played;
        final position = _drag == null ? v.position : Duration(milliseconds: (ms * shown).round());
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, box) => Semantics(
                slider: true,
                label: 'Seek',
                value: formatVideoTime(position),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (d) {
                    widget.onInteract();
                    setState(() => _drag = _fractionAt(d.localPosition.dx, box.maxWidth));
                  },
                  onHorizontalDragUpdate: (d) {
                    widget.onInteract();
                    setState(() => _drag = _fractionAt(d.localPosition.dx, box.maxWidth));
                  },
                  onHorizontalDragEnd: (_) {
                    final f = _drag;
                    if (f != null) _commit(f);
                    setState(() => _drag = null);
                  },
                  onHorizontalDragCancel: () => setState(() => _drag = null),
                  onTapUp: (d) {
                    widget.onInteract();
                    _commit(_fractionAt(d.localPosition.dx, box.maxWidth));
                  },
                  child: SizedBox(
                    height: 28,
                    width: box.maxWidth,
                    child: Center(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: _drag == null ? 4 : 10),
                        duration: OctoMotion.ms(180),
                        curve: Curves.easeOutBack,
                        builder: (context, h, _) => CustomPaint(
                          size: Size(box.maxWidth, h),
                          painter: _BarPainter(played: shown, buffered: buffered),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                Text(formatVideoTime(position), style: octoText(12, 16, color: const Color(0xD9FFFFFF))),
                const Spacer(),
                // an unknown length (a stream without one) shows no end time
                Text(
                  ms <= 0 ? '--:--' : formatVideoTime(duration),
                  style: octoText(12, 16, color: const Color(0xD9FFFFFF)),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({required this.played, required this.buffered});

  final double played;
  final double buffered;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    final track = RRect.fromRectAndRadius(Offset.zero & size, radius);
    canvas.drawRRect(track, Paint()..color = const Color(0x3DFFFFFF));
    if (buffered > played) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, size.width * buffered.clamp(0.0, 1.0), size.height), radius),
        Paint()..color = const Color(0x33FFFFFF),
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, size.width * played.clamp(0.0, 1.0), size.height), radius),
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.played != played || old.buffered != buffered;
}

/// A frosted glass pill (ChromeGlass) with an icon and a label.
class _GlassPill extends StatelessWidget {
  const _GlassPill({required this.icon, required this.label, required this.onTap, this.semanticLabel});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.92,
      semanticLabel: semanticLabel ?? label,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Center(
          widthFactor: 1,
          child: ChromeGlass(
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: Colors.white),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: octoText(14, 20, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The glass side panel shared by the Server and Speed pickers.
class _SidePanel extends StatelessWidget {
  const _SidePanel({required this.title, required this.onClose, required this.children});

  final String title;
  final VoidCallback onClose;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ChromeGlass(
      borderRadius: BorderRadius.circular(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: octoText(17, 22, weight: FontWeight.w700, color: Colors.white),
                  ),
                ),
                WatchIconButton(
                  icon: Icons.close_rounded,
                  label: 'Close',
                  size: 32,
                  color: Colors.transparent,
                  onTap: onClose,
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(10, 0, 10, 12), children: children),
          ),
        ],
      ),
    );
  }
}

class _ServerPanel extends StatelessWidget {
  const _ServerPanel({required this.streams, required this.current, required this.onPick, required this.onClose});

  final List<VideoStream> streams;
  final int current;
  final ValueChanged<int> onPick;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return _SidePanel(
      title: 'Servers',
      onClose: onClose,
      children: [
        for (var i = 0; i < streams.length; i++)
          _ServerRow(stream: streams[i], selected: i == current, onTap: () => onPick(i)),
      ],
    );
  }
}

/// A server: name, quality and tags; DRM and non-http streams are shown as unsupported.
class _ServerRow extends StatelessWidget {
  const _ServerRow({required this.stream, required this.selected, required this.onTap});

  final VideoStream stream;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final unsupported = unsupportedVideoReason(stream);
    final details = [
      streamBadge(stream),
      ...stream.tags.take(4),
      if (stream.tag != null && stream.tag!.trim().isNotEmpty) stream.tag!.trim(),
    ].where((s) => s.isNotEmpty).join('  ');
    final row = Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: selected ? OctoColors.chromeHighlight : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  stream.server.isEmpty ? 'Server' : stream.server,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: octoText(15, 20, color: Colors.white),
                ),
                if (details.isNotEmpty)
                  Text(
                    details,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: octoText(12, 16, color: const Color(0x99FFFFFF)),
                  ),
                if (unsupported != null)
                  Text(
                    stream.drm != null ? 'DRM, not supported yet' : 'Not supported',
                    style: octoText(12, 16, color: OctoColors.error),
                  ),
              ],
            ),
          ),
          if (selected) const Icon(Icons.check_rounded, size: 20, color: Colors.white),
        ],
      ),
    );
    if (unsupported != null) return Opacity(opacity: 0.5, child: row);
    return PressBounce(pressedScale: 0.97, semanticLabel: stream.server, onTap: onTap, child: row);
  }
}

class _SpeedPanel extends StatelessWidget {
  const _SpeedPanel({required this.speed, required this.onPick, required this.onClose});

  final double speed;
  final ValueChanged<double> onPick;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return _SidePanel(
      title: 'Speed',
      onClose: onClose,
      children: [
        for (final s in videoSpeeds)
          PressBounce(
            pressedScale: 0.97,
            semanticLabel: '${s}x',
            onTap: () => onPick(s),
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 3),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                color: s == speed ? OctoColors.chromeHighlight : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(s == 1 ? 'Normal' : '${s}x', style: octoText(15, 20, color: Colors.white)),
                  ),
                  if (s == speed) const Icon(Icons.check_rounded, size: 20, color: Colors.white),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A side panel of choices, one selected (audio tracks, qualities).
class _ChoicePanel extends StatelessWidget {
  const _ChoicePanel({required this.title, required this.choices, required this.onClose});

  final String title;
  final List<({String label, bool selected, VoidCallback onTap})> choices;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return _SidePanel(
      title: title,
      onClose: onClose,
      children: [
        for (final c in choices)
          PressBounce(
            pressedScale: 0.97,
            semanticLabel: c.label,
            onTap: c.onTap,
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 3),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                color: c.selected ? OctoColors.chromeHighlight : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      c.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: octoText(15, 20, color: Colors.white),
                    ),
                  ),
                  if (c.selected) const Icon(Icons.check_rounded, size: 20, color: Colors.white),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Subtitle tracks of every server (vega-app offers them for whichever server plays), and Off.
/// Formats video_player cannot read are shown but cannot be picked.
class _SubtitlePanel extends StatelessWidget {
  const _SubtitlePanel({required this.tracks, required this.current, required this.onPick, required this.onClose});

  final List<SubtitleTrack> tracks;
  final int? current;
  final ValueChanged<int?> onPick;
  final VoidCallback onClose;

  Widget _row(String label, {required bool selected, String? detail, VoidCallback? onTap}) {
    final row = Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: selected ? OctoColors.chromeHighlight : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: octoText(15, 20, color: Colors.white),
                ),
                if (detail != null) Text(detail, style: octoText(12, 16, color: OctoColors.error)),
              ],
            ),
          ),
          if (selected) const Icon(Icons.check_rounded, size: 20, color: Colors.white),
        ],
      ),
    );
    if (onTap == null) return Opacity(opacity: 0.5, child: row);
    return PressBounce(pressedScale: 0.97, semanticLabel: label, onTap: onTap, child: row);
  }

  @override
  Widget build(BuildContext context) {
    return _SidePanel(
      title: 'Subtitles',
      onClose: onClose,
      children: [
        _row('Off', selected: current == null, onTap: () => onPick(null)),
        for (var i = 0; i < tracks.length; i++)
          if (subtitleFormatOf(tracks[i]) == SubtitleFormat.unsupported)
            _row(subtitleLabel(tracks[i], i), selected: false, detail: 'Format not supported yet')
          else
            _row(subtitleLabel(tracks[i], i), selected: current == i, onTap: () => onPick(i)),
      ],
    );
  }
}

/// The double-tap ripple: a soft circle swelling out from the screen edge with "10 s".
class _SeekRipple extends StatelessWidget {
  const _SeekRipple({super.key, required this.side});

  /// -1 for back (left third), 1 for forward (right third).
  final int side;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width / 3;
    return Positioned(
      left: side < 0 ? 0 : null,
      right: side > 0 ? 0 : null,
      top: 0,
      bottom: 0,
      width: width,
      child: IgnorePointer(
        child: ClipRect(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: OctoMotion.ms(650),
            curve: Curves.easeOutCubic,
            builder: (context, t, _) {
              final fade = (1 - t).clamp(0.0, 1.0);
              final diameter = size.height * (0.9 + 0.6 * t);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: side < 0 ? -diameter / 2 : null,
                    right: side > 0 ? -diameter / 2 : null,
                    top: (size.height - diameter) / 2,
                    width: diameter,
                    height: diameter,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.14 * fade),
                      ),
                    ),
                  ),
                  Center(
                    child: Opacity(
                      opacity: (fade * 1.4).clamp(0.0, 1.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            side < 0 ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded,
                            size: 32,
                            color: Colors.white,
                          ),
                          const SizedBox(height: 4),
                          Text('10 s', style: octoText(14, 18, color: Colors.white)),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
