import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/network_monitor.dart';
import 'package:octo/music/resolver/stream_resolver.dart';
import 'package:octo/playback/audio_handler.dart';
import 'package:octo/playback/playback_messages.dart';
import 'package:octo/playback/playback_rules.dart';

import 'fake_audio_player.dart';

/// The handler on a fake player and resolver, with a network monitor whose probe answers
/// [online], and every failure wait shortened to milliseconds.
class _Rig {
  _Rig(
    Map<String, List<Object>> script, {
    this.online = true,
    Duration waitLimit = const Duration(seconds: 5),
    Duration budgetReset = const Duration(seconds: 5),
  }) : resolver = FakeResolver(script) {
    network = NetworkMonitor(probe: () async => online, probeDelays: const [Duration(milliseconds: 10)]);
    handler = OctoAudioHandler(
      resolver: resolver,
      repo: unusedRepository(),
      network: network,
      createPlayer: () => player,
      timings: FailureTimings(
        retryDelay: (_) => const Duration(milliseconds: 20),
        waitLimit: waitLimit,
        budgetReset: budgetReset,
      ),
    )..infiniteQueue = false;
    _sub = handler.errors.listen(errors.add);
  }

  final player = FakeAudioPlayer();
  final FakeResolver resolver;
  late final NetworkMonitor network;
  late final OctoAudioHandler handler;
  final errors = <PlaybackError>[];
  late final StreamSubscription<PlaybackError> _sub;
  bool online;

  String get logText => resolver.log.map((e) => '${e.level} ${e.message}').join('\n');

  Future<void> dispose() async {
    await _sub.cancel();
    await handler.dispose();
    await network.dispose();
  }
}

/// Lets the handler's async work run.
Future<void> _settle([Duration wait = const Duration(milliseconds: 30)]) => Future<void>.delayed(wait);

/// Waits until [done] holds, failing after [timeout].
Future<void> _until(bool Function() done, {Duration timeout = const Duration(seconds: 3)}) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > timeout) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

const _unavailable = Unavailable(['visionOS: UNPLAYABLE (Video unavailable)', 'iPadOS: HTTP 403']);

