import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:video_player_media_kit/video_player_media_kit.dart';

import 'app/app.dart';
import 'core/perf/frame_stats.dart';
import 'core/settings/app_settings.dart';
import 'features/onboarding/onboarding_store.dart';
import 'music/innertube/innertube.dart';
import 'music/music_providers.dart';
import 'music/music_repository.dart';
import 'music/resolver/stream_resolver.dart';
import 'playback/playback_providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FrameStats.start();
  // just_audio has no player of its own on Windows and Linux; media_kit (libmpv) plays there
  if (Platform.isWindows || Platform.isLinux) {
    JustAudioMediaKit.ensureInitialized(windows: true, linux: true);
    // video_player has no backend there either
    VideoPlayerMediaKit.ensureInitialized(windows: true, linux: true);
  }
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // the sandbox runtime's Apache-2.0 and npm notices, for Settings > About > Licenses
  LicenseRegistry.addLicense(() async* {
    final notices = await rootBundle.loadString('assets/sandbox/THIRD_PARTY_NOTICES.txt');
    yield LicenseEntryWithLineBreaks(const ['Provider sandbox (vega-app 9ccc0c8, axios, cheerio)'], notices);
  });

  final locale = deviceContentLocale();
  final innerTube = InnerTube(gl: locale.gl, hl: locale.hl);
  final repo = MusicRepository(innerTube);
  final resolver = StreamResolver(innerTube);

  final (_, onboarded, handler) = await (
    AppSettings.load(),
    OnboardingStore.isCompleted(),
    initAudioHandler(resolver: resolver, repo: repo),
  ).wait;

  // the visitor id is needed by the first home request and the first song; fetch it now
  innerTube.ensureVisitorData().ignore();

  runApp(
    ProviderScope(
      overrides: [
        innerTubeProvider.overrideWithValue(innerTube),
        musicRepositoryProvider.overrideWithValue(repo),
        streamResolverProvider.overrideWithValue(resolver),
        audioHandlerProvider.overrideWithValue(handler),
      ],
      child: OctoApp(onboarded: onboarded),
    ),
  );
}
