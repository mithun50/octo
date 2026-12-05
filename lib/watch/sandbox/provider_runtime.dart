/// The seam between `WatchRepository` and the provider sandbox.
library;

import '../watch_errors.dart';

/// Runs one provider module call.
///
/// [moduleCode] is executed as CommonJS. With [exportName] the named export
/// is called with [args] plus `providerContext`; without it every exported
/// function is called and the resolved exports are returned as an object
/// (how vega-app reads the catalog module). The result has been through a
/// JSON round trip. Failures are [WatchFailure]s.
abstract class ProviderRuntime {
  Future<dynamic> invoke({
    required String author,
    required String value,
    required String moduleCode,
    String? exportName,
    Map<String, dynamic> args = const {},
    WatchCancel? cancel,
  });
}

/// A runtime that keeps `providerGlobal` state per (author, value), which
/// uninstalling a provider must clear (Requirement 17.7).
abstract interface class ProviderStateOwner {
  void clearProviderState(String author, String value);
}