void main() {
  test('a song that fails is told in plain words, the detail goes to the log, the next one plays', () async {
    final rig = _Rig({
      'a': [_unavailable],
    });
    await rig.handler.playSongs([song('a'), song('b')]);
    await _settle();

    expect(rig.resolver.calls, ['a', 'b']);
    expect(rig.player.urls.first, contains('/b'));
    expect(rig.handler.nowPlaying.index, 1);
    expect(rig.errors.single.message, 'YouTube wouldn\'t stream "Song a". Playing the next song.');
    expect(rig.errors.single.fatal, isFalse);
    expect(rig.logText, contains('UNPLAYABLE (Video unavailable)'));
    expect(rig.logText, contains('iPadOS: HTTP 403'));
    await rig.dispose();
  });

  test('stops after 5 songs in a row fail; the queue and its position stay', () async {
    final ids = ['a', 'b', 'c', 'd', 'e', 'f', 'g'];
    final rig = _Rig({
      for (final id in ids) id: [_unavailable],
    });
    await rig.handler.playSongs([for (final id in ids) song(id)]);
    await _settle();

    expect(rig.resolver.calls, ['a', 'b', 'c', 'd', 'e']);
    expect(rig.errors.where((e) => !e.fatal), hasLength(4));
    expect(rig.errors.last.fatal, isTrue);
    expect(rig.errors.last.message, stoppedAfterFailuresMessage(5));
    final now = rig.handler.nowPlaying;
    expect(now.queue.map((s) => s.id), ids);
    expect(now.index, 4);
    expect(now.playing, isFalse);
    expect(rig.handler.playbackState.value.processingState, AudioProcessingState.error);
    await rig.dispose();
  });

  test('under repeat all a short queue that fails is not looped', () async {
    final rig = _Rig({
      'a': [_unavailable],
      'b': [_unavailable],
    });
    await rig.handler.setRepeat(RepeatMode.all);
    await rig.handler.playSongs([song('a'), song('b')]);
    await _settle();

    expect(rig.resolver.calls, ['a', 'b']);
    expect(rig.errors.last.message, nothingPlayableMessage);
    expect(rig.errors.last.fatal, isTrue);
    await rig.dispose();
  });

  test('a rate limit stops at once instead of asking for every song', () async {
    final rig = _Rig({
      'a': [const RateLimited(['visionOS: HTTP 429'])],
    });
    await rig.handler.playSongs([song('a'), song('b'), song('c')]);
    await _settle();

    expect(rig.resolver.calls, ['a']);
    expect(rig.errors.single.fatal, isTrue);
    expect(rig.errors.single.message, contains('limiting requests'));
    await rig.dispose();
  });

  test('a bot check stops at once: it is about the network, not the song', () async {
    final rig = _Rig({
      'a': [const BotCheck('x')],
    });
    await rig.handler.playSongs([song('a'), song('b'), song('c')]);
    await _settle();

    expect(rig.resolver.calls, ['a']);
    expect(rig.errors.single.fatal, isTrue);
    await rig.dispose();
  });

  test('a stream that keeps dropping on a dead connection waits instead of skipping', () async {
    final rig = _Rig({});
    await rig.handler.playSongs([song('a'), song('b')]);
    await _settle();
    for (var i = 0; i < maxRecoveriesPerSong; i++) {
      rig.player.emitError();
      await _settle();
    }
    rig.online = false;
    rig.player.positionValue = const Duration(seconds: 40);
    rig.player.emitError();
    await _settle();
    expect(rig.handler.nowPlaying.index, 0);
    expect(rig.handler.waitingForNetwork, isTrue);

    rig.online = true;
    await _until(() => !rig.handler.waitingForNetwork);
    await _settle();
    expect(rig.handler.nowPlaying.index, 0);
    expect(rig.player.loads.last.position, const Duration(seconds: 40));
    await rig.dispose();
  });

  test('offline: waits instead of skipping, and plays when the connection is back', () async {
    final rig = _Rig({
      'a': [const NetworkFailure('visionOS: no connection'), streamFor('a')],
    }, online: false);
    await rig.handler.playSongs([song('a'), song('b')]);
    await _settle();

    expect(rig.resolver.calls, ['a']);
    expect(rig.errors.single.message, offlineWaitMessage);
    expect(rig.handler.waitingForNetwork, isTrue);
    expect(rig.handler.nowPlaying.index, 0);

    // still offline: nothing is asked again and nothing is skipped
    await _settle(const Duration(milliseconds: 200));
    expect(rig.resolver.calls, ['a']);
    expect(rig.errors, hasLength(1));

    rig.online = true;
    await _until(() => rig.player.loads.isNotEmpty);
    expect(rig.resolver.calls.take(2), ['a', 'a']);
    expect(rig.player.loads.single.url, contains('/a'));
    expect(rig.player.playing, isTrue);
    expect(rig.handler.waitingForNetwork, isFalse);
    expect(rig.handler.nowPlaying.index, 0);
    expect(rig.errors, hasLength(1));
    await rig.dispose();
  });

  test('the connection dropping mid-song resumes at the same position', () async {
    final rig = _Rig({
      'a': [streamFor('a'), const NetworkFailure('visionOS: no connection'), streamFor('a', version: 2)],
    }, online: false);
    await rig.handler.playSongs([song('a'), song('b')]);
    await _settle();
    rig.player.positionValue = const Duration(seconds: 83);
    rig.player.emitError();
    await _settle();

    expect(rig.resolver.invalidated, ['a']);
    expect(rig.errors.single.message, offlineWaitMessage);
    expect(rig.handler.waitingForNetwork, isTrue);

    rig.online = true;
    await _until(() => rig.player.loads.length == 2);
    expect(rig.player.loads.last.url, 'https://media.invalid/a?v=2');
    expect(rig.player.loads.last.position, const Duration(seconds: 83));
    expect(rig.player.playing, isTrue);
    await rig.dispose();
  });

  test('an expired stream is fetched again and continues where it was, without a toast', () async {
    final rig = _Rig({
      'a': [streamFor('a'), streamFor('a', version: 2)],
    });
    await rig.handler.playSongs([song('a'), song('b')]);
    await _settle();
    rig.player.positionValue = const Duration(seconds: 95);
    rig.player.emitError(code: 0, message: 'Source error');
    await _settle();

    expect(rig.resolver.invalidated, ['a']);
    expect(rig.player.loads.last.url, 'https://media.invalid/a?v=2');
    expect(rig.player.loads.last.position, const Duration(seconds: 95));
    expect(rig.handler.nowPlaying.index, 0);
    expect(rig.errors, isEmpty);
    expect(rig.logText, contains('Fetching a fresh stream for a (1/3)'));
    await rig.dispose();
  });

  test('a stream that keeps failing is fetched 3 times, then skipped with a plain toast', () async {
    final rig = _Rig({});
    await rig.handler.playSongs([song('a'), song('b')]);
    await _settle();
    for (var i = 0; i < maxRecoveriesPerSong; i++) {
      rig.player.emitError();
      await _settle();
    }
    expect(rig.resolver.invalidated, ['a', 'a', 'a']);
    expect(rig.errors, isEmpty);

    rig.player.emitError();
    await _settle();
    expect(rig.handler.nowPlaying.index, 1);
    expect(rig.errors.single.message, 'Couldn\'t play "Song a": its stream stopped working. Playing the next song.');
    await rig.dispose();
  });

  test('a song that played on long enough gets its retries back', () async {
    final rig = _Rig({}, budgetReset: const Duration(milliseconds: 150));
    await rig.handler.playSongs([song('a'), song('b')]);
    await _settle();
    for (var i = 0; i < maxRecoveriesPerSong; i++) {
      rig.player.emitError();
      await _settle();
    }
    await _settle(const Duration(milliseconds: 200));
    rig.player.emitError();
    await _settle();
    expect(rig.resolver.invalidated, hasLength(4));
    expect(rig.handler.nowPlaying.index, 0);
    expect(rig.errors, isEmpty);
    await rig.dispose();
  });

  test('pressing play while waiting tries again at once', () async {
    final rig = _Rig({
      'a': [const NetworkFailure('x'), const NetworkFailure('x'), streamFor('a')],
    }, online: false);
    await rig.handler.playSongs([song('a')]);
    await _settle();
    expect(rig.errors.single.message, offlineWaitMessage);

    await rig.handler.play();
    await _settle();
    expect(rig.resolver.calls, ['a', 'a']);
    // asked by the user, so it says again that it is waiting
    expect(rig.errors, hasLength(2));

    await rig.handler.play();
    await _settle();
    expect(rig.player.loads.single.url, contains('/a'));
    expect(rig.handler.waitingForNetwork, isFalse);
    await rig.dispose();
  });

  test('offline too long: stops waiting, says so, and starts nothing by itself', () async {
    final rig = _Rig({
      'a': [const NetworkFailure('x')],
    }, online: false, waitLimit: const Duration(milliseconds: 150));
    await rig.handler.playSongs([song('a')]);
    await _until(() => rig.errors.length == 2);

    expect(rig.handler.waitingForNetwork, isFalse);
    expect(rig.errors.last.message, offlineGaveUpMessage);
    expect(rig.errors.last.fatal, isTrue);
    rig.online = true;
    await _settle(const Duration(milliseconds: 100));
    expect(rig.resolver.calls, ['a']);
    await rig.dispose();
  });
}
