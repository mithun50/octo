/// Riverpod wiring for the Watch data layer (plain providers, no codegen).
///
/// The app shell should place `SandboxHostView(host: ref.watch(sandboxHostProvider))`
/// once in its widget tree (see `sandbox/sandbox_host.dart` for why), and
/// screens call `ref.invalidate(installedProvidersProvider)` after install or
/// uninstall.
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'host/host_rpc.dart';
import 'host/provider_fetch.dart';
import 'models.dart';
import 'sandbox/sandbox_host.dart';
import 'store/watch_store.dart';
import 'watch_repository.dart';

/// JSON files under `getApplicationSupportDirectory()/watch/`.
final watchStoreProvider = Provider<WatchStore>((ref) => JsonFileWatchStore());

/// One Dio for manifests, modules and provider requests (Cronet on Android).
final watchDioProvider = Provider<Dio>((ref) {
  final dio = createWatchDio();
  ref.onDispose(dio.close);
  return dio;
});

/// fetch, cookies, kv and crypto for provider code.
final hostRpcProvider = Provider<HostRpc>(
  (ref) => HostRpc.forStore(
    ref.watch(watchStoreProvider),
    dio: ref.watch(watchDioProvider),
    resolveHost: systemResolveHost,
  ),
);

/// The provider sandbox. Its WebView is created on the first call and
/// released after 5 idle minutes.
final sandboxHostProvider = Provider<SandboxHost>((ref) {
  final host = SandboxHost(rpc: ref.watch(hostRpcProvider));
  ref.onDispose(host.dispose);
  return host;
});

final watchRepositoryProvider = Provider<WatchRepository>(
  (ref) => WatchRepository(
    store: ref.watch(watchStoreProvider),
    runtime: ref.watch(sandboxHostProvider),
    dio: ref.watch(watchDioProvider),
  ),
);

/// Installed providers. Invalidate after install or uninstall. A failed read is shown as it is
/// rather than retried by Riverpod: the list is read from local storage, and a retry timer would
/// outlive pages (the music home in Everything mode reads it too).
final installedProvidersProvider = FutureProvider<List<InstalledProvider>>(
  (ref) => ref.watch(watchRepositoryProvider).installed(),
  retry: noWatchRetry,
);

/// A Riverpod retry rule that never retries.
Duration? noWatchRetry(int retryCount, Object error) => null;
