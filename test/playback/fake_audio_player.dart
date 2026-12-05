import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:octo/music/innertube/innertube.dart';
import 'package:octo/music/models.dart';
import 'package:octo/music/music_repository.dart';
import 'package:octo/music/resolver/stream_resolver.dart';

/// A just_audio player without a platform: loads succeed (or throw what [loadErrors] says),
/// and tests drive errors, positions and completion by hand.
class FakeAudioPlayer extends Fake implements AudioPlayer {
  final _events = StreamController<PlaybackEvent>.broadcast();
  final _playingC = StreamController<bool>.broadcast();
  final _indexC = StreamController<int?>.broadcast();
  final _stateC = StreamController<ProcessingState>.broadcast();
  final _errorsC = StreamController<PlayerException>.broadcast();
  final _durationC = StreamController<Duration?>.broadcast();

  /// Every load: the URL of player index 0 and the start position.
  final loads = <({String url, Duration position})>[];

  /// URL to the error its load throws (once per entry in the list, then it loads).
  final loadErrors = <String, List<PlayerException>>{};

  List<IndexedAudioSource> _sequence = [];
  bool _playing = false;
  ProcessingState _state = ProcessingState.idle;
  LoopMode _loop = LoopMode.off;

  /// What [position] answers.
  Duration positionValue = Duration.zero;

  /// The URLs in the player, index 0 first.
  List<String> get urls => [for (final s in _sequence) (s as UriAudioSource).uri.toString()];

  void _setState(ProcessingState s) {
    _state = s;
    _stateC.add(s);
    _events.add(PlaybackEvent(processingState: s));
  }

  /// A source error from the platform, as ExoPlayer reports a dropped or refused stream.
  void emitError({int code = 0, String message = 'Source error', int index = 0}) {
    _setState(ProcessingState.idle);
    _errorsC.add(PlayerException(code, message, index));
  }

  @override
  Stream<PlaybackEvent> get playbackEventStream => _events.stream;
  @override
  Stream<bool> get playingStream => _playingC.stream;
  @override
  Stream<int?> get currentIndexStream => _indexC.stream;
  @override
  Stream<ProcessingState> get processingStateStream => _stateC.stream;
  @override
  Stream<PlayerException> get errorStream => _errorsC.stream;
  @override
  Stream<Duration?> get durationStream => _durationC.stream;
  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  bool get playing => _playing;
  @override
  ProcessingState get processingState => _state;
  @override
  Duration get position => positionValue;
  @override
  Duration get bufferedPosition => positionValue;
  @override
  double get speed => 1;
  @override
  int? get currentIndex => _sequence.isEmpty ? null : 0;
  @override
  List<IndexedAudioSource> get sequence => List.unmodifiable(_sequence);
  @override
  LoopMode get loopMode => _loop;

  @override
  Future<void> play() async {
    _playing = true;
    _playingC.add(true);
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _playingC.add(false);
  }

  @override
  Future<void> stop() async {
    _playing = false;
    _playingC.add(false);
    _setState(ProcessingState.idle);
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    positionValue = position ?? Duration.zero;
  }

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> setLoopMode(LoopMode mode) async => _loop = mode;

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    final first = audioSources.first as UriAudioSource;
    final url = first.uri.toString();
    loads.add((url: url, position: initialPosition ?? Duration.zero));
    _setState(ProcessingState.loading);
    final errors = loadErrors[url];
    if (errors != null && errors.isNotEmpty) {
      _setState(ProcessingState.idle);
      throw errors.removeAt(0);
    }
    _sequence = [for (final s in audioSources) s as IndexedAudioSource];
    positionValue = initialPosition ?? Duration.zero;
    _indexC.add(0);
    _setState(ProcessingState.ready);
    return null;
  }

  @override
  Future<void> addAudioSource(AudioSource audioSource) async {
    _sequence = [..._sequence, audioSource as IndexedAudioSource];
  }

  @override
  Future<void> removeAudioSourceAt(int index) async {
    _sequence = [..._sequence]..removeAt(index);
  }

  @override
  Future<void> dispose() async {
    for (final c in [_events, _playingC, _indexC, _stateC, _errorsC, _durationC]) {
      await c.close();
    }
  }
}

/// A resolver whose answers are scripted per video id: a [ResolvedStream] or an error to
/// throw, in order, the last one repeating.
class FakeResolver extends StreamResolver {
  FakeResolver(this.script) : super(InnerTube(dio: Dio()), probeDio: Dio());

  final Map<String, List<Object>> script;
  final calls = <String>[];
  final invalidated = <String>[];

  @override
  Future<ResolvedStream> resolve(String videoId, {AudioQuality quality = AudioQuality.auto, bool metered = false}) async {
    calls.add(videoId);
    final answers = script[videoId] ?? [streamFor(videoId)];
    final answer = answers.length > 1 ? answers.removeAt(0) : answers.first;
    if (answer is ResolvedStream) return answer;
    throw answer;
  }

  @override
  void invalidate(String videoId) => invalidated.add(videoId);
}

/// A playable stream for [videoId] at `https://media.invalid/<id>`.
ResolvedStream streamFor(String videoId, {int version = 1}) => ResolvedStream(
      url: Uri.parse('https://media.invalid/$videoId?v=$version'),
      headers: const {},
      expiresAt: DateTime(2100),
      itag: 251,
      mimeType: 'audio/webm; codecs="opus"',
      bitrate: 160000,
      client: 'visionOS',
    );

/// The repository is only used for the infinite queue, which the tests turn off.
MusicRepository unusedRepository() => MusicRepository(InnerTube(dio: Dio()));

SongItem song(String id) => SongItem(id: id, title: 'Song $id', artists: const [ArtistRef('Artist')]);
