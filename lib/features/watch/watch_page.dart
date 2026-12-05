import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/shell/mode_island.dart' show IslandInset;
import '../../app/shell/octo_shell.dart';
import '../../core/brand/octo_mark.dart';
import '../../core/design/page_route.dart';
import '../../core/design/responsive.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../watch/models.dart';
import '../../watch/provider_kinds.dart';
import '../../watch/watch_providers.dart';
import 'details_page.dart';
import 'movies_home.dart';
import 'provider_health.dart';
import 'provider_manager_page.dart';
import 'see_all_page.dart';
import 'site_address_dialog.dart';
import 'watch_common.dart';
import 'watch_hero.dart';
import 'watch_home.dart';
import 'watch_widgets.dart';

/// The Watch tab root, which is also Movies mode's home. Without providers it shows the empty
/// state that adds a source; with providers, the movies home ([MoviesHome]): a hero and rows
/// from every installed provider. Each provider's own home is a [ProviderHomePage].
class WatchPage extends ConsumerStatefulWidget {
  const WatchPage({super.key});

  @override
  ConsumerState<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends ConsumerState<WatchPage> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    TabScrollRegistry.controllers[1] = _scroll;
  }

  @override
  void dispose() {
    if (identical(TabScrollRegistry.controllers[1], _scroll)) TabScrollRegistry.controllers.remove(1);
    _scroll.dispose();
    super.dispose();
  }

  void _openManager() => pushPage(context, const ProviderManagerPage());

  @override
  Widget build(BuildContext context) {
    final installed = ref.watch(installedProvidersProvider);
    final providers = installed.value ?? const <InstalledProvider>[];
    if (providers.isEmpty) {
      // the title sits at the top, so it moves down below the mode island
      return IslandInset(
        child: _EmptyWatch(
          scroll: _scroll,
          loading: !installed.hasValue && !installed.hasError,
          onOpenManager: _openManager,
        ),
      );
    }
    return MoviesHome(providers: providers, scroll: _scroll, onOpenManager: _openManager);
  }
}

class _ProvidersButton extends StatelessWidget {
  const _ProvidersButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => WatchIconButton(
        icon: Icons.extension_rounded,
        label: 'Providers',
        size: 40,
        color: const Color(0xCC1C1C1E),
        onTap: onTap,
      );
}

/// No provider installed: the "Bring your own providers" card, or, when a source exists, a
/// card that opens the provider picker.
class _EmptyWatch extends ConsumerWidget {
  const _EmptyWatch({required this.scroll, required this.loading, required this.onOpenManager});

