/// The provider sandbox on Windows, where webview_flutter has no implementation: the same
/// sandbox document, run in a WebView2 through webview_windows.
///
/// The document is written to a private folder and served from the sandbox origin through a
/// virtual host mapping, so it has a real https origin (its blob: workers need one) and no
/// network access beyond what its Content-Security-Policy allows, which is none.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewController;
import 'package:webview_windows/webview_windows.dart' as win;

import 'sandbox_host.dart';

class WindowsSandboxPage implements SandboxPage {
  WindowsSandboxPage._(this._webview, this._frames);

  final win.WebviewController _webview;
  final StreamSubscription<dynamic> _frames;

  static bool _environmentReady = false;

  @override
  WebViewController? get controller => null;

  static Future<SandboxPage> create({
    required String html,
    required String baseUrl,
    required void Function(String frame) onFrame,
    required void Function(String line) onConsole,
  }) async {
    final support = await getApplicationSupportDirectory();
    if (!_environmentReady) {
      try {
        // the default profile folder sits next to the exe, which may not be writable
        await win.WebviewController.initializeEnvironment(userDataPath: '${support.path}\\webview');
      } on PlatformException {
        // already initialised (a hot restart)
      }
      _environmentReady = true;
    }
    final folder = Directory('${support.path}\\sandbox');
    await folder.create(recursive: true);
    await File('${folder.path}\\index.html').writeAsString(html, flush: true);

    final webview = win.WebviewController();
    try {
      await webview.initialize();
    } on PlatformException catch (e) {
      throw UnsupportedError('The WebView2 runtime is missing or could not start (${e.code})');
    }
    final frames = webview.webMessage.listen(
      (message) {
        if (message is String) onFrame(message);
      },
      onError: (Object _) {},
    );
    try {
      await webview.setPopupWindowPolicy(win.WebviewPopupWindowPolicy.deny);
      // the document posts to window.octoSandbox, the name of the Android JavaScript channel
      await webview.addScriptToExecuteOnDocumentCreated(
        'window.${SandboxHost.channelName}={postMessage:function(m){window.chrome.webview.postMessage(String(m));}};',
      );
      final host = Uri.parse(baseUrl).host;
      await webview.addVirtualHostNameMapping(host, folder.path, win.WebviewHostResourceAccessKind.deny);
      await webview.loadUrl('https://$host/index.html');
    } catch (_) {
      await frames.cancel();
      unawaited(webview.dispose().catchError((Object _) {}));
      rethrow;
    }
    return WindowsSandboxPage._(webview, frames);
  }

  @override
  Future<void> runJavaScript(String source) async {
    await _webview.executeScript(source);
  }

  @override
  Future<void> dispose() async {
    await _frames.cancel();
    try {
      await _webview.dispose();
    } catch (_) {
      // the native view may already be gone
    }
  }
}
