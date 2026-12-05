import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../core/design/chrome_glass.dart';
import '../../core/design/motion.dart';
import '../../core/design/press.dart';
import '../../core/design/theme.dart';
import '../../core/settings/app_mode.dart';

/// What the island shows for each mode.
extension AppModeLabels on AppMode {
  String get label => switch (this) {
        AppMode.music => 'Music',
        AppMode.movies => 'Movies',
        AppMode.everything => 'Everything',
      };

  String get subtitle => switch (this) {
        AppMode.music => 'Songs, albums, artists',
        AppMode.movies => 'Movies, series and anime from your providers',
        AppMode.everything => 'Music and movies together',
      };

  IconData get icon => switch (this) {
        AppMode.music => Icons.music_note_rounded,
        AppMode.movies => Icons.movie_rounded,
        AppMode.everything => Icons.all_inclusive_rounded,
      };
}

/// The mode switch at the top of the shell, like ChatGPT's model picker: a small glass capsule
/// that springs open, dynamic island style, into a panel listing the three modes.
///
/// Mount it over the whole shell: it takes touches only on the capsule, or everywhere while the
/// panel is open (a tap outside closes it, as does system back).
class ModeIsland extends StatefulWidget {
  const ModeIsland({
    super.key,
    required this.mode,
    required this.onSelected,
    this.visible = true,
    this.accent,
  });

  final AppMode mode;
  final ValueChanged<AppMode> onSelected;

  /// False on detail pages and while the player is open: the island fades and slides up out of
  /// the way, and closes if it was open.
  final bool visible;

  /// The open page's accent, washed over the glass like the nav pill's.
  final Color? accent;

  /// From the top of the screen below the status bar to the top of the hit box.
  static const double top = 8;

  /// The capsule's touch target: taller than the capsule it draws.
  static const double hitHeight = 48;
  static const double capsuleHeight = 38;
  static const double maxCollapsedWidth = 140;
  static const double minCollapsedWidth = 96;
  static const double rowHeight = 60;
  static const double panelPadding = 8;
  static const double maxPanelWidth = 340;

  /// Extra top padding for tab roots whose title sits at the top, so the title starts below the
  /// island instead of under it (see [IslandInset]).
  static const double pageInset = 40;

  /// The capsule's hit box, for tests.
  static const capsuleKey = ValueKey('mode-island-capsule');

  /// The panel row for [mode], for tests.
  static ValueKey<String> rowKey(AppMode mode) => ValueKey('mode-island-row-${mode.name}');

  static const barrierKey = ValueKey('mode-island-barrier');

  @override
  State<ModeIsland> createState() => ModeIslandState();
}

class ModeIslandState extends State<ModeIsland> with SingleTickerProviderStateMixin {
  /// The morph: 0 the capsule, 1 the open panel; the open spring overshoots a little.
  late final AnimationController _t = AnimationController.unbounded(vsync: this);
  bool _open = false;

  /// Whether the panel is open, or opening.
  bool get isOpen => _open;

  static TextStyle get _labelStyle => octoText(14, 18, color: Colors.white);

  @override
  void didUpdateWidget(ModeIsland oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible && _open) close();
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  void open() {
    if (_open || !widget.visible) return;
    HapticFeedback.lightImpact();
    setState(() => _open = true);
    _animate(1, OctoMotion.spring(0.74, 380));
  }

  void close() {
    if (!_open) return;
    setState(() => _open = false);
    _animate(0, OctoMotion.spring(1.0, 520));
  }

  void _animate(double target, SpringDescription spring) {
    if (!OctoMotion.enabled.value) {
      _t.value = target;
      return;
    }
    _t.animateWith(SpringSimulation(spring, _t.value, target, _t.velocity)).then((_) {
      // a spring stops within its tolerance of the target; land on it exactly
      if (mounted && _open == (target == 1)) _t.value = target;
    });
  }

  /// System back while open closes the panel and goes no further.
  Future<bool> _onBack() async {
    close();
    return true;
  }

