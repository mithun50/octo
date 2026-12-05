/// LRC parsing: `[mm:ss.xx]` line stamps, enhanced `<mm:ss.xx>` word stamps
/// and Mochy's `{agent:X}` / `{bg}` prefixes (mochy:lyrics/LyricsUtils.kt).
library;

import 'lyrics_models.dart';

final RegExp _lineStamps = RegExp(r'^\s*((?:\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]\s*)+)(.*)$');
final RegExp _oneStamp = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final RegExp _wordStamp = RegExp(r'<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>');
final RegExp _metaTag = RegExp(r'^\s*\[([a-zA-Z#]+)\s*:(.*)\]\s*$');
final RegExp _agentPrefix = RegExp(r'^\{agent:([^}]*)\}');
final RegExp _bgPrefix = RegExp(r'^\{bg\}');

/// Credit lines that some sources put in as timed lines ("Lyrics by: ...").
/// The CJK words are written as escapes to keep this file ASCII.
final RegExp _creditLine = RegExp(
  r'^\s*(lyrics|lyricist|composer|composed|written|arranger|arranged|producer|produced)\b[^:]{0,20}[:\uFF1A]|'
  r'^\s*(\u4F5C\u8BCD|\u4F5C\u66F2|\u7F16\u66F2|\u5236\u4F5C\u4EBA)\s*[:\uFF1A]',
  caseSensitive: false,
);

int _ms(String min, String sec, String? frac) {
  var f = 0;
  if (frac != null && frac.isNotEmpty) {
    // ".5" is 500 ms, ".05" is 50 ms, ".005" is 5 ms
    f = int.parse(frac.padRight(3, '0').substring(0, 3));
  }
  return int.parse(min) * 60000 + int.parse(sec) * 1000 + f;
}

/// The timed lines of [lrc], sorted by start. Returns an empty list when
/// [lrc] has no line stamps (plain text). Metadata tags and credit lines are
/// dropped; `[offset:ms]` is applied. Lines that carry only a stamp are kept
/// with empty text: they mark instrumental breaks.
List<LyricLine> parseLrc(String lrc) {
  final lines = <LyricLine>[];
  var offset = 0;
  for (final raw in lrc.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n')) {
    final meta = _metaTag.firstMatch(raw);
    if (meta != null && !_oneStamp.hasMatch(raw)) {
      if (meta.group(1)!.toLowerCase() == 'offset') {
        offset = int.tryParse(meta.group(2)!.trim().replaceAll('+', '')) ?? 0;
      }
      continue;
    }
    final m = _lineStamps.firstMatch(raw);
    if (m == null) continue;
    final stamps = [
      for (final s in _oneStamp.allMatches(m.group(1)!)) _ms(s.group(1)!, s.group(2)!, s.group(3)),
    ];
    var body = m.group(2)!;
    String? agent;
    var background = false;
    final a = _agentPrefix.firstMatch(body);
    if (a != null) {
      agent = a.group(1)!.trim().isEmpty ? null : a.group(1)!.trim();
      body = body.substring(a.end);
    }
    if (_bgPrefix.hasMatch(body)) {
      background = true;
      body = body.replaceFirst(_bgPrefix, '');
    }
    final words = _words(body);
    final text = words != null ? words.map((w) => w.text).join().trim() : body.trim();
    if (_creditLine.hasMatch(text)) continue;
    for (final start in stamps) {
      final shift = start - offset;
      lines.add(LyricLine(
        startMs: shift < 0 ? 0 : shift,
        endMs: words != null && words.isNotEmpty ? words.last.endMs - offset : null,
        text: text,
        words: words == null
            ? null
            : [for (final w in words) LyricWord(w.text, w.startMs - offset, w.endMs - offset)],
        agent: agent,
        isBackground: background,
      ));
    }
  }
  lines.sort((a, b) => a.startMs.compareTo(b.startMs));
  return lines;
}

/// Words of an enhanced LRC body (`<00:01.00>Hel<00:01.20>lo <00:01.50>`),
/// or null when the body has no word stamps. A word ends where the next stamp
/// is; the last word ends at a trailing stamp, else 400 ms after it starts.
List<LyricWord>? _words(String body) {
  final stamps = _wordStamp.allMatches(body).toList();
  if (stamps.isEmpty) return null;
  final out = <LyricWord>[];
  for (var i = 0; i < stamps.length; i++) {
    final s = stamps[i];
    final start = _ms(s.group(1)!, s.group(2)!, s.group(3));
    final textEnd = i + 1 < stamps.length ? stamps[i + 1].start : body.length;
    final text = body.substring(s.end, textEnd);
    if (text.trim().isEmpty) {
      // a closing stamp, or a stamp in front of nothing but spaces: give the space to the word before
      if (text.isNotEmpty && out.isNotEmpty && !out.last.text.endsWith(' ')) {
        final last = out.removeLast();
        out.add(LyricWord('${last.text} ', last.startMs, last.endMs));
      }
      continue;
    }
    final end = i + 1 < stamps.length
        ? _ms(stamps[i + 1].group(1)!, stamps[i + 1].group(2)!, stamps[i + 1].group(3))
        : start + 400;
    out.add(LyricWord(text, start, end < start ? start : end));
  }
  // leading text before the first stamp belongs to the first word
  final lead = body.substring(0, stamps.first.start);
  if (lead.trim().isNotEmpty && out.isNotEmpty) {
    final first = out.removeAt(0);
    out.insert(0, LyricWord('$lead${first.text}', first.startMs, first.endMs));
  }
  return out.isEmpty ? null : out;
}

/// Plain text split into untimed lines.
List<LyricLine> plainLines(String text) => [
      for (final line in text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n'))
        LyricLine(startMs: 0, text: line.trimRight()),
    ];

/// [Lyrics] from text that may be LRC or plain. Null when it holds no words.
Lyrics? lyricsFromText(String? text, String provider) {
  if (text == null || text.trim().isEmpty) return null;
  final timed = parseLrc(text);
  if (timed.isNotEmpty) {
    // stamped lines with no words at all are not plain text either
    if (timed.every((l) => l.text.trim().isEmpty)) return null;
    final words = timed.any((l) => l.hasWords);
    return Lyrics(lines: timed, sync: words ? LyricsSync.word : LyricsSync.line, provider: provider);
  }
  final lines = plainLines(text.trim());
  if (lines.every((l) => l.text.trim().isEmpty)) return null;
  return Lyrics(lines: lines, sync: LyricsSync.plain, provider: provider);
}
