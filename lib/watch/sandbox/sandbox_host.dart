/// The Dart side of the provider sandbox (design.md 15.2 and 15.3,
/// Requirement 18).
///
/// One WebView holds the sandbox document (`assets/sandbox/runtime.js`,
/// built from vega-app@9ccc0c8 by `tool/sandbox`). The document starts one
/// Web Worker per call and relays RPC frames; this class correlates calls by
/// token, runs the RPCs through [HostRpc], keeps `providerGlobal` state per
/// (author, value) in memory, and enforces the limits of [SandboxLimits].
///
/// Transport (webview_flutter 4.14):
/// - sandbox to host: the document calls `window.octoSandbox.postMessage(json)`,
///   the JavaScript channel registered with `addJavaScriptChannel` before the
///   HTML is loaded
/// - host to sandbox: `runJavaScript('window.__sandboxReceive("<base64>")')`,
///   where the frame is JSON, UTF-8, base64 (what the vega-app document
///   expects), written as a JSON string literal with U+2028 and U+2029
///   escaped (Requirement 27.6)
///
/// Visibility: webview_flutter has no headless WebView. On Android the
/// native WebView exists, loads and runs JavaScript as soon as the
/// controller is created, without being attached to a window, so the host
/// works even if [SandboxHostView] is never mounted. Mounting it is still
/// recommended: Chromium treats a detached WebView as hidden and may throttle
/// the document's timers (the native backstop covers a late timeout), and a
/// visible renderer is less likely to be killed under memory pressure.
/// Whether the detached case works on a given device is checked on device.
///
/// Isolation: webview_flutter cannot intercept subresource requests, so the
/// document carries a Content-Security-Policy ([contentSecurityPolicy]) that
/// blocks every network load from the document and, by inheritance, from
/// its blob: workers, on top of the worker's removed `fetch`/XHR/WebSocket.
/// Navigations other than the sandbox origin, `about:` and `data:` are
/// refused by the navigation delegate.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
// webview_flutter_android is a dependency of webview_flutter; only its
// settings API is used here.
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../host/host_rpc.dart';
import '../json_util.dart';
import '../watch_errors.dart';
import 'provider_runtime.dart';
import 'windows_sandbox_page.dart';

export 'provider_runtime.dart';

/// Limits of design.md 15.3. Tests shorten the durations.
class SandboxLimits {
  const SandboxLimits({
    this.maxConcurrent = 2,
    this.maxQueued = 64,
    this.queueWait = const Duration(seconds: 60),
    this.readyTimeout = const Duration(seconds: 15),
    this.invokeTimeout = const Duration(seconds: 120),
    this.backstop = const Duration(seconds: 125),
    this.maxModuleBytes = 2000000,
    this.maxStateBytes = 256000,
    this.idleRelease = const Duration(minutes: 5),
    this.consoleLines = 200,
    this.consoleLineLength = 2000,
  });

  final int maxConcurrent;
  final int maxQueued;
  final Duration queueWait;
  final Duration readyTimeout;

  /// Sent to the document, which terminates the worker when it passes.
  final Duration invokeTimeout;

  /// Native deadline; when it passes the call fails and the WebView is
  /// reloaded.
  final Duration backstop;
  final int maxModuleBytes;
  final int maxStateBytes;
  final Duration idleRelease;
  final int consoleLines;
  final int consoleLineLength;
}

/// The page that runs the sandbox document.
abstract class SandboxPage {
  /// The WebView controller, when there is one (null in tests).
  WebViewController? get controller;

  Future<void> runJavaScript(String source);

  /// Unloads the document (which terminates its workers) and releases the
  /// page.
  Future<void> dispose();
}

/// Creates a [SandboxPage] that loads [html] at [baseUrl]. [onFrame]
/// receives every string the document posts; [onConsole] receives console
/// output of the document.
typedef SandboxPageFactory =
    Future<SandboxPage> Function({
      required String html,
      required String baseUrl,
      required void Function(String frame) onFrame,
      required void Function(String line) onConsole,
    });

