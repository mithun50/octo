import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/design/chrome_glass.dart';
import '../../core/design/motion.dart';
import '../../core/design/press.dart';
import '../../core/design/tokens.dart';

/// A tab of the nav pill.
class NavTabSpec {
  const NavTabSpec({required this.label, required this.icon, required this.iconLit, this.iconSize = 24});

  final String label;
  final String icon; // asset path
  final String iconLit;
  final double iconSize;
}

/// The Search tab: a double tap on it focuses the search field.
const searchTab =
    NavTabSpec(label: 'Search', icon: 'assets/icons/nav/search.svg', iconLit: 'assets/icons/nav/search_filled.svg', iconSize: 22);

/// Every tab, by shell branch index (see `OctoBranch`); a mode shows a subset of them.
const octoTabs = [
  NavTabSpec(label: 'Home', icon: 'assets/icons/nav/home.svg', iconLit: 'assets/icons/nav/home_filled.svg', iconSize: 22),
  NavTabSpec(label: 'Watch', icon: 'assets/icons/nav/watch.svg', iconLit: 'assets/icons/nav/watch_filled.svg', iconSize: 23),
  searchTab,
  NavTabSpec(label: 'Library', icon: 'assets/icons/nav/lib.svg', iconLit: 'assets/icons/nav/lib_fill.svg'),
  NavTabSpec(label: 'Settings', icon: 'assets/brand/octo_mark_mask.png', iconLit: 'assets/brand/octo_mark.png', iconSize: 22),
];

/// Mochy's floating navigation pill (AppNavigation.kt): one highlight that stretches toward the
/// new tab, its leading edge on a stiffer spring than its trailing edge. On wide screens the
/// pill stops growing at [maxWidth] and stays centered.
class NavPill extends StatefulWidget {
  const NavPill({
    super.key,
    required this.selected,
    required this.onTap,
    this.onSearchDoubleTap,
    this.tabs = octoTabs,
    this.searchSlot,
    this.accent,
  });

  /// The lit slot, an index into [tabs].
  final int selected;

  /// Called with the slot tapped, an index into [tabs].
  final ValueChanged<int> onTap;
  final VoidCallback? onSearchDoubleTap;
  final List<NavTabSpec> tabs;

  /// The slot whose double tap calls [onSearchDoubleTap]; defaults to where [searchTab] sits
  /// in [tabs], none when it is not there.
  final int? searchSlot;
  final Color? accent;

  /// The widest the glass bar gets.
  static const double maxWidth = 560;

  @override
  State<NavPill> createState() => _NavPillState();
}

class _NavPillState extends State<NavPill> with TickerProviderStateMixin {
  late final AnimationController _start = AnimationController.unbounded(vsync: this, value: widget.selected.toDouble());
  late final AnimationController _end = AnimationController.unbounded(vsync: this, value: widget.selected.toDouble());
  DateTime _lastSearchTap = DateTime.fromMillisecondsSinceEpoch(0);

  /// The slot under the finger while it is down, or null.
  int? _pressed;
  int? _pointer;
  Offset _downAt = Offset.zero;
  bool _cancelled = false;

  int get _searchSlot => widget.searchSlot ?? widget.tabs.indexOf(searchTab);

  @override
  void didUpdateWidget(NavPill old) {
    super.didUpdateWidget(old);
    if (old.tabs.length != widget.tabs.length) {
      // a mode switch changed the tabs: the slots moved, so the highlight jumps to its new slot
      _pointer = null;
      _pressed = null;
      _start.value = widget.selected.toDouble();
      _end.value = widget.selected.toDouble();
      return;
    }
    if (old.selected != widget.selected && _pressed == null) _moveTo(widget.selected);
  }

  void _moveTo(int index) {
    final target = index.toDouble();
    final movingRight = target > (_start.value + _end.value) / 2;
    _start.animateWith(SpringSimulation(
      movingRight ? OctoSprings.navTrail : OctoSprings.navLead, _start.value, target, _start.velocity));
    _end.animateWith(SpringSimulation(
      movingRight ? OctoSprings.navLead : OctoSprings.navTrail, _end.value, target, _end.velocity));
  }

  int _slotAt(double x, double width) =>
      ((x - OctoSizes.navRowPadding) / ((width - OctoSizes.navRowPadding * 2) / widget.tabs.length))
          .floor()
          .clamp(0, widget.tabs.length - 1);

