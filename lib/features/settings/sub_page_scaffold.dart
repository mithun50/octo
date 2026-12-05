import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../core/design/press.dart';
import '../../core/design/responsive.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';

/// Mochy's SubSettingsScaffold (ui-reference.md section 8): page padding 20, a 40dp back
/// button, a 118dp expanded header whose big title shrinks to 0.62 beside the back button as
/// the page scrolls. Used by the settings sub-pages, the provider manager and see-all grids.
///
/// On wide screens the header and [slivers] stop growing at [maxContentWidth] and sit centred;
/// null lets them use the whole width (grids).
class SubPageScaffold extends StatelessWidget {
  const SubPageScaffold({
    super.key,
    required this.title,
    required this.slivers,
    this.onRefresh,
    this.trailing,
    this.controller,
    this.maxContentWidth = OctoLayout.contentMaxWidth,
  });

  final String title;
  final List<Widget> slivers;

  /// Enables pull to refresh.
  final Future<void> Function()? onRefresh;

  /// A button at the top right, level with the back button.
  final Widget? trailing;
  final ScrollController? controller;
  final double? maxContentWidth;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final titleHeight = MediaQuery.textScalerOf(context).scale(40);
    final max = maxContentWidth;
    final inset = max == null ? 0.0 : OctoLayout.centerInset(MediaQuery.sizeOf(context).width, max);
    Widget scroll = CustomScrollView(
      controller: controller,
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPersistentHeader(
          pinned: true,
          delegate: _CollapsingHeader(
            title: title,
            top: padding.top,
            titleHeight: titleHeight,
            trailing: trailing,
            inset: inset,
          ),
        ),
        if (max == null) ...slivers else SliverContentWidth(maxWidth: max, sliver: SliverMainAxisGroup(slivers: slivers)),
        SliverToBoxAdapter(
          child: SizedBox(height: padding.bottom + OctoSizes.navTotal + OctoSizes.miniPillHeight + 24),
        ),
      ],
    );
    final refresh = onRefresh;
    if (refresh != null) {
      scroll = RefreshIndicator(
        onRefresh: refresh,
        edgeOffset: padding.top + _CollapsingHeader.collapsedHeight,
        color: Colors.white,
        backgroundColor: OctoColors.field,
        child: scroll,
      );
    }
    return Material(color: OctoColors.background, child: scroll);
  }
}

/// The round back button of sub-pages: 40dp on #2C2C2E, 48dp touch target.
class SubPageBackButton extends StatelessWidget {
  const SubPageBackButton({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.88,
      semanticLabel: 'Back',
      onTap: onTap ?? () => Navigator.of(context).maybePop(),
      child: SizedBox.square(
        dimension: 48,
        child: Center(
          child: Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(color: OctoColors.fieldButton, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: const Icon(Icons.chevron_left_rounded, size: 26, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _CollapsingHeader extends SliverPersistentHeaderDelegate {
  _CollapsingHeader({required this.title, required this.top, required this.titleHeight, this.trailing, this.inset = 0});

  static const _headerTop = 16.0;
  static const _back = 40.0;
  static const _collapsedScale = 0.62;
  static const collapsedHeight = _headerTop + _back + 16;

  final String title;
  final double top;
  final double titleHeight;
  final Widget? trailing;

  /// Extra room each side, so the header lines up with a centred content column.
  final double inset;

  /// 118dp at the default text size, taller when the title grows with the text scale.
  @override
  double get maxExtent => top + _headerTop + _back + 12 + titleHeight + 10;

  @override
  double get minExtent => top + collapsedHeight;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final range = maxExtent - minExtent;
    final t = range <= 0 ? 1.0 : (shrinkOffset / range).clamp(0.0, 1.0);
    final expandedTop = top + _headerTop + _back + 12;
    final collapsedTop = top + _headerTop + (_back - titleHeight * _collapsedScale) / 2;
    final scale = lerpDouble(1, _collapsedScale, t)!;
    return ColoredBox(
      color: OctoColors.background,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: inset + 20 + lerpDouble(0, _back + 14, t)!,
            right: inset + 20 + (trailing == null ? 0 : 48 * t),
            top: lerpDouble(expandedTop, collapsedTop, t),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.topLeft,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: octoText(34, 40, weight: FontWeight.w700, color: Colors.white),
              ),
            ),
          ),
          Positioned(left: inset + 16, top: top + _headerTop - 4, child: const SubPageBackButton()),
          if (trailing != null) Positioned(right: inset + 16, top: top + _headerTop - 4, child: trailing!),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(_CollapsingHeader old) =>
      old.title != title ||
      old.top != top ||
      old.titleHeight != titleHeight ||
      old.trailing != trailing ||
      old.inset != inset;
}
