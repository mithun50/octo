/// The play queue (design.md section 10.1): items, current position,
/// shuffle order, repeat mode and the duplicate guard.
///
/// Pure Dart, no plugins. Every index in the public API is a position in
/// play order: the shuffled order while shuffle is on, the queued order
/// otherwise. That is the order the queue page shows, so a row index from
/// the UI can be passed straight to [QueueController.remove],
/// [QueueController.move] and [QueueController.jump].
library;

import 'dart:math';

/// Repeat mode of the queue.
///
/// - [off]: stop after the last item.
/// - [all]: wrap from the last item to the first.
/// - [one]: when an item ends, play it again. A skip still moves on, and
///   wraps like [all] (the mode is reached by cycling past [all]).
enum RepeatMode { off, all, one }

/// One slot in the queue.
///
/// The same song can sit in the queue twice, so the player window tracks
/// entries, not items. Entries compare by identity.
final class QueueEntry<T> {
  QueueEntry._(this.item, this.serial);

  final T item;

  /// Unique within its controller and increasing in insertion order.
  final int serial;

  @override
  String toString() => 'QueueEntry#$serial($item)';
}

class QueueController<T> {
  /// [idOf] gives the identity the duplicate guards compare (the video id
  /// for songs). [random] drives shuffles that are not given a seed.
  QueueController({required this._idOf, Random? random})
    : _random = random ?? Random();

  final String Function(T item) _idOf;
  final Random _random;
  int _nextSerial = 0;

  /// Entries in the order they were queued.
  List<QueueEntry<T>> _natural = [];

  /// Entries in shuffled order; null while shuffle is off.
  List<QueueEntry<T>>? _shuffled;

  /// Position of the current entry in [_play], or -1 when empty.
  int _index = -1;
  RepeatMode _repeat = RepeatMode.off;

  List<QueueEntry<T>> get _play => _shuffled ?? _natural;

  int get length => _natural.length;
  bool get isEmpty => _natural.isEmpty;
  bool get isNotEmpty => _natural.isNotEmpty;

  /// Items in play order.
  List<T> get items => List.unmodifiable([for (final e in _play) e.item]);

  /// Entries in play order.
  List<QueueEntry<T>> get entries => List.unmodifiable(_play);

  /// Items in the order they were queued, ignoring shuffle.
  List<T> get originalItems =>
      List.unmodifiable([for (final e in _natural) e.item]);

  /// For each play position, the index of its item in [originalItems].
  /// The identity permutation while shuffle is off.
  List<int> get order => [for (final e in _play) _natural.indexOf(e)];

  /// Position of the current item in play order, or -1 when empty.
  int get index => _index;

  QueueEntry<T>? get currentEntry => _index < 0 ? null : _play[_index];
  T? get current => currentEntry?.item;

  bool get shuffle => _shuffled != null;
  RepeatMode get repeat => _repeat;

  /// How many items follow the current one in play order (repeat ignored).
  int get remaining => _index < 0 ? 0 : _play.length - 1 - _index;

  QueueEntry<T> entryAt(int position) => _play[position];

  /// Play position of [entry], or -1 when it is no longer queued.
  int positionOf(QueueEntry<T> entry) => _play.indexOf(entry);

  /// Replaces the queue. [index] is an index into [items]; that item becomes
  /// current. While shuffle is on, the rest is shuffled behind it.
  void setItems(List<T> items, {int index = 0}) {
    _natural = [for (final item in items) _entry(item)];
    if (_natural.isEmpty) {
      _index = -1;
      if (_shuffled != null) _shuffled = [];
      return;
    }
    final start = index.clamp(0, _natural.length - 1);
    if (_shuffled != null) {
      _shuffled = _shuffledAround(_natural[start], _random);
      _index = 0;
    } else {
      _index = start;
    }
  }

  void clear() => setItems(const []);

  /// Turns shuffle on or off. Turning it on keeps the current item current
  /// and puts it first, followed by a permutation of the others drawn from
  /// `Random(seed)` (or the controller's generator without a seed). Turning
  /// it off returns to the queued order at the current item.
  void setShuffle(bool enabled, {int? seed}) {
    if (enabled == shuffle) return;
    final cur = currentEntry;
    if (enabled) {
      _shuffled = _shuffledAround(cur, seed == null ? _random : Random(seed));
      _index = cur == null ? -1 : 0;
    } else {
      _shuffled = null;
      _index = cur == null ? -1 : _natural.indexOf(cur);
    }
  }

