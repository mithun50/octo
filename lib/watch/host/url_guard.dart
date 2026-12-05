/// URL checks for everything a provider asks the host to fetch or open.
///
/// Ports `isPrivateHostname`, `validateProviderUrl` and `isSafeExternalUrl`
/// from vega-app@9ccc0c8 `src/lib/sandbox/urlGuard.ts` (hostname checks only,
/// no DNS lookup). Dart's `Uri` does not normalise hosts the way the WHATWG
/// URL parser does, so this port adds what `new URL()` did implicitly in
/// vega-app, plus a few gaps:
///
/// - IPv4 written in shorthand, octal, hex or as one 32-bit number
///   (`127.1`, `0177.0.0.1`, `0x7f000001`, `2130706433`) is decoded first.
/// - A trailing dot (`localhost.`) is ignored.
/// - IPv6 addresses are decoded, so `::ffff:127.0.0.1`, `::127.0.0.1` and the
///   NAT64 prefix `64:ff9b::/96` are checked as the IPv4 address they carry,
///   and multicast `ff00::/8` is refused.
library;

import '../watch_errors.dart';

bool _isPrivateIpv4(List<int> parts) {
  final first = parts[0];
  final second = parts[1];
  if (first == 10 || first == 127 || first == 0) {
    return true;
  }
  if (first == 169 && second == 254) {
    return true;
  }
  if (first == 172 && second >= 16 && second <= 31) {
    return true;
  }
  if (first == 192 && second == 168) {
    return true;
  }
  if (first == 100 && second >= 64 && second <= 127) {
    return true;
  }
  // Multicast and reserved.
  return first >= 224;
}

final _decimal = RegExp(r'^[0-9]+$');
final _hex = RegExp(r'^0[xX][0-9a-fA-F]*$');
final _octal = RegExp(r'^0[0-7]+$');

/// Parses one WHATWG IPv4 number (`0x` hex, leading-zero octal, decimal).
int? _ipv4Number(String part) {
  if (part.isEmpty) {
    return null;
  }
  if (_hex.hasMatch(part)) {
    return part.length == 2 ? 0 : int.tryParse(part.substring(2), radix: 16);
  }
  if (part.length > 1 && part.startsWith('0')) {
    // A leading zero means octal; "08" is not a number at all.
    return _octal.hasMatch(part)
        ? int.tryParse(part.substring(1), radix: 8)
        : null;
  }
  if (_decimal.hasMatch(part)) {
    return int.tryParse(part);
  }
  return null;
}

bool _looksNumeric(String part) =>
    part.isNotEmpty && (_decimal.hasMatch(part) || _hex.hasMatch(part));

/// The four octets of [host] when the WHATWG URL parser would read it as an
/// IPv4 address, `const []` when it would read it as IPv4 but the address is
/// invalid, and null when it is a domain name.
List<int>? _parseIpv4(String host) {
  final labels = host.split('.');
  if (!_looksNumeric(labels.last)) {
    return null;
  }
  if (labels.length > 4) {
    return const [];
  }
  final numbers = <int>[];
  for (final label in labels) {
    final n = _ipv4Number(label);
    if (n == null) {
      return const [];
    }
    numbers.add(n);
  }
  for (var i = 0; i < numbers.length - 1; i++) {
    if (numbers[i] > 255) {
      return const [];
    }
  }
  final lastBytes = 5 - numbers.length;
  final limit = 1 << (8 * lastBytes);
  if (numbers.last >= limit) {
    return const [];
  }
  var value = numbers.last;
  for (var i = 0; i < numbers.length - 1; i++) {
    value += numbers[i] << (8 * (3 - i));
  }
  return [
    (value >> 24) & 0xff,
    (value >> 16) & 0xff,
    (value >> 8) & 0xff,
    value & 0xff,
  ];
}

