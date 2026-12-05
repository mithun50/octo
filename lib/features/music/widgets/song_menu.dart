import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/page_route.dart';
import '../../../core/design/press.dart';
import '../../../library/library_store.dart';
import '../../../music/models.dart' hide ArtistPage;
import '../artist_page.dart';
import '../collection_page.dart';
import 'art.dart';
import 'music_actions.dart';
import 'music_style.dart';
import 'toast.dart';

/// The long-press menu of a song (Requirement 11.5): play next, add to queue, like, go to album,
/// go to artist. A popup sheet over everything (root navigator), Mochy's corner 24 and margin 18.
Future<void> showSongMenu(BuildContext context, SongItem song) {
  HapticFeedback.lightImpact();
  final container = ProviderScope.containerOf(context, listen: false);
  final navigator = Navigator.of(context);
  final overlay = Overlay.of(context, rootOverlay: true);

  void push(Widget page) => navigator.push(OctoPageRoute<void>(builder: (_) => page));

  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x8C000000),
    elevation: 0,
    builder: (sheetContext) {
      void close() => Navigator.of(sheetContext).pop();
      final album = song.album;
      final artist = song.artists.where((a) => a.id != null && a.id!.isNotEmpty).firstOrNull;
      return SongMenuSheet(
        song: song,
        actions: [
          SongMenuAction(
            icon: Icons.playlist_play_rounded,
            label: 'Play next',
            onTap: () {
              close();
              runPlayer(container, (p) async {
                final added = await p.addNext(song);
                showMusicToast(overlay, added ? 'Playing next' : 'Already playing next');
                return added;
              });
            },
          ),
          SongMenuAction(
            icon: Icons.queue_music_rounded,
            label: 'Add to queue',
            onTap: () {
              close();
              runPlayer(container, (p) async {
                final added = await p.addToQueue(song);
                showMusicToast(overlay, added ? 'Added to queue' : 'Already in the queue');
                return added;
              });
            },
          ),
          SongMenuAction(
            icon: Icons.favorite_border_rounded,
            likeOf: song,
            label: 'Like',
            onTap: () {
              close();
              final store = container.read(libraryProvider.notifier);
              final wasLiked = container.read(libraryProvider).isLiked(song.id);
              store.toggleLike(song);
              showMusicToast(
                overlay,
                wasLiked ? 'Removed from Liked' : 'Added to Liked',
                icon: wasLiked ? Icons.heart_broken_rounded : Icons.favorite_rounded,
              );
            },
          ),
          if (album != null && album.id.isNotEmpty)
            SongMenuAction(
              icon: Icons.album_rounded,
              label: 'Go to album',
              onTap: () {
                close();
                push(CollectionPage.album(browseId: album.id));
              },
            ),
          if (artist != null)
            SongMenuAction(
              icon: Icons.person_rounded,
              label: 'Go to artist',
              onTap: () {
                close();
                push(ArtistPage(artistId: artist.id!, preview: ArtistItem(id: artist.id!, title: artist.name)));
              },
            ),
        ],
      );
    },
  );
}

class SongMenuAction {
  const SongMenuAction({required this.icon, required this.label, required this.onTap, this.likeOf});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Shows "Like" or "Remove from Liked" with the heart filled, live from the library.
  final SongItem? likeOf;
}

/// The sheet's body: handle, the song, its actions.
class SongMenuSheet extends StatelessWidget {
  const SongMenuSheet({super.key, required this.song, required this.actions});

  final SongItem song;
  final List<SongMenuAction> actions;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 380, maxHeight: media.size.height * 0.86),
            child: Material(
              color: MusicColors.menu,
              borderRadius: BorderRadius.circular(24),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(color: const Color(0x66FFFFFF), borderRadius: BorderRadius.circular(2)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
                      child: Row(
                        children: [
                          Art.square(url: song.thumbnail, size: 48, radius: 6),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.rowTitle),
                                if (song.artistsText.isNotEmpty)
                                  Text(song.artistsText, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.rowSubtitle),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 12), color: MusicColors.divider),
                    const SizedBox(height: 4),
                    for (final a in actions) _ActionRow(action: a),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends ConsumerWidget {
  const _ActionRow({required this.action});

  final SongMenuAction action;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    var icon = action.icon;
    var label = action.label;
    var color = const Color(0xD9FFFFFF);
    final song = action.likeOf;
    if (song != null) {
      final liked = ref.watch(libraryProvider.select((s) => s.isLiked(song.id)));
      if (liked) {
        icon = Icons.favorite_rounded;
        label = 'Remove from Liked';
        color = MusicColors.likeSwipe;
      }
    }
    return PressBounce(
      pressedScale: 0.97,
      onTap: action.onTap,
      semanticLabel: label,
      child: ExcludeSemantics(
        child: SizedBox(
          height: 52,
          child: Row(
            children: [
              const SizedBox(width: 14),
              Icon(icon, size: 22, color: color),
              const SizedBox(width: 16),
              Expanded(child: Text(label, style: mText(16, 20, color: Colors.white))),
            ],
          ),
        ),
      ),
    );
  }
}
