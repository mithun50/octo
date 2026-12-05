import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/press.dart';
import '../../core/design/theme.dart';
import '../../music/lyrics/lyrics_models.dart';
import '../../music/lyrics/lyrics_service.dart';
import '../../music/models.dart';
import '../../playback/playback_providers.dart';
import '../music/widgets/art.dart' show InitialPlaceholder;
import 'like_button.dart';
import 'lyrics_view.dart';
import 'player_layout.dart';
import 'player_state.dart';

/// The open page's header: room for the cover (which the sheet shrinks into
/// a 60dp header art at 36, status bar + 28), the song, and a close button.
class PlayerPageHeader extends ConsumerWidget {
  const PlayerPageHeader({super.key, required this.layout, required this.title, required this.onClose});

  final PlayerLayout layout;
  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(playerNowProvider.select((n) => n.current));
    final art = layout.headerArt;
    final scaler = MediaQuery.textScalerOf(context);
    // the three lines grow with the text scale; past the art's height they centre on it
    final block = (scaler.scale(17) + scaler.scale(22) + scaler.scale(17)).ceilToDouble() + 1;
    final top = block <= art.height ? art.top : math.max(layout.padding.top + 4, art.center.dy - block / 2);
    final height = math.max(art.height, block);
    final right = layout.pageInset + 32;
    return SizedBox(
      height: math.max(art.bottom, top + height) + 4,
      child: Stack(
        children: [
          Positioned(
            left: art.right + 14,
            right: right + 34 + 10,
            top: top,
            height: height,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: octoText(13, 17, color: Colors.white.withValues(alpha: 0.6))),
                Text(song?.title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: octoText(17, 22, weight: FontWeight.w700, color: Colors.white)),
                if ((song?.artistsText ?? '').isNotEmpty)
                  Text(song!.artistsText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: octoText(13, 17, color: Colors.white.withValues(alpha: 0.6))),
              ],
            ),
          ),
          Positioned(
            right: right,
            top: art.center.dy - 17,
            child: PlayerActionButton(icon: Icons.keyboard_arrow_down_rounded, label: 'Close $title', onTap: onClose, iconSize: 22),
          ),
        ],
      ),
    );
  }
}

/// The queue (QueueScreen.kt): 60dp rows, the playing one lit white 7%, the
/// ones already played dimmed; drag the handle to reorder, swipe left to
/// remove, tap to play.
class QueuePage extends ConsumerStatefulWidget {
  const QueuePage({super.key, required this.layout, required this.onClose});

  final PlayerLayout layout;
  final VoidCallback onClose;