  final ScrollController scroll;
  final bool loading;
  final VoidCallback onOpenManager;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = ref.watch(watchSourcesProvider).value ?? const <ProviderSource>[];
    return OctoTabPage(
      title: 'Watch',
      controller: scroll,
      maxContentWidth: OctoLayout.contentMaxWidth,
      trailing: _ProvidersButton(onTap: onOpenManager),
      slivers: [
        const SliverToBoxAdapter(child: InstallProgressCard()),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: loading
                ? const Bone(height: 320, radius: 28)
                : OctoCard(
                    padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Center(child: OctoMark(size: 74)),
                        const SizedBox(height: 22),
                        Text(
                          sources.isEmpty ? 'Bring your own providers' : 'Pick your providers',
                          textAlign: TextAlign.center,
                          style: octoText(22, 28, weight: FontWeight.w700, color: Colors.white),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          sources.isEmpty
                              ? 'Paste a provider source to browse, search and play from it here. '
                                  'Octo hosts no media.'
                              : 'Your source is added. Choose which of its providers to download.',
                          textAlign: TextAlign.center,
                          style: octoText(14, 20, color: const Color(0x99FFFFFF)),
                        ),
                        const SizedBox(height: 20),
                        if (sources.isEmpty)
                          AddSourceField(onAdded: (_) => onOpenManager())
                        else
                          Center(
                            child: WatchPillButton(
                              label: 'Choose providers',
                              icon: Icons.extension_rounded,
                              height: 44,
                              filled: true,
                              onTap: onOpenManager,
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

/// One provider's home (Requirement 21): its hero, the provider chips to switch to another one
/// (failing ones carry a red dot), every catalog row and its genres. When the whole provider
/// fails the rows give way to a [ProviderErrorCard] with Retry, "Try `next provider`" and, for
/// a site that moved, "Change site address". The provider picked last is remembered.
class ProviderHomePage extends ConsumerStatefulWidget {
  const ProviderHomePage({super.key, required this.provider});

  /// The provider shown first.
  final InstalledProvider provider;

  /// Pushes the page for [provider] on the current tab.
  static Future<void> open(BuildContext context, InstalledProvider provider) =>
      pushPage(context, ProviderHomePage(provider: provider));

  @override
  ConsumerState<ProviderHomePage> createState() => _ProviderHomePageState();
}

class _ProviderHomePageState extends ConsumerState<ProviderHomePage> {
  final _scroll = ScrollController();
  late String _selectedId = widget.provider.id;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _select(InstalledProvider p) {
    if (p.id == _selectedId) return;
    setState(() => _selectedId = p.id);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    SharedPreferences.getInstance().then((prefs) => prefs.setString(WatchPrefs.selectedProvider, p.id), onError: (Object _) => false);
  }

  void _openManager() => pushPage(context, const ProviderManagerPage());

  @override
  Widget build(BuildContext context) {
    final installed = ref.watch(installedProvidersProvider).value;
    final providers = installed == null || installed.isEmpty ? [widget.provider] : installed;
    final selected = providers.firstWhere((p) => p.id == _selectedId, orElse: () => providers.first);
    return Material(
      color: OctoColors.background,
      child: _ProviderHome(
        key: ValueKey(selected.id),
        providers: providers,
        selected: selected,
        scroll: _scroll,
        onSelect: _select,
        onOpenManager: _openManager,
      ),
    );
  }
}

class _ProviderHome extends ConsumerStatefulWidget {
  const _ProviderHome({
    super.key,
    required this.providers,
    required this.selected,
    required this.scroll,
    required this.onSelect,
    required this.onOpenManager,
  });

  final List<InstalledProvider> providers;
  final InstalledProvider selected;
  final ScrollController scroll;
  final ValueChanged<InstalledProvider> onSelect;
  final VoidCallback onOpenManager;

  @override
  ConsumerState<_ProviderHome> createState() => _ProviderHomeState();
}

class _ProviderHomeState extends ConsumerState<_ProviderHome> {
  @override
  void initState() {
    super.initState();
    // the movies home loads two rows; this page wants every one (not during the build)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(watchHomeProvider(widget.selected)).showAllRows();
    });
  }

  InstalledProvider get selected => widget.selected;

  Future<void> _changeSite(WatchHomeController controller, Uri? failedUrl) async {
    final saved = await showSiteAddressDialog(context, provider: selected, failedUrl: failedUrl);
    if (saved && mounted) await controller.load(refresh: true);
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(watchHomeProvider(selected));
    final health = ref.watch(providerHealthProvider);
    final padding = MediaQuery.paddingOf(context);
    final canPop = Navigator.of(context).canPop();
    return Stack(
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([controller, health]),
          builder: (context, _) {
            if (controller.catalog is Loaded && controller.isStale && !controller.isLoading) {
              // a home older than 5 minutes refreshes when it is shown again
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (controller.isStale && !controller.isLoading) controller.load(refresh: true);
              });
            }
            return RefreshIndicator(
              onRefresh: () => controller.load(refresh: true),
              edgeOffset: padding.top + 56,
              color: Colors.white,
              backgroundColor: OctoColors.field,
              child: CustomScrollView(
                controller: widget.scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(child: _heroArea(context, controller)),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 14, bottom: 24),
                      child: OctoChips(
                        labels: [for (final p in widget.providers) p.displayName],
                        selected: widget.providers.indexOf(selected).clamp(0, widget.providers.length - 1),
                        flagged: health.flaggedIn(widget.providers),
                        onSelected: (i) => widget.onSelect(widget.providers[i]),
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: InstallProgressCard()),
                  ..._rows(context, controller, health),
                  if (controller.genres.isNotEmpty)
                    SliverToBoxAdapter(
                      child: _GenresRow(
                        genres: controller.genres,
                        onOpen: (g) => pushPage(context, SeeAllPage(provider: selected, catalog: g)),
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: SizedBox(height: padding.bottom + OctoSizes.navTotal + OctoSizes.miniPillHeight + 24),
                  ),
                ],
              ),
            );
          },
        ),
        // the header's dark band deepens as the page scrolls, so hero text never shows through it
        HeaderScrim(controller: widget.scroll, extent: 130, fadeDistance: WatchHero.heightFor(MediaQuery.sizeOf(context)) * 0.4),
        Positioned(
          left: canPop ? 8 : 24,
          right: 12,
          top: padding.top + 8,
          child: Row(
            children: [
              if (canPop) ...[
                WatchIconButton(
                  icon: Icons.chevron_left_rounded,
                  label: 'Back',
                  size: 36,
                  color: const Color(0x4D000000),
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 2),
              ],
              Expanded(
                child: Text(
                  selected.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: octoText(26, 32, weight: FontWeight.w700, color: Colors.white),
                ),
              ),
              _ProvidersButton(onTap: widget.onOpenManager),
            ],
          ),
        ),
      ],
    );
  }

  void _open(BuildContext context, Post post) => pushPage(
        context,
        DetailsPage(provider: selected, link: post.link, title: post.title, image: post.image),
      );

  Widget _heroArea(BuildContext context, WatchHomeController controller) {
    final size = MediaQuery.sizeOf(context);
    final top = MediaQuery.paddingOf(context).top;
    final catalog = controller.catalog;
    final hero = controller.heroPosts;
    if (hero.isNotEmpty && catalog is Loaded<List<Catalog>>) {
      return WatchHero(
        key: ValueKey('hero-${selected.id}'),
        posts: hero,
        label: catalog.value.first.title,
        scroll: widget.scroll,
        onOpen: (post) => _open(context, post),
      );
    }
    final firstRow = catalog is Loaded<List<Catalog>> && catalog.value.isNotEmpty ? controller.row(catalog.value.first) : null;
    final loading = catalog is Loading || firstRow is Loading;
    if (loading) {
      return SizedBox(
        height: WatchHero.heightFor(size),
        child: const ColoredBox(color: Color(0xFF0C0C0E)),
      );
    }
    return SizedBox(height: top + 64);
  }

  Widget _failureCard(WatchHomeController controller, ProviderHealth health, Object? error) {
    final text = describeProviderFailure(selected.displayName, error);
    final kind = providerKindOf(selected);
    final next = health.nextWorking(widget.providers, selected, sameKind: (p) => providerKindOf(p) == kind);
    return ProviderErrorCard(
      text: text,
      onRetry: () => controller.load(refresh: true),
      nextName: next?.displayName,
      onTryNext: next == null ? null : () => widget.onSelect(next),
      onChangeSite: () => _changeSite(controller, text.siteUrl),
    );
  }

  List<Widget> _rows(BuildContext context, WatchHomeController controller, ProviderHealth health) {
    return switch (controller.catalog) {
      Loading() => [
          SliverList.builder(
            itemCount: 3,
            itemBuilder: (context, i) => const Padding(
              padding: EdgeInsets.only(bottom: OctoSizes.homeSectionGap),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(OctoSizes.homeContentInset, 0, 0, 14),
                    child: Bone(width: 140, height: 16, radius: 8),
                  ),
                  PosterBonesRow(),
                ],
              ),
            ),
          ),
        ],
      Failed(:final error) => [
          SliverToBoxAdapter(child: ContentWidth(child: _failureCard(controller, health, error))),
        ],
      Loaded(:final value) when value.isEmpty => [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Text(
                '${selected.displayName} has no home rows. Try search, or another provider.',
                textAlign: TextAlign.center,
                style: octoText(14, 20, color: const Color(0x99FFFFFF)),
              ),
            ),
          ),
        ],
      Loaded() when controller.nothingLoaded => [
          SliverToBoxAdapter(child: ContentWidth(child: _failureCard(controller, health, controller.firstRowError))),
        ],
      Loaded() => [
          SliverList.builder(
            itemCount: controller.activeRows.length,
            itemBuilder: (context, i) {
              final rows = controller.activeRows;
              if (i >= rows.length) return const SizedBox.shrink();
              final row = rows[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: OctoSizes.homeSectionGap),
                child: _CatalogRow(
                  catalog: row,
                  state: controller.row(row),
                  onRetry: () => controller.retryRow(row),
                  onSeeAll: () => pushPage(context, SeeAllPage(provider: selected, catalog: row)),
                  onOpen: (post) => _open(context, post),
                ),
              );
            },
          ),
        ],
    };
  }
}

