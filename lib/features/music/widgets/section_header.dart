import 'package:flutter/material.dart';

import '../../../core/design/press.dart';
import 'music_style.dart';

/// "Recently played >" (HomeSectionTitle): the label in white 69%, an optional strapline above it
/// in white 45%, and an 18dp chevron at 55% when the header opens something.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.strapline,
    this.onTap,
    this.inset = MusicSizes.inset,
    this.leading,
    this.trailing,
  });

  final String title;
  final String? strapline;
  final VoidCallback? onTap;
  final double inset;

  /// A small picture before the text (an artist photo for "Because you like").
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    Widget row = Padding(
      padding: EdgeInsets.fromLTRB(inset, 4, inset, 10),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 10)],
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (strapline != null && strapline!.trim().isNotEmpty)
                  Text(strapline!, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.strapline),
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.label),
              ],
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right_rounded, size: 18, color: MusicColors.chevron),
          ],
          if (trailing != null) ...[const Spacer(), trailing!],
        ],
      ),
    );
    if (onTap != null) {
      row = PressBounce(pressedScale: 0.98, onTap: onTap, semanticLabel: title, child: ExcludeSemantics(child: row));
    }
    return row;
  }
}
