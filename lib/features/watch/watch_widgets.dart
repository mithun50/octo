/// Widgets shared by the Watch screens: images, poster cards and rows, bones, error rows,
/// pills, the add-source field, the provider download card and small dialogs.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/onboarding_finish.dart';
import '../../core/design/press.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../watch/models.dart';
import '../../watch/watch_providers.dart';
import 'watch_common.dart';

const _placeholderColor = Color(0xFF1C1C1E);

/// Default poster shape (Requirement 21.4) and the card width asked for the Watch rows.
const double defaultPosterRatio = 2 / 3;
const double posterCardWidth = 120;
const double posterRadius = 16;

/// A network image decoded at the size it is drawn ([cacheWidth] logical pixels times the
/// device pixel ratio), with a dark placeholder while it loads or when it fails. Only http(s)
/// URLs are loaded.
class WatchImage extends StatelessWidget {
  const WatchImage({
    super.key,
    required this.url,
    required this.cacheWidth,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.fadeIn = const Duration(milliseconds: 200),
    this.placeholder,
  });

  final String? url;
  final double cacheWidth;
  final BoxFit fit;
  final Alignment alignment;
  final Duration fadeIn;
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    final fallback = placeholder ?? const ColoredBox(color: _placeholderColor, child: SizedBox.expand());
    final link = url?.trim();
    if (!isWebUrl(link)) return fallback;
    final px = (cacheWidth * MediaQuery.devicePixelRatioOf(context)).round().clamp(32, 2400);
    return CachedNetworkImage(
      imageUrl: link!,
      fit: fit,
      alignment: alignment,
      memCacheWidth: px,
      maxWidthDiskCache: px,
      fadeInDuration: fadeIn,
      fadeOutDuration: Duration.zero,
      placeholder: (_, _) => fallback,
      errorWidget: (_, _, _) => fallback,
      errorListener: (_) {},
    );
  }
}

/// A small dark label over a poster (`tag`, `cornerTag`).
class PosterBadge extends StatelessWidget {
  const PosterBadge(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 96),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(6)),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: octoText(10, 14, color: Colors.white),
      ),
    );
  }
}

/// The height a poster card's title takes: two lines of 13/17 at the user's text scale.
double posterTitleHeight(BuildContext context) => MediaQuery.textScalerOf(context).scale(17) * 2 + 2;

/// A poster: the image at [imageHeight] (cropped to the card), `tag` bottom left, `cornerTag`
/// top right, and the title under it.
class PosterCard extends StatelessWidget {
  const PosterCard({
    super.key,
    required this.post,
    required this.width,
    required this.imageHeight,
    required this.onTap,
  });

