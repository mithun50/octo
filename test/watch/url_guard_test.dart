import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/host/url_guard.dart';
import 'package:octo/watch/watch_errors.dart';

Matcher _blocked([String? message]) => throwsA(
  isA<WatchFailure>()
      .having((f) => f.code, 'code', WatchFailure.blockedUrl)
      .having((f) => f.message, 'message', message ?? anything),
);

void main() {
  // Cases ported from vega-app@9ccc0c8 __tests__/providerUrlGuard.test.ts.
  group('isPrivateHostname (vega-app cases)', () {
    test('blocks loopback and local aliases', () {
      for (final host in ['localhost', 'app.localhost', '127.0.0.1', '::1', '0.0.0.0', 'nas.local']) {
        expect(isPrivateHostname(host), isTrue, reason: host);
      }
    });

    test('blocks private and link-local IPv4 ranges', () {
      for (final host in ['10.0.0.5', '192.168.1.1', '172.16.0.1', '172.31.255.255', '169.254.1.1']) {
        expect(isPrivateHostname(host), isTrue, reason: host);
      }
    });

    test('allows public hosts and public IPv4', () {
      for (final host in ['example.com', '8.8.8.8', '1.1.1.1', 'cdn.example.co.uk']) {
        expect(isPrivateHostname(host), isFalse, reason: host);
      }
    });

    test('blocks IPv6 unique-local and link-local prefixes', () {
      for (final host in ['fd00::1', 'fc00::1', 'fe80::1']) {
        expect(isPrivateHostname(host), isTrue, reason: host);
      }
    });
  });

  group('isPrivateHostname (Requirement 19.1 ranges and Octo additions)', () {
    test('carrier-grade NAT, multicast, reserved, .internal', () {
      for (final host in ['100.64.0.1', '100.127.255.255', '224.0.0.1', '255.255.255.255', 'db.internal', '0.1.2.3']) {
        expect(isPrivateHostname(host), isTrue, reason: host);
      }
      for (final host in ['100.63.255.255', '100.128.0.1', '172.15.0.1', '172.32.0.1', '223.255.255.255']) {
        expect(isPrivateHostname(host), isFalse, reason: host);
      }
    });

    test('IPv4 shorthand, octal, hex and integer forms are decoded', () {
      for (final host in ['127.1', '0177.0.0.1', '0x7f.0.0.1', '0x7f000001', '2130706433', '10.1', '192.168.257']) {
        expect(isPrivateHostname(host), isTrue, reason: host);
      }
      expect(isPrivateHostname('134744072'), isFalse, reason: '8.8.8.8 as an integer');
    });

    test('invalid IPv4 fails closed', () {
      for (final host in ['256.1.1.1', '1.2.3.4.5', '1.2.3.08', 'example.123']) {
        expect(isPrivateHostname(host), isTrue, reason: host);
      }
    });

    test('trailing dots and brackets', () {
      expect(isPrivateHostname('localhost.'), isTrue);
      expect(isPrivateHostname('[::1]'), isTrue);
      expect(isPrivateHostname('example.com.'), isFalse);
    });

    test('IPv6 forms that carry an IPv4 address, and multicast', () {
      for (final host in ['::ffff:127.0.0.1', '::ffff:7f00:1', '::ffff:192.168.0.1', '::127.0.0.1', '64:ff9b::a00:1', 'ff02::1', '::', '0:0:0:0:0:0:0:1']) {
        expect(isPrivateHostname(host), isTrue, reason: host);
      }
      for (final host in ['::ffff:8.8.8.8', '2606:4700:4700::1111', '64:ff9b::808:808']) {
        expect(isPrivateHostname(host), isFalse, reason: host);
      }
    });

    test('empty host', () => expect(isPrivateHostname(''), isTrue));
  });

  group('validateProviderUrl', () {
    test('accepts plain http and https urls', () {
      expect(validateProviderUrl('https://example.com/a').host, 'example.com');
      expect(validateProviderUrl('http://example.com').scheme, 'http');
      expect(validateProviderUrl('  https://example.com/a?b=1  ').query, 'b=1');
    });

    test('rejects non-http schemes', () {
      for (final url in ['file:///etc/passwd', 'javascript:alert(1)', 'intent://x', 'data:text/html,x']) {
        expect(() => validateProviderUrl(url), _blocked(), reason: url);
      }
    });

    test('rejects embedded credentials', () {
      expect(() => validateProviderUrl('https://user:pass@example.com'), _blocked('Provider URL is not allowed'));
    });

    test('rejects private network targets', () {
      expect(() => validateProviderUrl('http://192.168.0.1/admin'), _blocked('Provider URL is not allowed'));
      expect(() => validateProviderUrl('http://[::1]:8080/'), _blocked('Provider URL is not allowed'));
      expect(() => validateProviderUrl('http://127.1/'), _blocked('Provider URL is not allowed'));
    });

    test('rejects empty and non-string input', () {
      for (final value in [null, '', '   ', 42]) {
        expect(() => validateProviderUrl(value), _blocked('Provider URL is required'), reason: '$value');
      }
    });
  });

  group('isSafeExternalUrl', () {
    test('allows only http and https', () {
      expect(isSafeExternalUrl('https://example.com'), isTrue);
      expect(isSafeExternalUrl('http://example.com'), isTrue);
    });

    test('rejects schemes that would abuse the app authority', () {
      for (final url in [
        'intent://scan/#Intent;scheme=zxing;end',
        'javascript:alert(1)',
        'market://details?id=x',
        'tel:+15551234',
        'file:///sdcard/x',
        'httpx://example.com',
        'not a url',
        '',
        'https://exa\nmple.com',
        null,
      ]) {
        expect(isSafeExternalUrl(url), isFalse, reason: '$url');
      }
    });
  });
}
