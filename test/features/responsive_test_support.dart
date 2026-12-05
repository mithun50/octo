import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/design/artwork_color.dart';
import 'package:octo/core/design/theme.dart';
import 'package:octo/features/music/widgets/accent.dart';
import 'package:octo/features/music/widgets/art.dart';
import 'package:octo/library/library_store.dart';
import 'package:octo/music/music_providers.dart';
import 'package:octo/playback/playback_providers.dart';

import 'music/music_test_support.dart';

/// One screen of the size matrix, in logical pixels.
class ScreenSize {
  const ScreenSize(
    this.name,
    this.width,
    this.height, {
    required this.dpr,
    this.textScale = 1,
    this.padding = const EdgeInsets.only(top: 24, bottom: 16),
  });

  final String name;
  final double width;
  final double height;
  final double dpr;
  final double textScale;

  /// The system bars, in logical pixels.
  final EdgeInsets padding;

  Size get size => Size(width, height);
  bool get isLandscape => width > height;

  /// Wide enough for the large screen layouts (side by side player, capped content).
  bool get isWide => width > height && width >= 600;

  String get label =>
      '$name ${width.round()}x${height.round()}${textScale == 1 ? '' : ' text x$textScale'}';

  @override
  String toString() => label;
}

const smallPhone = ScreenSize('small phone', 320, 568, dpr: 2);
const compactPhone = ScreenSize('compact phone', 360, 640, dpr: 3);

/// The owner's phone (1080x2400 at 2.625).
const referencePhone = ScreenSize('reference phone', 411, 914, dpr: 2.625);
const phoneLandscape = ScreenSize('phone landscape', 914, 411, dpr: 2.625);
const foldable = ScreenSize('foldable', 673, 841, dpr: 2.625);
const tabletPortrait = ScreenSize('tablet portrait', 800, 1280, dpr: 2);
const tabletLandscape = ScreenSize('tablet landscape', 1280, 800, dpr: 2);
const desktop = ScreenSize('desktop', 1440, 900, dpr: 1, padding: EdgeInsets.zero);
const smallPhoneLargeText = ScreenSize('small phone', 320, 568, dpr: 2, textScale: 1.3);

/// Not in [screenSizes]: the small phone turned on its side, for the pages that turn to
/// landscape by themselves (the video player).
const smallPhoneLandscape = ScreenSize('small phone landscape', 568, 320, dpr: 2, padding: EdgeInsets.only(bottom: 16));

/// Every size the screens are checked at.
const screenSizes = <ScreenSize>[
  smallPhone,
  compactPhone,
  referencePhone,
  phoneLandscape,
  foldable,
  tabletPortrait,
  tabletLandscape,
  desktop,
  smallPhoneLargeText,
];