  final Post post;
  final double width;
  final double imageHeight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = (post.borderRadius ?? posterRadius).clamp(0.0, 40.0);
    final tag = post.tag?.trim();
    final corner = post.cornerTag?.trim();
    return PressBounce(
      pressedScale: 0.95,
      semanticLabel: post.title,
      onTap: onTap,
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HoverLift(
              child: SizedBox(
                width: width,
                height: imageHeight,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      WatchImage(url: post.image, cacheWidth: width),
                      if (tag != null && tag.isNotEmpty) Positioned(left: 6, bottom: 6, child: PosterBadge(tag)),
                      if (corner != null && corner.isNotEmpty) Positioned(right: 6, top: 6, child: PosterBadge(corner)),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              post.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: octoText(13, 17, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}

/// Card width and image height for a row whose posts have [ratio] (width / height): portrait
/// posters are [posterCardWidth] wide, landscape ones 200.
/// [scale] grows the card on big screens (see [posterScaleOf]).
({double width, double imageHeight}) posterSize(double? ratio, {double scale = 1}) {
  final r = (ratio ?? defaultPosterRatio).clamp(0.4, 2.4);
  final width = (r > 1 ? 200.0 : posterCardWidth) * scale;
  return (width: width, imageHeight: width / r);
}

/// How much bigger posters are drawn than on a phone: 1 below 600dp, 1.2 on tablets and
/// desktop windows (where the desktop zoom enlarges them again).
double posterScaleOf(BuildContext context) => MediaQuery.sizeOf(context).width < 600 ? 1 : 1.2;

/// Lifts [child] a little while the mouse is over it. Does nothing on touch screens.
class HoverLift extends StatefulWidget {
  const HoverLift({super.key, required this.child, this.scale = 1.05});

  final Widget child;
  final double scale;

  @override
  State<HoverLift> createState() => _HoverLiftState();
}

class _HoverLiftState extends State<HoverLift> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: AnimatedScale(
        scale: _over ? widget.scale : 1,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// A horizontal row of poster cards, built lazily.
class PosterRow extends StatelessWidget {
  const PosterRow({super.key, required this.posts, required this.onOpen});

  final List<Post> posts;
  final ValueChanged<Post> onOpen;

  @override
  Widget build(BuildContext context) {
    final size = posterSize(posts.isEmpty ? null : posts.first.aspectRatio, scale: posterScaleOf(context));
    return SizedBox(
      height: size.imageHeight + 8 + posterTitleHeight(context),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: OctoSizes.homeContentInset - 12),
        itemCount: posts.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) => PosterCard(
          post: posts[i],
          width: size.width,
          imageHeight: size.imageHeight,
          onTap: () => onOpen(posts[i]),
        ),
      ),
    );
  }
}

/// A static bone (no shimmer, so a loading screen draws no frames).
class Bone extends StatelessWidget {
  const Bone({super.key, this.width, this.height, this.radius = 20});

  final double? width;
  final double? height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(color: OctoColors.bones, borderRadius: BorderRadius.circular(radius)),
    );
  }
}

/// Bones in the shape of a [PosterRow] while its posts load.
class PosterBonesRow extends StatelessWidget {
  const PosterBonesRow({super.key, this.count = 5});

  final int count;

  @override
  Widget build(BuildContext context) {
    final size = posterSize(null, scale: posterScaleOf(context));
    return SizedBox(
      height: size.imageHeight + 8 + posterTitleHeight(context),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: OctoSizes.homeContentInset - 12),
        itemCount: count,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Bone(width: size.width, height: size.imageHeight, radius: posterRadius),
            const SizedBox(height: 10),
            Bone(width: size.width * 0.7, height: 10, radius: 5),
          ],
        ),
      ),
    );
  }
}

/// A row title in the Mochy home style (white 69%, chevron at 55%); tappable when [onTap].
/// [strapline] sits small above it ("Latest" over a provider's name), [trailing] at the end.
class WatchSectionHeader extends StatelessWidget {
  const WatchSectionHeader(this.title, {super.key, this.onTap, this.strapline, this.trailing});

  final String title;
  final VoidCallback? onTap;
  final String? strapline;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final strap = strapline?.trim();
    final heading = Row(
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: octoText(19, 24, color: const Color(0xB0FFFFFF)),
          ),
        ),
        if (onTap != null) ...[
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right_rounded, size: 22, color: Color(0x8CFFFFFF)),
        ],
      ],
    );
    Widget row = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (strap != null && strap.isNotEmpty)
          Text(strap, maxLines: 1, overflow: TextOverflow.ellipsis, style: octoText(13, 17, color: const Color(0x80FFFFFF))),
        heading,
      ],
    );
    if (onTap != null) {
      row = PressBounce(pressedScale: 0.97, semanticLabel: 'See all $title', onTap: onTap, child: row);
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(OctoSizes.homeContentInset, 0, trailing == null ? OctoSizes.homeContentInset : 20, 12),
      child: trailing == null
          ? Align(alignment: Alignment.centerLeft, child: row)
          : Row(
              children: [
                Expanded(child: Align(alignment: Alignment.centerLeft, child: row)),
                const SizedBox(width: 8),
                trailing!,
              ],
            ),
    );
  }
}

