import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/network_monitor.dart';

import 'fixture_transport.dart';

const _ms = Duration(milliseconds: 5);

void main() {
  test('starts online and never probes while nothing failed', () async {
    var probes = 0;
    final m = NetworkMonitor(probe: () async => ++probes > 0, probeDelays: const [_ms]);
    final sub = m.changes.listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(m.offline, isFalse);
    expect(probes, 0);
    await sub.cancel();
    await m.dispose();
  });

  test('after a reported failure it probes until the connection answers, then says so', () async {
    final answers = [false, false, true];
    var probes = 0;
    final m = NetworkMonitor(probe: () async => answers[probes++], probeDelays: const [_ms]);
    final events = <bool>[];
    final back = Completer<void>();
    final sub = m.changes.listen((online) {
      events.add(online);
      if (online) back.complete();
    });
    m.reportOffline();
    expect(m.offline, isTrue);
    await back.future.timeout(const Duration(seconds: 2));
    expect(events, [false, true]);
    expect(probes, 3);
    expect(m.offline, isFalse);
    await sub.cancel();
    await m.dispose();
  });

  test('does not probe while nobody listens', () async {
    var probes = 0;
    final m = NetworkMonitor(
      probe: () async {
        probes++;
        return true;
      },
      probeDelays: const [_ms],
    );
    m.reportOffline();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(probes, 0);
    expect(m.offline, isTrue);
    final sub = m.changes.listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(probes, 1);
    expect(m.offline, isFalse);
    await sub.cancel();
    await m.dispose();
  });

  test('the pause grows while the probe keeps failing', () async {
    var probes = 0;
    final m = NetworkMonitor(
      probe: () async {
        probes++;
        return false;
      },
      probeDelays: const [Duration(milliseconds: 10), Duration(milliseconds: 400)],
    );
    final sub = m.changes.listen((_) {});
    m.reportOffline();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    // the first probe after 10 ms, the next one not before 410 ms
    expect(probes, 1);
    await sub.cancel();
    await m.dispose();
  });

  test('reportOnline ends an offline spell at once', () async {
    final m = NetworkMonitor();
    final events = <bool>[];
    final sub = m.changes.listen(events.add);
    m.reportOffline();
    m.reportOffline();
    m.reportOnline();
    await Future<void>.delayed(Duration.zero);
    expect(events, [false, true]);
    expect(m.offline, isFalse);
    await sub.cancel();
    await m.dispose();
  });

  test('youTubeProbe counts any HTTP answer as connected and a transport failure as not', () async {
    final up = FixtureTransport({
      'generate_204': [204],
    });
    expect(await youTubeProbe(dio: up.dio)(), isTrue);
    expect(up.requests.single.uri.toString(), 'https://music.youtube.com/generate_204');
    final down = FixtureTransport({
      'generate_204': [DioExceptionType.connectionError],
    });
    expect(await youTubeProbe(dio: down.dio)(), isFalse);
  });
}
