import 'package:flutter/material.dart';

import '../../../core/design/page_route.dart';
import '../../../core/design/press.dart';
import '../../../music/models.dart' hide ArtistPage;
import '../artist_page.dart';
import 'art.dart';
import 'music_style.dart';

/// A round artist photo with the name under it (FeaturedArtistsRow). Tapping it opens the
/// artist's page unless [onTap] says otherwise.
class ArtistCircle extends StatelessWidget {
  const ArtistCircle({super.key, required this.artist, this.size = MusicSizes.artistCircle, this.onTap, this.onLongPress});

  /// The circle and its name: [size], an 8dp gap and one line of 16 at the text scale.
  static double heightFor(BuildContext context, double size) =>
      size + 8 + (MediaQuery.textScalerOf(context).scale(16)).ceilToDouble() + 4;

  final ArtistItem artist;
  final double size;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.94,
      semanticLabel: artist.title,
      onTap: onTap ?? () => openArtist(context, artist),
      onLongPress: onLongPress,
      child: ExcludeSemantics(
        child: SizedBox(
          width: size,
          child: Column(
            children: [
              Art.square(
                url: artist.thumbnail,
                size: size,
                circle: true,
                placeholder: InitialPlaceholder(artist.title, size: size),
              ),
              const SizedBox(height: 8),
              Text(
                artist.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: mText(13, 16, tracking: -0.03, color: const Color(0xE0FFFFFF)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens [artist]'s page on the current tab.
Future<void> openArtist(BuildContext context, ArtistItem artist) =>
    pushPage<void>(context, ArtistPage(artistId: artist.id, preview: artist));

/// A row of [ArtistCircle]s with the home inset.
class ArtistRow extends StatelessWidget {
  const ArtistRow({super.key, required this.artists, this.size = MusicSizes.artistCircle});

  final List<ArtistItem> artists;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: ArtistCircle.heightFor(context, size),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: MusicSizes.inset),
        itemCount: artists.length,
        separatorBuilder: (_, _) => const SizedBox(width: MusicSizes.cardSpacing),
        itemBuilder: (context, i) => ArtistCircle(artist: artists[i], size: size),
      ),
    );
  }
}
