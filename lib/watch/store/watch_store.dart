/// Persistence for the Watch data layer.
///
/// Layout of [JsonFileWatchStore] under `getApplicationSupportDirectory()/watch/`:
///
/// ```
/// state.json    sources, manifest cache, installed providers
/// kv.json       provider key-value data ({author}/{value}:{key} -> JSON text)
/// cookies.json  provider cookie jars, one per author
/// sites.json    site address overrides, one per provider
/// providers/<sha1(author)>/<value>/<version>/<module>.js
/// ```
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../sources/versions.dart';

/// Storage behind `WatchRepository`. Values are plain JSON maps so the
/// repository owns the schema.
abstract class WatchStore {
  Future<Map<String, dynamic>> readState();
  Future<void> writeState(Map<String, dynamic> state);

  Future<Map<String, String>> readKv();
  Future<void> writeKv(Map<String, String> kv);

  Future<Map<String, dynamic>> readCookies();
  Future<void> writeCookies(Map<String, dynamic> cookies);

  /// The site address overrides the user set (see `SiteOverrides`).
  Future<Map<String, dynamic>> readSites();
  Future<void> writeSites(Map<String, dynamic> sites);

  /// Stores one provider version's modules atomically: they are written to a
  /// temporary folder that is then renamed into place.
  Future<void> writeModules(
    String author,
    String value,
    String version,
    Map<String, String> modules,
  );

  /// The module's code, or null when it is not stored.
  Future<String?> readModule(
    String author,
    String value,
    String version,
    String module,
  );

  /// Deletes a provider's module folders, except [keepVersion] when given.
  Future<void> deleteModules(String author, String value, {String? keepVersion});
}

/// Folder name for an author: authors may contain `/`, `@` and `:`.
String authorFolder(String author) =>
    sha1.convert(utf8.encode(author)).toString();

void _checkNames(String value, String version, [String? module]) {
  if (!isValidProviderValue(value) || !isValidProviderVersion(version)) {
    throw ArgumentError('Invalid provider value or version');
  }
  if (module != null && !RegExp(r'^[a-z]+$').hasMatch(module)) {
    throw ArgumentError('Invalid module name');
  }
}

/// In-memory store for tests.
class MemoryWatchStore implements WatchStore {
  Map<String, dynamic> state = {};
  Map<String, String> kv = {};
  Map<String, dynamic> cookies = {};
  Map<String, dynamic> sites = {};

  /// `author|value|version` -> module name -> code.
  final modules = <String, Map<String, String>>{};

  int stateWrites = 0;

  @override
  Future<Map<String, dynamic>> readState() async => _copy(state);

  @override
  Future<void> writeState(Map<String, dynamic> state) async {
    stateWrites++;
    this.state = _copy(state);
  }

  @override
  Future<Map<String, String>> readKv() async => Map.of(kv);

  @override
  Future<void> writeKv(Map<String, String> kv) async => this.kv = Map.of(kv);

  @override
  Future<Map<String, dynamic>> readCookies() async => _copy(cookies);

  @override
  Future<void> writeCookies(Map<String, dynamic> cookies) async =>
      this.cookies = _copy(cookies);

  @override
  Future<Map<String, dynamic>> readSites() async => _copy(sites);

  @override
  Future<void> writeSites(Map<String, dynamic> sites) async =>
      this.sites = _copy(sites);

  @override
  Future<void> writeModules(
    String author,
    String value,
    String version,
    Map<String, String> modules,
  ) async {
    _checkNames(value, version);
    this.modules['$author|$value|$version'] = Map.of(modules);
  }

  @override
  Future<String?> readModule(
    String author,
    String value,
    String version,
    String module,
  ) async => modules['$author|$value|$version']?[module];

  @override
  Future<void> deleteModules(
    String author,
    String value, {
    String? keepVersion,
  }) async {
    modules.removeWhere(
      (key, _) =>
          key.startsWith('$author|$value|') &&
          key != '$author|$value|$keepVersion',
    );
  }

  static Map<String, dynamic> _copy(Map<String, dynamic> map) =>
      jsonDecode(jsonEncode(map)) as Map<String, dynamic>;
}

/// JSON files under `getApplicationSupportDirectory()/watch/`.
class JsonFileWatchStore implements WatchStore {
  /// [root] defaults to `getApplicationSupportDirectory()/watch`.
  JsonFileWatchStore({Future<Directory> Function()? root})
    : _rootFactory = root ?? _defaultRoot;