/// [SandboxPage] backed by a webview_flutter [WebViewController].
class WebViewSandboxPage implements SandboxPage {
  WebViewSandboxPage._(this.controller);

  @override
  final WebViewController controller;

  static bool _allowNavigation(String url) =>
      url.startsWith(SandboxHost.origin) ||
      url.startsWith('about:') ||
      url.startsWith('data:');

  static Future<SandboxPage> create({
    required String html,
    required String baseUrl,
    required void Function(String frame) onFrame,
    required void Function(String line) onConsole,
  }) async {
    if (WebViewPlatform.instance == null) {
      // webview_flutter has no Windows or Linux implementation; Windows has WebView2
      if (defaultTargetPlatform == TargetPlatform.windows) {
        return WindowsSandboxPage.create(html: html, baseUrl: baseUrl, onFrame: onFrame, onConsole: onConsole);
      }
      throw UnsupportedError('Movies and shows need a web view, which this platform does not have yet');
    }
    final controller = WebViewController(
      onPermissionRequest: (request) => request.deny(),
    );
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) => _allowNavigation(request.url)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
      ),
    );
    // Registered before the HTML loads, so window.octoSandbox exists when
    // the document's script runs (Android injects JavaScript interfaces at
    // the next page load).
    await controller.addJavaScriptChannel(
      SandboxHost.channelName,
      onMessageReceived: (message) => onFrame(message.message),
    );
    await controller.setOnConsoleMessage(
      (message) => onConsole('${message.level.name}: ${message.message}'),
    );
    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      await platform.setAllowFileAccess(false);
      await platform.setAllowContentAccess(false);
      await platform.setGeolocationEnabled(false);
      await platform.setMediaPlaybackRequiresUserGesture(true);
    }
    await controller.loadHtmlString(html, baseUrl: baseUrl);
    return WebViewSandboxPage._(controller);
  }

  @override
  Future<void> runJavaScript(String source) =>
      controller.runJavaScript(source);

  @override
  Future<void> dispose() async {
    try {
      await controller.loadRequest(Uri.parse('about:blank'));
      await controller.removeJavaScriptChannel(SandboxHost.channelName);
    } catch (_) {
      // The native view may already be gone.
    }
  }
}

class _Session {
  _Session(this.generation);

  final int generation;
  final ready = Completer<_Session>();
  SandboxPage? page;
  bool gotReady = false;
  bool closed = false;
  Timer? readyTimer;
}

class _Job {
  _Job({
    required this.author,
    required this.value,
    required this.moduleCode,
    required this.exportName,
    required this.args,
  });

  final String author;
  final String value;
  final String moduleCode;
  final String? exportName;
  final Map<String, dynamic> args;
  final completer = Completer<dynamic>();

  /// Cancelled when the call ends, so its in-flight RPCs (fetches) stop.
  final rpcCancel = WatchCancel();
  String? token;
  _Session? session;
  Timer? queueTimer;
  Timer? backstop;
  void Function()? removeCancel;

  /// A host failure that explains a later provider error (the browser
  /// check), reported instead of the provider's message.
  WatchFailure? hostFailure;

  bool get done => completer.isCompleted;
  String get stateKey => '$author\u0000$value';
}

/// Runs provider modules in the sandbox WebView. Created lazily: no WebView
/// exists until the first [invoke], and it is released after
/// [SandboxLimits.idleRelease] without calls.
class SandboxHost implements ProviderRuntime, ProviderStateOwner {
  SandboxHost({
    required this._rpc,
    SandboxPageFactory? pageFactory,
    Future<String> Function()? loadRuntime,
    this.limits = const SandboxLimits(),
  }) : _pageFactory = pageFactory ?? WebViewSandboxPage.create,
       _loadRuntime =
           loadRuntime ?? (() => rootBundle.loadString(runtimeAsset));

  static const origin = 'https://provider-sandbox.invalid';
  static const channelName = 'octoSandbox';
  static const runtimeAsset = 'assets/sandbox/runtime.js';

