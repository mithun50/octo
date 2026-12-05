import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/onboarding/onboarding_store.dart';
import '../features/onboarding/providers_step.dart' show defaultProviderSource;
import '../library/library_store.dart';
import '../music/innertube/parsers.dart' show chartArtists;
import '../music/models.dart';
import '../music/music_repository.dart';
import '../watch/models.dart';
import '../watch/watch_providers.dart';
import '../watch/watch_repository.dart';

/// Progress of the provider downloads started at the end of onboarding, shown on the Watch tab.
class ProviderInstallProgress {
  const ProviderInstallProgress({this.total = 0, this.done = 0, this.failed = const [], this.running = false});
  final int total;
  final int done;
  final List<String> failed;
  final bool running;
}

final providerInstallProgress = ValueNotifier(const ProviderInstallProgress());

/// Popular artists for the onboarding Artists page: the charts' top artists for the user's
/// country, then artists on the home feed, without repeats. Either source failing still
/// returns the other.
///
/// Regression: this used to search for "top artists", which answers with a channel literally
/// named "Top Artists" rather than real artists.
Future<List<ArtistItem>> onboardingSuggestedArtists(MusicRepository repo) async {
  Future<List<ArtistItem>> fromCharts() async => chartArtists(await repo.charts());

  Future<List<ArtistItem>> fromHome() async {
    final page = await repo.home();
    return [
      for (final s in page.sections) ...s.items.whereType<ArtistItem>(),
    ];
  }

  Future<List<ArtistItem>> safe(Future<List<ArtistItem>> Function() f) async {
    try {
      return await f();
    } catch (err) {
      debugPrint('suggested artists: $err');
      return const [];
    }
  }

  final (charts, home) = await (safe(fromCharts), safe(fromHome)).wait;
  final seen = <String>{};
  final merged = [
    for (final a in [...charts, ...home])
      if (a.id.isNotEmpty && a.title.trim().isNotEmpty && seen.add(a.id)) a,
  ];
  if (merged.isEmpty) throw StateError('Could not load artists. Check your connection.');
  return merged.take(30).toList();
}

/// Applies what onboarding collected that lives outside the onboarding store: favourite artists
/// go into the library (they seed recommendations), the built-in [defaultProviderSource] is
/// always added as a provider source, and the chosen providers are downloaded in the
/// background.
void finishOnboarding(WidgetRef ref, OnboardingResult result) {
  if (result.artists.isNotEmpty) {
    ref.read(libraryProvider.notifier).setArtists(result.artists);
  }
  final repo = ref.read(watchRepositoryProvider);
  final source = result.providerSource?.trim() ?? '';
  // Octo comes with the built-in source whatever else was picked; when it was picked, the
  // install below adds it
  if (source.isEmpty || !_sameAuthor(source, defaultProviderSource)) _addBuiltInSource(repo);
  if (source.isNotEmpty) _installProviders(repo, ref, source, result.providers);
}

/// The author [input] parses to (see [ProviderSource.parse]), or null when it is no source.
String? _authorOf(String input) {
  try {
    return ProviderSource.parse(input).author;
  } on FormatException {
    return null;
  }
}

/// Whether [a] and [b] name the same source. Case is ignored, as GitHub ignores it.
bool _sameAuthor(String a, String b) {
  final author = _authorOf(a);
  return author != null && author.toLowerCase() == _authorOf(b)?.toLowerCase();
}

Future<void> _addBuiltInSource(WatchRepository repo) async {
  try {
    await repo.addSource(defaultProviderSource);
  } catch (err) {
    debugPrint('built-in provider source failed: $err');
  }
}

