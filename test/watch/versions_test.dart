import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/sources/versions.dart';

void main() {
  group('parseVersionStamp', () {
    test('reads the two-line header', () {
      expect(
        parseVersionStamp('// @vega-provider internetArchive\n// @vega-version 1.2\n"use strict";'),
        const VersionStamp('internetArchive', '1.2'),
      );
    });

    test('accepts CRLF and a byte order mark', () {
      expect(
        parseVersionStamp('\uFEFF// @vega-provider a\r\n// @vega-version 2.10\r\ncode'),
        const VersionStamp('a', '2.10'),
      );
    });

    test('only looks at the first 512 characters', () {
      final delayed = '${' ' * 600}\n// @vega-provider a\n// @vega-version 1\n';
      expect(parseVersionStamp(delayed), isNull);
    });

    test('unstamped and half-stamped modules', () {
      expect(parseVersionStamp('"use strict";exports.x=1'), isNull);
      expect(parseVersionStamp('// @vega-provider a\nexports.x=1'), isNull);
    });
  });

  group('compareVersions', () {
    test('compares dot-separated parts numerically', () {
      expect(compareVersions('2.10', '2.9'), greaterThan(0));
      expect(compareVersions('2.9', '2.10'), lessThan(0));
      expect(compareVersions('1.0', '1'), 0);
      expect(compareVersions('1.0.1', '1'), greaterThan(0));
      expect(compareVersions('v3.7', '3.7'), 0);
      expect(compareVersions('10', '9'), greaterThan(0));
    });

    test('isNewerVersion', () {
      expect(isNewerVersion('2.53', '2.52'), isTrue);
      expect(isNewerVersion('2.52', '2.52'), isFalse);
      expect(isNewerVersion('1.9', '1.10'), isFalse);
    });
  });

  group('names and paths', () {
    test('provider values and versions', () {
      expect(isValidProviderValue('internetArchive'), isTrue);
      expect(isValidProviderValue('..'), isFalse);
      expect(isValidProviderValue('a/b'), isFalse);
      expect(isValidProviderVersion('2.52'), isTrue);
      expect(isValidProviderVersion('1.0+build'), isTrue);
      expect(isValidProviderVersion('../1'), isFalse);
    });

    test('provider paths (Requirement 16.2)', () {
      for (final ok in ['dist/x', 'builds/x/', 'a/b.c/d']) {
        expect(isValidProviderPath(ok), isTrue, reason: ok);
      }
      for (final bad in [r'a\b', 'a?b', 'a#b', 'a/%2e%2e/b', 'https://x', '/abs', '', 'a/./b', 'a/../b', 'a//b']) {
        expect(isValidProviderPath(bad), isFalse, reason: bad);
      }
    });
  });
}
