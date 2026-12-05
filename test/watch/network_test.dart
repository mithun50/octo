// Talks to raw.githubusercontent.com. Run with:
//   flutter test test/watch --tags network
// and leave it out with --exclude-tags network.
@Tags(['network'])
library;

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/sandbox/provider_runtime.dart';
import 'package:octo/watch/sources/versions.dart';
import 'package:octo/watch/store/watch_store.dart';
import 'package:octo/watch/watch_errors.dart';
import 'package:octo/watch/watch_repository.dart';

class _NoRuntime implements ProviderRuntime {
  @override
  Future<dynamic> invoke({
    required String author,
    required String value,
    required String moduleCode,
    String? exportName,
    Map<String, dynamic> args = const {},
    WatchCancel? cancel,
  }) => throw UnimplementedError('not used by this test');
}

void main() {
  test('Zenda-Cross manifest and internetArchive install', () async {
    final dir = await Directory.systemTemp.createTemp('octo_watch_');
    addTearDown(() => dir.delete(recursive: true));
    final store = JsonFileWatchStore(root: () async => Directory('${dir.path}/watch'));
    final repo = WatchRepository(store: store, runtime: _NoRuntime(), dio: Dio());

    final source = await repo.addSource('Zenda-Cross');
    expect(source.baseUrl.toString(), 'https://raw.githubusercontent.com/Zenda-Cross/vega-providers/main');

    final entries = await repo.manifest('Zenda-Cross');
    // ignore: avoid_print
    print('manifest: ${entries.length} entries');
    expect(entries.length, greaterThanOrEqualTo(50));
    final ia = entries.firstWhere((e) => e.value == 'internetArchive');

    final installed = await repo.install('Zenda-Cross', ia);
    // ignore: avoid_print
    print('installed ${installed.value} ${installed.version}: ${installed.modules.join(', ')}');
    expect(installed.version, ia.version);

    // A fresh store over the same folder reads what was written.
    final reread = JsonFileWatchStore(root: () async => Directory('${dir.path}/watch'));
    final again = WatchRepository(store: reread, runtime: _NoRuntime(), dio: Dio());
    expect((await again.installed()).single.version, ia.version);
    for (final module in WatchRepository.requiredModules) {
      final code = await reread.readModule('Zenda-Cross', 'internetArchive', ia.version, module);
      expect(code, isNotNull, reason: module);
      final stamp = parseVersionStamp(code!);
      expect(stamp, isNotNull, reason: '$module is stamped');
      expect(stamp!.provider, 'internetArchive', reason: module);
      expect(compareVersions(stamp.version, ia.version), 0, reason: module);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