/// Sets the test view to [size] (surface, pixel ratio, system bars and text scale). The view
/// and the text scale go back to the defaults when the test ends.
void useScreenSize(WidgetTester tester, ScreenSize size) {
  tester.view.physicalSize = size.size * size.dpr;
  tester.view.devicePixelRatio = size.dpr;
  tester.view.padding = FakeViewPadding(
    left: size.padding.left * size.dpr,
    top: size.padding.top * size.dpr,
    right: size.padding.right * size.dpr,
    bottom: size.padding.bottom * size.dpr,
  );
  tester.platformDispatcher.textScaleFactorTestValue = size.textScale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

/// Collects layout problems (RenderFlex overflow and every other Flutter error, plus uncaught
/// exceptions) while a screen is checked, so one run reports all of them with where they came
/// from instead of stopping at the first.
class LayoutProbe {
  LayoutProbe(this.tester) {
    _previous = FlutterError.onError;
    FlutterError.onError = (details) => _errors.add(details);
  }

  final WidgetTester tester;
  final _errors = <FlutterErrorDetails>[];

  /// What went wrong, each with the steps that showed it, in the order first seen.
  final problems = <String, List<String>>{};
  FlutterExceptionHandler? _previous;
  bool _closed = false;

  /// Files away what went wrong since the last check, labelled [where].
  void check(String where) {
    _dump(where);
    for (final e in _errors) {
      (problems[describeLayoutError(e)] ??= []).add(where);
    }
    _errors.clear();
    Object? thrown;
    while ((thrown = tester.takeException()) != null) {
      (problems['exception: ${thrown.toString().split('\n').first}'] ??= []).add(where);
    }
  }

  /// Puts the test's error handler back. Must run before the test ends.
  void close() {
    if (_closed) return;
    _closed = true;
    FlutterError.onError = _previous;
  }

  /// Set by [testAtSizes] on the reference phone when the run asks for a layout dump
  /// (`--dart-define=OCTO_LAYOUT_DUMP=true`): every check then prints where each text sits, so
  /// two runs (before and after a change) can be diffed to show the phone look did not move.
  String? dumpLabel;

  static const _dumpEnabled = bool.fromEnvironment('OCTO_LAYOUT_DUMP');

  void _dump(String where) {
    final label = dumpLabel;
    if (!_dumpEnabled || label == null) return;
    String f(double v) => v.toStringAsFixed(1);
    for (final e in find.byType(Text).evaluate()) {
      final box = e.renderObject;
      if (box is! RenderBox || !box.hasSize || !box.attached) continue;
      final text = e.widget as Text;
      final r = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
      final content = (text.data ?? text.textSpan?.toPlainText() ?? '').replaceAll('\n', ' ');
      debugPrint('DUMP $label | $where | $content | ${f(r.left)},${f(r.top)},${f(r.width)},${f(r.height)}');
    }
  }

  /// The problems found, one line each.
  List<String> get lines => [
        for (final e in problems.entries) '${e.key} [${e.value.first}${e.value.length > 1 ? ' and ${e.value.length - 1} more' : ''}]',
      ];

  /// Prints each distinct problem on one line starting with LAYOUT, so a run can be grepped for
  /// a summary.
  void report([String? label]) {
    for (final line in lines) {
      debugPrint('LAYOUT ${label ?? ''} | $line');
    }
  }

  /// Fails the test with every problem found, after [close], and [report]s them.
  void expectClean([String? label]) {
    close();
    final found = lines;
    report(label);
    expect(found, isEmpty, reason: found.join('\n'));
  }
}

/// "A RenderFlex overflowed by 12 pixels on the right. (lib/features/x.dart:120:9 Row)".
String describeLayoutError(FlutterErrorDetails details) {
  final first = details.exceptionAsString().split('\n').first.trim();
  final text = details.toString();
  final match = RegExp(r'(\w+)\s+\w*:?file:///[^\s]*?/(lib/[^\s:]+:\d+:\d+)').firstMatch(text);
  if (match != null) return '$first (${match.group(2)} ${match.group(1)})';
  final lib = RegExp(r'(lib/features/[^\s:]+:\d+:\d+)').firstMatch(text);
  return lib == null ? first : '$first (${lib.group(1)})';
}

/// One test per size: [body] checks a screen with [probe] at the size it is given. Each test
/// fails with the list of layout problems found, labelled with the step that showed them.
void testAtSizes(
  String description,
  Future<void> Function(WidgetTester tester, ScreenSize size, LayoutProbe probe) body, {
  List<ScreenSize> sizes = screenSizes,
}) {
  for (final size in sizes) {
    testWidgets('$description @ ${size.label}', (tester) async {
      useScreenSize(tester, size);
      final probe = LayoutProbe(tester);
      final label = '$description @ ${size.label}';
      if (identical(size, referencePhone)) probe.dumpLabel = description;
      try {
        await body(tester, size, probe);
        probe.check('end');
      } catch (e) {
        // a failed expectation still reports the layout problems seen up to it
        debugPrint('FAILED $label | ${e.toString().split('\n').where((l) => l.trim().isNotEmpty).take(3).join(' / ')}');
        probe.check('failed');
        probe.close();
        probe.report(label);
        rethrow;
      } finally {
        probe.close();
      }
      probe.expectClean(label);
    });
  }
}

/// Pumps frames for [total] in 50 ms steps (pages run tickers that never settle).
Future<void> pumpSteps(WidgetTester tester, Duration total) async {
  const step = Duration(milliseconds: 50);
  for (var t = Duration.zero; t < total; t += step) {
    await tester.pump(step);
  }
}

/// The page's main vertical scroll: the vertical scrollable with the tallest viewport.
ScrollableState? mainScrollable(WidgetTester tester) {
  ScrollableState? best;
  for (final s in tester.stateList<ScrollableState>(find.byType(Scrollable))) {
    if (axisDirectionToAxis(s.axisDirection) != Axis.vertical || !s.position.hasViewportDimension) continue;
    if (best == null || s.position.viewportDimension > best.position.viewportDimension) best = s;
  }
  return best;
}

/// Scrolls the main scroll to its end a screen at a time, checking for layout problems after
/// each step, so every sliver is laid out at least once. Then back to the top.
Future<void> scrollThrough(WidgetTester tester, LayoutProbe probe, String where, {int maxSteps = 30}) async {
  final scrollable = mainScrollable(tester);
  if (scrollable == null) return;
  final position = scrollable.position;
  for (var i = 0; i < maxSteps; i++) {
    if (position.pixels >= position.maxScrollExtent - 0.5) break;
    position.jumpTo(math.min(position.maxScrollExtent, position.pixels + position.viewportDimension * 0.8));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    probe.check('$where, scrolled to ${position.pixels.round()}');
  }
  position.jumpTo(0);
  await tester.pump();
  probe.check('$where, back at the top');
}

/// Pumps [page] for the music screens like `pumpMusicPage` does, without changing the view,
/// so it keeps the size the test set.
Future<ProviderContainer> pumpMusicPageAt(
  WidgetTester tester,
  Widget page, {
  FakeMusicRepository? repo,
  FakePlayerActions? player,
  void Function(LibraryStore store)? library,
  List<Override> overrides = const [],
}) async {
  LibraryStore.inMemory = true;
  Art.debugDisableNetwork = true;
  final container = ProviderContainer(
    overrides: [
      musicRepositoryProvider.overrideWithValue(repo ?? FakeMusicRepository()),
      playerActionsProvider.overrideWithValue(player ?? FakePlayerActions()),
      nowPlayingStreamProvider.overrideWith((ref) => Stream.value(NowPlaying.idle)),
      artworkColorsLoaderProvider.overrideWithValue((_) => SynchronousFuture(ArtworkColors.fallback)),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  library?.call(container.read(libraryProvider.notifier));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: octoTheme(),
        home: Scaffold(backgroundColor: Colors.black, body: page),
      ),
    ),
  );
  return container;
}

/// True when [box] lies inside the screen of [size].
bool onScreen(Rect box, ScreenSize size) =>
    box.left >= -0.5 && box.top >= -0.5 && box.right <= size.width + 0.5 && box.bottom <= size.height + 0.5;
