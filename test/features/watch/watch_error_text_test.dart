import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/features/watch/watch_common.dart';
import 'package:octo/watch/watch_errors.dart';

void main() {
  group('httpStatusIn', () {
    test('reads axios and Octo status texts', () {
      expect(httpStatusIn('Request failed with status code 404'), 404);
      expect(httpStatusIn('The manifest could not be loaded (HTTP 503)'), 503);
      expect(httpStatusIn('status: 429'), 429);
    });

    test('ignores other numbers', () {
      expect(httpStatusIn('Episode 404 of the show'), isNull);
      expect(httpStatusIn('Cannot read properties of undefined'), isNull);
    });
  });

  group('describeWatchError', () {
    WatchErrorText of(String code, [String message = 'detail']) => describeWatchError(WatchFailure(code, message));

    test('names the kind of failure and keeps the message', () {
      expect(of(WatchFailure.network).title, "Couldn't reach the site");
      expect(of(WatchFailure.timeout).title, 'The provider took too long');
      expect(of(WatchFailure.rateLimited).title, 'The site is limiting requests');
      expect(of(WatchFailure.wafNotSupported).title, 'The site wants a browser check');
      expect(of(WatchFailure.invalidResult).title, "The provider sent data Octo can't read");
      expect(of(WatchFailure.noStreams).title, 'No streams available');
      expect(of(WatchFailure.sandboxUnavailable).title, "The provider engine couldn't start");
      expect(of(WatchFailure.network).message, 'detail');
    });

    test('provider errors are sorted by the HTTP status they name', () {
      expect(of(WatchFailure.providerError, 'Request failed with status code 403').title, 'The site refused the request');
      expect(of(WatchFailure.providerError, 'Request failed with status code 404').title, 'The site no longer has this');
      expect(of(WatchFailure.providerError, 'Request failed with status code 429').title, 'The site is limiting requests');
      expect(of(WatchFailure.providerError, 'Request failed with status code 502').title, 'The site is having trouble');
      final plain = of(WatchFailure.providerError, "Cannot read properties of undefined (reading 'map')");
      expect(plain.title, 'The provider failed');
      expect(plain.message, "Cannot read properties of undefined (reading 'map')");
    });

    test('errors that are not WatchFailures', () {
      expect(describeWatchError(TimeoutException('x')).title, 'The provider took too long');
      expect(describeWatchError(StateError('x')).message, 'Something went wrong (StateError)');
      expect(watchErrorMessage(const WatchFailure(WatchFailure.network, 'down')), 'down');
      expect(const Failed<int>(WatchFailure(WatchFailure.noStreams, 'none')).title, 'No streams available');
    });
  });
}
