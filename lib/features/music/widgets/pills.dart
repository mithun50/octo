import 'package:flutter/material.dart';

import '../../../core/design/press.dart';
import 'music_style.dart';

/// Mochy's light pill (PlayPill / the hero pill): white 64% fill, #2F2F2F glyph and label.
class LightPill extends StatelessWidget {
  const LightPill({
    super.key,
    required this.label,
    this.icon,
    this.trailingIcon,
    required this.onTap,
    this.height = MusicSizes.pill,
  });

  final String label;
  final IconData? icon;
  final IconData? trailingIcon;
  final VoidCallback? onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scale = height / MusicSizes.pill;
    return PressBounce(
      pressedScale: 0.92,
      onTap: onTap,
      semanticLabel: label,
      child: ExcludeSemantics(
        child: Container(
          height: height,
          padding: EdgeInsets.only(left: (icon != null ? 19 : 17) * scale, right: 17 * scale),
          decoration: BoxDecoration(color: MusicColors.pillFill, borderRadius: BorderRadius.circular(height / 2)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 19 * scale, color: MusicColors.pillContent),
                SizedBox(width: 7 * scale),
              ],
              Text(label, style: MusicText.pill.copyWith(fontSize: 16 * scale.clamp(1.0, 1.1))),
              if (trailingIcon != null) ...[
                SizedBox(width: 5 * scale),
                Icon(trailingIcon, size: 16 * scale, color: MusicColors.pillContent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Mochy's round action (CircleAction): the same fill, a 17dp glyph.
class CircleAction extends StatelessWidget {
  const CircleAction({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.size = MusicSizes.pill,
    this.color = MusicColors.pillContent,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onTap;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.88,
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(color: MusicColors.pillFill, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Icon(icon, size: size * 0.52, color: color),
      ),
    );
  }
}