  static Future<Directory> _defaultRoot() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/watch');

  final Future<Directory> Function() _rootFactory;
  Future<Directory>? _root;
  final _locks = <String, Future<void>>{};

  Future<Directory> get root => _root ??= () async {
    final dir = await _rootFactory();
    await dir.create(recursive: true);
    return dir;
  }();

  Future<File> _file(String name) async => File('${(await root).path}/$name');

  /// Runs [action] after earlier actions for the same [key] finished.
  Future<T> _serial<T>(String key, Future<T> Function() action) {
    final previous = _locks[key] ?? Future<void>.value();
    final result = previous.then((_) => action());
    final done = result.then<void>((_) {}, onError: (_) {});
    _locks[key] = done;
    done.then((_) {
      if (identical(_locks[key], done)) {
        _locks.remove(key);
      }
    });
    return result;
  }

  Future<Map<String, dynamic>> _readJson(String name) =>
      _serial(name, () async {
        final file = await _file(name);
        if (!await file.exists()) {
          return <String, dynamic>{};
        }
        try {
          final decoded = jsonDecode(await file.readAsString());
          return decoded is Map<String, dynamic>
              ? decoded
              : <String, dynamic>{};
        } on FormatException {
          // A torn write cannot happen (writes are renamed into place), but a
          // file damaged some other way must not brick the Watch tab.
          return <String, dynamic>{};
        }
      });

  Future<void> _writeJson(String name, Object json) => _serial(name, () async {
    final file = await _file(name);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(json), flush: true);
    await tmp.rename(file.path);
  });

  @override
  Future<Map<String, dynamic>> readState() => _readJson('state.json');

  @override
  Future<void> writeState(Map<String, dynamic> state) =>
      _writeJson('state.json', state);

  @override
  Future<Map<String, String>> readKv() async {
    final json = await _readJson('kv.json');
    return {
      for (final entry in json.entries)
        if (entry.value is String) entry.key: entry.value as String,
    };
  }

  @override
  Future<void> writeKv(Map<String, String> kv) => _writeJson('kv.json', kv);

  @override
  Future<Map<String, dynamic>> readCookies() => _readJson('cookies.json');

  @override
  Future<void> writeCookies(Map<String, dynamic> cookies) =>
      _writeJson('cookies.json', cookies);

  @override
  Future<Map<String, dynamic>> readSites() => _readJson('sites.json');

  @override
  Future<void> writeSites(Map<String, dynamic> sites) =>
      _writeJson('sites.json', sites);

  Future<Directory> _providerDir(String author, String value) async =>
      Directory('${(await root).path}/providers/${authorFolder(author)}/$value');

  @override
  Future<void> writeModules(
    String author,
    String value,
    String version,
    Map<String, String> modules,
  ) {
    _checkNames(value, version);
    for (final name in modules.keys) {
      _checkNames(value, version, name);
    }
    return _serial('modules|$author|$value', () async {
      final dir = await _providerDir(author, value);
      final target = Directory('${dir.path}/$version');
      final tmp = Directory('${dir.path}/$version.tmp');
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
      await tmp.create(recursive: true);
      for (final entry in modules.entries) {
        await File(
          '${tmp.path}/${entry.key}.js',
        ).writeAsString(entry.value, flush: true);
      }
      if (await target.exists()) {
        await target.delete(recursive: true);
      }
      await tmp.rename(target.path);
    });
  }

  @override
  Future<String?> readModule(
    String author,
    String value,
    String version,
    String module,
  ) async {
    _checkNames(value, version, module);
    final dir = await _providerDir(author, value);
    final file = File('${dir.path}/$version/$module.js');
    if (!await file.exists()) {
      return null;
    }
    return file.readAsString();
  }

  @override
  Future<void> deleteModules(
    String author,
    String value, {
    String? keepVersion,
  }) {
    if (!isValidProviderValue(value)) {
      throw ArgumentError('Invalid provider value');
    }
    return _serial('modules|$author|$value', () async {
      final dir = await _providerDir(author, value);
      if (!await dir.exists()) {
        return;
      }
      if (keepVersion == null) {
        await dir.delete(recursive: true);
        return;
      }
      await for (final entity in dir.list()) {
        final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (name != keepVersion) {
          await entity.delete(recursive: true);
        }
      }
    });
  }
}
