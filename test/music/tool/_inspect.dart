// Temporary fixture inspector. Usage:
//   dart run test/music/tool/_inspect.dart <file> <depth> [path segments...]
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  Object? node = jsonDecode(File(args[0]).readAsStringSync());
  final depth = int.parse(args[1]);
  for (final seg in args.skip(2)) {
    final i = int.tryParse(seg);
    if (i != null && node is List) {
      node = node[i];
    } else if (node is Map) {
      node = node[seg];
    } else {
      stdout.writeln('path broke at $seg');
      return;
    }
  }
  _dump(node, 0, depth, '');
}

void _dump(Object? n, int level, int max, String indent) {
  if (n is Map) {
    for (final e in n.entries) {
      final v = e.value;
      if (v is Map || v is List) {
        final len = v is List ? '[${v.length}]' : '{}';
        stdout.writeln('$indent${e.key} $len');
        if (level < max) {
          if (v is List) {
            if (v.isNotEmpty) _dump(v.first, level + 1, max, '$indent  ');
          } else {
            _dump(v, level + 1, max, '$indent  ');
          }
        }
      } else {
        var s = '$v';
        if (s.length > 70) s = '${s.substring(0, 70)}...';
        stdout.writeln('$indent${e.key}: $s');
      }
    }
  } else if (n is List) {
    stdout.writeln('${indent}list[${n.length}]');
    if (n.isNotEmpty && level < max) _dump(n.first, level + 1, max, '$indent  ');
  } else {
    stdout.writeln('$indent$n');
  }
}
