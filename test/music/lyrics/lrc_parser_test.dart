import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/lyrics/lrc_parser.dart';
import 'package:octo/music/lyrics/lyrics_models.dart';

void main() {
  group('parseLrc', () {
    test('reads line stamps, sorts them and drops metadata', () {
      const lrc = '[ti:Paper Boats]\n'
          '[ar:The Example Band]\n'
          '[length: 03:12]\n'
          '[00:12.50]First line here\n'
          '[00:09.05] Opening words\n'
          '[01:02.123]Third line\n';
      final lines = parseLrc(lrc);
      expect(lines.map((l) => l.text), ['Opening words', 'First line here', 'Third line']);
      expect(lines.map((l) => l.startMs), [9050, 12500, 62123]);
      expect(lines.every((l) => !l.hasWords), isTrue);
    });

    test('a line with several stamps is repeated at each of them', () {
      final lines = parseLrc('[00:10.00][00:40.00]Chorus again\n[00:20.00]Verse');
      expect(lines.map((l) => (l.startMs, l.text)), [
        (10000, 'Chorus again'),
        (20000, 'Verse'),
        (40000, 'Chorus again'),
      ]);
    });

    test('fractions of one, two and three digits', () {
      final lines = parseLrc('[00:01.5]a\n[00:02.05]b\n[00:03.005]c\n[00:04]d');
      expect(lines.map((l) => l.startMs), [1500, 2050, 3005, 4000]);
    });

    test('a stamp with no words is kept as an empty line (instrumental break)', () {
      final lines = parseLrc('[00:05.00]Sing\n[00:09.00]\n[00:20.00]Again');
      expect(lines.map((l) => l.text), ['Sing', '', 'Again']);
    });

    test('offset tag shifts every stamp earlier', () {
      final lines = parseLrc('[offset:+500]\n[00:10.00]Line');
      expect(lines.single.startMs, 9500);
    });

    test('Arabic and CJK text survive untouched', () {
      const arabic = '\u0645\u0631\u062D\u0628\u0627 \u0628\u0643';
      const cjk = '\u4F60\u597D\u4E16\u754C';
      final lines = parseLrc('[00:01.00]$arabic\n[00:02.00]$cjk');
      expect(lines.map((l) => l.text), [arabic, cjk]);
    });

    test('credit lines are dropped', () {
      final lines = parseLrc('[00:00.00]Lyrics by: Someone\n[00:00.50]\u4F5C\u8BCD : X\n[00:03.00]Real line');
      expect(lines.map((l) => l.text), ['Real line']);
    });

    test('enhanced word stamps become words', () {
      final lines = parseLrc('[00:10.00]<00:10.00>Hel<00:10.30>lo <00:10.80>world<00:11.40>');
      final line = lines.single;
      expect(line.text, 'Hello world');
      expect(line.words, const [
        LyricWord('Hel', 10000, 10300),
        LyricWord('lo ', 10300, 10800),
        LyricWord('world', 10800, 11400),
      ]);
      expect(line.endMs, 11400);
    });

    test('agent and background prefixes', () {
      final lines = parseLrc('[00:01.00]{agent:v2}Lead\n[00:01.50]{bg}<00:01.50>ooh<00:02.00>');
      expect(lines[0].agent, 'v2');
      expect(lines[0].isBackground, isFalse);
      expect(lines[1].isBackground, isTrue);
      expect(lines[1].text, 'ooh');
    });

    test('plain text has no timed lines', () {
      expect(parseLrc('Just some words\nNo stamps at all'), isEmpty);
    });
  });

  group('lyricsFromText', () {
    test('LRC is line synced, enhanced LRC word synced, text plain', () {
      expect(lyricsFromText('[00:01.00]a', 'X')!.sync, LyricsSync.line);
      expect(lyricsFromText('[00:01.00]<00:01.00>a<00:02.00>', 'X')!.sync, LyricsSync.word);
      final plain = lyricsFromText('one\ntwo', 'X')!;
      expect(plain.sync, LyricsSync.plain);
      expect(plain.lines.map((l) => l.text), ['one', 'two']);
    });

    test('blank text is null', () {
      expect(lyricsFromText('  \n ', 'X'), isNull);
      expect(lyricsFromText(null, 'X'), isNull);
      expect(lyricsFromText('[00:01.00]\n[00:02.00]', 'X'), isNull);
    });
  });
}