/// Adds [input] as a provider source, replacing a stored one with the same author. When that
/// fails (offline, say) but the source is already stored, for example by onboarding's own
/// lookup, the stored one is used.
Future<ProviderSource> _storedSource(WatchRepository repo, String input) async {
  try {
    return await repo.addSource(input);
  } catch (err) {
    final author = _authorOf(input);
    if (author != null) {
      for (final source in await repo.sources()) {
        if (source.author == author) {
          debugPrint('provider source $input: $err; using the stored one');
          return source;
        }
      }
    }
    rethrow;
  }
}

/// Adds the [input] source and downloads exactly [chosen] from it; with nothing chosen it
/// only adds the source.
Future<void> _installProviders(WatchRepository repo, WidgetRef ref, String input, List<ManifestEntry> chosen) async {
  final ProviderSource source;
  try {
    source = await _storedSource(repo, input);
  } catch (err) {
    debugPrint('provider source failed: $err');
    if (chosen.isNotEmpty) providerInstallProgress.value = ProviderInstallProgress(failed: [input]);
    return;
  }
  if (chosen.isEmpty) return;
  try {
    var done = 0;
    final failed = <String>[];
    providerInstallProgress.value = ProviderInstallProgress(total: chosen.length, running: true);
    for (final e in chosen) {
      try {
        await repo.install(source.author, e);
      } catch (err) {
        failed.add(e.displayName);
        debugPrint('install ${e.value} failed: $err');
      }
      done++;
      providerInstallProgress.value =
          ProviderInstallProgress(total: chosen.length, done: done, failed: List.of(failed), running: done < chosen.length);
      ref.invalidate(installedProvidersProvider);
    }
  } catch (err) {
    debugPrint('provider install failed: $err');
    providerInstallProgress.value = ProviderInstallProgress(failed: [input]);
  }
}

/// Set once every provider of the built-in source has been offered for install, so a provider
/// the user removes afterwards stays removed.
const defaultProvidersDoneKey = 'octo.default_providers_v1';

/// Turned off by tests that mount the whole app without a watch repository.
bool defaultProvidersEnabled = true;

bool _defaultsRunning = false;

/// Octo comes with every provider of the built-in [defaultProviderSource]: adds the source and
/// downloads each provider in its manifest that is not installed yet, three at a time, in the
/// background. Runs once per install (see [defaultProvidersDoneKey]); a run that could not
/// reach the source is tried again on the next start.
Future<void> installDefaultProviders(WidgetRef ref) async {
  if (!defaultProvidersEnabled || _defaultsRunning) return;
  _defaultsRunning = true;
  final repo = ref.read(watchRepositoryProvider);
  try {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(defaultProvidersDoneKey) ?? false) return;
    } catch (_) {
      // no preferences (a test without the plugin): install, without remembering it
    }
    // the providers picked during onboarding go first
    while (providerInstallProgress.value.running) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    final source = await _storedSource(repo, defaultProviderSource);
    final manifest = await repo.manifest(source.author);
    final have = {
      for (final p in await repo.installed())
        if (p.author == source.author) p.value,
    };
    final todo = [
      for (final e in manifest)
        if (!e.disabled && !have.contains(e.value)) e,
    ];
    var done = 0;
    final failed = <String>[];
    void report() => providerInstallProgress.value = ProviderInstallProgress(
          total: todo.length,
          done: done,
          failed: List.of(failed),
          running: done < todo.length,
        );
    if (todo.isNotEmpty) report();
    final queue = List.of(todo);
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final e = queue.removeAt(0);
        try {
          await repo.install(source.author, e);
        } catch (err) {
          failed.add(e.displayName);
          debugPrint('default provider ${e.value} failed: $err');
        }
        done++;
        report();
        try {
          ref.invalidate(installedProvidersProvider);
        } catch (_) {
          // the app went away mid-install
        }
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    // all of them failing is a connection problem, not a list of broken providers
    if (todo.isEmpty || failed.length < todo.length) {
      await prefs?.setBool(defaultProvidersDoneKey, true);
    }
  } catch (err) {
    debugPrint('default providers failed: $err');
  } finally {
    _defaultsRunning = false;
  }
}
