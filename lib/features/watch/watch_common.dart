/// Shared, non-visual pieces of the Watch screens: load states, the call pool, error text,
/// deadlines and the choices remembered in shared_preferences.
library;

import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../watch/models.dart';
import '../../watch/stream_rules.dart';
import '../../watch/watch_errors.dart';
import '../../watch/watch_providers.dart';

export '../../watch/watch_retry.dart' show runWithDeadline;

/// The state of one provider call as the UI shows it.
sealed class Load<T> {
  const Load();
}

final class Loading<T> extends Load<T> {
  const Loading();
}

final class Loaded<T> extends Load<T> {
  const Loaded(this.value);
  final T value;
}

final class Failed<T> extends Load<T> {
  const Failed(this.error);
  final Object error;

  String get message => watchErrorMessage(error);

  /// The short headline for [error], see [describeWatchError].
  String get title => describeWatchError(error).title;
}

/// Text for a failed call. [WatchFailure] messages are written for people and carry no secrets.
String watchErrorMessage(Object error) => describeWatchError(error).message;

/// A failure as the Watch screens show it: a headline that names the kind of problem and the
/// detail, which for provider errors is the provider's own message (as vega-app shows it).
class WatchErrorText {
  const WatchErrorText(this.title, this.message);

  final String title;
  final String message;

  @override
  String toString() => '$title: $message';
}

final _statusPattern = RegExp(r'(?:status(?: code)?|HTTP)\s*:?\s*([1-5]\d\d)\b', caseSensitive: false);

/// The HTTP status a message names ("Request failed with status code 404", "(HTTP 503)"), or
/// null.
int? httpStatusIn(String message) {
  final match = _statusPattern.firstMatch(message);
  return match == null ? null : int.parse(match.group(1)!);
}

/// Sorts [error] into a kind the user can act on. The headline says what went wrong in plain
/// words; the message keeps the specific text (provider messages are shown as they are).
WatchErrorText describeWatchError(Object error) {
  if (error is TimeoutException) {
    return const WatchErrorText('The provider took too long', 'The provider took too long to answer');
  }
  if (error is! WatchFailure) {
    return WatchErrorText('Something went wrong', 'Something went wrong (${error.runtimeType})');
  }
  final message = error.message;
  final title = switch (error.code) {
    WatchFailure.network => "Couldn't reach the site",
    WatchFailure.timeout => 'The provider took too long',
    WatchFailure.rateLimited => 'The site is limiting requests',
    WatchFailure.accessDenied => 'Access denied',
    WatchFailure.wafNotSupported => 'The site wants a browser check',
    WatchFailure.invalidResult => "The provider sent data Octo can't read",
    WatchFailure.noStreams => 'No streams available',
    WatchFailure.sandboxUnavailable => "The provider engine couldn't start",
    WatchFailure.sandboxBusy => 'The provider engine is busy',
    WatchFailure.notFound => 'Not found',
    WatchFailure.blockedUrl => 'Link blocked',
    WatchFailure.versionMismatch => 'Update not ready yet',
    WatchFailure.providerDisabled => 'Provider disabled',
    WatchFailure.invalidSource => 'Not a provider source',
    WatchFailure.cancelled => 'Cancelled',
    WatchFailure.providerError => switch (httpStatusIn(message)) {
        401 || 403 => 'The site refused the request',
        404 || 410 => 'The site no longer has this',
        429 => 'The site is limiting requests',
        final int status when status >= 500 => 'The site is having trouble',
        _ => 'The provider failed',
      },
    _ => 'Something went wrong',
  };
  return WatchErrorText(title, message);
}

/// A whole provider's failure in plain words: [title] names the provider, [reason] says what
/// its site did in everyday language and [advice] what to do. [details] is the technical
/// text, kept for a "Details" toggle and the provider log, never the card's main text.
class ProviderFailureText {
  const ProviderFailureText({
    required this.title,
    required this.reason,
    required this.advice,
    required this.details,
    this.siteMoved = false,
    this.siteUrl,
  });

  /// "World4uFree isn't working right now".
  final String title;

  /// "Its site answered 404, so it may have moved."
  final String reason;

  /// "Try another provider."
  final String advice;
  final String details;

  /// The site answered 404 or 410, or its name no longer resolves: a new site address may fix
  /// it.
  final bool siteMoved;

