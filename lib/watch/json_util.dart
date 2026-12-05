/// Defensive readers for untrusted JSON (provider results, manifests, stored
/// state). None of them throw.
library;

/// [value] if it is a string, otherwise null.
String? jsonString(Object? value) => value is String ? value : null;

/// [value] if it is a non-empty string, otherwise null.
String? jsonNonEmptyString(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

/// A string, or a number written as a string (providers often send numbers
/// for quality, rating or year). Empty strings become null.
String? jsonLooseString(Object? value) {
  if (value is String) {
    return value.isEmpty ? null : value;
  }
  if (value is num && value.isFinite) {
    return value == value.truncate() ? value.toInt().toString() : '$value';
  }
  return null;
}

bool jsonBool(Object? value, {bool fallback = false}) {
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  if (value is String) {
    if (value == 'true') return true;
    if (value == 'false') return false;
  }
  return fallback;
}

double? jsonDouble(Object? value) {
  if (value is num && value.isFinite) {
    return value.toDouble();
  }
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    return parsed != null && parsed.isFinite ? parsed : null;
  }
  return null;
}

int? jsonInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num && value.isFinite) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value.trim());
  }
  return null;
}

/// [value] as a string-keyed map, or null.
Map<String, dynamic>? jsonMap(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return {
      for (final entry in value.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }
  return null;
}

/// [value] as a list, or null.
List<dynamic>? jsonList(Object? value) => value is List ? value : null;

/// The strings (and numbers) in [value]; other elements are skipped.
List<String> jsonStringList(Object? value) {
  final list = jsonList(value);
  if (list == null) {
    return const [];
  }
  return [for (final item in list) ?jsonLooseString(item)];
}

/// A string-to-string map from [value]; non-string values are converted when
/// they are numbers or booleans and skipped otherwise.
Map<String, String> jsonStringMap(Object? value) {
  final map = jsonMap(value);
  if (map == null) {
    return const {};
  }
  final out = <String, String>{};
  for (final entry in map.entries) {
    final v = entry.value;
    if (v is String) {
      out[entry.key] = v;
    } else if (v is num || v is bool) {
      out[entry.key] = '$v';
    }
  }
  return out;
}
