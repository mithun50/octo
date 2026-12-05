import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/press.dart';
import '../../../library/library_store.dart';
import '../../../music/models.dart';
import '../../../playback/playback_providers.dart';
import 'art.dart';
import 'music_actions.dart';
import 'music_style.dart';
import 'song_menu.dart';
import 'swipe_actions.dart';
import 'toast.dart';

/// Whether [songId] is the song playing now. Rows watch this through a select, so a track change
/// rebuilds two rows, not the list.
bool _isCurrent(AsyncValue<NowPlaying> np, String songId) => np.value?.current?.id == songId;

/// A list row for a song (Items.kt list item): a 48dp cover with 6dp corners (or the track
/// number on album pages), title and artists, the liked heart, a more button. Long press or the
/// more button opens the song menu. With [swipe], dragging right adds it to the queue and left
/// likes it.
class SongRow extends ConsumerWidget {
  const SongRow({
    super.key,
    required this.song,
    required this.onTap,
    this.number,
    this.swipe = false,
    this.subtitle,
    this.inset = 24,
    this.thumb = MusicSizes.listThumb,
    this.circle = false,
  });

  final SongItem song;
  final VoidCallback onTap;

  /// Shown instead of the cover (album track lists).
  final int? number;
  final bool swipe;

  /// Replaces "artists . duration".
  final String? subtitle;
  final double inset;
  final double thumb;
  final bool circle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(nowPlayingStreamProvider.select((np) => _isCurrent(np, song.id)));
    final liked = ref.watch(libraryProvider.select((s) => s.isLiked(song.id)));
    final sub = subtitle ??
        joinParts([
          song.artistsText,
          if (song.durationSec != null) formatDuration(song.durationSec!),
        ]);

    final leading = number != null
        ? SizedBox(
            width: thumb,
            height: thumb,
            child: Center(
              child: Text(
                '$number',
                style: mText(15, 18, color: current ? Colors.white : MusicColors.trackSubtitle),
              ),
            ),
          )
        : Art.square(url: song.thumbnail, size: thumb, radius: circle ? 0 : 6, circle: circle, fallbackName: song.title);

    Widget row = PressBounce(
      pressedScale: 0.98,
      onTap: onTap,
      onLongPress: () => showSongMenu(context, song),
      semanticLabel: song.artistsText.isEmpty ? song.title : '${song.title} by ${song.artistsText}',
      child: SizedBox(
        height: thumb + 16,
        child: Padding(
          padding: EdgeInsets.only(left: inset, right: inset - 12),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MusicText.rowTitle.copyWith(color: current ? Colors.white : null),
                    ),
                    if (sub.isNotEmpty)
                      Row(
                        children: [
                          if (song.explicit) const _ExplicitBadge(),
                          Flexible(
                            child: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.rowSubtitle),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              if (liked)
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(Icons.favorite_rounded, size: 16, color: MusicColors.likeSwipe),
                ),
              MoreButton(onTap: () => showSongMenu(context, song)),
            ],
          ),
        ),
      ),
    );

    if (swipe) {
      row = SwipeActions(
        onSwipeRight: () {
          final overlay = Overlay.of(context, rootOverlay: true);
          runPlayer(ProviderScope.containerOf(context, listen: false), (p) async {
            final added = await p.addToQueue(song);
            showMusicToast(overlay, added ? 'Added to queue' : 'Already in the queue');
            return added;
          });
        },
        onSwipeLeft: () {
          final store = ref.read(libraryProvider.notifier);
          final wasLiked = ref.read(libraryProvider).isLiked(song.id);
          store.toggleLike(song);
          showMusicToast(
            Overlay.of(context, rootOverlay: true),
            wasLiked ? 'Removed from Liked' : 'Added to Liked',
            icon: wasLiked ? Icons.heart_broken_rounded : Icons.favorite_rounded,
          );
        },
        child: row,
      );
    }
    return row;
  }
}

/// Mochy's small more button: a 24dp circle of white 14% in a 38dp target.
class MoreButton extends StatelessWidget {
  const MoreButton({super.key, required this.onTap, this.label = 'More options'});

  final VoidCallback onTap;
  final String label;

  @override
  Widget build(BuildContext context) {
    return PressBounce(
      pressedScale: 0.85,
      onTap: onTap,
      semanticLabel: label,
      child: SizedBox(
        width: 38,
        height: 38,
        child: Center(
          child: Container(
            width: 24,
            height: 24,
            decoration: const BoxDecoration(color: Color(0x24FFFFFF), shape: BoxShape.circle),
            child: const Icon(Icons.more_horiz_rounded, size: 17, color: Color(0xD9FFFFFF)),
          ),
        ),
      ),
    );
  }
}

class _ExplicitBadge extends StatelessWidget {
  const _ExplicitBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 4),
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(color: const Color(0x40FFFFFF), borderRadius: BorderRadius.circular(3)),
      child: Text('E', style: mText(9, 13, weight: FontWeight.w700, color: Colors.white)),
    );
  }
}

/// A row for anything YouTube returns (search results, shelf pages): songs play, the rest open.
class ItemRow extends StatelessWidget {
  const ItemRow({super.key, required this.item, required this.onTap, this.inset = 24});

  final YTItem item;
  final VoidCallback onTap;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final it = item;
    if (it is SongItem) {
      return SongRow(
        song: it,
        onTap: onTap,
        inset: inset,
        subtitle: joinParts([
          it.isVideo ? 'Video' : 'Song',
          it.artistsText,
          if (it.durationSec != null) formatDuration(it.durationSec!),
        ]),
      );
    }
    final kind = switch (it) {
      AlbumItem _ => 'Album',
      PlaylistItem _ => 'Playlist',
      ArtistItem _ => 'Artist',
      SongItem _ => 'Song',
    };
    final detail = switch (it) {
      AlbumItem a => joinParts([kind, a.artists.map((x) => x.name).join(', '), a.year]),
      PlaylistItem p => joinParts([kind, p.author, p.songCountText]),
      _ => kind,
    };
    final circle = it is ArtistItem;
    return PressBounce(
      pressedScale: 0.98,
      onTap: onTap,
      semanticLabel: '${it.title}, $detail',
      child: ExcludeSemantics(
        child: SizedBox(
          height: 64,
          child: Padding(
            padding: EdgeInsets.only(left: inset, right: inset),
            child: Row(
              children: [
                Art.square(
                  url: it.thumbnail,
                  size: 48,
                  radius: 6,
                  circle: circle,
                  placeholder: circle ? InitialPlaceholder(it.title, size: 48) : null,
                  fallbackName: it.title,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.rowTitle),
                      Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.rowSubtitle),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, size: 20, color: MusicColors.chevron),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
