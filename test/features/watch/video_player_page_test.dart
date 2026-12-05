import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/theme.dart';
import 'package:octo/features/watch/video_player_page.dart';
import 'package:octo/features/watch/watch_history.dart';
import 'package:octo/watch/models.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:octo/watch/watch_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import 'fake_video_controller.dart';
import 'fake_watch_repository.dart';

VideoStream _stream(String server, {String? quality, List<SubtitleTrack> subtitles = const [], Map<String, String> headers = const {}}) =>
    VideoStream(
      server: server,
      link: 'https://cdn.example.com/$server/index.m3u8',
      type: 'm3u8',
      quality: quality,
      subtitles: subtitles,
      headers: headers,
    );

const _vtt = 'WEBVTT\n\n00:00:01.000 --> 00:00:03.000\nHello there\n';

void main() {
  late List<MethodCall> platformCalls;
  late List<FakeVideoController> created;
  late Set<String> failing;
  late List<(Uri, Map<String, String>)> fetched;
  late void Function(FakeVideoController c) setupController;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    platformCalls = [];
    created = [];
    failing = {};
    fetched = [];
    setupController = (_) {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        platformCalls.add(call);
        return null;
      },
    );
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));

  Widget app(FakeWatchRepository repo, {String link = 'ep-1', String type = 'series', InstalledProvider? provider}) => ProviderScope(
        overrides: [
          watchRepositoryProvider.overrideWithValue(repo),
          videoControllerFactoryProvider.overrideWithValue((stream) {
            final c = FakeVideoController(stream, failInit: failing.contains(stream.server));
            setupController(c);
            created.add(c);
            return c;
          }),
          subtitleFetcherProvider.overrideWithValue((uri, headers) async {
            fetched.add((uri, headers));
            return _vtt;
          }),
        ],
        child: MaterialApp(
          theme: octoTheme(),
          home: Scaffold(
            body: VideoPlayerPage(
              provider: provider ?? fakeProvider('demo', displayName: 'Demo'),
              link: link,
              type: type,
              title: 'Show',
              subtitle: 'Pilot',
            ),
          ),
        ),
      );

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, const Duration(milliseconds: 100));
  }

  testWidgets('a DRM-only stream list ends in "No working server" with the server marked unsupported', (tester) async {
    usePhoneSurface(tester);
    final repo = FakeWatchRepository()
      ..onStreams = (_, link) async => const [
            VideoStream(
              server: 'Locked',
              link: 'https://cdn.example.com/a.mpd',
              type: 'mpd',
              quality: '1080',
              drm: {'type': 'widevine', 'licenseServer': 'https://license.example.com'},
            ),
          ];
    await tester.pumpWidget(
      watchTestApp(
        repo,
        VideoPlayerPage(provider: fakeProvider('demo'), link: 'ep-1', type: 'series', title: 'Show', subtitle: 'Pilot'),
      ),
    );
    await pumpFor(tester, const Duration(milliseconds: 400));

    expect(repo.calls, contains('streams demo ep-1 series'));
    expect(find.text('No working server'), findsOneWidget);
    expect(find.text('DRM, not supported yet'), findsOneWidget);
    expect(find.text('Find servers again'), findsOneWidget);
    expect(find.text('Show'), findsOneWidget);
    expect(find.text('1080p | MPD'), findsWidgets);
    // full screen landscape while open
    expect(platformCalls.map((c) => c.method), containsAll(['SystemChrome.setPreferredOrientations', 'SystemChrome.setEnabledSystemUIMode']));

    // the controls hide after 3 s without input
    await pumpFor(tester, const Duration(seconds: 4));
    platformCalls.clear();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    // orientations and system bars are restored on exit
    expect(platformCalls.map((c) => c.method), contains('SystemChrome.setPreferredOrientations'));
  });

  testWidgets('a server that fails is retried once, then the next one plays with a note and the server list', (tester) async {
    usePhoneSurface(tester);
    failing.add('Alpha');
    final repo = FakeWatchRepository()..onStreams = (_, _) async => [_stream('Alpha'), _stream('Beta'), _stream('Gamma')];
    await tester.pumpWidget(app(repo));
    await pumpFor(tester, const Duration(milliseconds: 600));

    expect(created.map((c) => c.stream.server), ['Alpha', 'Alpha', 'Beta']);
    expect(find.text("Couldn't play Alpha. Trying Beta"), findsOneWidget);
    // the server pill names the server now playing
    expect(find.text('Beta'), findsOneWidget);

    // the note offers the server list; picking one plays it and is remembered
    await tester.tap(find.text('Servers').hitTestable().first);
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(find.text("Couldn't play Alpha. Trying Beta"), findsNothing);
    expect(find.text('Gamma'), findsOneWidget);
    await tester.tap(find.text('Gamma'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(created.last.stream.server, 'Gamma');
    expect(created.last.value.isPlaying, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('octo.watch.server.alice/demo'), 'Gamma');
    await leave(tester);
  });

  testWidgets('the note goes away by itself', (tester) async {
    usePhoneSurface(tester);
    failing.add('Alpha');
    final repo = FakeWatchRepository()..onStreams = (_, _) async => [_stream('Alpha'), _stream('Beta')];
    await tester.pumpWidget(app(repo));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text("Couldn't play Alpha. Trying Beta"), findsOneWidget);
    await pumpFor(tester, const Duration(seconds: 6));
    expect(find.text("Couldn't play Alpha. Trying Beta"), findsNothing);
    await leave(tester);
  });

  testWidgets('a failing getStream is tried 3 times, then shows what went wrong with Retry', (tester) async {
    usePhoneSurface(tester);
    var calls = 0;
    var fail = true;
    final repo = FakeWatchRepository()
      ..onStreams = (_, _) async {
        calls++;
        if (fail) throw const WatchFailure(WatchFailure.providerError, 'Request failed with status code 503');
        return [_stream('Alpha')];
      };
    await tester.pumpWidget(app(repo));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Finding servers, try 2 of 3'), findsOneWidget);
    await pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Finding servers, try 3 of 3'), findsOneWidget);
    await pumpFor(tester, const Duration(seconds: 2));
    expect(calls, 3);
    expect(find.text('The site is having trouble'), findsOneWidget);
    expect(find.text('Request failed with status code 503'), findsOneWidget);

    fail = false;
    await tester.tap(find.text('Retry'));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(calls, 4);
    expect(created.single.stream.server, 'Alpha');
    expect(find.text('The site is having trouble'), findsNothing);
    await leave(tester);
  });

  testWidgets('an empty server list is retried and then reported as no streams', (tester) async {
    usePhoneSurface(tester);
    final repo = FakeWatchRepository()..onStreams = (_, _) async => const [];
    await tester.pumpWidget(app(repo, type: 'movie'));
    await pumpFor(tester, const Duration(seconds: 4));
    expect(repo.count('streams'), 3);
    expect(find.text('No streams available'), findsOneWidget);
    expect(find.text('Demo returned no servers for this title'), findsOneWidget);
    expect(created, isEmpty);
    await leave(tester);
  });

  testWidgets('when every server failed, "Find servers again" fetches a fresh list', (tester) async {
    usePhoneSurface(tester);
    failing.addAll({'Alpha', 'Beta'});
    final repo = FakeWatchRepository()..onStreams = (_, _) async => [_stream('Alpha'), _stream('Beta')];
    await tester.pumpWidget(app(repo));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(find.text('No working server'), findsOneWidget);
    // every server and its retry, then once more with the links fetched again by itself
    expect(created, hasLength(8), reason: 'one retry per server, for the first links and the new ones');
    expect(repo.count('streams'), 2);

    failing.clear();
    await tester.tap(find.text('Find servers again'));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(repo.count('streams'), 3);
    expect(find.text('No working server'), findsNothing);
    expect(created.last.stream.server, 'Alpha');
    expect(created.last.value.isPlaying, isTrue);
    await leave(tester);
  });

  testWidgets('links that expired are fetched again by themselves and play on', (tester) async {
    usePhoneSurface(tester);
    failing.addAll({'Old A', 'Old B'});
    var calls = 0;
    final repo = FakeWatchRepository()
      ..onStreams = (_, _) async => calls++ == 0 ? [_stream('Old A'), _stream('Old B')] : [_stream('Fresh')];
    await tester.pumpWidget(app(repo));
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(repo.count('streams'), 2);
    expect(find.text('No working server'), findsNothing);
    expect(created.last.stream.server, 'Fresh');
    expect(created.last.value.isPlaying, isTrue);
    expect(find.text('No server could play this. Getting new links'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('hidden qualities are left out of the server list', (tester) async {
    SharedPreferences.setMockInitialValues({
      'octo.watch.excludedQualities': ['720p'],
    });
    usePhoneSurface(tester);
    final repo = FakeWatchRepository()
      ..onStreams = (_, _) async => [_stream('Low', quality: '720'), _stream('High', quality: '1080')];
    await tester.pumpWidget(app(repo));
    await pumpFor(tester, const Duration(milliseconds: 400));
    expect(created.single.stream.server, 'High');
    await leave(tester);
  });

  testWidgets('the remembered subtitle language turns on, loads with the stream headers and can be turned off', (tester) async {
    SharedPreferences.setMockInitialValues({'octo.watch.subtitleLanguage': 'en'});
    usePhoneSurface(tester);
    final repo = FakeWatchRepository()
      ..onStreams = (_, _) async => [
            _stream(
              'Alpha',
              headers: {'Referer': 'https://provider.example/', 'Cookie': 'cf_clearance=abc'},
              subtitles: const [
                SubtitleTrack(title: 'English', language: 'en', type: 'text/vtt', uri: 'https://subs.example.org/en.vtt'),
              ],
            ),
            _stream(
              'Beta',
              subtitles: const [
                SubtitleTrack(title: 'French', language: 'fr', type: 'application/x-subrip', uri: 'https://subs.example.org/fr.srt'),
                SubtitleTrack(title: 'Old', language: 'de', type: 'application/ttml+xml', uri: 'https://subs.example.org/de.ttml'),
              ],
            ),
          ];
    await tester.pumpWidget(app(repo));
    await pumpFor(tester, const Duration(milliseconds: 500));

    // the subtitle file is fetched with the stream's headers, but its Cookie stays on the stream's host
    expect(fetched.single.$1.toString(), 'https://subs.example.org/en.vtt');
    expect(fetched.single.$2, {'Referer': 'https://provider.example/'});
    final controller = created.single;
    expect(controller.httpHeaders['Cookie'], 'cf_clearance=abc');
    expect(controller.captionFile?.captions.single.text, 'Hello there');
    controller.showCaptionAt(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Hello there'), findsOneWidget);

    // the pill lists the tracks of every server; TTML is shown but cannot be picked
    expect(find.text('English (en)'), findsOneWidget);
    await tester.tap(find.text('English (en)'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Subtitles'), findsOneWidget);
    expect(find.text('French (fr)'), findsOneWidget);
    expect(find.text('Format not supported yet'), findsOneWidget);

    await tester.tap(find.text('Off'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(controller.captionFile, isNull);
    expect(find.text('Hello there'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('octo.watch.subtitleLanguage'), '');
    await leave(tester);
  });

  testWidgets('audio and quality tracks can be picked; the audio language picked last comes back', (tester) async {
    SharedPreferences.setMockInitialValues({'octo.watch.audioLanguage': 'hi'});
    usePhoneSurface(tester);
    setupController = (c) {
      c.audioTracks = const [
        VideoAudioTrack(id: 'a0', isSelected: true, label: 'English', language: 'en'),
        VideoAudioTrack(id: 'a1', isSelected: false, label: 'Hindi', language: 'hi'),
        VideoAudioTrack(id: 'a2', isSelected: false, label: 'English', language: 'en'),
      ];
      c.videoTracks = const [
        VideoTrack(id: 'v0', isSelected: false, height: 720, bitrate: 2000000),
        VideoTrack(id: 'v1', isSelected: true, height: 1080, bitrate: 5000000),
        VideoTrack(id: 'v2', isSelected: false, height: 1080, bitrate: 5000000),
        VideoTrack(id: 'v3', isSelected: false, height: 480, bitrate: 900000),
      ];
    };
    final repo = FakeWatchRepository()..onStreams = (_, _) async => [_stream('Alpha')];
    await tester.pumpWidget(app(repo));
    await pumpFor(tester, const Duration(milliseconds: 500));

    final controller = created.single;
    expect(controller.audioTracks.firstWhere((t) => t.isSelected).id, 'a1');
    expect(find.text('Hindi (hi)'), findsOneWidget);
    expect(find.text('Auto'), findsOneWidget);

    await tester.tap(find.text('Auto'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(find.text('Quality'), findsOneWidget);
    // one entry per bitrate and height, highest first
    final labels = tester.widgetList<Text>(find.descendant(of: find.byType(ListView), matching: find.byType(Text))).map((t) => t.data).toList();
    expect(labels, ['Auto', '1080p', '720p', '480p']);
    await tester.tap(find.text('720p'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(controller.selectedVideoTrack?.id, 'v0');
    expect(find.text('720p'), findsOneWidget, reason: 'the pill shows the quality picked');

    await tester.tap(find.text('Hindi (hi)'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    await tester.tap(find.text('English (en)'));
    await pumpFor(tester, const Duration(milliseconds: 300));
    expect(controller.audioTracks.firstWhere((t) => t.isSelected).id, 'a0');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('octo.watch.audioLanguage'), 'en');
    await leave(tester);
  });

  testWidgets('a live channel neither resumes nor saves progress nor joins Continue watching; a movie does all three',
      (tester) async {
    // the same saved position for both, 30 of 90 minutes (an older build saved one for the channel)
    final saved = jsonEncode({'p': 1800000, 'd': 5400000, 't': 0});
    SharedPreferences.setMockInitialValues({
      'octo.watch_progress.live-1': saved,
      'octo.watch_progress.movie-1': saved,
    });
    usePhoneSurface(tester);
    final repo = FakeWatchRepository()..onStreams = (_, _) async => [_stream('Alpha')];

    Future<FakeVideoController> watch(InstalledProvider provider, String link) async {
      created.clear();
      await tester.pumpWidget(app(repo, link: link, type: 'movie', provider: provider));
      await pumpFor(tester, const Duration(milliseconds: 500));
      final controller = created.single;
      expect(controller.value.isPlaying, isTrue);
      // 40 minutes in, and past the 5 s save interval
      controller.value = controller.value.copyWith(position: const Duration(minutes: 40));
      await pumpFor(tester, const Duration(seconds: 6));
      return controller;
    }

    final channel = await watch(fakeProvider('durbinLive', displayName: 'DurbinLive'), 'live-1');
    expect(channel.seekedTo, isNull, reason: 'no resume');
    expect(find.text('LIVE'), findsOneWidget);
    await leave(tester);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('octo.watch_progress.live-1'), saved, reason: 'nothing saved, so never marked watched');
    expect(prefs.getString(WatchHistoryStore.key), isNull, reason: 'not in Continue watching');

    final movie = await watch(fakeProvider('demo', displayName: 'Demo'), 'movie-1');
    expect(movie.seekedTo, const Duration(minutes: 30));
    expect(find.text('LIVE'), findsNothing);
    await leave(tester);
    expect(jsonDecode(prefs.getString('octo.watch_progress.movie-1')!)['p'], 2400000);
    final history = WatchHistoryStore(prefs).read();
    expect(history.map((e) => e.link), ['movie-1']);
  });

  test('time and format badge text', () {
    expect(formatVideoTime(const Duration(seconds: 9)), '0:09');
    expect(formatVideoTime(const Duration(minutes: 5, seconds: 9)), '5:09');
    expect(formatVideoTime(const Duration(hours: 1, minutes: 5, seconds: 9)), '1:05:09');
    expect(streamBadge(const VideoStream(server: 's', link: 'l', type: 'm3u8', quality: '720')), '720p | M3U8');
    expect(streamBadge(const VideoStream(server: 's', link: 'l', type: 'mp4', quality: '4K')), '4K | MP4');
    expect(streamBadge(const VideoStream(server: 's', link: 'l', type: '')), '');
  });
}