  /// Applied to the document and inherited by its blob: workers. Inline
  /// script runs the runtime, `blob:` starts the workers, `unsafe-eval` lets
  /// a worker compile provider modules with `new Function`. Everything else,
  /// including every network load, is refused.
  static const contentSecurityPolicy =
      "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' blob:; "
      "worker-src blob:; base-uri 'none'; form-action 'none'";

  /// The document SandboxHost loads.
  static String buildHtml(String runtimeJs) =>
      '<!doctype html><html><head><meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy" content="$contentSecurityPolicy">'
      '</head><body><script>$runtimeJs</script></body></html>';

  /// A JavaScript string literal for [text]: JSON-encoded, with U+2028 and
  /// U+2029 escaped (they end a line in older JavaScript engines).
  static String jsStringLiteral(String text) => jsonEncode(
    text,
  ).replaceAll('\u2028', r'\u2028').replaceAll('\u2029', r'\u2029');

  /// The script that delivers [frame] to the document.
  static String encodeHostFrame(Map<String, dynamic> frame) {
    final encoded = base64Encode(utf8.encode(jsonEncode(frame)));
    return 'window.__sandboxReceive(${jsStringLiteral(encoded)})';
  }

  final HostRpc _rpc;
  final SandboxPageFactory _pageFactory;
  final Future<String> Function() _loadRuntime;
  final SandboxLimits limits;

  final _controller = ValueNotifier<WebViewController?>(null);
  final _state = <String, Map<String, dynamic>>{};
  final _queue = Queue<_Job>();
  final _running = <_Job>{};
  final _byToken = <String, _Job>{};
  final _console = Queue<String>();
  final _random = Random();
  Future<String>? _html;
  _Session? _session;
  Timer? _idleTimer;
  int _generation = 0;
  int _tokens = 0;
  bool _disposed = false;

  /// The current WebView controller, or null while no WebView exists.
  WebViewController? get controller => _controller.value;

  /// Notifies when the WebView is created, reloaded or released, so
  /// [SandboxHostView] can follow it.
  ValueListenable<WebViewController?> get controllerListenable => _controller;

  /// The last [SandboxLimits.consoleLines] lines of sandbox console output
  /// and `log` frames, oldest first.
  List<String> get consoleLines => List.unmodifiable(_console);

  /// Calls running or waiting for the document.
  int get runningCount => _running.length;
  int get queuedCount => _queue.length;

  /// Whether a WebView (or test page) currently exists.
  bool get hasPage => _session != null;

  @override
  void clearProviderState(String author, String value) =>
      _state.remove('$author\u0000$value');

  /// The in-memory `providerGlobal` state of a provider (a copy).
  Map<String, dynamic>? providerState(String author, String value) {
    final state = _state['$author\u0000$value'];
    return state == null ? null : jsonMap(jsonDecode(jsonEncode(state)));
  }

