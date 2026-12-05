import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/shell/mini_pill.dart';
import '../../core/design/artwork_color.dart';
import '../../core/design/chrome_glass.dart';
import '../../core/design/motion.dart';
import '../../core/design/tokens.dart';
import '../../music/models.dart';
import '../../playback/playback_providers.dart';
import '../music/widgets/art.dart' show InitialPlaceholder;
import 'full_player.dart';
import 'player_background.dart';
import 'player_layout.dart';
import 'player_pages.dart';
import 'player_state.dart';
import 'sheet_physics.dart';

/// The pages that open inside the player.
enum PlayerPage { none, queue, lyrics }

/// A handle on the player sheet for the rest of the app: open or close it,
/// open its pages, and follow how far open it is.
///
/// [progress] runs from 0 (the mini pill, or nothing playing) to 1 (the full
/// player). The nav pill slides down by `totalHeight * progress`.
class PlayerSheetController {
  PlayerSheetController();

  final ValueNotifier<double> _progress = ValueNotifier(0);
  final ValueNotifier<PlayerPage> _page = ValueNotifier(PlayerPage.none);
  _PlayerSheetState? _host;

  ValueListenable<double> get progress => _progress;
  ValueListenable<PlayerPage> get page => _page;

  /// A sheet is mounted and showing something.
  bool get isAttached => _host != null;
  bool get isOpen => _progress.value >= 0.5;

  /// Opens the full player (spring 0.96, 80). Does nothing with nothing playing.
  void open() => _host?._open();

  /// Collapses to the mini pill.
  void close() => _host?._close();

  /// Opens the full player on [page].
  void openPage(PlayerPage page) => _host?._openPage(page);

  void closePage() => _host?._closePage();

  /// System back: closes an open page, else collapses the open sheet.
  /// Returns false when there was nothing to close.
  bool handleBack() => _host?._back() ?? false;
}

/// The app's player sheet.
final PlayerSheetController playerSheet = PlayerSheetController();

/// How far open the player is, 0 collapsed .. 1 open. For the nav pill.
final ValueListenable<double> playerSheetProgress = playerSheet.progress;

/// Maps an animation value through [f], so transitions can read the sheet
/// without rebuilding anything.
class _Map extends Animatable<double> {
  _Map(this.f);
  final double Function(double) f;

  @override
  double transform(double t) => f(t);
}

enum _Anchor { dismissed, collapsed, expanded }

/// Mochy's player sheet (BottomSheet.kt, MorphingCover.kt): the mini pill
/// that grows into the full player. Mount it in the shell's stack above the
/// content and below the nav pill. It takes touches only where it is drawn.
///
/// The sheet's position is kept as progress: 0 collapsed, 1 open, below 0
/// toward dismissed. A finger moves it 1:1; on release it settles on a
/// critically damped spring at least as fast as the finger
/// (design.md section 7.3).
class PlayerSheet extends ConsumerStatefulWidget {
  const PlayerSheet({super.key, this.controller});

  /// Defaults to the app-wide [playerSheet].
  final PlayerSheetController? controller;

  @override
  ConsumerState<PlayerSheet> createState() => _PlayerSheetState();
}

class _PlayerSheetState extends ConsumerState<PlayerSheet> with TickerProviderStateMixin {
  late final PlayerSheetController _ctl = widget.controller ?? playerSheet;

  /// Sheet progress: 0 collapsed, 1 open, negative toward dismissed.
  late final AnimationController _v = AnimationController.unbounded(vsync: this, value: -1);

  /// The cover and title carousel, in songs: -1 means the next song has slid
  /// into place, +1 the previous one.
  late final AnimationController _carousel = AnimationController.unbounded(vsync: this);

  /// The mini pill's press tilt, 0..1.
  late final AnimationController _press = AnimationController.unbounded(vsync: this);

  /// The open page, 0 none .. 1 open.
  late final AnimationController _pageT = AnimationController.unbounded(vsync: this);

  late final ThresholdListenable _contentShown = ThresholdListenable(_v, (v) => v > 0.25);
  late final ThresholdListenable _openSide = ThresholdListenable(_v, (v) => v > 0.5);
  late final ThresholdListenable _pillSide = ThresholdListenable(_v, (v) => v < 0.1);
  late final ThresholdListenable _glassOn = ThresholdListenable(_v, (v) => v < 0.2);
  late final ThresholdListenable _leftPill = ThresholdListenable(_v, (v) => v > 0.001);
  late final ThresholdListenable _pageOpen = ThresholdListenable(_pageT, (t) => t > 0.5);