/// A light pill button: Mochy's hero pill (white 64%, #2F2F2F content) or [filled] white.
class WatchPillButton extends StatelessWidget {
  const WatchPillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.height = 40,
    this.filled = false,
    this.busy = false,
    this.dark = false,
    this.glass = false,
  });

  /// A see-through grey pill with white content, for buttons over artwork.
  final bool glass;

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final double height;
  final bool filled;
  final bool busy;

  /// The dark #2C2C2E pill with white content.
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final Color fill;
    final Color content;
    if (glass) {
      fill = const Color(0x8C505054);
      content = Colors.white;
    } else if (dark) {
      fill = OctoColors.fieldButton;
      content = Colors.white;
    } else if (filled) {
      fill = Colors.white;
      content = Colors.black;
    } else {
      fill = OctoColors.heroPillFill;
      content = OctoColors.heroPillContent;
    }
    final enabled = onTap != null && !busy;
    return Opacity(
      opacity: onTap == null ? 0.45 : 1,
      child: PressBounce(
        pressedScale: 0.92,
        semanticLabel: label,
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: height, minWidth: height),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: height * 0.45),
            decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(height / 2)),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy)
                  SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: content),
                  )
                else if (icon != null)
                  Icon(icon, size: height * 0.45, color: content),
                if ((busy || icon != null) && label.isNotEmpty) const SizedBox(width: 6),
                if (label.isNotEmpty)
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: octoText(height >= 40 ? 15 : 13, 20, color: content),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A round icon-only button with a 48dp touch target.
class WatchIconButton extends StatelessWidget {
  const WatchIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.size = 40,
    this.color = const Color(0xB31C1C1E),
    this.iconColor = Colors.white,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;
  final Color color;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.88,
      semanticLabel: label,
      onTap: onTap,
      child: SizedBox.square(
        dimension: size < 48 ? 48 : size,
        child: Center(
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(icon, size: size * 0.55, color: iconColor),
          ),
        ),
      ),
    );
  }
}

/// A failed row or list: what went wrong ([title], when given), the provider's message and a
/// Retry pill.
class WatchErrorRow extends StatelessWidget {
  const WatchErrorRow({super.key, required this.message, required this.onRetry, this.title, this.inset = OctoSizes.homeContentInset});

  final String message;
  final VoidCallback onRetry;

  /// The kind of failure in plain words (`describeWatchError`), shown above [message].
  final String? title;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final heading = title?.trim();
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: OctoCard(
        radius: 22,
        padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
        child: Row(
          children: [
            const Icon(Icons.error_outline_rounded, size: 20, color: OctoColors.error),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (heading != null && heading.isNotEmpty && heading != message.trim())
                    Text(
                      heading,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: octoText(14, 19, weight: FontWeight.w700, color: Colors.white),
                    ),
                  Text(
                    message,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: octoText(13, 18, color: const Color(0xCCFFFFFF)),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            WatchPillButton(label: 'Retry', icon: Icons.refresh_rounded, height: 36, dark: true, onTap: onRetry),
          ],
        ),
      ),
    );
  }
}

/// The card that replaces a provider's home when the whole provider failed: the plain-language
/// [text] (no raw error), Retry, "Try `next provider`" and, when the site seems to have moved,
/// "Change site address". The technical text is behind "Details".
class ProviderErrorCard extends StatefulWidget {
  const ProviderErrorCard({
    super.key,
    required this.text,
    required this.onRetry,
    this.nextName,
    this.onTryNext,
    this.onChangeSite,
    this.inset = 20,
  });

  final ProviderFailureText text;
  final VoidCallback onRetry;

  /// The provider [onTryNext] switches to.
  final String? nextName;
  final VoidCallback? onTryNext;

  /// Offered when [ProviderFailureText.siteMoved].
  final VoidCallback? onChangeSite;
  final double inset;

  @override
  State<ProviderErrorCard> createState() => _ProviderErrorCardState();
}

