/// A small TTML reader for BetterLyrics (Apple Music style timed text).
///
/// package:xml is not a direct dependency, so this tokenizes the markup with
/// regular expressions into a light element tree. It reads `p@begin/end`,
/// `span@begin/end` word timing, `ttm:agent`, `role="x-bg"` background
/// vocals, and skips `x-translation` and `x-roman` spans, as Mochy's
/// TTMLParser.kt does.
library;

import 'lyrics_models.dart';

class _Element {
  _Element(this.name, this.attrs);

  final String name;
  final Map<String, String> attrs;
  final List<Object> children = []; // _Element or String

  /// The name without its namespace prefix.
  String get local => name.contains(':') ? name.substring(name.indexOf(':') + 1) : name;

  /// An attribute by local name (`ttm:agent` or `agent`).
  String? attr(String localName) {
    final direct = attrs[localName];
    if (direct != null) return direct;
    for (final e in attrs.entries) {
      final k = e.key;
      if (k.endsWith(':$localName')) return e.value;
    }
    return null;
  }

  String get textContent {
    final b = StringBuffer();
    for (final c in children) {
      if (c is String) {
        b.write(c);
      } else if (c is _Element) {
        b.write(c.textContent);
      }
    }
    return b.toString();
  }
}

final RegExp _token = RegExp(
  r'<!--[\s\S]*?-->|<\?[\s\S]*?\?>|<!\[CDATA\[([\s\S]*?)\]\]>|<!DOCTYPE[^>]*>|'
  r'<(/?)([A-Za-z_][\w:.\-]*)((?:\s+[^\s=/>]+\s*=\s*(?:"[^"]*"|' "'[^']*'" r'))*)\s*(/?)>|([^<]+)',
);
final RegExp _attr = RegExp(r'''([^\s=/>]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
final RegExp _entity = RegExp(r'&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos|nbsp);');

String _decode(String s) {
  if (!s.contains('&')) return s;
  return s.replaceAllMapped(_entity, (m) {
    final e = m.group(1)!;
    switch (e) {
      case 'amp':
        return '&';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'quot':
        return '"';
      case 'apos':
        return "'";
      case 'nbsp':
        return ' ';
    }
    final code = e.startsWith('#x') ? int.tryParse(e.substring(2), radix: 16) : int.tryParse(e.substring(1));
    return code == null ? m.group(0)! : String.fromCharCode(code);
  });
}

_Element _parseTree(String markup) {
  final root = _Element('#root', const {});
  final stack = <_Element>[root];
  for (final m in _token.allMatches(markup)) {
    final cdata = m.group(1);
    final text = m.group(6);
    final name = m.group(3);
    if (cdata != null) {
      stack.last.children.add(cdata);
    } else if (text != null) {
      stack.last.children.add(_decode(text));
    } else if (name != null) {
      final closing = m.group(2) == '/';
      final selfClosing = m.group(5) == '/';
      if (closing) {
        // pop to the matching element; a stray end tag is ignored
        for (var i = stack.length - 1; i > 0; i--) {
          if (stack[i].name == name) {
            stack.removeRange(i, stack.length);
            break;
          }
        }
      } else {
        final attrs = <String, String>{};
        for (final a in _attr.allMatches(m.group(4) ?? '')) {
          attrs[a.group(1)!] = _decode(a.group(2) ?? a.group(3) ?? '');
        }
        final el = _Element(name, attrs);
        stack.last.children.add(el);
        if (!selfClosing) stack.add(el);
      }
    }
  }
  return root;
}

/// A TTML time in milliseconds: `1:02:03.5`, `02:03.250`, `3.25`, `3.25s`,
/// `250ms`, or null when it can't be read.
int? parseTtmlTime(String? raw) {
  if (raw == null) return null;
  final s = raw.trim();
  if (s.isEmpty) return null;
  double? seconds;
  if (s.endsWith('ms')) {
    final v = double.tryParse(s.substring(0, s.length - 2));
    return v?.round();
  } else if (s.endsWith('s')) {
    seconds = double.tryParse(s.substring(0, s.length - 1));
  } else if (s.endsWith('m')) {
    final v = double.tryParse(s.substring(0, s.length - 1));
    seconds = v == null ? null : v * 60;
  } else if (s.endsWith('h')) {
    final v = double.tryParse(s.substring(0, s.length - 1));
    seconds = v == null ? null : v * 3600;
  } else if (s.contains(':')) {
    final parts = s.split(':');
    var total = 0.0;
    for (final p in parts) {
      final v = double.tryParse(p);
      if (v == null) return null;
      total = total * 60 + v;
    }
    seconds = total;
  } else {
    seconds = double.tryParse(s);
  }
  return seconds == null ? null : (seconds * 1000).round();
}

bool _skippedRole(String? role) => role == 'x-translation' || role == 'x-roman';

/// Whether the text between two spans separates words: some whitespace, but
/// not a line break (pretty-printed markup puts those between syllables).
bool _isBoundary(Object? node) {
  if (node is! String || node.isEmpty) return false;
  if (node.contains('\n') || node.contains('\r')) return false;
  return node.trim().isEmpty;
}

class _LineParts {
  final words = <LyricWord>[];
  final direct = StringBuffer();
  final background = <LyricLine>[];
}

void _collect(_Element parent, _LineParts out, {required bool allowBackground, required int fallbackStart}) {
  final kids = parent.children;
  for (var i = 0; i < kids.length; i++) {
    final c = kids[i];
    if (c is String) {
      out.direct.write(c);
      continue;
    }
    if (c is! _Element) continue;
    if (c.local == 'br') {
      out.direct.write(' ');
      continue;
    }
    if (c.local != 'span') continue;
    final role = c.attr('role');
    if (_skippedRole(role)) continue;
    if (role == 'x-bg') {
      if (!allowBackground) continue;
      final bg = _LineParts();
      _collect(c, bg, allowBackground: false, fallbackStart: fallbackStart);
      final line = _toLine(bg, start: parseTtmlTime(c.attr('begin')), end: parseTtmlTime(c.attr('end')),
          fallbackStart: fallbackStart, agent: null, background: true);
      if (line != null) out.background.add(line);
      continue;
    }
    final begin = parseTtmlTime(c.attr('begin'));
    final end = parseTtmlTime(c.attr('end'));
    final hasTimedChild = c.children.any((k) => k is _Element && k.local == 'span' && k.attr('begin') != null);
    if (begin == null || end == null || hasTimedChild) {
      // an untimed wrapper: read inside it
      _collect(c, out, allowBackground: allowBackground, fallbackStart: begin ?? fallbackStart);
      continue;
    }
    final text = c.textContent.trim();
    if (text.isEmpty) continue;
    final spaced = i + 1 < kids.length && _isBoundary(kids[i + 1]);
    out.words.add(LyricWord(spaced ? '$text ' : text, begin, end < begin ? begin : end));
    out.direct.write(spaced ? '$text ' : text);
  }
}

LyricLine? _toLine(
  _LineParts parts, {
  required int? start,
  required int? end,
  required int fallbackStart,
  required String? agent,
  required bool background,
}) {
  final words = parts.words;
  final text = words.isNotEmpty
      ? words.map((w) => w.text).join().trim()
      : parts.direct.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.isEmpty) return null;
  if (words.isNotEmpty) {
    // a trailing space on the last word would push the sweep past the text
    final last = words.removeLast();
    words.add(LyricWord(last.text.trimRight(), last.startMs, last.endMs));
  }
  final s = start ?? (words.isNotEmpty ? words.first.startMs : fallbackStart);
  final e = end ?? (words.isNotEmpty ? words.last.endMs : null);
  return LyricLine(
    startMs: s,
    endMs: e,
    text: text,
    words: words.isEmpty ? null : List.unmodifiable(words),
    agent: agent,
    isBackground: background,
  );
}

/// The lines of a TTML document, background vocals right after the line
/// they belong to. Empty when [ttml] has no timed `p` elements.
List<LyricLine> parseTtml(String ttml) {
  final root = _parseTree(ttml);
  final paragraphs = <_Element>[];
  void walk(_Element e) {
    for (final c in e.children) {
      if (c is! _Element) continue;
      if (c.local == 'head') continue;
      if (c.local == 'p') {
        paragraphs.add(c);
      } else {
        walk(c);
      }
    }
  }

  walk(root);
  final lines = <LyricLine>[];
  for (final p in paragraphs) {
    final begin = parseTtmlTime(p.attr('begin'));
    final parts = _LineParts();
    _collect(p, parts, allowBackground: true, fallbackStart: begin ?? 0);
    if (begin == null && parts.words.isEmpty) continue;
    final line = _toLine(parts,
        start: begin, end: parseTtmlTime(p.attr('end')), fallbackStart: begin ?? 0, agent: p.attr('agent'), background: false);
    if (line != null) lines.add(line);
    lines.addAll(parts.background);
  }
  // stable sort keeps a background line after its main line when they start together
  final indexed = [for (var i = 0; i < lines.length; i++) (i, lines[i])];
  indexed.sort((a, b) {
    final c = a.$2.startMs.compareTo(b.$2.startMs);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// [Lyrics] from a TTML document, or null when it holds no lines.
Lyrics? lyricsFromTtml(String? ttml, String provider) {
  if (ttml == null || ttml.trim().isEmpty) return null;
  final lines = parseTtml(ttml);
  if (lines.isEmpty) return null;
  final words = lines.any((l) => l.hasWords);
  return Lyrics(lines: lines, sync: words ? LyricsSync.word : LyricsSync.line, provider: provider);
}