  final ValueNotifier<bool> _held = ValueNotifier(false);
  final ValueNotifier<int> _touches = ValueNotifier(0);

  PlayerLayout? _layout;
  SheetAnchors? _anchors;
  _Anchor _anchor = _Anchor.dismissed;
  PlayerPage _shownPage = PlayerPage.none;
  bool _everOpened = false;
  bool _present = false;
  Color? _accent;
  String? _accentFor;

  // the drag in progress
  DateTime _dragStart = DateTime.now();
  Offset _sum = Offset.zero;
  bool _holding = false;
  bool _heldFromMini = false;
  bool _horizontal = false;
  bool _acted = false;
  bool _startedOpen = false;
  Offset _pressN = Offset.zero;

  // a skip sent by a swipe, waiting for the song to change
  String? _expectId;
  int _expectDir = 0;
  Timer? _expectTimer;

  @override
  void initState() {
    super.initState();
    // created now, never lazily in dispose
    for (final c in [_v, _carousel, _press, _pageT]) {
      c.value;
    }
    for (final t in [_contentShown, _openSide, _pillSide, _glassOn, _leftPill, _pageOpen]) {
      t.value;
    }
    _ctl._host = this;
    _v.addListener(_onSheet);
    _leftPill.addListener(() {
      if (_leftPill.value && !_everOpened && mounted) setState(() => _everOpened = true);
    });
    final now = ref.read(playerNowProvider);
    if (now.current != null) {
      _present = true;
      _anchor = _Anchor.collapsed;
      _v.value = 0;
      _loadAccent(now.current!.thumbnail);
    }
    ref.listenManual<String?>(playerNowProvider.select((n) => n.current?.id), _onCurrent);
    // dismissed with the queue kept: the same song playing again (headset, notification, a tap
    // on its row) changes no id, so the sheet also returns when playback starts
    ref.listenManual<bool>(playerNowProvider.select((n) => n.playing && n.current != null), (_, playing) {
      if (!playing || !mounted || _anchor != _Anchor.dismissed) return;
      if (!_present) setState(() => _present = true);
      _slideIn();
    });
  }

  @override
  void dispose() {
    if (_ctl._host == this) _ctl._host = null;
    // after the tree is unlocked: listeners such as the nav pill may rebuild
    final ctl = _ctl;
    scheduleMicrotask(() {
      if (ctl._host == null) {
        ctl._progress.value = 0;
        ctl._page.value = PlayerPage.none;
      }
    });
    _expectTimer?.cancel();
    for (final t in [_contentShown, _openSide, _pillSide, _glassOn, _leftPill, _pageOpen]) {
      t.dispose();
    }
    _v.dispose();
    _carousel.dispose();
    _press.dispose();
    _pageT.dispose();
    _held.dispose();
    _touches.dispose();
    super.dispose();
  }