class _ProviderErrorCardState extends State<ProviderErrorCard> {
  bool _details = false;

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    final next = widget.nextName;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.inset),
      child: OctoCard(
        radius: 26,
        padding: const EdgeInsets.fromLTRB(20, 18, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.error_outline_rounded, size: 22, color: OctoColors.error),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(text.title, style: octoText(17, 22, weight: FontWeight.w700, color: Colors.white)),
                      const SizedBox(height: 6),
                      Text(text.body, style: octoText(14, 20, color: const Color(0xCCFFFFFF))),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                WatchPillButton(label: 'Retry', icon: Icons.refresh_rounded, height: 36, dark: true, onTap: widget.onRetry),
                if (next != null && widget.onTryNext != null)
                  WatchPillButton(label: 'Try $next', icon: Icons.swap_horiz_rounded, height: 36, filled: true, onTap: widget.onTryNext),
                if (text.siteMoved && widget.onChangeSite != null)
                  WatchPillButton(label: 'Change site address', icon: Icons.link_rounded, height: 36, dark: true, onTap: widget.onChangeSite),
              ],
            ),
            const SizedBox(height: 4),
            PressBounce(
              pressedScale: 0.96,
              semanticLabel: _details ? 'Hide details' : 'Details',
              onTap: () => setState(() => _details = !_details),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_details ? 'Hide details' : 'Details', style: octoText(13, 18, color: const Color(0x99FFFFFF))),
                    Icon(
                      _details ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      size: 18,
                      color: const Color(0x99FFFFFF),
                    ),
                  ],
                ),
              ),
            ),
            if (_details)
              SelectableText(text.details, style: octoText(12, 17, color: const Color(0x80FFFFFF))),
          ],
        ),
      ),
    );
  }
}

/// The dark fade behind a page's fixed header (logo, island, title), as Mochy's home has it:
/// a soft glow at rest that turns into a near-black band as [controller] scrolls, so text
/// sliding up never shows through the header's own text. Ignores touches.
class HeaderScrim extends StatelessWidget {
  const HeaderScrim({super.key, required this.controller, this.extent = 150, this.fadeDistance = 160});

  final ScrollController controller;

  /// How far below the status bar the fade reaches.
  final double extent;

  /// The scroll offset at which the band is fully dark.
  final double fadeDistance;

  /// The scroll-linked layer, an [Opacity], for tests.
  static const scrollLayerKey = ValueKey('header-scrim-scroll-layer');

  /// The band's opacity at scroll [offset].
  static double opacityAt(double offset, double fadeDistance) =>
      fadeDistance <= 0 ? 1 : (offset / fadeDistance).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      height: top + extent,
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // the resting glow, as strong as the music home's
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x8C000000), Color(0x00000000)],
                ),
              ),
            ),
            AnimatedBuilder(
              animation: controller,
              builder: (context, child) {
                final offset = controller.hasClients && controller.positions.length == 1 ? controller.offset : 0.0;
                return Opacity(key: scrollLayerKey, opacity: opacityAt(offset, fadeDistance), child: child);
              },
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0, 0.55, 1],
                    colors: [Color(0xF2000000), Color(0xD9000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
/// A provider's icon in a rounded tile, or its first letter when there is no usable icon.
class ProviderIcon extends StatelessWidget {
  const ProviderIcon({super.key, required this.url, required this.name, this.size = 40});

  final String url;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final letter = Center(
      child: Text(
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: octoText(size * 0.42, size * 0.5, weight: FontWeight.w700, color: Colors.white),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.3),
      child: SizedBox.square(
        dimension: size,
        child: ColoredBox(
          color: OctoColors.fieldButton,
          child: WatchImage(url: url, cacheWidth: size, fit: BoxFit.cover, placeholder: letter),
        ),
      ),
    );
  }
}

/// The paste field for a provider source and its "Add source" button. Adds the source through
/// the repository (which fetches its manifest to check it) and hands it to [onAdded].
class AddSourceField extends ConsumerStatefulWidget {
  const AddSourceField({super.key, this.onAdded});

  final ValueChanged<ProviderSource>? onAdded;

  @override
  ConsumerState<AddSourceField> createState() => _AddSourceFieldState();
}

class _AddSourceFieldState extends ConsumerState<AddSourceField> {
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final input = _text.text.trim();
    if (input.isEmpty) {
      setState(() => _error = 'Paste a source first');
      return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final source = await container.read(watchRepositoryProvider).addSource(input);
      // before the sources refresh: the card holding this field may go away with it
      if (mounted) {
        _text.clear();
        setState(() => _busy = false);
        widget.onAdded?.call(source);
      }
      container.invalidate(watchSourcesProvider);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = watchErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OctoSearchField(
          controller: _text,
          hint: 'GitHub user like Zenda-Cross, or a manifest URL',
          onSubmitted: (_) => _add(),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
            child: Text(_error!, style: octoText(13, 18, color: OctoColors.error)),
          ),
        const SizedBox(height: 14),
        Center(
          child: WatchPillButton(
            label: 'Add source',
            icon: Icons.add_rounded,
            height: 44,
            filled: true,
            busy: _busy,
            onTap: _add,
          ),
        ),
      ],
    );
  }
}

