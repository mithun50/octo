import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/press.dart';
import '../../../music/innertube/failures.dart';
import '../../../music/music_providers.dart';
import '../reco/reco_sources.dart';
import 'music_style.dart';

Object _cause(Object error) => error is RecoSourcesFailed ? error.error : error;

/// Whether [error] means there is no connection (as opposed to YouTube answering badly):
/// no answer at all, including Cronet's failures on Android and timeouts.
bool isOfflineError(Object error) {
  final e = _cause(error);
  if (e is SocketException || e is HttpException) return true;
  return isTransportFailure(e);
}

/// A plain sentence for a failed load.
String loadErrorMessage(Object error, {String what = 'this'}) =>
    isOfflineError(error) ? "You're offline. Showing what's on this phone." : "Couldn't load $what.";

/// Why a load failed, under the headline, or null when there is nothing useful to add.
String? loadErrorReason(Object error) {
  final e = _cause(error);
  if (isTimeoutFailure(e)) return "YouTube took too long to answer. This reloads when it's back.";
  if (isOfflineError(e)) return "This reloads by itself when you're back online.";
  final status = httpStatusOf(e);
  if (status == 429) return 'YouTube is limiting requests from this network. Try again in a few minutes.';
  if (status != null && status >= 500) return 'YouTube is having trouble right now. Try again in a moment.';
  return null;
}

/// An error in the page's flow with a Retry pill (Requirement 9.6 offline banner).
///
/// When the error is a lost connection it tells the network monitor, and calls [onRetry] by
/// itself once the connection is back (Mochy's NetworkReload.kt reloads a screen the same way).
class InlineError extends ConsumerStatefulWidget {
  const InlineError({super.key, required this.error, required this.onRetry, this.what = 'this', this.inset = 24});

  final Object error;
  final VoidCallback? onRetry;
  final String what;
  final double inset;

  @override
  ConsumerState<InlineError> createState() => _InlineErrorState();
}

class _InlineErrorState extends ConsumerState<InlineError> {
  StreamSubscription<bool>? _reconnect;

  @override
  void initState() {
    super.initState();
    _watchConnection();
  }

  @override
  void didUpdateWidget(InlineError oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.error, widget.error) || oldWidget.onRetry != widget.onRetry) _watchConnection();
  }

  void _watchConnection() {
    unawaited(_reconnect?.cancel());
    _reconnect = null;
    if (widget.onRetry == null || !isOfflineError(widget.error)) return;
    final monitor = ref.read(networkMonitorProvider);
    _reconnect = monitor.changes.listen((online) {
      if (online && mounted) widget.onRetry?.call();
    });
    monitor.reportOffline();
  }

  @override
  void dispose() {
    unawaited(_reconnect?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    final offline = isOfflineError(error) && !isTimeoutFailure(_cause(error));
    final reason = loadErrorReason(error);
    final onRetry = widget.onRetry;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.inset),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        decoration: BoxDecoration(
          color: MusicColors.tile,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0x0DFFFFFF)),
        ),
        child: Row(
          children: [
            Icon(offline ? Icons.wifi_off_rounded : Icons.error_outline_rounded, size: 22, color: const Color(0xB3FFFFFF)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    offline ? "You're offline" : "Couldn't load ${widget.what}",
                    style: mText(15, 20, color: Colors.white),
                  ),
                  if (reason != null) ...[
                    const SizedBox(height: 2),
                    Text(reason, style: mText(13, 18, color: MusicColors.secondary)),
                  ],
                ],
              ),
            ),
            if (onRetry != null)
              Semantics(
                container: true,
                child: PressBounce(
                  pressedScale: 0.92,
                  onTap: onRetry,
                  semanticLabel: 'Retry',
                  child: ExcludeSemantics(
                    child: Container(
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(17)),
                      alignment: Alignment.center,
                      child: Text('Retry', style: mText(14, 18, color: Colors.black)),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