  void _onSheet() {
    final v = _v.value;
    _ctl._progress.value = v.clamp(0.0, 1.0);
    // a collapse that finishes with a page open leaves the page closed
    if (v <= 0.001 && _anchor != _Anchor.expanded && _shownPage != PlayerPage.none && !_holding) {
      _pageT.value = 0;
      _ctl._page.value = PlayerPage.none;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _v.value <= 0.001 && _anchor != _Anchor.expanded) setState(() => _shownPage = PlayerPage.none);
      });
    }
  }

  void _loadAccent(String? thumb) {
    if (thumb == null) {
      _accentFor = null;
      _accent = null;
      return;
    }
    _accentFor = thumb;
    final cached = cachedArtworkColors(thumb);
    if (cached != null) {
      _accent = cached.accent;
      return;
    }
    artworkColors(thumb).then((c) {
      if (mounted && _accentFor == thumb) setState(() => _accent = c.accent);
    });
  }

  void _onCurrent(String? previous, String? id) {
    final now = ref.read(playerNowProvider);
    if (id == null) {
      _dismissSheet();
      return;
    }
    if (!_present) setState(() => _present = true);
    if (_anchor == _Anchor.dismissed) _slideIn();
    if (now.current?.thumbnail != _accentFor) setState(() => _loadAccent(now.current?.thumbnail));
    final expected = _expectId;
    _expectTimer?.cancel();
    _expectId = null;
    if (expected != null && expected == id) {
      // the song the swipe asked for: keep it where the swipe put it and settle
      _carousel.value = _carousel.value - _expectDir;
      _springCarousel(0, OctoMotion.spring(0.9, 220));
    } else {
      _carousel.value = 0;
    }
  }

  // ---- sheet motion ----

  double get _dismissedV {
    final a = _anchors;
    if (a == null || a.collapsedTop <= 0) return -1;
    return 1 - a.dismissedTop / a.collapsedTop;
  }

  void _animateTo(double target, SpringDescription spring, {double velocity = 0}) {
    final sim = SpringSimulation(spring, _v.value, target, velocity,
        tolerance: const Tolerance(distance: 0.0005, velocity: 0.005));
    if (!OctoMotion.enabled.value) {
      _v.value = target;
      return;
    }
    _v.animateWith(sim).then((_) {
      if (mounted && (_v.value - target).abs() < 0.01) _v.value = target;
    });
  }

  void _slideIn() {
    _anchor = _Anchor.collapsed;
    if (_v.value > 0) return;
    if (_v.value < _dismissedV) _v.value = _dismissedV;
    _animateTo(0, OctoMotion.spring(0.82, 260));
  }

  void _dismissSheet() {
    _anchor = _Anchor.dismissed;
    _holding = false;
    _held.value = false;
    _carousel.value = 0;
    void gone() {
      if (mounted && _anchor == _Anchor.dismissed) setState(() => _present = false);
    }

    if (!OctoMotion.enabled.value) {
      _v.value = _dismissedV;
      gone();
      return;
    }
    _v
        .animateWith(SpringSimulation(OctoMotion.spring(1.0, 300), _v.value, _dismissedV, _v.velocity,
            tolerance: const Tolerance(distance: 0.001, velocity: 0.01)))
        .then((_) => gone());
  }

  void _open() {
    if (!_present || ref.read(playerNowProvider).current == null) return;
    _anchor = _Anchor.expanded;
    _animateTo(1, OctoSprings.sheetCode, velocity: _v.velocity);
  }

  void _close() {
    if (!_present) return;
    _anchor = _Anchor.collapsed;
    _animateTo(0, OctoSprings.sheetCode, velocity: _v.velocity);
  }

  /// Lets a held sheet go at the finger's speed [vy] (px/s, down positive).
  void _release(bool collapse, double vy) {
    final a = _anchors;
    if (a == null) return;
    final target = collapse ? 0.0 : 1.0;
    _anchor = collapse ? _Anchor.collapsed : _Anchor.expanded;
    final from = _v.value;
    final scale = math.max(1.0, a.collapsedTop);
    final velocity = -vy / scale; // progress per second
    final distance = (target - from).abs() * scale;
    final toward = (target - from).sign * velocity * scale;
    final omega = sheetReleaseOmega(distance: distance, speedToward: toward);
    _animateTo(target, OctoMotion.critical(omega), velocity: velocity);
  }

  // ---- pages ----

  void _openPage(PlayerPage page) {
    if (!_present || page == PlayerPage.none) return;
    if (_v.value < 0.5) _open();
    setState(() => _shownPage = page);
    _ctl._page.value = page;
    _pageT.animateWith(SpringSimulation(OctoMotion.spring(0.82, 230), _pageT.value, 1, _pageT.velocity));
  }

  void _closePage() {
    if (_shownPage == PlayerPage.none) return;
    _ctl._page.value = PlayerPage.none;
    _pageT.animateWith(SpringSimulation(OctoMotion.spring(1.0, 280), _pageT.value, 0, _pageT.velocity)).then((_) {
      if (mounted && _ctl._page.value == PlayerPage.none) setState(() => _shownPage = PlayerPage.none);
    });
  }

  bool _back() {
    if (_ctl._page.value != PlayerPage.none && _v.value > 0.5) {
      _closePage();
      return true;
    }
    if (_present && (_v.value > 0.02 || _anchor == _Anchor.expanded)) {
      _close();
      return true;
    }
    return false;
  }

  // ---- carousel ----

  void _springCarousel(double target, SpringDescription spring, {double velocity = 0}) {
    if (!OctoMotion.enabled.value) {
      _carousel.value = target;
      return;
    }
    _carousel.animateWith(SpringSimulation(spring, _carousel.value, target, velocity,
        tolerance: const Tolerance(distance: 0.0005, velocity: 0.005)));
  }

  void _dragCarousel(double dx, double pitch) {
    if (pitch <= 0) return;
    final nb = neighboursOf(ref.read(playerNowProvider));
    var step = dx / pitch;
    final c = _carousel.value;
    final missing = (c + step < 0 && nb.next == null) || (c + step > 0 && nb.previous == null);
    // no song that way: it gives a little, harder the further it goes
    if (missing) step *= 0.35 * (1 - (c.abs() * 2).clamp(0.0, 0.8));
    _carousel.value = c + step;
  }

  void _endCarousel({required double width, required double pitch, required double vx}) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final ms = math.max(1, DateTime.now().difference(_dragStart).inMilliseconds);
    final decision = miniSkipDecision(
      offset: _carousel.value * pitch,
      width: width,
      averageVelocity: _sum.dx / ms,
      flingVelocity: vx,
      dpr: dpr,
    );
    final now = ref.read(playerNowProvider);
    final nb = neighboursOf(now);
    final velocity = pitch > 0 ? vx / pitch : 0.0;
    final actions = ref.read(playerActionsProvider);
    if (decision == MiniSkip.next && nb.next != null) {
      _expect(nb.next!.id, -1);
      _springCarousel(-1, OctoMotion.spring(0.9, 220), velocity: velocity);
      actions.next();
    } else if (decision == MiniSkip.previous && nb.previous != null) {
      _expect(nb.previous!.id, 1);
      _springCarousel(1, OctoMotion.spring(0.9, 220), velocity: velocity);
      final target = now.index > 0 ? now.index - 1 : now.queue.length - 1;
      actions.skipTo(target);
    } else {
      _springCarousel(0, OctoSprings.pillReturn, velocity: velocity);
    }
  }

  void _expect(String id, int dir) {
    _expectId = id;
    _expectDir = dir;
    _expectTimer?.cancel();
    _expectTimer = Timer(const Duration(milliseconds: 2500), () {
      if (_expectId == id) {
        _expectId = null;
        _springCarousel(0, OctoSprings.pillReturn);
      }
    });
  }

  // ---- gestures ----

  void _onPointerDown(PointerDownEvent e) {
    _touches.value++;
    final layout = _layout;
    if (layout == null || _v.value.abs() >= 0.02) return;
    // the press tilts the pill toward the finger
    final x = ((e.localPosition.dx - layout.pillInset) / layout.pillWidth) * 2 - 1;
    final y = (e.localPosition.dy / OctoSizes.miniPillHeight) * 2 - 1;
    _pressN = Offset(x.clamp(-1.0, 1.0), y.clamp(-1.0, 1.0));
    _press.animateWith(SpringSimulation(OctoSprings.tilt, _press.value, 1, _press.velocity));
  }

  void _releasePress() {
    if (_press.value == 0 && !_press.isAnimating) return;
    _press.animateWith(SpringSimulation(OctoSprings.tilt, _press.value, 0, _press.velocity));
  }

  void _panStart(DragStartDetails d) {
    _dragStart = DateTime.now();
    _sum = Offset.zero;
    _holding = false;
    _heldFromMini = false;
    _horizontal = false;
    _acted = false;
    _startedOpen = _v.value > 0.9;
  }

  void _hold({required bool fromMini}) {
    _holding = true;
    _heldFromMini = fromMini;
    _acted = true;
    _v.stop();
    _held.value = true;
    _releasePress();
  }

  void _follow(double dy) {
    final a = _anchors;
    if (a == null || a.collapsedTop <= 0) return;
    _v.value = (_v.value - dy / a.collapsedTop).clamp(0.0, 1.0);
  }

  void _panUpdate(DragUpdateDetails d) {
    final delta = d.delta;
    _sum += delta;
    if (_holding) {
      _follow(delta.dy);
      return;
    }
    final layout = _layout;
    if (layout == null) return;
    if (_horizontal) {
      _dragCarousel(delta.dx, layout.pillWidth);
      return;
    }
    final p = _v.value;
    final collapsed = p.abs() < 0.02;
    final vertical = _sum.dy.abs() > _sum.dx.abs();
    final commit = SheetTuning.commit * (p > 0.5 ? SheetTuning.openCommitScale : 1);
    if (collapsed && !vertical) {
      _horizontal = true;
      _carousel.stop();
      _releasePress();
      _dragCarousel(delta.dx, layout.pillWidth);
    } else if (vertical && collapsed && _sum.dy < -commit) {
      _hold(fromMini: true);
      _follow(delta.dy);
    } else if (!_acted && _startedOpen && vertical && _sum.dy > commit && p > 0.02) {
      _hold(fromMini: false);
      _follow(delta.dy);
    } else if (!_acted && collapsed && miniDismisses(dragX: _sum.dx, dragY: _sum.dy)) {
      // pulling the mini player down stops playback and clears it away
      _acted = true;
      _releasePress();
      ref.read(playerActionsProvider).stop();
      _dismissSheet();
    }
  }

  void _panEnd(DragEndDetails d) {
    final v = d.velocity.pixelsPerSecond;
    final layout = _layout;
    if (_holding) {
      _holding = false;
      _held.value = false;
      _release(sheetReleaseCollapses(heldFromMini: _heldFromMini, velocityY: v.dy, travelY: _sum.dy), v.dy);
      return;
    }
    if (_horizontal) {
      _horizontal = false;
      if (layout != null) _endCarousel(width: layout.pillWidth, pitch: layout.pillWidth, vx: v.dx);
      return;
    }
    if (!_acted && _v.value > 0.02 && sheetFlickCloses(startedOpen: _startedOpen, dragX: _sum.dx, dragY: _sum.dy, velocityY: v.dy)) {
      _release(true, v.dy);
    }
  }

  void _panCancel() {
    if (_holding) {
      _holding = false;
      _held.value = false;
      _release(sheetReleaseCollapses(heldFromMini: _heldFromMini, velocityY: 0, travelY: _sum.dy), 0);
    }
    if (_horizontal) {
      _horizontal = false;
      _springCarousel(0, OctoSprings.pillReturn);
    }
  }

  void _tap() {
    if (_v.value.abs() < 0.02) _open();
  }

  /// The platform's touch slop (8dp on Android).
  double _touchSlop = kTouchSlop;

  /// How far a finger must go before the sheet takes the drag: the touch slop
  /// on the mini player, twice that open, so the lists and sliders inside get
  /// the first word (BottomSheet.kt detectSheetDrag, OpenSheetSlopScale 2).
  double get _panSlop => _touchSlop * (_v.value > 0.5 ? SheetTuning.openCommitScale : 1);

  // ---- build ----

  Matrix4 _sheetTransform(PlayerLayout layout, SheetAnchors anchors) {
    final top = anchors.collapsedTop * (1 - _v.value);
    final m = Matrix4.translationValues(0, top, 0);
    final t = _press.value.clamp(0.0, 1.2);
    if (t > 0.0001) {
      const toRad = math.pi / 180;
      const tilt = 6.0;
      final s = 1 - (1 - 0.97) * t;
      final cx = layout.width / 2;
      const cy = OctoSizes.miniPillHeight / 2;
      m
        ..translateByDouble(cx, cy, 0, 1)
        ..multiply(Matrix4.identity()..setEntry(3, 2, 1 / (layout.width * 3)))
        ..rotateX(-_pressN.dy * tilt * t * toRad)
        ..rotateY(_pressN.dx * tilt * t * toRad)
        ..scaleByDouble(s, s, 1, 1)
        ..translateByDouble(-cx, -cy, 0, 1);
    }
    return m;
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    _touchSlop = mq.gestureSettings.touchSlop ?? kTouchSlop;
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      final layout = PlayerLayout(size: size, padding: mq.padding, textScale: mq.textScaler.scale(1));
      _layout = layout;
      _anchors = SheetAnchors.forScreen(height: size.height, bottomInset: mq.padding.bottom);
      final nb = ref.watch(playerNowProvider.select(neighboursOf));
      final current = nb.current;
      if (!_present || current == null && !_v.isAnimating) return const SizedBox.shrink();
      return _SheetBackScope(
        onBack: _back,
        active: _leftPill,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: Listenable.merge([_v, _press]),
            builder: (context, child) => Transform(transform: _sheetTransform(layout, _anchors!), child: child),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: _PillShadow(layout: layout, progress: _v)))),
                Positioned.fill(
                  child: ClipRRect(
                    clipper: _SheetClipper(layout, _v),
                    child: Listener(
                      onPointerDown: _onPointerDown,
                      onPointerUp: (_) => _releasePress(),
                      onPointerCancel: (_) => _releasePress(),
                      child: RawGestureDetector(
                        behavior: HitTestBehavior.opaque,
                        gestures: {
                          _SheetPanRecognizer: GestureRecognizerFactoryWithHandlers<_SheetPanRecognizer>(
                            () => _SheetPanRecognizer(() => _panSlop),
                            (r) => r
                              ..dragStartBehavior = DragStartBehavior.start
                              ..onStart = _panStart
                              ..onUpdate = _panUpdate
                              ..onEnd = _panEnd
                              ..onCancel = _panCancel,
                          ),
                          TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                            TapGestureRecognizer.new,
                            (r) => r.onTap = _tap,
                          ),
                        },
                        child: _body(layout, nb.previous, current, nb.next),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _body(PlayerLayout layout, SongItem? previous, SongItem? current, SongItem? next) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final fullFade = _v.drive(_Map((v) => ((v.clamp(0.0, 1.0) - 0.25) / 0.60).clamp(0.0, 1.0)));
    final pageOut = _pageT.drive(_Map((t) => (1 - t).clamp(0.0, 1.0)));
    final pageIn = _pageT.drive(_Map((t) => t.clamp(0.0, 1.0)));
    return Stack(
      children: [
        // the pill's glass, and the opening sheet's material until the backdrop is solid
        Positioned.fill(
          child: ValueListenableBuilder<bool>(
            valueListenable: _glassOn,
            builder: (context, on, _) => on ? _SheetGlass(accent: _accent) : const SizedBox.shrink(),
          ),
        ),
        if (_everOpened)
          Positioned.fill(child: PlayerBackdrop(thumbnail: current?.thumbnail, progress: _ctl.progress)),
        if (_everOpened)
          Positioned.fill(
            child: ValueListenableBuilder<bool>(
              valueListenable: _contentShown,
              builder: (context, shown, child) => Visibility(visible: shown, maintainState: true, child: child!),
              child: FadeTransition(
                opacity: fullFade,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: FadeTransition(
                        opacity: pageOut,
                        child: ListenableBuilder(
                          listenable: Listenable.merge([_openSide, _pageOpen]),
                          builder: (context, child) =>
                              IgnorePointer(ignoring: !_openSide.value || _pageOpen.value, child: child),
                          child: RepaintBoundary(
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: FullPlayer(
                                    layout: layout,
                                    onClose: _close,
                                    onOpenQueue: () => _openPage(PlayerPage.queue),
                                    onOpenLyrics: () => _openPage(PlayerPage.lyrics),
                                    handleBent: _held,
                                    touches: _touches,
                                  ),
                                ),
                                // the cover takes sideways swipes to skip
                                Positioned.fromRect(
                                  rect: layout.fullArt,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onHorizontalDragStart: (d) {
                                      _dragStart = DateTime.now();
                                      _sum = Offset.zero;
                                      _carousel.stop();
                                    },
                                    onHorizontalDragUpdate: (d) {
                                      _sum += d.delta;
                                      _dragCarousel(d.delta.dx, layout.carouselPitch(1));
                                    },
                                    onHorizontalDragEnd: (d) => _endCarousel(
                                      width: layout.coverSide,
                                      pitch: layout.carouselPitch(1),
                                      vx: d.velocity.pixelsPerSecond.dx,
                                    ),
                                    onHorizontalDragCancel: () => _springCarousel(0, OctoSprings.pillReturn),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_shownPage != PlayerPage.none)
                      Positioned.fill(
                        child: ValueListenableBuilder<bool>(
                          valueListenable: _pageOpen,
                          builder: (context, open, child) => IgnorePointer(ignoring: !open, child: child),
                          child: AnimatedBuilder(
                            animation: _pageT,
                            builder: (context, child) => Transform.translate(
                              offset: Offset(0, (1 - _pageT.value.clamp(0.0, 1.0)) * 120),
                              child: child,
                            ),
                            child: FadeTransition(
                              opacity: pageIn,
                              child: RepaintBoundary(
                                child: _shownPage == PlayerPage.queue
                                    ? QueuePage(layout: layout, onClose: _closePage)
                                    : LyricsPage(layout: layout, onClose: _closePage, onPullDown: _close),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        Positioned.fill(
          child: IgnorePointer(
            child: _MorphingCover(
              layout: layout,
              progress: _v,
              page: _pageT,
              carousel: _carousel,
              previous: previous,
              current: current,
              next: next,
              large: _everOpened,
              dpr: dpr,
            ),
          ),
        ),
        if (current != null)
          Positioned(
            left: layout.pillInset,
            top: 0,
            width: layout.pillWidth,
            height: OctoSizes.miniPillHeight,
            child: ValueListenableBuilder<bool>(
              valueListenable: _pillSide,
              builder: (context, onPill, child) => IgnorePointer(ignoring: !onPill, child: child),
              child: ValueListenableBuilder<bool>(
                valueListenable: _openSide,
                builder: (context, open, child) => open ? const SizedBox.shrink() : child!,
                child: RepaintBoundary(
                  child: MiniPillBar(
                    pillWidth: layout.pillWidth,
                    progress: _v,
                    carousel: _carousel,
                    previous: previous,
                    current: current,
                    next: next,
                  ),
                ),
              ),
            ),
          ),
        Positioned.fill(
          child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _HairlinePainter(layout, _v, dpr)))),
        ),
      ],
    );
  }
}

/// A pan whose slop the sheet sets: [slop] is the distance to accept, which
/// Flutter's pan derives as twice the touch slop.
class _SheetPanRecognizer extends PanGestureRecognizer {
  _SheetPanRecognizer(this.slop);

  final double Function() slop;

  @override
  DeviceGestureSettings? get gestureSettings => DeviceGestureSettings(touchSlop: slop() / 2);

  @override
  set gestureSettings(DeviceGestureSettings? value) {}
}

/// System back closes the open page, then the open sheet, before the tab's
/// own navigator pops.
class _SheetBackScope extends StatelessWidget {
  const _SheetBackScope({required this.onBack, required this.active, required this.child});

  final bool Function() onBack;
  final ValueListenable<bool> active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final router = Router.maybeOf(context);
    if (router?.backButtonDispatcher != null) {
      return BackButtonListener(onBackButtonPressed: () async => onBack(), child: child);
    }
    return ValueListenableBuilder<bool>(
      valueListenable: active,
      builder: (context, open, child) => PopScope(
        canPop: !open,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) onBack();
        },
        child: child!,
      ),
      child: child,
    );
  }
}

/// Clips the sheet to its visible shape: the pill frame collapsed, the whole
/// screen open. Hit tests follow the clip, so the rest of the screen stays
/// touchable.
class _SheetClipper extends CustomClipper<RRect> {
  _SheetClipper(this.layout, this.progress) : super(reclip: progress);

  final PlayerLayout layout;
  final Animation<double> progress;

  @override
  RRect getClip(Size size) => layout.visibleShape(progress.value);

  @override
  bool shouldReclip(_SheetClipper old) => old.layout != layout || old.progress != progress;
}

/// The pill's 2 px hairline, gone by 8% open (BottomSheet.kt drawChromeOutline).
class _HairlinePainter extends CustomPainter {
  _HairlinePainter(this.layout, this.progress, this.dpr) : super(repaint: progress);

  final PlayerLayout layout;
  final Animation<double> progress;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    final p = progress.value.clamp(0.0, 1.0);
    final edge = 1 - p / 0.08;
    if (edge <= 0) return;
    final width = 2 / dpr;
    final shape = layout.visibleShape(p).deflate(width / 2);
    canvas.drawRRect(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = OctoColors.chromeHairline.withValues(alpha: 0.05 * edge),
    );
  }

  @override
  bool shouldRepaint(_HairlinePainter old) => old.layout != layout || old.dpr != dpr || old.progress != progress;
}

/// The pill's faint shadow, outside the sheet's clip, fading with the hairline.
class _PillShadow extends StatelessWidget {
  const _PillShadow({required this.layout, required this.progress});

  final PlayerLayout layout;
  final Animation<double> progress;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _PillShadowPainter(layout, progress));
  }
}

class _PillShadowPainter extends CustomPainter {
  _PillShadowPainter(this.layout, this.progress) : super(repaint: progress);

  final PlayerLayout layout;
  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    final p = progress.value.clamp(0.0, 1.0);
    final edge = 1 - p / 0.08;
    if (edge <= 0) return;
    final pill = layout.visibleShape(0).inflate(2);
    canvas.drawRRect(
      pill,
      Paint()
        ..color = Color.fromRGBO(0, 0, 0, 0.12 * edge)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6.3 * 0.57735 + 0.5),
    );
  }

  @override
  bool shouldRepaint(_PillShadowPainter old) => old.layout != layout || old.progress != progress;
}