  @override
  Future<dynamic> invoke({
    required String author,
    required String value,
    required String moduleCode,
    String? exportName,
    Map<String, dynamic> args = const {},
    WatchCancel? cancel,
  }) {
    if (_disposed) {
      return Future.error(
        const WatchFailure(
          WatchFailure.sandboxUnavailable,
          'The provider sandbox was shut down',
        ),
      );
    }
    if (cancel?.isCancelled ?? false) {
      return Future.error(
        const WatchFailure(WatchFailure.cancelled, 'The call was cancelled'),
      );
    }
    if (_utf8Length(moduleCode, limits.maxModuleBytes) > limits.maxModuleBytes) {
      return Future.error(
        const WatchFailure(
          WatchFailure.invalidResult,
          'Provider module is too large',
        ),
      );
    }
    final job = _Job(
      author: author,
      value: value,
      moduleCode: moduleCode,
      exportName: exportName,
      args: args,
    );
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_running.length < limits.maxConcurrent && _queue.isEmpty) {
      _start(job);
    } else {
      if (_queue.length >= limits.maxQueued) {
        return Future.error(
          const WatchFailure(
            WatchFailure.sandboxBusy,
            'Too many provider calls are waiting',
          ),
        );
      }
      _queue.add(job);
      job.queueTimer = Timer(limits.queueWait, () {
        if (_queue.remove(job)) {
          _finish(
            job,
            error: const WatchFailure(
              WatchFailure.timeout,
              'The provider call waited too long to start',
            ),
          );
        }
      });
    }
    job.removeCancel = cancel?.onCancel(() => _cancel(job));
    return job.completer.future;
  }

  /// Fails every call and releases the WebView. The host cannot be used
  /// afterwards.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _idleTimer?.cancel();
    const failure = WatchFailure(
      WatchFailure.sandboxUnavailable,
      'The provider sandbox was shut down',
    );
    for (final job in [..._queue, ..._running]) {
      _finish(job, error: failure);
    }
    final session = _session;
    if (session != null) {
      _closeSession(session, failure);
    }
    // The notifier is not disposed: a mounted SandboxHostView may still be
    // listening. It now holds null for good.
    _controller.value = null;
  }

  /// UTF-8 length of [s], or a number over [limit] without encoding when
  /// [s] is obviously too long (every UTF-16 unit is at least one byte).
  static int _utf8Length(String s, int limit) =>
      s.length > limit ? s.length : utf8.encode(s).length;

  void _addConsole(String line) {
    final text = line.length > limits.consoleLineLength
        ? line.substring(0, limits.consoleLineLength)
        : line;
    _console.add(text);
    while (_console.length > limits.consoleLines) {
      _console.removeFirst();
    }
  }

  Future<_Session> _ensureSession() {
    final existing = _session;
    if (existing != null && !existing.closed) {
      return existing.ready.future;
    }
    final session = _Session(++_generation);
    _session = session;
    session.readyTimer = Timer(limits.readyTimeout, () {
      _closeSession(
        session,
        const WatchFailure(
          WatchFailure.sandboxUnavailable,
          'The provider sandbox did not start',
        ),
      );
    });
    () async {
      try {
        final html = await (_html ??= _loadRuntime().then(buildHtml));
        if (session.closed) return;
        final page = await _pageFactory(
          html: html,
          baseUrl: origin,
          onFrame: (frame) => _onFrame(session, frame),
          onConsole: _addConsole,
        );
        if (session.closed) {
          unawaited(page.dispose());
          return;
        }
        session.page = page;
        if (identical(_session, session) && !_disposed) {
          _controller.value = page.controller;
        }
        _maybeReady(session);
      } catch (error) {
        _html = null;
        _addConsole('error: sandbox start failed (${error.runtimeType})');
        _closeSession(
          session,
          const WatchFailure(
            WatchFailure.sandboxUnavailable,
            'The provider sandbox could not start',
          ),
        );
      }
    }();
    return session.ready.future;
  }

  void _maybeReady(_Session session) {
    if (session.closed ||
        !session.gotReady ||
        session.page == null ||
        session.ready.isCompleted) {
      return;
    }
    session.readyTimer?.cancel();
    session.ready.complete(session);
  }

  /// Closes [session]: fails its calls with [failure] and releases the
  /// page. The next call creates a new WebView.
  void _closeSession(_Session session, WatchFailure failure) {
    if (session.closed) return;
    session.closed = true;
    session.readyTimer?.cancel();
    if (!session.ready.isCompleted) {
      session.ready.completeError(failure);
      // Callers awaiting it handle the error; keep it from being unhandled.
      session.ready.future.ignore();
    }
    for (final job in [..._running]) {
      if (identical(job.session, session)) {
        _finish(job, error: failure);
      }
    }
    final page = session.page;
    session.page = null;
    if (identical(_session, session)) {
      _session = null;
      if (!_disposed) {
        _controller.value = null;
      }
    }
    if (page != null) {
      unawaited(page.dispose().catchError((Object _) {}));
    }
  }

  void _start(_Job job) {
    _running.add(job);
    job.queueTimer?.cancel();
    () async {
      final _Session session;
      try {
        session = await _ensureSession();
      } on WatchFailure catch (failure) {
        _finish(job, error: failure);
        return;
      }
      if (job.done) return;
      if (session.closed) {
        _finish(
          job,
          error: const WatchFailure(
            WatchFailure.sandboxUnavailable,
            'The provider sandbox was restarted',
          ),
        );
        return;
      }
      final token =
          '${++_tokens}-${_random.nextInt(1 << 32).toRadixString(36)}';
      job.token = token;
      job.session = session;
      _byToken[token] = job;
      job.backstop = Timer(limits.backstop, () {
        _finish(
          job,
          error: WatchFailure(
            WatchFailure.timeout,
            'Provider ${job.value} timed out',
          ),
        );
        _addConsole('warn: sandbox reloaded after a call passed the backstop');
        _closeSession(
          session,
          const WatchFailure(
            WatchFailure.sandboxUnavailable,
            'The provider sandbox was restarted',
          ),
        );
      });
      final String script;
      try {
        script = encodeHostFrame({
          'type': 'invoke',
          'token': token,
          'moduleCode': job.moduleCode,
          'exportName': ?job.exportName,
          'args': job.args,
          'state': _state[job.stateKey] ?? const <String, dynamic>{},
          'timeoutMs': limits.invokeTimeout.inMilliseconds,
        });
      } on JsonUnsupportedObjectError {
        _finish(
          job,
          error: const WatchFailure(
            WatchFailure.invalidResult,
            'Provider arguments are not JSON',
          ),
        );
        return;
      }
      _send(session, script);
    }();
  }

  void _send(_Session session, String script) {
    final page = session.page;
    if (page == null || session.closed) return;
    page.runJavaScript(script).catchError((Object error) {
      _addConsole('error: could not reach the sandbox (${error.runtimeType})');
      _closeSession(
        session,
        const WatchFailure(
          WatchFailure.sandboxUnavailable,
          'The provider sandbox stopped responding',
        ),
      );
    });
  }

  void _cancel(_Job job) {
    if (job.done) return;
    final session = job.session;
    final token = job.token;
    if (session != null && token != null && !session.closed) {
      _send(session, encodeHostFrame({'type': 'cancel', 'token': token}));
    }
    _finish(
      job,
      error: const WatchFailure(WatchFailure.cancelled, 'The call was cancelled'),
    );
  }

  void _finish(_Job job, {Object? result, WatchFailure? error}) {
    if (job.done) return;
    job.queueTimer?.cancel();
    job.backstop?.cancel();
    job.removeCancel?.call();
    job.rpcCancel.cancel();
    if (job.token != null) {
      _byToken.remove(job.token);
    }
    _queue.remove(job);
    final wasRunning = _running.remove(job);
    if (error != null) {
      job.completer.completeError(error);
    } else {
      job.completer.complete(result);
    }
    if (wasRunning) {
      _pump();
    }
    _scheduleIdle();
  }

  void _pump() {
    while (!_disposed &&
        _running.length < limits.maxConcurrent &&
        _queue.isNotEmpty) {
      _start(_queue.removeFirst());
    }
  }

  void _scheduleIdle() {
    if (_disposed || _running.isNotEmpty || _queue.isNotEmpty) return;
    final session = _session;
    if (session == null) return;
    _idleTimer?.cancel();
    _idleTimer = Timer(limits.idleRelease, () {
      _idleTimer = null;
      if (_running.isEmpty && _queue.isEmpty && identical(_session, session)) {
        _closeSession(
          session,
          const WatchFailure(
            WatchFailure.sandboxUnavailable,
            'The provider sandbox was released',
          ),
        );
      }
    });
  }

  void _onFrame(_Session session, String raw) {
    if (session.closed) return;
    Map<String, dynamic>? frame;
    try {
      frame = jsonMap(jsonDecode(raw));
    } on FormatException {
      return;
    }
    if (frame == null) return;
    switch (frame['type']) {
      case 'ready':
        session.gotReady = true;
        _maybeReady(session);
      case 'log':
        final level = jsonString(frame['level']) ?? 'log';
        _addConsole('$level: ${jsonString(frame['message']) ?? ''}');
      case 'rpc':
        _onRpc(session, frame);
      case 'result':
        final job = _byToken[jsonString(frame['token']) ?? ''];
        if (job == null || !identical(job.session, session)) return;
        final error = frame['error'];
        if (error != null) {
          _finish(job, error: _providerFailure(job, '$error'));
          return;
        }
        _saveState(job, frame['state']);
        _finish(job, result: frame['result']);
    }
  }

  WatchFailure _providerFailure(_Job job, String error) {
    if (job.hostFailure case final failure?) {
      return failure;
    }
    if (error == 'Provider execution timed out') {
      return WatchFailure(WatchFailure.timeout, 'Provider ${job.value} timed out');
    }
    if (error.startsWith('Sandbox worker unavailable')) {
      return const WatchFailure(
        WatchFailure.sandboxUnavailable,
        'The provider sandbox could not start a worker',
      );
    }
    final message = error.length > 500 ? '${error.substring(0, 500)}...' : error;
    return WatchFailure(WatchFailure.providerError, message);
  }

  void _saveState(_Job job, Object? raw) {
    final state = jsonMap(raw);
    if (state == null) return;
    final encoded = jsonEncode(state);
    if (utf8.encode(encoded).length > limits.maxStateBytes) {
      _addConsole(
        'warn: discarded state of ${job.value} over ${limits.maxStateBytes} bytes',
      );
      return;
    }
    _state[job.stateKey] = jsonMap(jsonDecode(encoded))!;
  }

  void _onRpc(_Session session, Map<String, dynamic> frame) {
    final token = jsonString(frame['token']) ?? '';
    final id = frame['id'];
    final job = _byToken[token];
    if (job == null || !identical(job.session, session) || id is! num) return;
    final operation = jsonString(frame['operation']) ?? '';
    () async {
      Map<String, dynamic> reply;
      try {
        final result = await _rpc.handle(
          author: job.author,
          value: job.value,
          operation: operation,
          args: frame['args'],
          cancel: job.rpcCancel,
        );
        reply = {
          'type': 'rpc-result',
          'token': token,
          'id': id,
          if (result != JsUndefined.value) 'result': result,
        };
      } on WatchFailure catch (failure) {
        if (failure.code == WatchFailure.wafNotSupported) {
          job.hostFailure = failure;
        }
        reply = {
          'type': 'rpc-result',
          'token': token,
          'id': id,
          'error': failure.message,
        };
      } catch (error) {
        reply = {
          'type': 'rpc-result',
          'token': token,
          'id': id,
          'error': 'Host operation $operation failed',
        };
      }
      if (job.done || session.closed) return;
      _send(session, encodeHostFrame(reply));
    }();
  }
}

/// Puts the sandbox WebView in the widget tree: a 1x1, nearly transparent,
/// non-interactive [WebViewWidget]. Place it once, for example in a [Stack]
/// of the app shell. It follows [SandboxHost.controllerListenable], so it is
/// empty while no WebView exists. The opacity is 0.01 rather than 0 because a
/// fully transparent subtree may skip painting the platform view.
class SandboxHostView extends StatelessWidget {
  const SandboxHostView({super.key, required this.host});

  final SandboxHost host;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<WebViewController?>(
      valueListenable: host.controllerListenable,
      builder: (context, controller, _) {
        if (controller == null) {
          return const SizedBox.shrink();
        }
        return ExcludeSemantics(
          child: IgnorePointer(
            child: SizedBox(
              width: 1,
              height: 1,
              child: Opacity(
                opacity: 0.01,
                child: WebViewWidget(controller: controller),
              ),
            ),
          ),
        );
      },
    );
  }
}
