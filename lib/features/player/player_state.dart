import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;

import '../../music/models.dart';
import '../../playback/playback_providers.dart';

/// The latest player snapshot, idle until the handler reports (or when there
/// is no handler, as in tests of other screens).
final playerNowProvider = Provider<NowPlaying>(
  (ref) => ref.watch(nowPlayingStreamProvider).value ?? NowPlaying.idle,
);

/// One shared clock for the seek bar and the lyrics, fed by the player.
final playbackClockProvider = Provider<PlaybackClock>((ref) {
  final clock = PlaybackClock();
  ref.listen<AsyncValue<Duration>>(positionProvider, (_, v) {
    final p = v.value;
    if (p != null) clock.report(p);
  }, fireImmediately: true);
  String? lastId;
  ref.listen<NowPlaying>(playerNowProvider, (_, now) {
    final song = now.current;
    clock.setDuration(now.duration ?? (song?.durationSec == null ? null : Duration(seconds: song!.durationSec!)));
    if (song?.id != lastId) {
      lastId = song?.id;
      clock.report(now.position);
    }
    clock.setPlaying(now.playing && !now.buffering);
  }, fireImmediately: true);
  ref.onDispose(clock.dispose);
  return clock;
});

/// The songs either side of the current one, as a swipe would reach them.
({SongItem? previous, SongItem? current, SongItem? next}) neighboursOf(NowPlaying now) {
  final q = now.queue;
  final i = now.index;
  if (i < 0 || i >= q.length) return (previous: null, current: null, next: null);
  final wrap = now.repeat == LoopMode.all && q.length > 1;
  final prev = i > 0 ? q[i - 1] : (wrap ? q.last : null);
  final next = i < q.length - 1 ? q[i + 1] : (wrap ? q.first : null);
  return (previous: prev, current: q[i], next: next);
}

/// "m:ss", or "h:mm:ss" past an hour.
String formatClock(Duration d) {
  final total = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}

/// The badge words for a stream: "OPUS", or "OPUS \u00B7 48,0 KHz" written the
/// way Mochy's StreamFormatBadge writes it (a comma, whatever the language).
String? streamBadgeText(String? codec, int? sampleRate) {
  if (codec == null || codec.isEmpty) return null;
  if (sampleRate == null || sampleRate <= 0) return codec;
  final tenths = (sampleRate + 50) ~/ 100;
  return '$codec \u00B7 ${tenths ~/ 10},${tenths % 10} KHz';
}

/// The playback position between the player's reports, for the seek bar and
/// the lyrics. The player reports a few times a second; [now] extrapolates
/// from the last report while playing. Notifies on every report.
class PlaybackClock extends ChangeNotifier {
  PlaybackClock({Duration Function()? elapsed}) : _elapsed = elapsed ?? _monotonic;

  static final Stopwatch _watch = Stopwatch()..start();
  static Duration _monotonic() => _watch.elapsed;

  final Duration Function() _elapsed;
  Duration _reported = Duration.zero;
  Duration _at = Duration.zero;
  bool _playing = false;
  Duration? _duration;

  bool get playing => _playing;
  Duration? get duration => _duration;
  Duration get reported => _reported;

  void report(Duration position) {
    _reported = position;
    _at = _elapsed();
    notifyListeners();
  }

  void setPlaying(bool playing) {
    if (playing == _playing) return;
    // freeze or restart the extrapolation from where it is now
    _reported = now;
    _at = _elapsed();
    _playing = playing;
    notifyListeners();
  }

  void setDuration(Duration? duration) {
    if (duration == _duration) return;
    _duration = duration;
    notifyListeners();
  }

  /// Where playback is now.
  Duration get now {
    if (!_playing) return _reported;
    final ahead = _elapsed() - _at;
    // never run more than a beat ahead of the last report (a stall looks like a stop)
    final capped = ahead > const Duration(milliseconds: 1500) ? const Duration(milliseconds: 1500) : ahead;
    final p = _reported + capped;
    final d = _duration;
    return d != null && p > d ? d : p;
  }
}

/// A [ValueListenable] that turns true once [source] passes [threshold] and
/// back once it drops under it, notifying only on the change, so widgets that
/// only care about the side of a threshold never rebuild per frame.
class ThresholdListenable extends ChangeNotifier implements ValueListenable<bool> {
  ThresholdListenable(this.source, this.test) {
    _value = test(source.value);
    source.addListener(_update);
  }

  final ValueListenable<double> source;
  final bool Function(double) test;
  late bool _value;
  bool _disposed = false;

  void _update() {
    final v = test(source.value);
    if (v == _value) return;
    _value = v;
    // a layout callback may move the sheet; never notify mid-build
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) notifyListeners();
      });
    } else {
      notifyListeners();
    }
  }

  @override
  bool get value => _value;

  @override
  void dispose() {
    _disposed = true;
    source.removeListener(_update);
    super.dispose();
  }
}