/// The mini pill's chrome glass filling the sheet's clip (FrostedGlass.kt):
/// the blurred backdrop (or opaque #131313 with blur off), #131313 at 78%,
/// the cover's accent washed in at 55% over 500 ms, and grain on HIGH.
class _SheetGlass extends StatelessWidget {
  const _SheetGlass({required this.accent});

  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge([GlassSettings.blur, GlassSettings.highQuality, GlassSettings.pureBlack, GlassSettings.strength]),
      builder: (context, _) {
        final base = GlassSettings.pureBlack.value ? Colors.black : OctoColors.chrome;
        final sigma = blurSigmaFor(chromeBlurRadiusPx, dpr, strength: GlassSettings.strength.value);
        return Stack(
          fit: StackFit.expand,
          children: [
            if (GlassSettings.blur.value)
              BackdropFilter.grouped(
                filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
                child: const SizedBox.expand(),
              )
            else
              ColoredBox(color: base),
            ColoredBox(color: base.withValues(alpha: 0.78)),
            if (accent != null)
              TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: accent!.withValues(alpha: 0.55)),
                duration: OctoMotion.ms(500),
                builder: (_, c, _) => ColoredBox(color: c ?? Colors.transparent),
              ),
            if (GlassSettings.highQuality.value) const _Grain(),
          ],
        );
      },
    );
  }
}

