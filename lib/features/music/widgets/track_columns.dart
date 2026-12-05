import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/press.dart';
import '../../../music/models.dart';
import '../../../playback/playback_providers.dart';
import 'art.dart';
import 'music_style.dart';
import 'song_menu.dart';
import 'song_row.dart';

/// Mochy's track grid (HomeTrackGrid): columns of [rows] 54dp song rows, each column 0.76 of the
/// width (0.475 on wide screens) so the next one peeks in, snapping column by column.
class TrackColumns extends StatefulWidget {
  const TrackColumns({super.key, required this.songs, required this.onTap, this.rows = 4});

  final List<SongItem> songs;

  /// Index into [songs].
  final ValueChanged<int> onTap;
  final int rows;

  static double columnWidthFor(double width) => width * 0.475 >= 320 ? width * 0.475 : width * 0.76;

  static const double columnGap = 24;

  @override
  State<TrackColumns> createState() => _TrackColumnsState();
}

class _TrackColumnsState extends State<TrackColumns> {
  @override
  Widget build(BuildContext context) {
    final rows = widget.songs.length < widget.rows ? widget.songs.length : widget.rows;
    if (rows == 0) return const SizedBox.shrink();
    final columns = (widget.songs.length / rows).ceil();
    return LayoutBuilder(builder: (context, constraints) {
      final columnWidth = TrackColumns.columnWidthFor(constraints.maxWidth);
      final height = MusicSizes.trackRow * rows + MusicSizes.trackRowGap * (rows - 1);
      return SizedBox(
        height: height,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: MusicSizes.inset),
          physics: _ColumnSnap(columnWidth + TrackColumns.columnGap),
          itemCount: columns,
          separatorBuilder: (_, _) => const SizedBox(width: TrackColumns.columnGap),
          itemBuilder: (context, c) => SizedBox(
            width: columnWidth,
            child: Column(
              children: [
                for (var r = 0; r < rows && c * rows + r < widget.songs.length; r++) ...[
                  if (r > 0) const SizedBox(height: MusicSizes.trackRowGap),
                  TrackTile(
                    song: widget.songs[c * rows + r],
                    onTap: () => widget.onTap(c * rows + r),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    });
  }
}

/// Snaps a horizontal list to whole columns of [extent].
class _ColumnSnap extends ScrollPhysics {
  const _ColumnSnap(this.extent, {super.parent});

  final double extent;

  @override
  _ColumnSnap applyTo(ScrollPhysics? ancestor) => _ColumnSnap(extent, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    if ((velocity <= 0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    var page = position.pixels / extent;
    if (velocity < -tolerance.velocity) {
      page = page.floorToDouble();
    } else if (velocity > tolerance.velocity) {
      page = page.ceilToDouble();
    } else {
      page = page.roundToDouble();
    }
    final target = (page * extent).clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((target - position.pixels).abs() < tolerance.distance) return null;
    return ScrollSpringSimulation(spring, position.pixels, target, velocity, tolerance: tolerance);
  }

  @override
  bool get allowImplicitScrolling => false;
}

/// One 54dp song row of a track grid (HomeTrackRow): a 54dp cover with 14dp corners, title in
/// white 92%, artists in white 50%, a small more button.
class TrackTile extends ConsumerWidget {
  const TrackTile({super.key, required this.song, required this.onTap});

  final SongItem song;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(nowPlayingStreamProvider.select((np) => np.value?.current?.id == song.id));
    final subtitle = song.album?.name.isNotEmpty == true && song.artistsText.isNotEmpty
        ? joinParts([song.artistsText, song.album!.name])
        : song.artistsText;
    return PressBounce(
      pressedScale: 0.97,
      onTap: onTap,
      onLongPress: () => showSongMenu(context, song),
      semanticLabel: song.artistsText.isEmpty ? song.title : '${song.title} by ${song.artistsText}',
      child: SizedBox(
        height: MusicSizes.trackRow,
        child: Row(
          children: [
            Art.square(url: song.thumbnail, size: MusicSizes.trackRow, radius: 14),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MusicText.cardTitle.copyWith(fontSize: 15, color: current ? Colors.white : null),
                  ),
                  if (subtitle.isNotEmpty)
                    Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: MusicText.cardSubtitle),
                ],
              ),
            ),
            MoreButton(onTap: () => showSongMenu(context, song)),
          ],
        ),
      ),
    );
  }
}