bool _isPrivateIpv6(String host) {
  final zone = host.indexOf('%');
  final address = zone >= 0 ? host.substring(0, zone) : host;
  List<int> bytes;
  try {
    bytes = Uri.parseIPv6Address(address);
  } on FormatException {
    // Same prefix checks as vega-app when the address does not parse.
    return address.startsWith('fc') ||
        address.startsWith('fd') ||
        address.startsWith('fe8') ||
        address.startsWith('fe9') ||
        address.startsWith('fea') ||
        address.startsWith('feb');
  }
  bool zeros(int from, int to) {
    for (var i = from; i < to; i++) {
      if (bytes[i] != 0) return false;
    }
    return true;
  }

  // :: and ::1
  if (zeros(0, 15) && (bytes[15] == 0 || bytes[15] == 1)) {
    return true;
  }
  // fc00::/7 unique local, fe80::/10 link local, ff00::/8 multicast.
  if ((bytes[0] & 0xfe) == 0xfc ||
      (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) ||
      bytes[0] == 0xff) {
    return true;
  }
  final embedsIpv4 =
      // ::ffff:a.b.c.d (IPv4-mapped)
      (zeros(0, 10) && bytes[10] == 0xff && bytes[11] == 0xff) ||
      // ::a.b.c.d (IPv4-compatible, deprecated)
      zeros(0, 12) ||
      // 64:ff9b::a.b.c.d (NAT64)
      (bytes[0] == 0x00 &&
          bytes[1] == 0x64 &&
          bytes[2] == 0xff &&
          bytes[3] == 0x9b &&
          zeros(4, 12));
  if (embedsIpv4) {
    return _isPrivateIpv4(bytes.sublist(12));
  }
  return false;
}

/// True for loopback, link-local, private, carrier-grade NAT, multicast and
/// reserved addresses and for local-only names (`localhost`, `*.local`,
/// `*.internal`, `*.localhost`). An empty or malformed host counts as private.
bool isPrivateHostname(String hostname) {
  var normalized = hostname.toLowerCase();
  if (normalized.startsWith('[') && normalized.endsWith(']')) {
    normalized = normalized.substring(1, normalized.length - 1);
  }
  if (normalized.endsWith('.') && !normalized.contains(':')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }

  if (normalized.isEmpty ||
      normalized == 'localhost' ||
      normalized == '::1' ||
      normalized == '::' ||
      normalized == '0.0.0.0' ||
      normalized.endsWith('.localhost') ||
      normalized.endsWith('.local') ||
      normalized.endsWith('.internal')) {
    return true;
  }

  if (normalized.contains(':')) {
    return _isPrivateIpv6(normalized);
  }

  final ipv4 = _parseIpv4(normalized);
  if (ipv4 != null) {
    // An address the URL parser would reject fails closed.
    return ipv4.isEmpty || _isPrivateIpv4(ipv4);
  }
  return false;
}

/// Only http and https, no embedded credentials, no private network targets.
///
/// Throws [WatchFailure] with code [WatchFailure.blockedUrl] and the same
/// messages as vega-app, which reach the provider as a plain rejection.
Uri validateProviderUrl(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const WatchFailure(
      WatchFailure.blockedUrl,
      'Provider URL is required',
    );
  }
  final Uri url;
  try {
    url = Uri.parse(value.trim());
  } on FormatException {
    throw const WatchFailure(
      WatchFailure.blockedUrl,
      'Provider URL is not valid',
    );
  }
  final scheme = url.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    throw const WatchFailure(
      WatchFailure.blockedUrl,
      'Provider URL is not allowed',
    );
  }
  if (!url.hasAuthority || url.host.isEmpty) {
    throw const WatchFailure(
      WatchFailure.blockedUrl,
      'Provider URL is not valid',
    );
  }
  if (url.userInfo.isNotEmpty || isPrivateHostname(url.host)) {
    throw const WatchFailure(
      WatchFailure.blockedUrl,
      'Provider URL is not allowed',
    );
  }
  return url;
}

/// Guard for URLs opened outside the app (Requirement 27.2). Parses rather
/// than prefix-matches, so `httpx://` and control-character tricks fail.
bool isSafeExternalUrl(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    return false;
  }
  final text = value.trim();
  if (text.codeUnits.any((c) => c < 0x20 || c == 0x7f)) {
    return false;
  }
  final Uri url;
  try {
    url = Uri.parse(text);
  } on FormatException {
    return false;
  }
  final scheme = url.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') && url.host.isNotEmpty;
}