class _Grain extends StatefulWidget {
  const _Grain();

  @override
  State<_Grain> createState() => _GrainState();
}

class _GrainState extends State<_Grain> {
  static ui.Image? _tile;

  @override
  void initState() {
    super.initState();
    if (_tile == null) {
      grainTile().then((img) {
        _tile = img;
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tile = _tile;
    if (tile == null) return const SizedBox.shrink();
    return CustomPaint(painter: _GrainPainter(tile));
  }
}

class _GrainPainter extends CustomPainter {
  _GrainPainter(this.tile);
  final ui.Image tile;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ImageShader(tile, TileMode.repeated, TileMode.repeated, Matrix4.identity().storage)
        ..color = const Color.fromRGBO(0, 0, 0, 0.035),
    );
  }

  @override
  bool shouldRepaint(_GrainPainter old) => old.tile != tile;
}

/// The cover, one picture moving from the pill's art slot to the player's
/// (Rect.lerp, corner 10 to 22) and into the page header. Each song's cover is
/// laid out once at full size and moved with a transform, so the morph and
/// the carousel never re-layout or re-raster the picture.
class _MorphingCover extends StatelessWidget {
  const _MorphingCover({
    required this.layout,
    required this.progress,
    required this.page,
    required this.carousel,
    required this.previous,
    required this.current,
    required this.next,
    required this.large,
    required this.dpr,
  });

