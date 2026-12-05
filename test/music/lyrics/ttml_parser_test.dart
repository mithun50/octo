import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/lyrics/lyrics_models.dart';
import 'package:octo/music/lyrics/ttml_parser.dart';

// The shape of a BetterLyrics answer (checked against the live API on 2026-11-15), with made-up words.
const _wordTtml = '<tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" '
    'xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="Word" xml:lang="en">'
    '<head><metadata><ttm:agent type="person" xml:id="v1"><ttm:name type="full">Vocal 1</ttm:name></ttm:agent>'
    '</metadata></head>'
    '<body dur="3:20.046"><div begin="27.395" end="48.621" itunes:songPart="Verse">'
    '<p begin="27.395" end="28.960" itunes:key="L1" ttm:agent="v1">'
    '<span begin="27.395" end="27.549">Paper</span> <span begin="27.549" end="27.740">boats</span> '
    '<span begin="27.740" end="28.077">on</span> <span begin="28.077" end="28.960">fire</span></p>'
    '<p begin="1:30.189" end="1:32.529" ttm:agent="v2">'
    '<span begin="1:30.189" end="1:30.396">Fly</span><span begin="1:30.396" end="1:30.642">ing</span> '
    '<span begin="1:30.642" end="1:31.000">high</span>'
    '<span ttm:role="x-bg" begin="1:31.100" end="1:32.000"><span begin="1:31.100" end="1:31.500">(oh</span> '
    '<span begin="1:31.500" end="1:32.000">yeah)</span></span>'
    '<span ttm:role="x-translation" xml:lang="fr">en haut</span></p>'
    '</div></body></tt>';

void main() {
  group('parseTtmlTime', () {
    test('clock times, offsets and units', () {
      expect(parseTtmlTime('27.395'), 27395);
      expect(parseTtmlTime('1:30.189'), 90189);
      expect(parseTtmlTime('01:02:03.5'), 3723500);
      expect(parseTtmlTime('2.5s'), 2500);
      expect(parseTtmlTime('250ms'), 250);
      expect(parseTtmlTime(''), isNull);
      expect(parseTtmlTime('abc'), isNull);
    });
  });

  group('parseTtml', () {
    test('word timing, spaces between words, agents', () {
      final lines = parseTtml(_wordTtml);
      final first = lines.first;
      expect(first.text, 'Paper boats on fire');
      expect(first.startMs, 27395);
      expect(first.endMs, 28960);
      expect(first.agent, 'v1');
      expect(first.words!.map((w) => w.text), ['Paper ', 'boats ', 'on ', 'fire']);
      expect(first.words!.first, const LyricWord('Paper ', 27395, 27549));
    });

    test('syllables without a space between them make one word', () {
      final line = parseTtml(_wordTtml)[1];
      expect(line.text, 'Flying high');
      expect(line.words!.map((w) => w.text), ['Fly', 'ing ', 'high']);
      expect(line.agent, 'v2');
    });

    test('background vocals follow their line; translations are skipped', () {
      final lines = parseTtml(_wordTtml);
      expect(lines, hasLength(3));
      final bg = lines[2];
      expect(bg.isBackground, isTrue);
      expect(bg.text, '(oh yeah)');
      expect(bg.startMs, 91100);
      expect(lines.any((l) => l.text.contains('en haut')), isFalse);
      expect(lines[1].text.contains('en haut'), isFalse);
    });

    test('line timed TTML without spans', () {
      const ttml = '<tt><body><div>'
          '<p begin="00:01.000" end="00:03.000">First &amp; best</p>'
          '<p begin="00:04.000" end="00:06.000">Second<br/>part</p>'
          '</div></body></tt>';
      final lines = parseTtml(ttml);
      expect(lines.map((l) => l.text), ['First & best', 'Second part']);
      expect(lines.map((l) => l.startMs), [1000, 4000]);
      expect(lines.every((l) => !l.hasWords), isTrue);
      expect(lyricsFromTtml(ttml, 'X')!.sync, LyricsSync.line);
    });

    test('CJK and Arabic text and numeric entities', () {
      const ttml = '<tt><body><p begin="1.0" end="2.0"><span begin="1.0" end="1.5">\u4F60\u597D</span></p>'
          '<p begin="3.0" end="4.0">\u0645\u0631\u062D\u0628\u0627 &#x41;&#66;</p></body></tt>';
      final lines = parseTtml(ttml);
      expect(lines[0].text, '\u4F60\u597D');
      expect(lines[1].text, '\u0645\u0631\u062D\u0628\u0627 AB');
    });

    test('lyricsFromTtml is word synced and null for empty documents', () {
      expect(lyricsFromTtml(_wordTtml, 'BetterLyrics')!.sync, LyricsSync.word);
      expect(lyricsFromTtml('<tt><body></body></tt>', 'X'), isNull);
      expect(lyricsFromTtml('', 'X'), isNull);
    });
  });
}
