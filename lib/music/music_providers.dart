/// Riverpod wiring for the music data layer (plain providers, no codegen).
library;

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'innertube/innertube.dart';
import 'music_repository.dart';
import 'network_monitor.dart';
import 'resolver/stream_resolver.dart';

export 'network_monitor.dart' show NetworkMonitor;

final RegExp _countryPattern = RegExp(r'^[A-Za-z]{2}$');

/// The device locale as InnerTube `gl` (country, default US) and `hl`
/// (language, default en). The settings screen can overwrite
/// [InnerTube.gl] and [InnerTube.hl] later.
({String gl, String hl}) deviceContentLocale() {
  final locale = PlatformDispatcher.instance.locale;
  final country = locale.countryCode ?? '';
  final language = locale.languageCode;
  return (
    gl: _countryPattern.hasMatch(country) ? country.toUpperCase() : 'US',
    hl: language.isEmpty || language == 'und' ? 'en' : language,
  );
}

/// One InnerTube transport shared by the repository and the resolver, so
/// they share the visitor id.
final innerTubeProvider = Provider<InnerTube>((ref) {
  final locale = deviceContentLocale();
  final it = InnerTube(gl: locale.gl, hl: locale.hl);
  ref.onDispose(it.close);
  return it;
});

final musicRepositoryProvider = Provider<MusicRepository>(
  (ref) => MusicRepository(ref.watch(innerTubeProvider)),
);

final streamResolverProvider = Provider<StreamResolver>(
  (ref) => StreamResolver(ref.watch(innerTubeProvider)),
);

/// Whether music requests are failing for lack of a connection, and when it
/// comes back. Shared with the audio handler (see [NetworkMonitor.shared]).
final networkMonitorProvider = Provider<NetworkMonitor>(
  (ref) => NetworkMonitor.shared,
);
