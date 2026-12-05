import 'package:flutter_test/flutter_test.dart';
import 'package:octo/playback/playback_providers.dart';

/// Records what the UI asked the player to do.
class FakeActions extends Fake implements PlayerActions {
  final calls = <String>[];

  @override
  Future<void> toggle() async => calls.add('toggle');
  @override
  Future<void> next() async => calls.add('next');
  @override
  Future<void> previous() async => calls.add('previous');
  @override
  Future<void> seek(Duration position) async => calls.add('seek ${position.inSeconds}');
  @override
  Future<void> skipTo(int index) async => calls.add('skipTo $index');
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  Future<void> setShuffle(bool enabled) async => calls.add('shuffle $enabled');
  @override
  Future<RepeatMode> cycleRepeat() async {
    calls.add('repeat');
    return RepeatMode.all;
  }

  @override
  Future<void> remove(int index) async => calls.add('remove $index');
  @override
  Future<void> move(int from, int to) async => calls.add('move $from $to');
}