  void _select(AppMode mode) {
    HapticFeedback.selectionClick();
    if (mode != widget.mode) widget.onSelected(mode);
    close();
  }

  /// The capsule's width for [mode]: icon, label and chevron, at most [ModeIsland.maxCollapsedWidth].
  double _collapsedWidth(BuildContext context, AppMode mode) {
    final painter = TextPainter(
      text: TextSpan(text: mode.label, style: _labelStyle),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    // 12 padding, 16 icon, 6 gap, label, 2 gap, 16 chevron, 12 padding
    return (width + 64).ceilToDouble().clamp(ModeIsland.minCollapsedWidth, ModeIsland.maxCollapsedWidth);
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final screen = MediaQuery.sizeOf(context);
    final panelWidth = math.min(screen.width - 24, ModeIsland.maxPanelWidth);
    final panelHeight = AppMode.values.length * ModeIsland.rowHeight + ModeIsland.panelPadding * 2;

    final island = TweenAnimationBuilder<double>(
      tween: Tween(end: _collapsedWidth(context, widget.mode)),
      duration: OctoMotion.ms(280),
      curve: OctoCurves.fastOutSlowIn,
      builder: (context, collapsedWidth, _) => AnimatedBuilder(
        animation: _t,
        builder: (context, _) => _morph(collapsedWidth, panelWidth, panelHeight, screen.width),
      ),
    );

    final hasDispatcher = Router.maybeOf(context)?.backButtonDispatcher != null;
    final Widget layer = AnimatedBuilder(
        animation: _t,
        builder: (context, child) {
          final t = _t.value.clamp(0.0, 1.0);
          return Stack(
            fit: StackFit.expand,
            children: [
              if (_open || t > 0.001)
                Positioned.fill(
                  key: ModeIsland.barrierKey,
                  child: Semantics(
                    label: 'Close mode menu',
                    button: true,
                    onTap: close,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: close,
                      child: ColoredBox(color: Color.fromRGBO(0, 0, 0, 0.32 * t)),
                    ),
                  ),
                ),
              Positioned(
                key: const ValueKey('mode-island'),
                top: padding.top + ModeIsland.top,
                left: 0,
                right: 0,
                child: child!,
              ),
              // mounted only while open, so it takes priority over the player's and the tabs' back
              if (_open && hasDispatcher)
                Positioned(
                  key: const ValueKey('mode-island-back'),
                  left: 0,
                  top: 0,
                  child: BackButtonListener(onBackButtonPressed: _onBack, child: const SizedBox.shrink()),
                ),
            ],
          );
        },
        child: Center(
          child: IgnorePointer(
            ignoring: !widget.visible,
            child: AnimatedOpacity(
              opacity: widget.visible ? 1 : 0,
              duration: OctoMotion.ms(widget.visible ? 240 : 180),
              curve: OctoCurves.fastOutSlowIn,
              child: AnimatedSlide(
                offset: widget.visible ? Offset.zero : const Offset(0, -0.6),
                duration: OctoMotion.ms(widget.visible ? 320 : 220),
                curve: OctoCurves.fastOutSlowIn,
                child: island,
              ),
            ),
          ),
        ),
      );
    if (hasDispatcher) return layer;
    // without a Router (a bare Navigator) system back reaches the island through PopScope
    return PopScope(
      canPop: !_open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: layer,
    );
  }

