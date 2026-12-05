import 'package:flutter_test/flutter_test.dart';
import 'package:octo/playback/queue_controller.dart';

QueueController<String> _queue(List<String> items, {int index = 0}) =>
    QueueController<String>(idOf: (s) => s)..setItems(items, index: index);

const _letters = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j'];

void main() {
  group('empty queue', () {
    test('has no current item and nowhere to go', () {
      final q = QueueController<String>(idOf: (s) => s);
      expect(q.isEmpty, isTrue);
      expect(q.index, -1);
      expect(q.current, isNull);
      expect(q.currentEntry, isNull);
      expect(q.remaining, 0);
      expect(q.nextIndex(), isNull);
      expect(q.nextIndex(auto: true), isNull);
      expect(q.previousIndex(), isNull);
    });

    test('setItems with an empty list empties the queue', () {
      final q = _queue(['a', 'b'])..setItems(const []);
      expect(q.isEmpty, isTrue);
      expect(q.index, -1);
    });

    test('clear keeps the shuffle mode', () {
      final q = _queue(['a', 'b'])
        ..setShuffle(true, seed: 1)
        ..clear();
      expect(q.isEmpty, isTrue);
      expect(q.shuffle, isTrue);
      q.setItems(['x', 'y', 'z'], index: 2);
      expect(q.current, 'z');
      expect(q.index, 0);
    });
  });

  group('setItems', () {
    test('makes the given index current', () {
      final q = _queue(['a', 'b', 'c'], index: 1);
      expect(q.current, 'b');
      expect(q.index, 1);
      expect(q.remaining, 1);
      expect(q.items, ['a', 'b', 'c']);
      expect(q.originalItems, ['a', 'b', 'c']);
      expect(q.order, [0, 1, 2]);
    });

    test('clamps an out of range index', () {
      expect(_queue(['a', 'b'], index: 9).current, 'b');
      expect(_queue(['a', 'b'], index: -3).current, 'a');
    });

    test('items is read only', () {
      final q = _queue(['a']);
      expect(() => q.items.add('b'), throwsUnsupportedError);
      expect(() => q.entries.clear(), throwsUnsupportedError);
    });

    test('the same song twice gets two distinct entries', () {
      final q = _queue(['a', 'a']);
      final entries = q.entries;
      expect(identical(entries[0], entries[1]), isFalse);
      expect(entries[0].serial, isNot(entries[1].serial));
      expect(q.positionOf(entries[1]), 1);
    });
  });

  group('next and previous', () {
    test('repeat off stops at both ends', () {
      final q = _queue(['a', 'b', 'c'], index: 2);
      expect(q.nextIndex(), isNull);
      expect(q.nextIndex(auto: true), isNull);
      q.jump(0);
      expect(q.previousIndex(), isNull);
      expect(q.nextIndex(), 1);
    });

    test('repeat all wraps both ways', () {
      final q = _queue(['a', 'b', 'c'], index: 2)..setRepeat(RepeatMode.all);
      expect(q.nextIndex(), 0);
      expect(q.nextIndex(auto: true), 0);
      q.jump(0);
      expect(q.previousIndex(), 2);
    });

    test('repeat all over one item comes back to it', () {
      final q = _queue(['a'])..setRepeat(RepeatMode.all);
      expect(q.nextIndex(), 0);
      expect(q.previousIndex(), 0);
    });

    test('repeat one replays when the item ends by itself', () {
      final q = _queue(['a', 'b', 'c'], index: 1)..setRepeat(RepeatMode.one);
      expect(q.nextIndex(auto: true), 1);
    });

    test('repeat one still moves on with a skip and wraps like all', () {
      final q = _queue(['a', 'b', 'c'], index: 1)..setRepeat(RepeatMode.one);
      expect(q.nextIndex(), 2);
      q.jump(2);
      expect(q.nextIndex(), 0);
      q.jump(0);
      expect(q.previousIndex(), 2);
    });

    test('nextAfter rejects positions outside the queue', () {
      final q = _queue(['a', 'b']);
      expect(q.nextAfter(-1), isNull);
      expect(q.nextAfter(2), isNull);
      expect(q.nextAfter(0), 1);
    });

    test('cycleRepeat goes off, all, one, off', () {
      final q = _queue(['a']);
      expect(q.repeat, RepeatMode.off);
      expect(q.cycleRepeat(), RepeatMode.all);
      expect(q.cycleRepeat(), RepeatMode.one);
      expect(q.cycleRepeat(), RepeatMode.off);
      expect(q.repeat, RepeatMode.off);
    });

    test('remaining counts the items after the current one', () {
      final q = _queue(['a', 'b', 'c', 'd'], index: 1);
      expect(q.remaining, 2);
      q.setRepeat(RepeatMode.all);
      expect(q.remaining, 2, reason: 'repeat does not change it');
    });
  });

  group('jump', () {
    test('makes a position current', () {
      final q = _queue(['a', 'b', 'c'])..jump(2);
      expect(q.current, 'c');
    });

    test('rejects positions outside the queue', () {
      final q = _queue(['a', 'b']);
      expect(() => q.jump(2), throwsRangeError);
      expect(() => q.jump(-1), throwsRangeError);
    });
  });

  group('shuffle', () {
    test('keeps the current item current and first', () {
      final q = _queue(_letters, index: 4)..setShuffle(true, seed: 7);
      expect(q.shuffle, isTrue);
      expect(q.current, 'e');
      expect(q.index, 0);
      expect(q.items.first, 'e');
      expect(q.remaining, _letters.length - 1);
    });

    test('is a permutation of the whole queue', () {
      final q = _queue(_letters, index: 4)..setShuffle(true, seed: 7);
      expect(q.items.toSet(), _letters.toSet());
      expect(q.items.length, _letters.length);
      expect(q.originalItems, _letters, reason: 'queued order is kept');
      expect([for (final i in q.order) _letters[i]], q.items);
    });

    test('the same seed gives the same order', () {
      final a = _queue(_letters, index: 2)..setShuffle(true, seed: 42);
      final b = _queue(_letters, index: 2)..setShuffle(true, seed: 42);
      expect(a.items, b.items);
    });

    test('a seed actually reorders the rest', () {
      final q = _queue(_letters)..setShuffle(true, seed: 42);
      expect(q.items, isNot(_letters));
    });

    test('turning it off goes back to the queued order at the same item', () {
      final q = _queue(_letters, index: 4)..setShuffle(true, seed: 3);
      q.jump(5);
      final playing = q.current;
      q.setShuffle(false);
      expect(q.shuffle, isFalse);
      expect(q.items, _letters);
      expect(q.current, playing);
      expect(q.index, _letters.indexOf(playing!));
    });

    test('turning it on twice keeps the first order', () {
      final q = _queue(_letters)..setShuffle(true, seed: 3);
      final first = q.items;
      q.setShuffle(true, seed: 99);
      expect(q.items, first);
    });

    test('previous at the start of the shuffled order respects repeat', () {
      final q = _queue(_letters, index: 6)..setShuffle(true, seed: 5);
      expect(q.previousIndex(), isNull);
      q.setRepeat(RepeatMode.all);
      expect(q.previousIndex(), _letters.length - 1);
    });

    test('next follows the shuffled order and wraps with repeat all', () {
      final q = _queue(_letters)..setShuffle(true, seed: 11);
      final order = q.items;
      expect(q.entryAt(q.nextIndex()!).item, order[1]);
      q.jump(order.length - 1);
      expect(q.nextIndex(), isNull);
      q.setRepeat(RepeatMode.all);
      expect(q.nextIndex(), 0);
      expect(q.entryAt(0).item, order.first);
    });

    test('setItems while shuffled puts the tapped item first', () {
      final q = QueueController<String>(idOf: (s) => s)
        ..setShuffle(true, seed: 1)
        ..setItems(_letters, index: 8);
      expect(q.current, 'i');
      expect(q.index, 0);
      expect(q.items.toSet(), _letters.toSet());
    });

    test('shuffling an empty queue is harmless', () {
      final q = QueueController<String>(idOf: (s) => s)
        ..setShuffle(true, seed: 1);
      expect(q.index, -1);
      expect(q.add('a'), isTrue);
      expect(q.current, 'a');
      q.setShuffle(false);
      expect(q.items, ['a']);
    });
  });

  group('duplicate guard', () {
    test('adding the same song twice in a row adds it once', () {
      final q = _queue(['a', 'b']);
      expect(q.add('c'), isTrue);
      expect(q.add('c'), isFalse);
      expect(q.items, ['a', 'b', 'c']);
    });

    test('the same song can come back after something else', () {
      final q = _queue(['a']);
      expect(q.add('b'), isTrue);
      expect(q.add('a'), isTrue);
      expect(q.items, ['a', 'b', 'a']);
    });

    test('play next twice with the same song inserts it once', () {
      final q = _queue(['a', 'b', 'c']);
      expect(q.insertNext('x'), isTrue);
      expect(q.insertNext('x'), isFalse);
      expect(q.items, ['a', 'x', 'b', 'c']);
    });

    test('play next is refused when that song is already next', () {
      final q = _queue(['a', 'b', 'c']);
      expect(q.insertNext('b'), isFalse);
      expect(q.items, ['a', 'b', 'c']);
    });

    test('play next with the playing song queues it again', () {
      final q = _queue(['a', 'b']);
      expect(q.insertNext('a'), isTrue);
      expect(q.items, ['a', 'a', 'b']);
      expect(q.index, 0);
    });

    test('the guard compares ids, not instances', () {
      final q = QueueController<(String, int)>(idOf: (s) => s.$1)
        ..setItems([('a', 1)]);
      expect(q.add(('b', 1)), isTrue);
      expect(q.add(('b', 2)), isFalse);
    });

    test('add and play next on an empty queue make the item current', () {
      final q = QueueController<String>(idOf: (s) => s);
      expect(q.add('a'), isTrue);
      expect(q.current, 'a');
      final p = QueueController<String>(idOf: (s) => s);
      expect(p.insertNext('b'), isTrue);
      expect(p.current, 'b');
    });

    test('addAllNew skips queued ids and repeats within the batch', () {
      final q = _queue(['a', 'b']);
      expect(q.addAllNew(['b', 'c', 'c', 'd', 'a']), 2);
      expect(q.items, ['a', 'b', 'c', 'd']);
      expect(q.addAllNew(['a', 'd']), 0);
    });

    test('addAllNew on an empty queue makes the first item current', () {
      final q = QueueController<String>(idOf: (s) => s);
      expect(q.addAllNew(['a', 'b']), 2);
      expect(q.current, 'a');
    });
  });

  group('insert and append while shuffled', () {
    test('play next comes right after the current item in both orders', () {
      final q = _queue(_letters, index: 3)..setShuffle(true, seed: 2);
      expect(q.insertNext('x'), isTrue);
      expect(q.items[1], 'x');
      q.setShuffle(false);
      expect(q.items.indexOf('x'), q.items.indexOf('d') + 1);
      expect(q.current, 'd');
    });

    test('add goes to the end of both orders', () {
      final q = _queue(_letters)..setShuffle(true, seed: 2);
      expect(q.add('x'), isTrue);
      expect(q.items.last, 'x');
      expect(q.originalItems.last, 'x');
    });

    test('addAllNew appends behind everything already shuffled', () {
      final q = _queue(_letters)..setShuffle(true, seed: 2);
      final before = q.items;
      expect(q.addAllNew(['x', 'y', 'z']), 3);
      expect(q.items.sublist(0, before.length), before);
      expect(q.items.sublist(before.length).toSet(), {'x', 'y', 'z'});
      expect(q.originalItems.sublist(_letters.length), ['x', 'y', 'z']);
    });
  });

  group('remove', () {
    test('before the current item shifts the index', () {
      final q = _queue(['a', 'b', 'c', 'd'], index: 2);
      expect(q.remove(0), 'a');
      expect(q.current, 'c');
      expect(q.index, 1);
    });

    test('after the current item keeps the index', () {
      final q = _queue(['a', 'b', 'c', 'd'], index: 1);
      expect(q.remove(3), 'd');
      expect(q.current, 'b');
      expect(q.index, 1);
    });

    test('the current item makes the next one current', () {
      final q = _queue(['a', 'b', 'c'], index: 1);
      expect(q.remove(1), 'b');
      expect(q.current, 'c');
      expect(q.index, 1);
    });

    test('the current last item makes the new last one current', () {
      final q = _queue(['a', 'b', 'c'], index: 2);
      q.remove(2);
      expect(q.current, 'b');
      expect(q.index, 1);
    });

    test('the only item empties the queue', () {
      final q = _queue(['a']);
      q.remove(0);
      expect(q.isEmpty, isTrue);
      expect(q.index, -1);
      expect(q.current, isNull);
    });

    test('while shuffled removes the item from the queued order too', () {
      final q = _queue(_letters, index: 0)..setShuffle(true, seed: 9);
      final victim = q.items[3];
      expect(q.remove(3), victim);
      expect(q.items, isNot(contains(victim)));
      q.setShuffle(false);
      expect(q.items, [
        for (final l in _letters)
          if (l != victim) l,
      ]);
      expect(q.current, 'a');
    });

    test('removes the right copy of a song queued twice', () {
      final q = _queue(['a', 'b', 'a'], index: 2);
      final current = q.currentEntry;
      q.remove(0);
      expect(identical(q.currentEntry, current), isTrue);
      expect(q.index, 1);
    });

    test('rejects positions outside the queue', () {
      final q = _queue(['a']);
      expect(() => q.remove(1), throwsRangeError);
    });
  });

  group('move', () {
    test('moving the current item keeps it current', () {
      final q = _queue(['a', 'b', 'c', 'd'], index: 1);
      q.move(1, 3);
      expect(q.items, ['a', 'c', 'd', 'b']);
      expect(q.current, 'b');
      expect(q.index, 3);
    });

    test('moving an earlier item past the current one shifts it back', () {
      final q = _queue(['a', 'b', 'c', 'd'], index: 2);
      q.move(0, 3);
      expect(q.items, ['b', 'c', 'd', 'a']);
      expect(q.current, 'c');
      expect(q.index, 1);
    });

    test('moving a later item before the current one shifts it forward', () {
      final q = _queue(['a', 'b', 'c', 'd'], index: 1);
      q.move(3, 0);
      expect(q.items, ['d', 'a', 'b', 'c']);
      expect(q.current, 'b');
      expect(q.index, 2);
    });

    test('moving a later item onto the current spot shifts it forward', () {
      final q = _queue(['a', 'b', 'c', 'd'], index: 1);
      q.move(3, 1);
      expect(q.items, ['a', 'd', 'b', 'c']);
      expect(q.current, 'b');
      expect(q.index, 2);
    });

    test('moving within the upcoming items leaves the index alone', () {
      final q = _queue(['a', 'b', 'c', 'd'], index: 0);
      q.move(1, 3);
      expect(q.items, ['a', 'c', 'd', 'b']);
      expect(q.index, 0);
      expect(q.nextIndex(), 1);
      expect(q.entryAt(1).item, 'c');
    });

    test('moving to the same place changes nothing', () {
      final q = _queue(['a', 'b', 'c'], index: 1)..move(2, 2);
      expect(q.items, ['a', 'b', 'c']);
      expect(q.index, 1);
    });

    test('while shuffled only the shuffled order changes', () {
      final q = _queue(_letters, index: 0)..setShuffle(true, seed: 4);
      final moved = q.items[5];
      q.move(5, 1);
      expect(q.items[1], moved);
      expect(q.current, 'a');
      expect(q.originalItems, _letters);
    });

    test('rejects positions outside the queue', () {
      final q = _queue(['a', 'b']);
      expect(() => q.move(0, 2), throwsRangeError);
      expect(() => q.move(-1, 0), throwsRangeError);
    });
  });
}
