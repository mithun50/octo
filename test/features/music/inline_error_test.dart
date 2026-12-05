import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/music/collection_page.dart';
import 'package:octo/features/music/widgets/inline_error.dart';
import 'package:octo/music/music_providers.dart';

import 'music_test_support.dart';

/// What Cronet's NetworkException looks like to Dio on Android.
class _NativeNetworkError implements Exception {}

DioException _dio({DioExceptionType type = DioExceptionType.unknown, Object? error, int? status}) {
  final options = RequestOptions(path: '/');
  return DioException(
    requestOptions: options,
    type: status == null ? type : DioExceptionType.badResponse,
    error: error,
    response: status == null ? null : Response(requestOptions: options, statusCode: status),
  );
}

Future<void> _pumpError(WidgetTester tester, Object error) async {
  await pumpMusicPage(tester, InlineError(error: error, what: 'this album', onRetry: () {}));
  await tester.pump();
}

void main() {
  testWidgets('a Cronet network failure counts as offline', (tester) async {
    await _pumpError(tester, _dio(error: _NativeNetworkError()));
    expect(find.text("You're offline"), findsOneWidget);
    expect(isOfflineError(_dio(error: _NativeNetworkError())), isTrue);
  });

  testWidgets('a broken answer is not offline', (tester) async {
    await _pumpError(tester, _dio(error: const FormatException('x')));
    expect(find.text("Couldn't load this album"), findsOneWidget);
  });

  testWidgets('a rate limit says why and when to try again', (tester) async {
    await _pumpError(tester, _dio(status: 429));
    expect(find.text("Couldn't load this album"), findsOneWidget);
    expect(find.textContaining('limiting requests'), findsOneWidget);
  });

  testWidgets('a server error says it is on YouTube\'s side', (tester) async {
    await _pumpError(tester, _dio(status: 503));
    expect(find.textContaining('YouTube is having trouble'), findsOneWidget);
  });

  testWidgets('an offline page reloads by itself when the connection is back', (tester) async {
    var online = false;
    final monitor = NetworkMonitor(probe: () async => online, probeDelays: const [Duration(seconds: 1)]);
    final repo = FakeMusicRepository()..offline = true;
    await pumpMusicPage(
      tester,
      const CollectionPage.album(browseId: 'MPREb_x'),
      repo: repo,
      overrides: [networkMonitorProvider.overrideWithValue(monitor)],
    );
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(find.text("You're offline"), findsOneWidget);
    expect(find.textContaining('back online'), findsOneWidget);
    expect(monitor.offline, isTrue);

    // still offline: the probe fails and nothing reloads
    await pumpFor(tester, const Duration(seconds: 3));
    expect(repo.calls, ['album:MPREb_x']);

    online = true;
    repo.offline = false;
    await pumpFor(tester, const Duration(milliseconds: 1500));
    expect(repo.calls, ['album:MPREb_x', 'album:MPREb_x']);
    expect(find.text("You're offline"), findsNothing);
    expect(find.text('1'), findsOneWidget);
  });
}
