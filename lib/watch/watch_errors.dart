/// Failure and cancellation types shared by the Watch data layer.
library;

import 'dart:async';

/// A typed failure from the Watch data layer.
///
/// [code] is one of the constants below. [message] is written for people and
/// never contains cookies, tokens or DRM keys.
class WatchFailure implements Exception {
  const WatchFailure(this.code, this.message);

  final String code;
  final String message;

  /// A private source rejected the request (401, 403 or 404 with a token).
  static const accessDenied = 'access_denied';

  /// The host answered 403 or 429, or the per-host limiter refused the call.
  static const rateLimited = 'rate_limited';

  /// A module's `@vega-version` stamp did not match the manifest entry.
  static const versionMismatch = 'version_mismatch';

  /// A provider or manifest returned data of the wrong shape.
  static const invalidResult = 'invalid_result';

  /// A deadline passed (network, queue wait, sandbox invoke).
  static const timeout = 'timeout';

  /// The sandbox WebView could not start or was torn down.
  static const sandboxUnavailable = 'sandbox_unavailable';

  /// The provider asked for a browser check (openWebView) Octo cannot show.
  static const wafNotSupported = 'waf_not_supported';

  /// The provider's own code threw.
  static const providerError = 'provider_error';

  /// A network request failed (connection error or unexpected HTTP status).
  static const network = 'network';

  /// The caller cancelled the call through [WatchCancel].
  static const cancelled = 'cancelled';

  /// A source, provider or module does not exist.
  static const notFound = 'not_found';

  /// The text given to `addSource` is not a provider source.
  static const invalidSource = 'invalid_source';

  /// A URL was refused by the URL guard (scheme, credentials, private host).
  static const blockedUrl = 'blocked_url';

  /// The sandbox queue is full (more than 64 calls waiting).
  static const sandboxBusy = 'sandbox_busy';

  /// The manifest marks the provider as disabled, so it cannot be installed.
  static const providerDisabled = 'provider_disabled';

  /// `getStream` returned no playable server (vega-app's "No streams available").
  static const noStreams = 'no_streams';

  @override
  String toString() => 'WatchFailure($code): $message';
}

/// A cancellation handle for one provider call.
///
/// Riverpod providers create one and call [cancel] from `ref.onDispose`, which
/// terminates the sandbox worker running the call.
class WatchCancel {
  final _listeners = <void Function()>[];
  final _completer = Completer<void>();
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  /// Completes when [cancel] is called.
  Future<void> get whenCancelled => _completer.future;

  void cancel() {
    if (_cancelled) {
      return;
    }
    _cancelled = true;
    _completer.complete();
    final listeners = List.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }

  /// Registers [listener]; returns a function that unregisters it. If the
  /// handle is already cancelled the listener runs at once.
  void Function() onCancel(void Function() listener) {
    if (_cancelled) {
      listener();
      return () {};
    }
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  /// Throws [WatchFailure] with code `cancelled` if [cancel] was called.
  void throwIfCancelled() {
    if (_cancelled) {
      throw const WatchFailure(WatchFailure.cancelled, 'The call was cancelled');
    }
  }
}
