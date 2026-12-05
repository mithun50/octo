/// The sliding player window (design.md section 10.2): which queue entries
/// belong in the just_audio playlist, and what to change when the queue
/// moves under it.
///
/// Pure Dart. YouTube stream URLs expire, so the player only ever holds the
/// current entry and the one after it, both resolved.
library;

import 'queue_controller.dart';

/// What the player should hold right now.
class WindowPlan<T> {
  const WindowPlan({this.current, this.next, this.loopCurrent = false});

  /// Player index 0. Null when the queue is empty.
  final QueueEntry<T>? current;

  /// Player index 1: the entry a skip would play, prefetched so the hand-off
  /// is gapless. Null at the end of the queue (repeat off) or when it would
  /// be [current] again.
  final QueueEntry<T>? next;

  /// The player repeats [current] by itself (`LoopMode.one`): repeat one, or
  /// repeat all over a one-item queue. [next] is then reached only by a skip.
  final bool loopCurrent;

  List<QueueEntry<T>> get entries => [?current, ?next];

  @override
  String toString() =>
      'WindowPlan(current: $current, next: $next, loop: $loopCurrent)';
}

/// Plans the window for [queue] as it is now. Shuffle is already folded into
/// the queue's play order, so this honours shuffle and repeat together.
WindowPlan<T> planWindow<T>(QueueController<T> queue) {
  final current = queue.currentEntry;
  if (current == null) return WindowPlan<T>();
  final repeat = queue.repeat;
  final loop =
      repeat == RepeatMode.one ||
      (repeat == RepeatMode.all && queue.length == 1);
  final nextPosition = queue.nextAfter(queue.index);
  final next = nextPosition == null || nextPosition == queue.index
      ? null
      : queue.entryAt(nextPosition);
  return WindowPlan<T>(current: current, next: next, loopCurrent: loop);
}

/// How to get from the loaded window to a [WindowPlan].
class WindowChange {
  const WindowChange({
    this.stop = false,
    this.rebuild = false,
    this.dropNext = false,
    this.appendNext = false,
  });

  /// The queue is empty: stop the player.
  final bool stop;

  /// The current entry changed: reload the whole window.
  final bool rebuild;

  /// Player index 1 holds the wrong entry (or none is wanted): remove it.
  final bool dropNext;

  /// Resolve the plan's next entry and append it.
  final bool appendNext;

  bool get isNone => !stop && !rebuild && !dropNext && !appendNext;

  @override
  String toString() =>
      'WindowChange(stop: $stop, rebuild: $rebuild, dropNext: $dropNext, '
      'appendNext: $appendNext)';
}

/// Compares the entries loaded in the player ([loaded], player order) with
/// [plan]. A changed current entry needs a full rebuild; a changed next
/// entry only swaps player index 1, so the current song keeps playing.
WindowChange diffWindow<T>(List<QueueEntry<T>> loaded, WindowPlan<T> plan) {
  final current = plan.current;
  if (current == null) return const WindowChange(stop: true);
  if (loaded.isEmpty || !identical(loaded.first, current)) {
    return const WindowChange(rebuild: true);
  }
  final next = plan.next;
  final hasNext = loaded.length > 1;
  final nextOk = hasNext && next != null && identical(loaded[1], next);
  return WindowChange(
    dropNext: hasNext && !nextOk,
    appendNext: next != null && !nextOk,
  );
}
