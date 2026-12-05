import 'package:flutter/material.dart';

import '../../core/design/page_route.dart';
import '../../core/design/responsive.dart';
import '../../music/models.dart';
import 'widgets/detail_top_bar.dart';
import 'widgets/music_actions.dart';
import 'widgets/music_style.dart';
import 'widgets/song_row.dart';

/// Opens [ShelfPage] on the current tab.
Future<void> pushShelf(BuildContext context, {required String title, required List<YTItem> items, String? strapline}) =>
    pushPage<void>(context, ShelfPage(title: title, items: items, strapline: strapline));

/// Everything in one shelf, as a list (what a section header's chevron opens).
class ShelfPage extends StatefulWidget {
  const ShelfPage({super.key, required this.title, required this.items, this.strapline});

  final String title;
  final String? strapline;
  final List<YTItem> items;

  @override
  State<ShelfPage> createState() => _ShelfPageState();
}

class _ShelfPageState extends State<ShelfPage> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final songs = songsOf(widget.items);
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [
              // a list: it stops growing at a comfortable width and sits centred on wide screens
              SliverContentWidth(
                sliver: SliverMainAxisGroup(
                  slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(24, top + 64, 24, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (widget.strapline != null && widget.strapline!.trim().isNotEmpty)
                            Text(widget.strapline!, style: MusicText.strapline),
                          Text(
                            widget.title,
                            style: mText(30, 34, weight: FontWeight.w700, tracking: -0.06, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverList.builder(
                    itemCount: widget.items.length,
                    itemBuilder: (context, i) {
                      final item = widget.items[i];
                      return ItemRow(
                        item: item,
                        onTap: () => openItem(
                          context,
                          item,
                          queue: item is SongItem ? songs : null,
                          index: item is SongItem ? songIndexIn(songs, item) : 0,
                        ),
                      );
                    },
                  ),
                  ],
                ),
              ),
              SliverToBoxAdapter(child: SizedBox(height: MusicSizes.bottomPadding(context))),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: DetailTopBar(scroll: _scroll, title: widget.title, background: Colors.black),
          ),
        ],
      ),
    );
  }
}