  List<QueueEntry<T>> _shuffledAround(QueueEntry<T>? first, Random random) {
    final rest = [
      for (final e in _natural)
        if (!identical(e, first)) e,
    ]..shuffle(random);
    return [?first, ...rest];
  }

  void setRepeat(RepeatMode mode) => _repeat = mode;

  /// off, then all, then one, then off again. Returns the new mode.
  RepeatMode cycleRepeat() => _repeat = switch (_repeat) {
    RepeatMode.off => RepeatMode.all,
    RepeatMode.all => RepeatMode.one,
    RepeatMode.one => RepeatMode.off,
  };

  /// The position after the current one. See [nextAfter].
  int? nextIndex({bool auto = false}) => nextAfter(_index, auto: auto);

  /// The position that follows [position], or null at the end of the queue.
  ///
  /// [auto] is true when the item at [position] ended by itself: repeat one
  /// then plays it again. Otherwise (a skip) repeat one wraps like repeat
  /// all.
  int? nextAfter(int position, {bool auto = false}) {
    final n = _play.length;
    if (position < 0 || position >= n) return null;
    if (auto && _repeat == RepeatMode.one) return position;
    if (position + 1 < n) return position + 1;
    return _repeat == RepeatMode.off ? null : 0;
  }

  /// The position before the current one; wraps to the last item unless
  /// repeat is off.
  int? previousIndex() {
    if (_index < 0) return null;
    if (_index > 0) return _index - 1;
    return _repeat == RepeatMode.off ? null : _play.length - 1;
  }

  /// Makes [position] current.
  void jump(int position) {
    RangeError.checkValidIndex(position, _play, 'position');
    _index = position;
  }

  /// Queues [item] right after the current one ("play next"). Returns false,
  /// changing nothing, when the item already in that spot has the same id,
  /// so repeated taps do not stack copies.
  bool insertNext(T item) {
    final at = _index + 1;
    if (at < _play.length && _idOf(_play[at].item) == _idOf(item)) {
      return false;
    }
    final cur = currentEntry;
    final entry = _entry(item);
    final shuffled = _shuffled;
    if (shuffled != null) {
      shuffled.insert(at, entry);
      _natural.insert(cur == null ? 0 : _natural.indexOf(cur) + 1, entry);
    } else {
      _natural.insert(at, entry);
    }
    if (_index < 0) _index = 0;
    return true;
  }

  /// Appends [item] ("add to queue"). Returns false, changing nothing, when
  /// the last item already has the same id (Requirement 7.5).
  bool add(T item) {
    if (_play.isNotEmpty && _idOf(_play.last.item) == _idOf(item)) {
      return false;
    }
    final entry = _entry(item);
    _natural.add(entry);
    _shuffled?.add(entry);
    if (_index < 0) _index = 0;
    return true;
  }

  /// Appends the [items] whose ids are not queued yet (the infinite queue).
  /// While shuffle is on they are shuffled among themselves at the end.
  /// Returns how many were added.
  int addAllNew(Iterable<T> items) {
    final known = {for (final e in _natural) _idOf(e.item)};
    final added = [
      for (final item in items)
        if (known.add(_idOf(item))) _entry(item),
    ];
    if (added.isEmpty) return 0;
    _natural.addAll(added);
    _shuffled?.addAll([...added]..shuffle(_random));
    if (_index < 0) _index = 0;
    return added.length;
  }

  /// Removes the item at [position] and returns it. Removing the current
  /// item makes the next one current, or the new last one when it was last.
  T remove(int position) {
    final list = _play;
    RangeError.checkValidIndex(position, list, 'position');
    final entry = list.removeAt(position);
    if (_shuffled != null) _natural.remove(entry);
    if (list.isEmpty) {
      _index = -1;
    } else if (position < _index) {
      _index--;
    } else if (_index >= list.length) {
      _index = list.length - 1;
    }
    return entry.item;
  }

  /// Moves the item at [from] so that it ends up at [to] (both positions in
  /// the list before the move, like `removeAt` then `insert`). The current
  /// item stays current. While shuffle is on only the shuffled order changes.
  void move(int from, int to) {
    final list = _play;
    RangeError.checkValidIndex(from, list, 'from');
    RangeError.checkValidIndex(to, list, 'to');
    if (from == to) return;
    list.insert(to, list.removeAt(from));
    if (_index == from) {
      _index = to;
    } else if (from < _index && to >= _index) {
      _index--;
    } else if (from > _index && to <= _index) {
      _index++;
    }
  }

  QueueEntry<T> _entry(T item) => QueueEntry._(item, _nextSerial++);
}