/// "Downloading providers 2/6" while the downloads started by onboarding run, and which ones
/// failed once they are done (dismissible).
class InstallProgressCard extends StatefulWidget {
  const InstallProgressCard({super.key, this.padding = const EdgeInsets.fromLTRB(20, 0, 20, 20)});

  final EdgeInsets padding;

  @override
  State<InstallProgressCard> createState() => _InstallProgressCardState();
}

class _InstallProgressCardState extends State<InstallProgressCard> {
  ProviderInstallProgress? _dismissed;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ProviderInstallProgress>(
      valueListenable: providerInstallProgress,
      builder: (context, p, _) {
        if (p.running) {
          final share = p.total == 0 ? 0.0 : (p.done / p.total).clamp(0.0, 1.0);
          return Padding(
            padding: widget.padding,
            child: OctoCard(
              radius: 22,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Downloading providers ${p.done}/${p.total}',
                          style: octoText(15, 20, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: share,
                      minHeight: 4,
                      color: Colors.white,
                      backgroundColor: const Color(0x3DFFFFFF),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        if (p.failed.isEmpty || identical(p, _dismissed)) return const SizedBox.shrink();
        return Padding(
          padding: widget.padding,
          child: OctoCard(
            radius: 22,
            padding: const EdgeInsets.fromLTRB(18, 10, 6, 10),
            child: Row(
              children: [
                const Icon(Icons.error_outline_rounded, size: 20, color: OctoColors.error),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    "Couldn't download ${p.failed.join(', ')}",
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: octoText(13, 18, color: const Color(0xCCFFFFFF)),
                  ),
                ),
                WatchIconButton(
                  icon: Icons.close_rounded,
                  label: 'Dismiss',
                  size: 32,
                  color: Colors.transparent,
                  onTap: () => setState(() => _dismissed = p),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A dark confirm dialog; true when the user pressed [confirm].
Future<bool> showOctoConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => OctoDialog(
      title: title,
      message: message,
      actions: [
        OctoDialogAction(label: 'Cancel', onTap: () => Navigator.of(context).pop(false)),
        OctoDialogAction(label: confirm, destructive: destructive, onTap: () => Navigator.of(context).pop(true)),
      ],
    ),
  );
  return result ?? false;
}

/// A short message in a Mochy toast-like floating bar above the nav pill.
void showOctoMessage(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final bottom = MediaQuery.paddingOf(context).bottom + OctoSizes.navTotal + OctoSizes.miniPillHeight + 12;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(20, 0, 20, bottom),
        backgroundColor: OctoColors.toast,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        content: Text(message, style: octoText(15, 20, color: Colors.white)),
      ),
    );
}

class OctoDialogAction {
  const OctoDialogAction({required this.label, required this.onTap, this.destructive = false});
  final String label;
  final VoidCallback onTap;
  final bool destructive;
}

/// Mochy-styled dialog: #1C1C1E, corner 28, Inter.
class OctoDialog extends StatelessWidget {
  const OctoDialog({super.key, required this.title, required this.message, required this.actions, this.extra});

  final String title;
  final String message;
  final List<OctoDialogAction> actions;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: OctoColors.field,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(title, style: octoText(20, 26, weight: FontWeight.w700, color: Colors.white)),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(message, style: octoText(14, 20, color: const Color(0xB3FFFFFF))),
                ),
              ),
              ?extra,
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 4,
                  children: [
                    for (final a in actions)
                      TextButton(
                        onPressed: a.onTap,
                        style: TextButton.styleFrom(
                          foregroundColor: a.destructive ? OctoColors.error : Colors.white,
                          minimumSize: const Size(64, 48),
                        ),
                        child: Text(a.label, style: octoText(15, 20)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