class _CatalogRow extends StatelessWidget {
  const _CatalogRow({
    required this.catalog,
    required this.state,
    required this.onRetry,
    required this.onSeeAll,
    required this.onOpen,
  });

  final Catalog catalog;
  final Load<List<Post>> state;
  final VoidCallback onRetry;
  final VoidCallback onSeeAll;
  final ValueChanged<Post> onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WatchSectionHeader(catalog.title, onTap: onSeeAll),
        switch (state) {
          Loading() => const PosterBonesRow(),
          Failed(:final title, :final message) => WatchErrorRow(title: title, message: message, onRetry: onRetry),
          Loaded(:final value) when value.isEmpty => Padding(
              padding: const EdgeInsets.symmetric(horizontal: OctoSizes.homeContentInset),
              child: Text('Nothing here yet', style: octoText(14, 20, color: const Color(0x80FFFFFF))),
            ),
          Loaded(:final value) => PosterRow(posts: value, onOpen: onOpen),
        },
      ],
    );
  }
}

class _GenresRow extends StatelessWidget {
  const _GenresRow({required this.genres, required this.onOpen});

  final List<Catalog> genres;
  final ValueChanged<Catalog> onOpen;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: OctoSizes.homeSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const WatchSectionHeader('Genres'),
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: OctoSizes.homeContentInset - 12),
              itemCount: genres.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => Center(
                child: WatchPillButton(label: genres[i].title, dark: true, onTap: () => onOpen(genres[i])),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