  /// The address that failed, when the error names one.
  final Uri? siteUrl;

  String get body => '$reason $advice';
}

final _urlInMessage = RegExp(r'URL\s+(https?://[^\s|]+)');
final _anyUrl = RegExp(r'https?://[^\s|"<>]+');

/// The address a provider error names ("World4u posts failed: HTTP 404 | URL https://...").
Uri? siteUrlIn(String message) {
  final match = _urlInMessage.firstMatch(message) ?? _anyUrl.firstMatch(message);
  final text = match?.groupCount == 1 ? match!.group(1) : match?.group(0);
  final url = text == null ? null : Uri.tryParse(text);
  return url != null && (url.scheme == 'http' || url.scheme == 'https') && url.host.isNotEmpty ? url : null;
}

final _hostNotFoundText = RegExp(r'host not found|ENOTFOUND|getaddrinfo|Failed host lookup|ERR_NAME_NOT_RESOLVED', caseSensitive: false);
final _unreachableText = RegExp(r'connectionError|Network Error|ECONNREFUSED|ECONNRESET|connection (?:refused|reset|closed)', caseSensitive: false);
final _timeoutText = RegExp(r'timed? ?out|timeout', caseSensitive: false);

/// [error], the reason provider [name] showed nothing, in plain words. A null [error] means
/// every row came back empty.
ProviderFailureText describeProviderFailure(String name, Object? error) {
  final title = "$name isn't working right now";
  const tryAnother = 'Try another provider.';
  ProviderFailureText text(String reason, String advice, {bool moved = false}) {
    final details = error == null ? 'Every row came back empty' : describeWatchError(error).toString();
    final message = error is WatchFailure ? error.message : '';
    return ProviderFailureText(
      title: title,
      reason: reason,
      advice: advice,
      details: details,
      siteMoved: moved,
      siteUrl: siteUrlIn(message),
    );
  }

  if (error == null) return text('It had nothing to show.', tryAnother);
  if (error is TimeoutException) return text('Its site took too long to answer.', 'Retry, or try another provider.');
  if (error is! WatchFailure) return text('Something went wrong while loading it.', 'Retry, or try another provider.');
  final message = error.message;
  const moved = 'so it may have moved.';
  switch (error.code) {
    case WatchFailure.timeout:
      return text('Its site took too long to answer.', 'Retry, or try another provider.');
    case WatchFailure.rateLimited:
      return text('Its site is limiting requests right now.', 'Wait a minute and retry, or try another provider.');
    case WatchFailure.accessDenied:
      return text("Its site refused Octo's requests.", tryAnother);
    case WatchFailure.wafNotSupported:
      return text("Its site wants a browser check, which Octo can't do yet.", tryAnother);
    case WatchFailure.invalidResult:
      return text("It sent data Octo can't read.", 'An update to it may fix this. $tryAnother');
    case WatchFailure.sandboxUnavailable:
      return text("Octo's provider engine couldn't start.", 'Retry in a moment.');
    case WatchFailure.sandboxBusy:
      return text("Octo's provider engine is busy.", 'Retry in a moment.');
    case WatchFailure.notFound:
      return text('Part of it is missing.', 'Update or reinstall it from Providers.');
    case WatchFailure.blockedUrl:
      return text('It asked for an address Octo blocks.', tryAnother);
    case WatchFailure.network:
      if (_hostNotFoundText.hasMatch(message)) return text("Its site's address no longer works, $moved", tryAnother, moved: true);
      return text("Its site couldn't be reached.", 'Check your connection and retry, or try another provider.');
  }
  final status = httpStatusIn(message);
  if (status == 404 || status == 410) return text('Its site answered $status, $moved', tryAnother, moved: true);
  if (status == 401 || status == 403) return text("Its site refused Octo's requests (error $status).", tryAnother);
  if (status == 429) return text('Its site is limiting requests right now.', 'Wait a minute and retry, or try another provider.');
  if (status != null && status >= 500) return text('Its site is having trouble (error $status).', 'Try again later, or try another provider.');
  if (_hostNotFoundText.hasMatch(message)) return text("Its site's address no longer works, $moved", tryAnother, moved: true);
  if (_unreachableText.hasMatch(message)) return text("Its site couldn't be reached.", 'Check your connection and retry, or try another provider.');
  if (_timeoutText.hasMatch(message)) return text('Its site took too long to answer.', 'Retry, or try another provider.');
  return text('Something went wrong inside it.', 'Retry, or try another provider.');
}

