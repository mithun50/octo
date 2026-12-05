import 'package:flutter/material.dart';

import '../../../core/design/press.dart';
import '../../../music/models.dart';
import 'art.dart';
import 'music_style.dart';

/// Mochy's home card (HomeCoverCard): a 137dp cover with 25dp corners (a circle for artists), the
/// title in white 92% and the subtitle in white 50% under it. No outline.
class CoverCard extends StatelessWidget {
  const CoverCard({
    super.key,
    required this.title,
    this.subtitle,
    this.thumbnail,
    this.circle = false,
    this.size = MusicSizes.card,
    this.onTap,
    this.onLongPress,
    this.cover,
  });

  /// The card for any YouTube item, with Mochy's subtitles.
  factory CoverCard.item(
    YTItem item, {
    Key? key,
    double size = MusicSizes.card,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
  }) =>
      CoverCard(
        key: key,
        title: item.title,
        subtitle: itemSubtitle(item),
        thumbnail: item.thumbnail,
        circle: item is ArtistItem,
        size: size,
        onTap: onTap,
        onLongPress: onLongPress,
      );

  final String title;
  final String? subtitle;
  final String? thumbnail;
  final bool circle;
  final double size;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Replaces the picture (the Liked cover).
  final Widget? cover;

  @override
  Widget build(BuildContext context) {
    final align = circle ? TextAlign.center : TextAlign.start;
    return PressBounce(
      pressedScale: 0.95,
      onTap: onTap,
      onLongPress: onLongPress,
      semanticLabel: subtitle == null ? title : '$title, $subtitle',
      child: ExcludeSemantics(
        child: SizedBox(
          width: size,
          child: Column(
            crossAxisAlignment: circle ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            children: [
              cover ??
                  Art.square(
                    url: thumbnail,
                    size: size,
                    radius: MusicSizes.cardRadius,
                    circle: circle,
                    placeholder: circle ? InitialPlaceholder(title, size: size) : null,
                    fallbackName: title,
                  ),
              const SizedBox(height: 8),
              SizedBox(
                width: size,
                child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: align, style: MusicText.cardTitle),
              ),
              if (subtitle != null && subtitle!.isNotEmpty)
                SizedBox(
                  width: size,
                  child: Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: align, style: MusicText.cardSubtitle),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Mochy's card subtitles: a song's artists; an album's artists and year; a playlist's author and
/// song count; nothing for an artist.
String? itemSubtitle(YTItem item) => switch (item) {
      SongItem s => s.artistsText.isEmpty ? null : s.artistsText,
      AlbumItem a => _nullIfEmpty(joinParts([a.artists.map((x) => x.name).join(', '), a.year])),
      PlaylistItem p => _nullIfEmpty(joinParts([p.author, p.songCountText])),
      ArtistItem _ => null,
    };

String? _nullIfEmpty(String s) => s.isEmpty ? null : s;

/// A horizontal row of cards with the home inset and spacing.
class CardRow extends StatelessWidget {
  const CardRow({super.key, required this.itemCount, required this.itemBuilder, this.size = MusicSizes.card, this.extraHeight = 44});

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double size;

  /// The text under the cover at the default text size; the row grows with the user's text
  /// scale (two lines of 17 and 15).
  final double extraHeight;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final grow = (scaler.scale(17) + scaler.scale(15) - 32).ceilToDouble();
    return SizedBox(
      height: size + extraHeight + grow,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: MusicSizes.inset),
        itemCount: itemCount,
        separatorBuilder: (_, _) => const SizedBox(width: MusicSizes.cardSpacing),
        itemBuilder: itemBuilder,
      ),
    );
  }
}
