import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../library/library_store.dart';
import '../../music/models.dart';
import '../../playback/playback_providers.dart';
import 'player_state.dart';

/// Counts how long the current song has really played (seeks excluded) and
/// says when it has earned a listen: 30 s of play, or a play to its end.
/// Pure, so the thresholds can be tested (design.md section 10.5).
class ListenAccumulator<T extends Object> {
  ListenAccumulator({this.thresholdMs = 30000, this.maxStepMs = 2500, this.endSlackMs = 2500});

  /// Played time that makes a listen.
  final int thresholdMs;

  /// Position steps larger than this are seeks, not play.
  final int maxStepMs;

  /// How close to the end counts as "played to the end".
  final int endSlackMs;

  T? _song;
  String? _key;
  int? _durationMs;
  int? _lastPos;
  int _playedMs = 0;
  bool _recorded = false;

  /// The song the last [onSong] call moved away from, when it was dropped early: heard for a
  /// moment, but under 30 s and under half of it. Mochy's `ListeningSignals.onTrackLeft`.
  T? get skipped => _skipped;
  T? _skipped;

  T? get song => _song;
  int get playedMs => _playedMs;
  bool get recorded => _recorded;

  /// A different song became current ([key] identifies it, usually the video
  /// id). Returns a listen for the song that just stopped being current when
  /// it was played to its end without having been counted yet.
  (T, int)? onSong(T? song, {String? key, int? durationMs}) {
    final k = song == null ? null : (key ?? song.toString());
    _skipped = null;
    if (k != null && k == _key) {
      if (durationMs != null) _durationMs = durationMs;
      return null;
    }
    final finished = _finish();
    final left = _song;
    final d = _durationMs ?? 0;
    _skipped = null;
    if (left != null && finished == null && !_recorded && song != null) {
      final tooShortToTell = d >= 1 && d < 40000; // an intro, a jingle
      final early = _playedMs < 30000 && (d <= 0 || _playedMs < d ~/ 2);
      if (_playedMs >= 300 && !tooShortToTell && early) _skipped = left;
    }
    _song = song;
    _key = k;
    _durationMs = durationMs;
    _lastPos = null;
    _playedMs = 0;
    _recorded = false;
    return finished;
  }

  /// A position report. Returns a listen when this report crosses the
  /// threshold. A jump from the end back to the start (repeat one, or the
  /// same song queued twice) ends the play and starts a new one.
  (T, int)? onPosition(int positionMs, {required bool playing}) {
    final song = _song;
    if (song == null) return null;
    final last = _lastPos;
    _lastPos = positionMs;
    if (last == null) return null;
    final delta = positionMs - last;
    if (delta < 0) {
      final d = _durationMs;
      final looped = d != null && last >= d - endSlackMs && positionMs < endSlackMs;
      if (!looped) return null; // a seek back
      _lastPos = last;
      final finished = _finish();
      _playedMs = 0;
      _recorded = false;
      _lastPos = positionMs;
      return finished;
    }
    if (!playing || delta > maxStepMs) return null;
    _playedMs += delta;
    if (!_recorded && _playedMs >= thresholdMs) {
      _recorded = true;
      return (song, _playedMs);
    }
    return null;
  }

  /// The current play, if it ran to its end uncounted. A play that only saw
  /// the end because of a seek must still have covered half the song.
  (T, int)? _finish() {
    final song = _song;
    final d = _durationMs;
    final last = _lastPos;
    if (song == null || _recorded || d == null || d <= 0 || last == null) return null;
    final atEnd = last >= d - endSlackMs;
    final enough = _playedMs >= (thresholdMs < d ~/ 2 ? thresholdMs : d ~/ 2);
    if (atEnd && enough && _playedMs > 0) {
      _recorded = true;
      return (song, _playedMs);
    }
    return null;
  }
}

/// Watches playback and records each listen in the library once per play.
/// Mount once in the shell; it draws nothing.
class ListenTracker extends ConsumerStatefulWidget {
  const ListenTracker({super.key});

  @override
  ConsumerState<ListenTracker> createState() => _ListenTrackerState();
}

class _ListenTrackerState extends ConsumerState<ListenTracker> {
  final _acc = ListenAccumulator<SongItem>();
  bool _playing = false;

  void _record((SongItem, int)? listen) {
    if (listen == null) return;
    ref.read(libraryProvider.notifier).recordListen(listen.$1, listen.$2);
  }

  void _onNow(NowPlaying now) {
    _playing = now.playing && !now.buffering;
    final song = now.current;
    final d = now.duration?.inMilliseconds ?? (song?.durationSec == null ? null : song!.durationSec! * 1000);
    _record(_acc.onSong(song, key: song?.id, durationMs: d));
    final skipped = _acc.skipped;
    if (skipped != null) ref.read(libraryProvider.notifier).recordSkip(skipped);
  }

  @override
  void initState() {
    super.initState();
    ref.listenManual<NowPlaying>(playerNowProvider, (_, now) => _onNow(now), fireImmediately: true);
    ref.listenManual<AsyncValue<Duration>>(positionProvider, (_, pos) {
      final p = pos.value;
      if (p != null) _record(_acc.onPosition(p.inMilliseconds, playing: _playing));
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