  @override
  ConsumerState<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends ConsumerState<QueuePage> {
  late List<SongItem> _rows;
  late int _current;
  late final ScrollController _scroll;
  bool _dragging = false;

  static const rowHeight = 60.0;

  @override
  void initState() {
    super.initState();
    final now = ref.read(playerNowProvider);
    _rows = [...now.queue];
    _current = now.index;
    _scroll = ScrollController(initialScrollOffset: _current > 1 ? (_current - 1) * rowHeight : 0);
    ref.listenManual<NowPlaying>(playerNowProvider, (_, now) {
      if (_dragging || !mounted) return;
      setState(() {
        _rows = [...now.queue];
        _current = now.index;
      });
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  List<String> _keys() {
    final seen = <String, int>{};
    return [
      for (final s in _rows) '${s.id}#${seen[s.id] = (seen[s.id] ?? -1) + 1}',
    ];
  }

  /// [to] is the final index (onReorderItem has already allowed for the removed row).
  void _reorder(int from, int to) {
    if (to == from) return;
    setState(() {
      final song = _rows.removeAt(from);
      _rows.insert(to, song);
      if (_current == from) {
        _current = to;
      } else if (from < _current && to >= _current) {
        _current -= 1;
      } else if (from > _current && to <= _current) {
        _current += 1;
      }
    });
    ref.read(playerActionsProvider).move(from, to);
  }

  void _remove(int index) {
    setState(() {
      _rows.removeAt(index);
      if (index < _current) _current -= 1;
    });
    ref.read(playerActionsProvider).remove(index);
  }

  @override
  Widget build(BuildContext context) {
    final keys = _keys();
    final bottom = widget.layout.padding.bottom;
    return Column(
      children: [
        PlayerPageHeader(layout: widget.layout, title: 'Queue', onClose: widget.onClose),
        Expanded(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
              stops: [0, 18 / r.height, 1 - 96 / r.height, 1],
            ).createShader(r),
            child: _rows.isEmpty
                ? Center(
                    child: Text('Nothing queued', style: octoText(15, 20, color: Colors.white.withValues(alpha: 0.45))),
                  )
                : ReorderableListView.builder(
                    scrollController: _scroll,
                    buildDefaultDragHandles: false,
                    itemExtent: rowHeight,
                    padding: EdgeInsets.fromLTRB(widget.layout.pageInset, 8, widget.layout.pageInset, bottom + 96),
                    itemCount: _rows.length,
                    onReorderStart: (_) => _dragging = true,
                    onReorderEnd: (_) => _dragging = false,
                    onReorderItem: _reorder,
                    proxyDecorator: (child, index, animation) => Material(
                      type: MaterialType.transparency,
                      child: ScaleTransition(
                        scale: Tween(begin: 1.0, end: 1.02).animate(animation),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: child,
                        ),
                      ),
                    ),
                    itemBuilder: (context, i) => _QueueRow(
                      key: ValueKey(keys[i]),
                      rowKey: keys[i],
                      index: i,
                      song: _rows[i],
                      playing: i == _current,
                      dimmed: i < _current,
                      onTap: () => ref.read(playerActionsProvider).skipTo(i),
                      onRemove: () => _remove(i),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    super.key,
    required this.rowKey,
    required this.index,
    required this.song,
    required this.playing,
    required this.dimmed,
    required this.onTap,
    required this.onRemove,
  });

  final String rowKey;
  final int index;
  final SongItem song;
  final bool playing;
  final bool dimmed;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final thumb = song.thumbnail;
    final fade = dimmed ? 0.6 : 1.0;
    return Dismissible(
      key: ValueKey('dismiss-$rowKey'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onRemove(),
      background: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: DecoratedBox(
          decoration: BoxDecoration(color: const Color(0xFFFF453A), borderRadius: BorderRadius.circular(14)),
          child: const Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: EdgeInsets.only(right: 22),
              child: Icon(Icons.delete_outline_rounded, color: Colors.white, size: 22),
            ),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Ink(
              decoration: BoxDecoration(
                color: playing ? Colors.white.withValues(alpha: 0.07) : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SizedBox(
                height: 60,
                child: Row(
                  children: [
                    const SizedBox(width: 26),
                    Opacity(
                      opacity: fade,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox.square(
                          dimension: 44,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              const ColoredBox(color: Color(0x1AFFFFFF)),
                              if (thumb == null || thumb.isEmpty) Center(child: InitialPlaceholder(song.title, size: 44)),
                              if (thumb != null && thumb.isNotEmpty)
                                Image(
                                  image: ResizeImage(CachedNetworkImageProvider(thumbnailAt(thumb, 144)), width: (44 * dpr).round()),
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) => Center(child: InitialPlaceholder(song.title, size: 44)),
                                ),
                              if (playing)
                                const ColoredBox(
                                  color: Color(0x66000000),
                                  child: Icon(Icons.graphic_eq_rounded, color: Colors.white, size: 22),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Opacity(
                        opacity: fade,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(song.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: octoText(15, 20, weight: FontWeight.w600, color: Colors.white)),
                            if (song.artistsText.isNotEmpty)
                              Text(song.artistsText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: octoText(13, 17, color: Colors.white.withValues(alpha: 0.6))),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    ReorderableDragStartListener(
                      index: index,
                      child: SizedBox.square(
                        dimension: 44,
                        child: Icon(Icons.drag_handle_rounded, color: Colors.white.withValues(alpha: 0.6), size: 22),
                      ),
                    ),
                    const SizedBox(width: 14),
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

/// The lyrics page: the header, then the lyrics following the song, or a
/// word that there are none.
class LyricsPage extends ConsumerWidget {
  const LyricsPage({super.key, required this.layout, required this.onClose, required this.onPullDown});

  final PlayerLayout layout;
  final VoidCallback onClose;
  final VoidCallback onPullDown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(playerNowProvider.select((n) => n.current));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlayerPageHeader(layout: layout, title: 'Lyrics', onClose: onClose),
        Expanded(
          child: song == null
              ? const SizedBox.shrink()
              : ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: const [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
                    stops: [0, 24 / r.height, 1 - 120 / r.height, 1],
                  ).createShader(r),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: layout.pageInset),
                    child: _LyricsBody(song: song, onPullDown: onPullDown),
                  ),
                ),
        ),
      ],
    );
  }
}

class _LyricsBody extends ConsumerWidget {
  const _LyricsBody({required this.song, required this.onPullDown});

  final SongItem song;
  final VoidCallback onPullDown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = lyricsQueryFor(song);
    final result = ref.watch(lyricsProvider(query));
    final message = octoText(20, 28, color: Colors.white.withValues(alpha: 0.5));
    // a lookup the providers could not answer (offline, timeouts) is not "no lyrics"; it is
    // not cached either, so trying again asks them again
    final failed = result is AsyncError || (result is AsyncData && ref.watch(lyricsServiceProvider).lookupFailed(song.id));
    return switch (result) {
      AsyncData(value: final Lyrics lyrics) => LyricsView(
          key: ValueKey(song.id),
          lyrics: lyrics,
          clock: ref.watch(playbackClockProvider),
          onSeek: (d) => ref.read(playerActionsProvider).seek(d),
          onPullDown: onPullDown,
          footer: Padding(
            padding: const EdgeInsets.fromLTRB(36, 28, 36, 0),
            child: Text('Lyrics from ${lyrics.provider}',
                style: octoText(12, 16, color: Colors.white.withValues(alpha: 0.4))),
          ),
        ),
      AsyncData() || AsyncError() when failed => Padding(
          padding: const EdgeInsets.fromLTRB(36, 40, 36, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text("Couldn't load lyrics. Check your connection.", style: message),
              const SizedBox(height: 16),
              PressBounce(
                pressedScale: 0.92,
                onTap: () => ref.invalidate(lyricsProvider(query)),
                semanticLabel: 'Try again',
                child: ExcludeSemantics(
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                    alignment: Alignment.center,
                    child: Text('Try again', style: octoText(15, 20, color: Colors.black)),
                  ),
                ),
              ),
            ],
          ),
        ),
      AsyncData() || AsyncError() => Padding(
          padding: const EdgeInsets.fromLTRB(36, 40, 36, 0),
          child: Text('No lyrics for this song', style: message),
        ),
      _ => Padding(
          padding: const EdgeInsets.fromLTRB(36, 40, 36, 0),
          child: Text('Looking for lyrics', style: message),
        ),
    };
  }
}
