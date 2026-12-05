import 'package:flutter_test/flutter_test.dart';
import 'package:octo/playback/player_window.dart';
import 'package:octo/playback/queue_controller.dart';

QueueController<String> _queue(
  List<String> items, {
  int index = 0,
  RepeatMode repeat = RepeatMode.off,
}) => QueueController<String>(idOf: (s) => s)
  ..setItems(items, index: index)
  ..setRepeat(repeat);

String? _item(QueueEntry<String>? e) => e?.item;

void main() {
  group('planWindow', () {
    test('an empty queue plans nothing', () {
      final plan = planWindow(QueueController<String>(idOf: (s) => s));
      expect(plan.current, isNull);
      expect(plan.next, isNull);
      expect(plan.entries, isEmpty);
      expect(plan.loopCurrent, isFalse);
    });

    test('holds the current item and the one after it', () {
      final q = _queue(['a', 'b', 'c'], index: 1);
      final plan = planWindow(q);
      expect(_item(plan.current), 'b');
      expect(_item(plan.next), 'c');
      expect(plan.loopCurrent, isFalse);
      expect(plan.entries.map((e) => e.item), ['b', 'c']);
    });

    test('repeat off has no next at the end', () {
      final plan = planWindow(_queue(['a', 'b'], index: 1));
      expect(_item(plan.current), 'b');
      expect(plan.next, isNull);
    });

    test('repeat all puts the first item behind the last', () {
      final plan = planWindow(
        _queue(['a', 'b', 'c'], index: 2, repeat: RepeatMode.all),
      );
      expect(_item(plan.next), 'a');
      expect(plan.loopCurrent, isFalse);
    });

    test('repeat all over one item loops it instead of queueing it twice', () {
      final plan = planWindow(_queue(['a'], repeat: RepeatMode.all));
      expect(_item(plan.current), 'a');
      expect(plan.next, isNull);
      expect(plan.loopCurrent, isTrue);
    });

    test('repeat one loops the current item and prefetches the skip', () {
      final plan = planWindow(
        _queue(['a', 'b', 'c'], index: 1, repeat: RepeatMode.one),
      );
      expect(plan.loopCurrent, isTrue);
      expect(_item(plan.current), 'b');
      expect(_item(plan.next), 'c');
    });

    test('repeat one on the last item prefetches the first', () {
      final plan = planWindow(
        _queue(['a', 'b', 'c'], index: 2, repeat: RepeatMode.one),
      );
      expect(_item(plan.next), 'a');
    });

    test('repeat one over one item has no next', () {
      final plan = planWindow(_queue(['a'], repeat: RepeatMode.one));
      expect(plan.loopCurrent, isTrue);
      expect(plan.next, isNull);
    });

    test('follows the shuffled order', () {
      final q = _queue(['a', 'b', 'c', 'd', 'e', 'f'], index: 2)
        ..setShuffle(true, seed: 8);
      final plan = planWindow(q);
      expect(_item(plan.current), 'c');
      expect(identical(plan.next, q.entryAt(1)), isTrue);
    });

    test('shuffle and repeat all wrap to the start of the shuffled order', () {
      final q = _queue(['a', 'b', 'c', 'd'], repeat: RepeatMode.all)
        ..setShuffle(true, seed: 8);
      q.jump(3);
      final plan = planWindow(q);
      expect(identical(plan.next, q.entryAt(0)), isTrue);
    });

    test('a song queued twice in a row gives two distinct entries', () {
      final q = _queue(['a', 'a']);
      final plan = planWindow(q);
      expect(_item(plan.current), 'a');
      expect(_item(plan.next), 'a');
      expect(identical(plan.current, plan.next), isFalse);
    });
  });

  group('diffWindow', () {
    test('an empty queue stops the player', () {
      final q = _queue(['a']);
      final loaded = q.entries;
      q.remove(0);
      final change = diffWindow(loaded, planWindow(q));
      expect(change.stop, isTrue);
    });

    test('nothing loaded yet needs a rebuild', () {
      final change = diffWindow(<QueueEntry<String>>[], planWindow(_queue(['a'])));
      expect(change.rebuild, isTrue);
    });

    test('a matching window needs nothing', () {
      final q = _queue(['a', 'b', 'c']);
      final change = diffWindow(planWindow(q).entries, planWindow(q));
      expect(change.isNone, isTrue);
    });

    test('a jump to another item rebuilds', () {
      final q = _queue(['a', 'b', 'c']);
      final loaded = planWindow(q).entries;
      q.jump(2);
      expect(diffWindow(loaded, planWindow(q)).rebuild, isTrue);
    });

    test('play next swaps only the prefetched slot', () {
      final q = _queue(['a', 'b', 'c']);
      final loaded = planWindow(q).entries;
      q.insertNext('x');
      final change = diffWindow(loaded, planWindow(q));
      expect(change.rebuild, isFalse);
      expect(change.dropNext, isTrue);
      expect(change.appendNext, isTrue);
    });

    test('a shuffle toggle keeps the current song playing', () {
      final q = _queue(['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'], index: 3);
      final loaded = planWindow(q).entries;
      q.setShuffle(true, seed: 21);
      final change = diffWindow(loaded, planWindow(q));
      expect(change.rebuild, isFalse);
      expect(
        change.dropNext,
        !identical(planWindow(q).next, loaded[1]),
        reason: 'only a different next is swapped',
      );
    });

    test('removing the current song rebuilds', () {
      final q = _queue(['a', 'b', 'c']);
      final loaded = planWindow(q).entries;
      q.remove(0);
      expect(diffWindow(loaded, planWindow(q)).rebuild, isTrue);
    });

    test('removing the prefetched song drops it and prefetches the next', () {
      final q = _queue(['a', 'b', 'c']);
      final loaded = planWindow(q).entries;
      q.remove(1);
      final change = diffWindow(loaded, planWindow(q));
      expect(change.dropNext, isTrue);
      expect(change.appendNext, isTrue);
      expect(_item(planWindow(q).next), 'c');
    });

    test('a window with only the current item appends the next', () {
      final q = _queue(['a', 'b']);
      final change = diffWindow([q.entryAt(0)], planWindow(q));
      expect(change.appendNext, isTrue);
      expect(change.dropNext, isFalse);
    });

    test('repeat off at the end drops a stale next', () {
      final q = _queue(['a', 'b'], repeat: RepeatMode.all)..jump(1);
      final loaded = planWindow(q).entries;
      expect(_item(loaded[1]), 'a');
      q.setRepeat(RepeatMode.off);
      final change = diffWindow(loaded, planWindow(q));
      expect(change.dropNext, isTrue);
      expect(change.appendNext, isFalse);
    });

    test('after the gapless hand-off the next item is appended', () {
      final q = _queue(['a', 'b', 'c']);
      final before = planWindow(q).entries;
      // The player reached index 1: the queue advances and index 0 goes.
      q.jump(q.positionOf(before[1]));
      final change = diffWindow([before[1]], planWindow(q));
      expect(change.rebuild, isFalse);
      expect(change.appendNext, isTrue);
      expect(_item(planWindow(q).next), 'c');
    });

    test('appending to a finished queue gives it a next', () {
      final q = _queue(['a']);
      final loaded = planWindow(q).entries;
      expect(loaded, hasLength(1));
      q.addAllNew(['b', 'c']);
      final change = diffWindow(loaded, planWindow(q));
      expect(change.appendNext, isTrue);
      expect(_item(planWindow(q).next), 'b');
    });
  });
}
