import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/playback/video_progress_store.dart';
import 'package:octo/playback/video_session.dart';
import 'package:octo/watch/models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

const _duration = Duration(minutes: 90);

/// Stands in for video_player's controller: no platform, values set by the
/// test.
class _FakeController extends ValueNotifier<VideoPlayerValue>
    implements VideoPlayerController {
  _FakeController(this.stream, {required this.failInit})
    : super(const VideoPlayerValue(duration: Duration.zero));

  final VideoStream stream;
  final bool failInit;
  Duration? seekedTo;
  bool played = false;
  bool disposed = false;

  @override
  Future<void> initialize() async {
    if (failInit) {
      throw PlatformException(code: 'VideoError', message: 'Source error');
    }
    value = value.copyWith(isInitialized: true, duration: _duration);
  }

  @override
  Future<void> play() async {
    played = true;
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    value = value.copyWith(isPlaying: false);
  }

  @override
  Future<void> seekTo(Duration position) async {
    seekedTo = position;
    value = value.copyWith(position: position);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    super.dispose();
  }

  void playAt(Duration position) =>
      value = value.copyWith(position: position, isPlaying: true);

  void fail(String description) =>
      value = value.copyWith(errorDescription: description);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

VideoStream _stream(int i, {Map<String, dynamic>? drm}) => VideoStream(
  server: 'Server $i',
  link: 'https://cdn.example/$i/index.m3u8',
  type: 'm3u8',
  headers: const {'Referer': 'https://provider.example/'},
  drm: drm,
);

Future<void> _settle() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('videoFormatFor', () {
    test('m3u8 is HLS, mpd and dash are DASH', () {
      expect(videoFormatFor('m3u8'), VideoFormat.hls);
      expect(videoFormatFor(' M3U8 '), VideoFormat.hls);
      expect(videoFormatFor('mpd'), VideoFormat.dash);
      expect(videoFormatFor('dash'), VideoFormat.dash);
    });

    test('anything else is left to detection', () {
      expect(videoFormatFor('mp4'), isNull);
      expect(videoFormatFor('mkv'), isNull);
      expect(videoFormatFor(''), isNull);
    });
  });

  group('unsupportedVideoReason', () {
    test('accepts http and https links', () {
      expect(unsupportedVideoReason(_stream(0)), isNull);
      expect(
        unsupportedVideoReason(
          const VideoStream(server: 's', link: 'http://a.example/v.mp4', type: 'mp4'),
        ),
        isNull,
      );
    });

    test('reports DRM streams as unsupported', () {
      expect(
        unsupportedVideoReason(_stream(0, drm: {'type': 'clearkey'})),
        contains('DRM'),
      );
      expect(unsupportedVideoReason(_stream(0, drm: {})), isNull);
    });

    test('rejects links that are not http(s) URLs', () {
      for (final link in ['ftp://a.example/v', '/local/v.mp4', 'not a url', '']) {
        expect(
          unsupportedVideoReason(VideoStream(server: 's', link: link, type: 'mp4')),
          isNotNull,
          reason: link,
        );
      }
    });
  });

  group('networkVideoController', () {
    test('carries the stream headers, jar Cookie included, to every media request', () async {
      const stream = VideoStream(
        server: 'S',
        link: ' https://cdn.example/v/index.m3u8 ',
        type: 'm3u8',
        headers: {'Referer': 'https://provider.example/', 'Cookie': 'cf_clearance=abc'},
      );
      final controller = networkVideoController(stream);
      expect(controller.httpHeaders, {'Referer': 'https://provider.example/', 'Cookie': 'cf_clearance=abc'});
      expect(controller.dataSource, 'https://cdn.example/v/index.m3u8');
      expect(controller.formatHint, VideoFormat.hls);
    });
  });

  group('VideoSession', () {
    late SharedPreferences prefs;
    late VideoProgressStore store;
    late List<_FakeController> created;
    late List<bool> wakelock;
    late Set<String> failing;
    late List<VideoSessionState> states;
    late VideoSession session;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      store = VideoProgressStore(prefs);
      created = [];
      wakelock = [];
      failing = {};
      states = [];
      session = VideoSession(
        progress: store,
        createController: (stream) {
          final c = _FakeController(
            stream,
            failInit: failing.contains(stream.link),
          );
          created.add(c);
          return c;
        },
        setWakelock: (enable) async => wakelock.add(enable),
        saveInterval: const Duration(hours: 1),
      );
      session.state.addListener(() => states.add(session.state.value));
    });

    tearDown(() => session.dispose());

    test('resumes saved progress and saves again on dispose', () async {
      const key = 'https://provider.example/movie/1';
      await store.save(key, const Duration(minutes: 10), _duration);

      await session.start([_stream(0), _stream(1)], progressKey: key);
      await _settle();

      final c = created.single;
      expect(session.state.value.controller, same(c));
      expect(session.state.value.index, 0);
      expect(c.stream.link, _stream(0).link);
      expect(c.seekedTo, const Duration(minutes: 10));
      expect(c.played, isTrue);
      expect(wakelock, [true]);

      c.playAt(const Duration(minutes: 20));
      await session.dispose();

      expect(store.read(key)?.position, const Duration(minutes: 20));
      expect(c.disposed, isTrue);
      expect(wakelock.last, isFalse);
    });

    test('an explicit resume position wins over the saved one', () async {
      const key = 'k';
      await store.save(key, const Duration(minutes: 10), _duration);
      await session.start(
        [_stream(0)],
        progressKey: key,
        resumeAt: const Duration(minutes: 3),
      );
      await _settle();
      expect(created.single.seekedTo, const Duration(minutes: 3));
    });

    test('retries a failing server once, then switches at the same position', () async {
      failing.add(_stream(0).link);
      await session.start(
        [_stream(0), _stream(1)],
        resumeAt: const Duration(minutes: 5),
      );
      await _settle();

      expect(created.map((c) => c.stream.server), [
        'Server 0',
        'Server 0',
        'Server 1',
      ]);
      expect(states.any((s) => s.index == 0 && s.retrying), isTrue);
      final state = session.state.value;
      expect(state.index, 1);
      expect(state.controller, same(created.last));
      expect(state.error, isNull);
      expect(created.last.seekedTo, const Duration(minutes: 5));
    });

    test('an error during playback reopens the stream where it was', () async {
      await session.start([_stream(0), _stream(1)]);
      await _settle();
      final first = created.single;
      first.playAt(const Duration(minutes: 30));
      first.fail('Decoder error');
      await _settle();

      expect(created, hasLength(2));
      expect(created.last.stream.server, 'Server 0');
      expect(created.last.seekedTo, const Duration(minutes: 30));
      expect(first.disposed, isTrue);
      expect(session.state.value.controller, same(created.last));
      expect(session.state.value.retrying, isFalse);
    });

    test('skips DRM streams without trying to open them', () async {
      await session.start([_stream(0, drm: {'type': 'widevine'}), _stream(1)]);
      await _settle();
      expect(created.map((c) => c.stream.server), ['Server 1']);
      expect(session.state.value.index, 1);
      expect(states.any((s) => s.error?.contains('DRM') ?? false), isTrue);
    });

    test('an automatic switch is counted and names the server that failed', () async {
      failing.add(_stream(0).link);
      await session.start([_stream(0), _stream(1), _stream(2)]);
      await _settle();

      final state = session.state.value;
      expect(state.index, 1);
      expect(state.controller, isNotNull);
      expect(state.autoSwitches, 1);
      expect(state.switchedFrom, 0);
      // the retry of the same server is not a switch
      expect(states.where((s) => s.retrying).every((s) => s.autoSwitches == 0), isTrue);

      // a server the user picks clears the note's source
      await session.switchTo(2);
      await _settle();
      expect(session.state.value.index, 2);
      expect(session.state.value.switchedFrom, isNull);
      expect(session.state.value.autoSwitches, 1);
    });

    test('ends in "No working server" when every server fails', () async {
      failing.addAll([_stream(0).link, _stream(1).link]);
      await session.start([_stream(0), _stream(1)]);
      await _settle();

      expect(created, hasLength(4), reason: 'one retry per server');
      final state = session.state.value;
      expect(state.exhausted, isTrue);
      expect(state.controller, isNull);
      expect(state.error, contains('No working server'));
      expect(state.opening, isFalse);
    });

    test('when every server fails, new links are fetched once and play from the same place', () async {
      failing.addAll([_stream(0).link, _stream(1).link]);
      var refreshes = 0;
      await session.start(
        [_stream(0), _stream(1)],
        resumeAt: const Duration(minutes: 7),
        refresh: () async {
          refreshes++;
          return [_stream(2)];
        },
      );
      await _settle();
      expect(refreshes, 1);
      var state = session.state.value;
      expect(state.exhausted, isFalse);
      expect(state.refreshes, 1);
      expect(state.index, 0);
      expect(session.streams.single.server, 'Server 2');
      expect(created.last.seekedTo, const Duration(minutes: 7));

      // the new links fail too: no second refresh
      failing.add(_stream(2).link);
      created.last.fail('gone');
      await _settle();
      state = session.state.value;
      expect(refreshes, 1);
      expect(state.exhausted, isTrue);
      expect(state.error, contains('No working server'));
    });

    test('a refresh that fails or brings nothing ends in "No working server"', () async {
      failing.addAll([_stream(0).link]);
      await session.start([_stream(0)], refresh: () async => throw StateError('offline'));
      await _settle();
      expect(session.state.value.exhausted, isTrue);
      expect(session.state.value.refreshing, isFalse);
    });

    test('switchTo opens another server at the current position', () async {
      await session.start([_stream(0), _stream(1)]);
      await _settle();
      final first = created.single;
      first.playAt(const Duration(minutes: 15));

      await session.switchTo(1);
      await _settle();

      expect(first.disposed, isTrue);
      expect(created.last.stream.server, 'Server 1');
      expect(created.last.seekedTo, const Duration(minutes: 15));
      expect(session.state.value.index, 1);
      await expectLater(session.switchTo(5), throwsRangeError);
    });

    test('an empty server list reports no servers', () async {
      await session.start(const []);
      expect(session.state.value.exhausted, isTrue);
      expect(created, isEmpty);
    });
  });
}
