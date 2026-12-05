import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import 'motion.dart';
import 'press.dart';
import 'responsive.dart';
import 'theme.dart';
import 'tokens.dart';

/// Page scaffold for tab roots: a large title that the content scrolls under. With
/// [maxContentWidth] the title and content stop growing at that width and sit centred.
class OctoTabPage extends StatelessWidget {
  const OctoTabPage({
    super.key,
    required this.title,
    required this.slivers,
    this.controller,
    this.trailing,
    this.maxContentWidth,
  });

  final String title;
  final List<Widget> slivers;
  final ScrollController? controller;
  final Widget? trailing;
  final double? maxContentWidth;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final content = [
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, padding.top + 24, 20, 18),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: octoText(34, 40, weight: FontWeight.w700, color: Colors.white),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
      ...slivers,
    ];
    final max = maxContentWidth;
    return CustomScrollView(
      controller: controller,
      slivers: [
        if (max == null) ...content else SliverContentWidth(maxWidth: max, sliver: SliverMainAxisGroup(slivers: content)),
        SliverToBoxAdapter(child: SizedBox(height: padding.bottom + OctoSizes.navTotal + OctoSizes.miniPillHeight + 24)),
      ],
    );
  }
}

/// Mochy's rounded search field (SubSettingsScaffold / library search): 52dp, radius 26.
class OctoSearchField extends StatelessWidget {
  const OctoSearchField({super.key, required this.hint, this.focusNode, this.controller, this.onSubmitted});

  final String hint;
  final FocusNode? focusNode;
  final TextEditingController? controller;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      decoration: BoxDecoration(color: OctoColors.field, borderRadius: BorderRadius.circular(26)),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      alignment: Alignment.centerLeft,
      child: TextField(
        focusNode: focusNode,
        controller: controller,
        onSubmitted: onSubmitted,
        cursorColor: Colors.white,
        style: octoText(16, 22, color: Colors.white),
        decoration: InputDecoration(
          isCollapsed: true,
          border: InputBorder.none,
          hintText: hint,
          hintStyle: octoText(16, 22, color: const Color(0x80FFFFFF)),
        ),
      ),
    );
  }
}

/// A row of Mochy chips: the selected chip rounds from 8dp to 20dp corners on a bouncy spring.
class OctoChips extends StatelessWidget {
  const OctoChips({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.flagged = const {},
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;

  /// Indexes of chips that get a small red dot, for example providers that are not working.
  final Set<int> flagged;

  /// The red dot of a [flagged] chip, for tests.
  static const flagKey = ValueKey('octo-chip-flag');

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        itemCount: labels.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) => _Chip(
          label: labels[i],
          selected: i == selected,
          flagged: flagged.contains(i),
          onTap: () => onSelected(i),
        ),
      ),
    );
  }
}

class _Chip extends StatefulWidget {
  const _Chip({required this.label, required this.selected, required this.onTap, this.flagged = false});

  final String label;
  final bool selected;
  final bool flagged;
  final VoidCallback onTap;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> with SingleTickerProviderStateMixin {
  late final AnimationController _r = AnimationController.unbounded(vsync: this, value: widget.selected ? 1 : 0);

  @override
  void didUpdateWidget(_Chip old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) {
      _r.animateWith(SpringSimulation(OctoSprings.chip, _r.value, widget.selected ? 1 : 0, _r.velocity));
    }
  }

  @override
  void dispose() {
    _r.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.92,
      onTap: widget.onTap,
      semanticLabel: widget.flagged ? '${widget.label}, not working' : widget.label,
      child: AnimatedBuilder(
        animation: _r,
        builder: (context, _) {
          final v = _r.value;
          final radius = (8 + 12 * v).clamp(4.0, 24.0);
          final text = Text(
            widget.label,
            style: octoText(14, 18, color: Color.lerp(const Color(0xB3FFFFFF), Colors.white, v.clamp(0.0, 1.0))),
          );
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Color.lerp(OctoColors.field, const Color(0xFF3A3A3D), v.clamp(0.0, 1.0)),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: widget.flagged
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const DecoratedBox(
                        key: OctoChips.flagKey,
                        decoration: BoxDecoration(color: OctoColors.error, shape: BoxShape.circle),
                        child: SizedBox.square(dimension: 7),
                      ),
                      const SizedBox(width: 7),
                      text,
                    ],
                  )
                : text,
          );
        },
      ),
    );
  }
}

/// A dark rounded card, as Mochy's settings and library cards.
class OctoCard extends StatelessWidget {
  const OctoCard({super.key, required this.child, this.padding = const EdgeInsets.all(20), this.radius = 28, this.color});

  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(color: color ?? const Color(0xFF141416), borderRadius: BorderRadius.circular(radius)),
      child: child,
    );
  }
}

/// A two-option switch with a sliding thumb on a spring (the Search tab's Music / Watch).
class OctoSegmented extends StatefulWidget {
  const OctoSegmented({super.key, required this.labels, required this.selected, required this.onChanged});

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  State<OctoSegmented> createState() => _OctoSegmentedState();
}

class _OctoSegmentedState extends State<OctoSegmented> with SingleTickerProviderStateMixin {
  late final AnimationController _x = AnimationController.unbounded(vsync: this, value: widget.selected.toDouble());

  @override
  void didUpdateWidget(OctoSegmented old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) {
      _x.animateWith(SpringSimulation(OctoMotion.spring(0.72, 520), _x.value, widget.selected.toDouble(), _x.velocity));
    }
  }

  @override
  void dispose() {
    _x.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: OctoColors.field, borderRadius: BorderRadius.circular(22)),
      child: LayoutBuilder(builder: (context, c) {
        final slot = c.maxWidth / widget.labels.length;
        return Stack(
          children: [
            AnimatedBuilder(
              animation: _x,
              builder: (context, _) => Positioned(
                left: _x.value * slot,
                top: 0,
                bottom: 0,
                width: slot,
                child: Container(
                  decoration: BoxDecoration(color: const Color(0xFF3A3A3D), borderRadius: BorderRadius.circular(18)),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < widget.labels.length; i++)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.onChanged(i),
                      child: Center(
                        child: Text(
                          widget.labels[i],
                          style: octoText(15, 20, color: i == widget.selected ? Colors.white : const Color(0x99FFFFFF)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      }),
    );
  }
}
