/// Version stamps, version ordering and path checks for provider modules
/// (design.md sections 14.1 to 14.3).
library;

/// The `// @vega-provider <value>` / `// @vega-version <version>` header a
/// module may carry in its first 512 characters.
class VersionStamp {
  const VersionStamp(this.provider, this.version);

  final String provider;
  final String version;

  @override
  bool operator ==(Object other) =>
      other is VersionStamp &&
      other.provider == provider &&
      other.version == version;

  @override
  int get hashCode => Object.hash(provider, version);

  @override
  String toString() => 'VersionStamp($provider, $version)';
}

final _stampPattern = RegExp(
  r'^// @vega-provider (\S+)\r?\n// @vega-version (\S+)',
  multiLine: true,
);

/// Reads the version stamp from the first 512 characters of [code], or null
/// when the module is not stamped.
VersionStamp? parseVersionStamp(String code) {
  var head = code.length > 512 ? code.substring(0, 512) : code;
  if (head.startsWith('\uFEFF')) {
    head = head.substring(1);
  }
  final match = _stampPattern.firstMatch(head);
  if (match == null) {
    return null;
  }
  return VersionStamp(match.group(1)!, match.group(2)!);
}

/// Compares dot-separated versions part by part, numerically where both parts
/// are numbers, so `2.10` is newer than `2.9`. Missing parts count as 0.
/// Returns a negative number when [a] is older, 0 when equal, positive when
/// newer.
int compareVersions(String a, String b) {
  List<String> parts(String v) {
    var s = v.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    return s.isEmpty ? const [] : s.split('.');
  }

  final left = parts(a);
  final right = parts(b);
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : '0';
    final r = i < right.length ? right[i] : '0';
    final ln = int.tryParse(l);
    final rn = int.tryParse(r);
    final int result;
    if (ln != null && rn != null) {
      result = ln.compareTo(rn);
    } else {
      result = l.compareTo(r);
    }
    if (result != 0) {
      return result;
    }
  }
  return 0;
}

/// True when [candidate] is a newer version than [current].
bool isNewerVersion(String candidate, String current) =>
    compareVersions(candidate, current) > 0;

final _valuePattern = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.-]{0,99}$');
final _versionPattern = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.+-]{0,49}$');
final _schemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');

/// A manifest `value` is used as a URL path segment and a folder name, so it
/// is limited to letters, digits, `_`, `.` and `-`, and cannot start with `.`.
bool isValidProviderValue(String value) => _valuePattern.hasMatch(value);

/// A manifest `version` becomes a folder name; same rules as values plus `+`.
bool isValidProviderVersion(String version) =>
    _versionPattern.hasMatch(version);

/// Checks a manifest entry's optional `path` (Requirement 16.2): no `\`, `?`,
/// `#`, percent-encoding (which covers `%2e`), URL scheme, leading `/`, empty,
/// `.` or `..` segments.
bool isValidProviderPath(String path) {
  var p = path.trim();
  while (p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  if (p.isEmpty ||
      p.startsWith('/') ||
      p.contains(r'\') ||
      p.contains('?') ||
      p.contains('#') ||
      p.contains('%') ||
      _schemePattern.hasMatch(p)) {
    return false;
  }
  for (final segment in p.split('/')) {
    if (segment.isEmpty || segment == '.' || segment == '..') {
      return false;
    }
    if (segment.codeUnits.any((c) => c < 0x20 || c == 0x7f)) {
      return false;
    }
  }
  return true;
}

/// The path segments of a valid provider path.
List<String> providerPathSegments(String path) {
  var p = path.trim();
  while (p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p.split('/');
}