  Widget _morph(double collapsedWidth, double panelWidth, double panelHeight, double screenWidth) {
    final raw = _t.value;
    final t = raw.clamp(0.0, 1.0);
    const capsule = ModeIsland.capsuleHeight;
    final width = lerpDouble(collapsedWidth, panelWidth, raw)!.clamp(collapsedWidth * 0.9, screenWidth - 8);
    final height = math.max(capsule * 0.9, lerpDouble(capsule, panelHeight, raw)!);
    final radius = lerpDouble(capsule / 2, 26, t)!;
    final capsuleOpacity = (1 - t / 0.3).clamp(0.0, 1.0);
    final panelOpacity = ((t - 0.35) / 0.5).clamp(0.0, 1.0);

    final glass = SizedBox(
      width: width,
      height: height,
      child: ChromeGlass(
        borderRadius: BorderRadius.circular(radius),
        accent: widget.accent,
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              if (capsuleOpacity > 0)
                Positioned.fill(
                  key: const ValueKey('capsule'),
                  child: OverflowBox(
                    alignment: Alignment.topCenter,
                    minWidth: collapsedWidth,
                    maxWidth: collapsedWidth,
                    minHeight: capsule,
                    maxHeight: capsule,
                    child: Opacity(opacity: capsuleOpacity, child: _capsuleContent()),
                  ),
                ),
              if (t > 0.001)
                Positioned.fill(
                  key: const ValueKey('panel'),
                  child: OverflowBox(
                    alignment: Alignment.topCenter,
                    minWidth: panelWidth,
                    maxWidth: panelWidth,
                    minHeight: panelHeight,
                    maxHeight: panelHeight,
                    child: IgnorePointer(
                      ignoring: !_open || t < 0.6,
                      child: Opacity(opacity: panelOpacity, child: _panelContent()),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return GestureDetector(
      key: ModeIsland.capsuleKey,
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: _open ? null : open,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: 4,
          vertical: (ModeIsland.hitHeight - ModeIsland.capsuleHeight) / 2,
        ),
        child: glass,
      ),
    );
  }

  Widget _capsuleContent() {
    final mode = widget.mode;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(mode.icon, size: 16, color: Colors.white),
          const SizedBox(width: 6),
          Flexible(
            child: Text(mode.label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: _labelStyle),
          ),
          const SizedBox(width: 2),
          const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: Color(0xB3FFFFFF)),
        ],
      ),
    );
    if (_open) return ExcludeSemantics(child: content);
    return Semantics(
      container: true,
      button: true,
      label: 'Mode: ${mode.label}',
      hint: 'Switch between Music, Movies and Everything',
      onTap: open,
      child: ExcludeSemantics(child: content),
    );
  }

  Widget _panelContent() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ModeIsland.panelPadding),
      child: Column(
        children: [
          for (final m in AppMode.values)
            _ModeRow(
              key: ModeIsland.rowKey(m),
              mode: m,
              current: m == widget.mode,
              onTap: () => _select(m),
            ),
        ],
      ),
    );
  }
}

class _ModeRow extends StatelessWidget {
  const _ModeRow({super.key, required this.mode, required this.current, required this.onTap});

  final AppMode mode;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      selected: current,
      label: '${mode.label}, ${mode.subtitle}',
      onTap: onTap,
      child: ExcludeSemantics(
        child: PressBounce(
          pressedScale: 0.97,
          onTap: onTap,
          child: SizedBox(
            height: ModeIsland.rowHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: current ? const Color(0x2EFFFFFF) : const Color(0x14FFFFFF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Icon(mode.icon, size: 19, color: Colors.white),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          mode.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: octoText(15, 19, color: Colors.white),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          mode.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          softWrap: false,
                          style: octoText(12, 16, weight: FontWeight.w500, color: const Color(0x99FFFFFF)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 22,
                    child: current ? const Icon(Icons.check_rounded, size: 20, color: Colors.white) : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gives a tab's root page room for the [ModeIsland]: the page sees a top padding
/// [ModeIsland.pageInset] taller, so a title at its top starts below the island. Only the root
/// page is wrapped; pages pushed over it keep the real padding (the island hides there).
class IslandInset extends StatelessWidget {
  const IslandInset({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(
        padding: mq.padding.copyWith(top: mq.padding.top + ModeIsland.pageInset),
        viewPadding: mq.viewPadding.copyWith(top: mq.viewPadding.top + ModeIsland.pageInset),
      ),
      child: child,
    );
  }
}
