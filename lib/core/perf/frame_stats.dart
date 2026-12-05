import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Logs frame build and raster times to logcat every 2 seconds while frames are being drawn, as
/// `OCTO_FRAMES n=.. build p50/p90/p99 raster p50/p90/p99 slow=..%`. Read it with
/// `adb logcat -s flutter` while scrolling. Off in release builds.
class FrameStats {
  FrameStats._();

  static final _build = <double>[];
  static final _raster = <double>[];
  static DateTime _last = DateTime.now();
  static double _budgetMs = 1000 / 60;

  static void start() {
    if (kReleaseMode) return;
    final display = PlatformDispatcher.instance.displays.firstOrNull;
    if (display != null && display.refreshRate > 0) _budgetMs = 1000 / display.refreshRate;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  static void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      _build.add(t.buildDuration.inMicroseconds / 1000);
      _raster.add(t.rasterDuration.inMicroseconds / 1000);
    }
    final now = DateTime.now();
    if (now.difference(_last).inMilliseconds < 2000 || _build.length < 20) return;
    _last = now;
    final b = [..._build]..sort();
    final r = [..._raster]..sort();
    double p(List<double> l, double q) => l[((l.length - 1) * q).round()];
    var slow = 0;
    for (var i = 0; i < _build.length; i++) {
      if (_build[i] > _budgetMs || _raster[i] > _budgetMs) slow++;
    }
    // ignore: avoid_print
    print('OCTO_FRAMES n=${b.length} budget=${_budgetMs.toStringAsFixed(1)} '
        'build ${p(b, .5).toStringAsFixed(1)}/${p(b, .9).toStringAsFixed(1)}/${p(b, .99).toStringAsFixed(1)} '
        'raster ${p(r, .5).toStringAsFixed(1)}/${p(r, .9).toStringAsFixed(1)}/${p(r, .99).toStringAsFixed(1)} '
        'slow=${(100 * slow / b.length).toStringAsFixed(0)}%');
    _build.clear();
    _raster.clear();
  }
}
