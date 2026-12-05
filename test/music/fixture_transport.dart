import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'fixture_loader.dart';

/// A [Dio] whose answers are scripted per endpoint, for InnerTube tests without a network.
///
/// [answers] maps the end of a request path ('browse', 'player', 'sw.js_data'...) to what the
/// next calls get, in order:
/// - a `String`: that fixture from test/music/fixtures, with HTTP 200;
/// - an `int`: that HTTP status with an empty JSON object;
/// - a `Map`: that JSON body with HTTP 200;
/// - a [DioExceptionType]: that transport failure (no HTTP answer);
/// - an [Exception]: thrown by the adapter, which Dio wraps as an unknown failure (what Cronet's
///   `NetworkException` looks like on Android);
/// - a [FixtureStatus]: that HTTP status with headers;
/// - a `Function()`: called, and its result used as above.
///
/// The last answer of a list repeats once the others are used up. A path without answers fails
/// with a [StateError] wrapped by Dio.
class FixtureTransport {
  FixtureTransport(Map<String, List<Object>> answers)
    : _answers = {for (final e in answers.entries) e.key: List.of(e.value)};

  final Map<String, List<Object>> _answers;

  /// Every request path, in order.
  final List<String> paths = [];

  /// Every request, in order (headers, body, query).
  final List<RequestOptions> requests = [];

  /// How many requests went to a path ending with [key].
  int count(String key) => paths.where((p) => p.endsWith(key)).length;

  late final Dio dio = Dio()..httpClientAdapter = _Adapter(this);

  Object _next(String path) {
    for (final e in _answers.entries) {
      if (!path.endsWith(e.key)) continue;
      final list = e.value;
      if (list.isEmpty) break;
      return list.length > 1 ? list.removeAt(0) : list.first;
    }
    throw StateError('no scripted answer for $path');
  }
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this._t);

  final FixtureTransport _t;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    _t.paths.add(path);
    _t.requests.add(options);
    var answer = _t._next(path);
    if (answer is Function) answer = (answer as Object Function())();
    if (answer is DioExceptionType) {
      throw DioException(requestOptions: options, type: answer, message: 'scripted $answer');
    }
    if (answer is Exception) throw answer;
    final extra = answer is FixtureStatus ? answer.headers : const <String, List<String>>{};
    final (int status, String body) = switch (answer) {
      final String name when name.endsWith('.txt') => (200, loadFixtureText(name)),
      final String name => (200, jsonEncode(loadFixture(name))),
      final int code => (code, '{}'),
      final FixtureStatus s => (s.status, '{}'),
      final Map<String, dynamic> json => (200, jsonEncode(json)),
      _ => throw StateError('bad scripted answer $answer'),
    };
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [path.endsWith('sw.js_data') ? 'text/plain' : 'application/json'],
        ...extra,
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// A scripted HTTP status with response headers (for example `retry-after`).
class FixtureStatus {
  const FixtureStatus(this.status, {this.headers = const {}});

  final int status;
  final Map<String, List<String>> headers;
}
