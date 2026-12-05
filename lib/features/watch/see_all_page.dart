import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/page_route.dart';
import '../../core/design/theme.dart';
import '../../watch/models.dart';
import '../../watch/watch_errors.dart';
import '../../watch/watch_providers.dart';
import '../settings/sub_page_scaffold.dart';
import 'details_page.dart';
import 'watch_common.dart';
import 'watch_widgets.dart';

/// Every post of a catalog row or genre in a grid, paging through `getPosts` until a page
/// comes back empty (Requirement 21.6). A page with nothing new also ends the list, so a
/// provider that ignores `page` cannot loop forever.
class SeeAllPage extends ConsumerStatefulWidget {
  const SeeAllPage({super.key, required this.provider, required this.catalog});

  final InstalledProvider provider;
  final Catalog catalog;

  @override
  ConsumerState<SeeAllPage> createState() => _SeeAllPageState();
}

class _SeeAllPageState extends ConsumerState<SeeAllPage> {
  final _cancel = WatchCancel();
  final _scroll = ScrollController();
  final _posts = <Post>[];
  final _seen = <String>{};
  int _page = 0;
  bool _loading = false;
  bool _done = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _next();
  }

  @override
  void dispose() {
    _cancel.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.hasClients && _scroll.position.extentAfter < 800) _next();
  }

  Future<void> _next() async {
    if (_loading || _done || _error != null) return;
    _loading = true;
    if (_page > 0) setState(() {});
    try {
      final page = await ref
          .read(watchRepositoryProvider)
          .posts(widget.provider, widget.catalog.filter, _page + 1, cancel: _cancel);
      if (!mounted) return;
      final fresh = [
        for (final post in uniquePosts(page, widget.provider.value))
          if (_seen.add('${post.provider ?? widget.provider.value}|${post.link}')) post,
      ];
      setState(() {
        _page++;
        _loading = false;
        _done = fresh.isEmpty;
        _posts.addAll(fresh);
      });
      // a short first page may not fill the screen, so nothing would scroll to ask for more
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onScroll();
      });
    } on Object catch (e) {
      if (!mounted || isCancelledError(e)) return;
      setState(() {
        _loading = false;
        _error = watchErrorMessage(e);
      });
    }
  }

  void _retry() {
    setState(() => _error = null);
    _next();
  }

  void _open(Post post) => pushPage(
        context,
        DetailsPage(provider: widget.provider, link: post.link, title: post.title, image: post.image),
      );

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = math.max(3, ((width - 40) / 150).floor());
    final cardWidth = (width - 40 - 12 * (columns - 1)) / columns;
    final ratio = (_posts.isEmpty ? null : _posts.first.aspectRatio) ?? defaultPosterRatio;
    final imageHeight = cardWidth / ratio.clamp(0.4, 2.4);
    final extent = imageHeight + 8 + posterTitleHeight(context);
    return SubPageScaffold(
      title: widget.catalog.title,
      controller: _scroll,
      // a grid: it uses the whole width, more columns as it grows
      maxContentWidth: null,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 18,
              crossAxisSpacing: 12,
              mainAxisExtent: extent,
            ),
            itemCount: _posts.isEmpty && _loading ? columns * 3 : _posts.length,
            itemBuilder: (context, i) {
              if (_posts.isEmpty) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Bone(width: cardWidth, height: imageHeight, radius: posterRadius),
                    const SizedBox(height: 10),
                    Bone(width: cardWidth * 0.7, height: 10, radius: 5),
                  ],
                );
              }
              final post = _posts[i];
              return PosterCard(post: post, width: cardWidth, imageHeight: imageHeight, onTap: () => _open(post));
            },
          ),
        ),
        SliverToBoxAdapter(child: _footer()),
      ],
    );
  }

  Widget _footer() {
    final error = _error;
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 20),
        child: WatchErrorRow(message: error, onRetry: _retry, inset: 20),
      );
    }
    if (_loading && _posts.isNotEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(
          child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
        ),
      );
    }
    if (_done && _posts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text('Nothing here yet', textAlign: TextAlign.center, style: octoText(15, 20, color: const Color(0x99FFFFFF))),
      );
    }
    return const SizedBox(height: 24);
  }
}