  // Raw pointer handling instead of tap recognizers: a tap is never lost to touch slop, the
  // highlight follows the finger at once, and sliding along the bar picks the tab under it.
  void _down(PointerDownEvent e, double width) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _downAt = e.localPosition;
    _cancelled = false;
    final slot = _slotAt(e.localPosition.dx, width);
    setState(() => _pressed = slot);
    if (slot != widget.selected) _moveTo(slot);
  }

  void _move(PointerMoveEvent e, double width) {
    if (e.pointer != _pointer || _cancelled) return;
    // a drag well off the bar (into the page) gives up on choosing a tab
    if ((e.localPosition.dy - _downAt.dy).abs() > 72) {
      _cancel();
      return;
    }
    final slot = _slotAt(e.localPosition.dx, width);
    if (slot != _pressed) {
      HapticFeedback.selectionClick();
      setState(() => _pressed = slot);
      _moveTo(slot);
    }
  }

  void _up(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    final slot = _pressed;
    setState(() => _pressed = null);
    if (_cancelled || slot == null) return;
    HapticFeedback.lightImpact();
    _tap(slot);
    if (slot == widget.selected) _moveTo(slot);
  }

  void _cancel() {
    _cancelled = true;
    _pointer = null;
    setState(() => _pressed = null);
    _moveTo(widget.selected);
  }

  void _tap(int i) {
    if (i == _searchSlot && widget.onSearchDoubleTap != null) {
      // package:clock rather than DateTime.now(): the real clock on a phone, the fake one in
      // widget tests, so a busy test run can't stretch two quick taps past the window
      final now = clock.now();
      if (now.difference(_lastSearchTap) < kDoubleTapTimeout) {
        _lastSearchTap = DateTime.fromMillisecondsSinceEpoch(0);
        widget.onSearchDoubleTap!();
        return;
      }
      _lastSearchTap = now;
    }
    widget.onTap(i);
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(OctoSizes.navBarHeight / 2));
    final bar = SizedBox(
      height: OctoSizes.navBarHeight,
      child: Press3D(
        maxTilt: 4,
        pressedScale: 0.985,
        child: ChromeGlass(
          borderRadius: radius,
          accent: widget.accent,
          child: LayoutBuilder(
            builder: (context, constraints) => Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => _down(e, constraints.maxWidth),
              onPointerMove: (e) => _move(e, constraints.maxWidth),
              onPointerUp: _up,
              onPointerCancel: (_) => _cancel(),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: OctoSizes.navRowPadding),
                child: CustomPaint(
                  painter: NavHighlightPainter(start: _start, end: _end, count: widget.tabs.length),
                  child: Row(
                    children: [
                      for (var i = 0; i < widget.tabs.length; i++)
                        Expanded(
                          child: _NavTab(
                            spec: widget.tabs[i],
                            lit: i == (_pressed ?? widget.selected),
                            pressed: i == _pressed,
                            onTap: () => _tap(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: OctoSizes.navOuterHorizontal, vertical: OctoSizes.navOuterVertical),
      child: Center(
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: NavPill.maxWidth), child: bar),
      ),
    );
  }
}

/// Paints the lit tab's pill between the two spring-driven edges. Reads the controllers while
/// painting, so the slide never rebuilds the row.
class NavHighlightPainter extends CustomPainter {
  NavHighlightPainter({required this.start, required this.end, required this.count})
      : super(repaint: Listenable.merge([start, end]));

  final ValueListenable<double> start;
  final ValueListenable<double> end;
  final int count;

  /// The highlight's rect for edge positions [s] and [e] in a row of [size]. Public for tests.
  static Rect highlightRect(Size size, int count, double s, double e) {
    final slot = size.width / count;
    const halfGap = OctoSizes.navHighlightGap / 2;
    const inset = OctoSizes.navHighlightInset;
    final left = s * slot + halfGap;
    final right = (e + 1) * slot - halfGap;
    return Rect.fromLTRB(left, inset, right, size.height - inset);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (count == 0) return;
    final rect = highlightRect(size, count, start.value, end.value);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
      Paint()..color = OctoColors.chromeHighlight,
    );
  }

  @override
  bool shouldRepaint(NavHighlightPainter old) => old.count != count;
}

class _NavTab extends StatefulWidget {
  const _NavTab({required this.spec, required this.lit, required this.pressed, required this.onTap});

  final NavTabSpec spec;
  final bool lit;
  final bool pressed;

  /// Only used by accessibility services; touches go through the pill's pointer handling.
  final VoidCallback onTap;

  @override
  State<_NavTab> createState() => _NavTabState();
}

class _NavTabState extends State<_NavTab> with SingleTickerProviderStateMixin {
  late final AnimationController _scale = AnimationController.unbounded(vsync: this, value: 1);

  @override
  void didUpdateWidget(_NavTab old) {
    super.didUpdateWidget(old);
    if (old.pressed != widget.pressed) {
      _scale.animateWith(SpringSimulation(
        widget.pressed ? OctoSprings.pressIn : OctoSprings.pressOut,
        _scale.value,
        widget.pressed ? 0.85 : 1,
        _scale.velocity,
      ));
    }
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  Widget _icon(String asset, double size) {
    if (asset.endsWith('.svg')) {
      return SvgPicture.asset(
        asset,
        width: size,
        height: size,
        colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
      );
    }
    return Image.asset(asset, width: size * 1.18, height: size, filterQuality: FilterQuality.medium);
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    return Semantics(
      button: true,
      selected: widget.lit,
      label: spec.label,
      onTap: widget.onTap,
      child: SizedBox.expand(
        child: ScaleTransition(
          scale: _scale,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: widget.lit ? 1 : 0),
            duration: OctoMotion.ms(200),
            builder: (context, v, _) => Stack(
              alignment: Alignment.center,
              children: [
                Opacity(opacity: 0.7 * (1 - v), child: _icon(spec.icon, spec.iconSize)),
                Opacity(opacity: v, child: _icon(spec.iconLit, spec.iconSize)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
