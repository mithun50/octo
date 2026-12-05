import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/innertube/failures.dart';
import 'package:octo/music/innertube/innertube.dart';

import 'fixture_transport.dart';

/// What Cronet's `NetworkException` looks like to Dio on Android: an exception that is neither
/// an `IOException` nor a decoding error, thrown by the adapter.
class _NativeNetworkError implements Exception {
  @override
  String toString() => 'NetworkClientException: net::ERR_INTERNET_DISCONNECTED';
}

InnerTube _tube(FixtureTransport t) => InnerTube(dio: t.dio, retryDelay: Duration.zero);

void main() {
  group('InnerTube retries', () {
    test('a server error (5xx) is asked again and the second answer is used', () async {
      final t = FixtureTransport({
        'browse': [503, 'home.json'],
      });
      final json = await _tube(t).browse(browseId: 'FEmusic_home');
      expect(json, isNotEmpty);
      expect(t.count('browse'), 2);
    });

    test('a transport failure is retried up to 3 attempts, then rethrown', () async {
      final t = FixtureTransport({
        'browse': [DioExceptionType.connectionError],
      });
      await expectLater(_tube(t).browse(browseId: 'FEmusic_home'), throwsA(isA<DioException>()));
      expect(t.count('browse'), InnerTube.maxAttempts);
    });

    test("a Cronet network failure (unknown type, not an IOException) is retried", () async {
      final t = FixtureTransport({
        'browse': [_NativeNetworkError(), 'home.json'],
      });
      await _tube(t).browse(browseId: 'FEmusic_home');
      expect(t.count('browse'), 2);
    });

    test('other 4xx answers are not retried', () async {
      for (final status in [400, 403, 404]) {
        final t = FixtureTransport({
          'browse': [status, 'home.json'],
        });
        await expectLater(_tube(t).browse(browseId: 'x'), throwsA(isA<DioException>()));
        expect(t.count('browse'), 1, reason: 'HTTP $status');
      }
    });

    test('429 on a catalogue call is asked again after a pause', () async {
      final t = FixtureTransport({
        'search': [429, 'search_songs.json'],
      });
      await _tube(t).search(query: 'q');
      expect(t.count('search'), 2);
    });

    test('429 on a player call is not retried: the resolver stops at once', () async {
      final t = FixtureTransport({
        'player': [429, <String, dynamic>{}],
      });
      final call = _tube(t).player(YouTubeClient.IPADOS, 'vid');
      await expectLater(
        call,
        throwsA(isA<DioException>().having((e) => e.response?.statusCode, 'status', 429)),
      );
      expect(t.count('player'), 1);
    });

    test('a 200 answer that is not JSON is a format error, not a transport failure', () async {
      final t = FixtureTransport({
        'browse': ['sw_js_data.txt'],
      });
      Object? error;
      try {
        await _tube(t).browse(browseId: 'x');
      } on Object catch (e) {
        error = e;
      }
      expect(error, isNotNull);
      expect(isTransportFailure(error!), isFalse);
      expect(t.count('browse'), 1);
    });
  });

  group('failure classes', () {
    DioException dio(DioExceptionType type, {Object? error, int? status}) => DioException(
          requestOptions: RequestOptions(path: '/'),
          type: type,
          error: error,
          response: status == null ? null : Response(requestOptions: RequestOptions(path: '/'), statusCode: status),
        );

    test('transport failures', () {
      expect(isTransportFailure(dio(DioExceptionType.connectionError)), isTrue);
      expect(isTransportFailure(dio(DioExceptionType.receiveTimeout)), isTrue);
      expect(isTransportFailure(dio(DioExceptionType.unknown, error: _NativeNetworkError())), isTrue);
      expect(isTransportFailure(dio(DioExceptionType.unknown, error: const FormatException('x'))), isFalse);
      expect(isTransportFailure(dio(DioExceptionType.badResponse, status: 503)), isFalse);
      expect(isTransportFailure(dio(DioExceptionType.cancel)), isFalse);
    });

    test('transient statuses', () {
      expect([408, 429, 500, 502, 503, 504].every(isTransientStatus), isTrue);
      expect([400, 401, 403, 404, 410, 501].any(isTransientStatus), isFalse);
    });

    test('timeouts', () {
      expect(isTimeoutFailure(dio(DioExceptionType.connectionTimeout)), isTrue);
      expect(isTimeoutFailure(dio(DioExceptionType.connectionError)), isFalse);
    });
  });
}
