/// Lyrics as the player shows them (design.md section 11.2).
library;

/// How finely a set of lyrics is timed. Higher is better when ranking.
enum LyricsSync {
  plain,
  line,
  word;

  /// Word over line over plain.
  int get rank => index;
}

/// One timed syllable or word of a line. [text] keeps its trailing space, so
/// joining the words of a line gives the line's text.
class LyricWord {
  const LyricWord(this.text, this.startMs, this.endMs);

  final String text;
  final int startMs;
  final int endMs;

  @override
  bool operator ==(Object other) =>
      other is LyricWord && other.text == text && other.startMs == startMs && other.endMs == endMs;

  @override
  int get hashCode => Object.hash(text, startMs, endMs);

  @override
  String toString() => 'LyricWord("$text", $startMs-$endMs)';
}

class LyricLine {
  const LyricLine({
    required this.startMs,
    this.endMs,
    required this.text,
    this.words,
    this.agent,
    this.isBackground = false,
  });

  /// When the line starts. 0 for plain lyrics.
  final int startMs;

  /// When the line ends, if the source says so (TTML and word-timed lines).
  final int? endMs;
  final String text;

  /// Word timing, or null for line-timed and plain lines.
  final List<LyricWord>? words;

  /// The singer (`ttm:agent` such as `v1`), when the source names one.
  final String? agent;

  /// Background vocals (`role="x-bg"`).
  final bool isBackground;

  bool get hasWords => words != null && words!.isNotEmpty;

  @override
  String toString() => 'LyricLine($startMs, "$text"${hasWords ? ', ${words!.length} words' : ''})';
}

/// Lyrics for one song from one provider.
class Lyrics {
  const Lyrics({required this.lines, required this.sync, required this.provider});

  final List<LyricLine> lines;
  final LyricsSync sync;

  /// The provider's display name, for the source footer.
  final String provider;

  bool get isEmpty => lines.every((l) => l.text.trim().isEmpty);

  @override
  String toString() => 'Lyrics($provider, $sync, ${lines.length} lines)';
}

/// What a provider needs to find a song's lyrics.
class LyricsQuery {
  const LyricsQuery({
    required this.videoId,
    required this.title,
    this.artist = '',
    this.album,
    this.durationSec,
  });

  final String videoId;
  final String title;
  final String artist;
  final String? album;
  final int? durationSec;

  @override
  bool operator ==(Object other) => other is LyricsQuery && other.videoId == videoId;

  @override
  int get hashCode => videoId.hashCode;

  @override
  String toString() => 'LyricsQuery($videoId, $title, $artist)';
}