/// True when [error] only says the call was cancelled, which is never shown.
bool isCancelledError(Object error) => error is WatchFailure && error.code == WatchFailure.cancelled;

/// Runs at most [size] tasks at once; the rest wait in the order they arrived. A task whose
/// [WatchCancel] fires while it waits leaves the queue with a `cancelled` failure.
class CallPool {
  CallPool(this.size) : assert(size > 0);

  final int size;
  int _running = 0;
  final _waiting = Queue<Completer<void>>();

  int get running => _running;
  int get waiting => _waiting.length;

  Future<T> run<T>(Future<T> Function() task, {WatchCancel? cancel}) async {
    cancel?.throwIfCancelled();
    if (_running < size) {
      _running++;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      final unlink = cancel?.onCancel(() {
        if (_waiting.remove(turn)) {
          turn.completeError(const WatchFailure(WatchFailure.cancelled, 'The call was cancelled'));
        }
      });
      try {
        // the slot is handed over by the task that finished, so [_running] stays as it is
        await turn.future;
      } finally {
        unlink?.call();
      }
    }
    try {
      return await task();
    } finally {
      if (_waiting.isNotEmpty) {
        _waiting.removeFirst().complete();
      } else {
        _running--;
      }
    }
  }
}

/// [posts] without empty links and without repeats of the same (provider, link).
List<Post> uniquePosts(Iterable<Post> posts, String providerValue) {
  final seen = <String>{};
  return [
    for (final post in posts)
      if (post.link.isNotEmpty && seen.add('${post.provider ?? providerValue}|${post.link}')) post,
  ];
}

/// True for http and https URLs with a host, the only images and links the Watch UI loads.
bool isWebUrl(String? url) {
  if (url == null || url.isEmpty) return false;
  final uri = Uri.tryParse(url.trim());
  return uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
}

/// The sources the user added. Invalidate after adding or removing one.
final watchSourcesProvider = FutureProvider<List<ProviderSource>>(
  (ref) => ref.watch(watchRepositoryProvider).sources(),
);

/// shared_preferences keys of the Watch screens.
abstract final class WatchPrefs {
  /// `author/value` of the provider picked in the Watch tab's chips.
  static const selectedProvider = 'octo.watch.selectedProvider';

  /// The server name the user last picked for a provider (Requirement 24.1).
  static String server(InstalledProvider p) => 'octo.watch.server.${p.id}';

  /// Qualities hidden from stream lists and movie link groups, as `360p`, `480p`, `720p`
  /// (vega-app's "Excluded Qualities").
  static const excludedQualities = 'octo.watch.excludedQualities';

  /// The language (or title) of the subtitle track picked last; empty or missing means off
  /// (vega-app's `lastTextTrack`).
  static const subtitleLanguage = 'octo.watch.subtitleLanguage';

  /// The language of the audio track picked last (vega-app's `lastAudioTrack`).
  static const audioLanguage = 'octo.watch.audioLanguage';

  /// The hidden qualities in [prefs], limited to [excludableQualities].
  static Set<String> readExcludedQualities(SharedPreferences prefs) => {
        for (final q in prefs.getStringList(excludedQualities) ?? const <String>[])
          if (excludableQualities.contains(q)) q,
      };

  static Future<void> writeExcludedQualities(SharedPreferences prefs, Set<String> qualities) => prefs.setStringList(
        excludedQualities,
        [for (final q in excludableQualities) if (qualities.contains(q)) q],
      );
}

/// "series" when the details say so, or when the item has seasons to fetch and does not say
/// it is a movie.
bool isSeriesInfo(Info info) {
  final type = info.type.trim().toLowerCase();
  if (type == 'series' || type == 'show' || type == 'tv') return true;
  if (type == 'movie') return false;
  return info.linkList.any((g) => g.episodesLink != null);
}

/// A four-digit year from the title or the tags, since the details carry no year field.
String? yearOf(Info info) {
  final pattern = RegExp(r'\b(19[0-9]{2}|20[0-9]{2})\b');
  for (final text in [info.title, ...info.tags]) {
    final match = pattern.firstMatch(text);
    if (match != null) return match.group(1);
  }
  return null;
}
