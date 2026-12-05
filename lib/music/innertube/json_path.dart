/// A small path helper for walking decoded InnerTube JSON
/// (`Map<String, dynamic>` / `List<dynamic>`) without generated classes.
///
/// Every function returns null (or an empty list) instead of throwing when
/// the shape does not match, so one odd item never breaks a page.
library;

/// Follows [path] from [node]. String segments index maps, int segments index
/// lists (negative ints count from the end, so -1 is the last element).
Object? jAt(Object? node, List<Object> path) {
  var cur = node;
  for (final seg in path) {
    if (cur == null) return null;
    if (seg is String) {
      if (cur is! Map) return null;
      cur = cur[seg];
    } else if (seg is int) {
      if (cur is! List) return null;
      final i = seg < 0 ? cur.length + seg : seg;
      if (i < 0 || i >= cur.length) return null;
      cur = cur[i];
    } else {
      return null;
    }
  }
  return cur;
}

/// The map at [path], or null.
Map<String, dynamic>? jMap(Object? node, [List<Object> path = const []]) {
  final v = jAt(node, path);
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return v.cast<String, dynamic>();
  return null;
}

/// The list at [path], or an empty list.
List<Object?> jList(Object? node, [List<Object> path = const []]) {
  final v = jAt(node, path);
  return v is List ? v.cast<Object?>() : const [];
}

/// The maps in the list at [path]; non-map entries are skipped.
Iterable<Map<String, dynamic>> jMaps(
  Object? node, [
  List<Object> path = const [],
]) sync* {
  for (final e in jList(node, path)) {
    if (e is Map<String, dynamic>) {
      yield e;
    } else if (e is Map) {
      yield e.cast<String, dynamic>();
    }
  }
}

/// The string at [path], or null. Numbers are converted to strings.
String? jStr(Object? node, [List<Object> path = const []]) {
  final v = jAt(node, path);
  if (v is String) return v;
  if (v is num || v is bool) return '$v';
  return null;
}

/// The int at [path], or null. Accepts numbers and numeric strings
/// (InnerTube sends `contentLength` and `expiresInSeconds` as strings).
int? jInt(Object? node, [List<Object> path = const []]) {
  final v = jAt(node, path);
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

/// The double at [path], or null. Accepts numbers and numeric strings.
double? jDouble(Object? node, [List<Object> path = const []]) {
  final v = jAt(node, path);
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}

/// The bool at [path], or null.
bool? jBool(Object? node, [List<Object> path = const []]) {
  final v = jAt(node, path);
  return v is bool ? v : null;
}