  final PlayerLayout layout;
  final Animation<double> progress;
  final Animation<double> page;
  final Animation<double> carousel;
  final SongItem? previous;
  final SongItem? current;
  final SongItem? next;
  final bool large;
  final double dpr;

  @override
  Widget build(BuildContext context) {
    final side = layout.coverSide;
    return AnimatedBuilder(
      animation: Listenable.merge([progress, page, carousel]),
      builder: (context, _) {
        final p = progress.value.clamp(0.0, 1.0);
        final lp = page.value.clamp(0.0, 1.0);
        final c = carousel.value;
        final rect = layout.artRect(p, lp);
        final radius = layout.artRadius(p, lp);
        final pitch = layout.carouselPitch(p);
        final moving = c.abs() > 0.001;
        final slots = <(int, SongItem)>[
          if (moving && previous != null) (-1, previous!),
          if (current != null) (0, current!),
          if (moving && next != null) (1, next!),
        ];
        final seen = <String>{};
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final (slot, song) in slots)
              if ((slot + c).abs() < 1.2)
                KeyedSubtree(
                  key: ValueKey(seen.add(song.id) ? 'cover-${song.id}' : 'cover-${song.id}-$slot'),
                  child: _placed(rect.shift(Offset((slot + c) * pitch, 0)), radius, side, song,
                      large: large && (slot == 0 || p > 0.5)),
                ),
          ],
        );
      },
    );
  }

  Widget _placed(Rect r, double radius, double side, SongItem song, {required bool large}) {
    final s = r.width / side;
    return Transform(
      transform: Matrix4.translationValues(r.left, r.top, 0)..scaleByDouble(s, s, 1, 1),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius / (s <= 0 ? 1 : s)),
        child: RepaintBoundary(child: _CoverTile(song: song, side: side, large: large, dpr: dpr)),
      ),
    );
  }
}

class _CoverTile extends StatelessWidget {
  const _CoverTile({required this.song, required this.side, required this.large, required this.dpr});

  final SongItem song;
  final double side;
  final bool large;
  final double dpr;

  @override
  Widget build(BuildContext context) {
    final thumb = song.thumbnail;
    // no cover, or it failed to load: the title's initial on the dark tile
    final initial = Center(child: InitialPlaceholder(song.title, size: side));
    return SizedBox.square(
      dimension: side,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFF1C1C1E)),
          if (thumb == null || thumb.isEmpty) initial,
          if (thumb != null && thumb.isNotEmpty)
            Image(
              image: ResizeImage(CachedNetworkImageProvider(thumbnailAt(thumb, 144)), width: 144),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => initial,
            ),
          if (thumb != null && thumb.isNotEmpty && large)
            Image(
              image: ResizeImage(
                CachedNetworkImageProvider(thumbnailAt(thumb, 960)),
                width: math.min(1080, (side * dpr).round()),
              ),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
              frameBuilder: (context, child, frame, sync) {
                if (sync) return child;
                return AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: OctoMotion.ms(200),
                  child: child,
                );
              },
            ),
        ],
      ),
    );
  }
}
