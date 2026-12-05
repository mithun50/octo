import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/design/press.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../watch/host/site_override.dart';
import '../../watch/models.dart';
import '../../watch/sources/versions.dart';
import '../../watch/stream_rules.dart';
import '../../watch/watch_providers.dart';
import '../settings/sub_page_scaffold.dart';
import 'provider_health.dart';
import 'site_address_dialog.dart';
import 'watch_common.dart';
import 'watch_home.dart';
import 'watch_widgets.dart';

const _cardColor = Color(0xFF141416);
const _typeLabels = ['All', 'Global', 'English', 'India', 'Italy', 'Anime', 'Drama'];

/// Provider sources and their providers (Requirements 16 and 17): add or remove sources,
/// filter by type, install, update and uninstall. Pull to refresh fetches every manifest again.
/// An installed provider can get a new site address when its site moved (see [SiteOverrides]),
/// and one that failed this session says so.
class ProviderManagerPage extends ConsumerStatefulWidget {
  const ProviderManagerPage({super.key});

  @override
  ConsumerState<ProviderManagerPage> createState() => _ProviderManagerPageState();
}

/// One line of the flattened, lazily built list.
sealed class _Item {
  const _Item();
}

class _SourceHeader extends _Item {
  const _SourceHeader(this.source);
  final ProviderSource source;
}

class _EntryItem extends _Item {
  const _EntryItem(this.source, this.entry, {required this.first, required this.last});
  final ProviderSource source;
  final ManifestEntry entry;
  final bool first;
  final bool last;
}

class _NoteItem extends _Item {
  const _NoteItem(this.source, this.text, {this.error = false});
  final ProviderSource source;
  final String text;
  final bool error;
}

class _LoadingItem extends _Item {
  const _LoadingItem();
}

class _ProviderManagerPageState extends ConsumerState<ProviderManagerPage> {
  Load<List<ProviderSource>> _sources = const Loading();
  final _manifests = <String, Load<List<ManifestEntry>>>{};
  final _busy = <String>{};
  final _errors = <String, String>{};
  int _type = 0;
  Set<String> _hidden = const {};
  late final SiteOverrides _sites = ref.read(watchRepositoryProvider).siteOverrides;

  @override
  void initState() {
    super.initState();
    _sites.addListener(_onSites);
    _sites.load().then((_) => _onSites(), onError: (Object _) {});
    _load();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) setState(() => _hidden = WatchPrefs.readExcludedQualities(prefs));
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _sites.removeListener(_onSites);
    super.dispose();
  }

  void _onSites() {
    if (mounted) setState(() {});
  }

  Future<void> _siteAddress(InstalledProvider provider) async {
    final error = ref.read(providerHealthProvider).errorOf(provider);
    final failed = error == null ? null : describeProviderFailure(provider.displayName, error).siteUrl;
    final changed = await showSiteAddressDialog(context, provider: provider, failedUrl: failed);
    // the provider's home loads again from the new address the next time it shows (at once
    // when a page shows it now)
    if (changed && mounted) ref.invalidate(watchHomeProvider(provider));
  }

  /// Hides or shows [quality] in server lists and movie link groups.
  Future<void> _toggleQuality(String quality) async {
    final next = {..._hidden};
    if (!next.remove(quality)) next.add(quality);
    setState(() => _hidden = next);
    try {
      await WatchPrefs.writeExcludedQualities(await SharedPreferences.getInstance(), next);
    } on Object {
      // the choice still applies for this visit
    }
  }

  Future<void> _load({bool force = false}) async {
    final repo = ref.read(watchRepositoryProvider);
    try {
      final sources = await repo.sources();
      if (!mounted) return;
      setState(() {
        _sources = Loaded(sources);
        for (final s in sources) {
          if (force || _manifests[s.author] is! Loaded) _manifests[s.author] = const Loading();
        }
        _manifests.removeWhere((author, _) => !sources.any((s) => s.author == author));
      });
      await Future.wait([
        for (final s in sources)
          repo.manifest(s.author, force: force).then<void>((entries) {
            if (mounted) setState(() => _manifests[s.author] = Loaded(entries));
          }, onError: (Object e) {
            if (mounted) setState(() => _manifests[s.author] = Failed(e));
          }),
      ]);
    } on Object catch (e) {
      if (mounted) setState(() => _sources = Failed(e));
    }
  }

  String _id(String author, ManifestEntry e) => '$author/${e.value}';

  Future<void> _install(ProviderSource source, ManifestEntry entry) async {
    final id = _id(source.author, entry);
    if (_busy.contains(id)) return;
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy.add(id);
      _errors.remove(id);
    });
    try {
      await container.read(watchRepositoryProvider).install(source.author, entry);
      container.invalidate(installedProvidersProvider);
    } on Object catch (e) {
      if (mounted) setState(() => _errors[id] = watchErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _uninstall(InstalledProvider provider) async {
    final ok = await showOctoConfirm(
      context,
      title: 'Uninstall ${provider.displayName}?',
      message: 'Its code, settings and saved data are deleted. You can install it again from its source.',
      confirm: 'Uninstall',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final id = provider.id;
    setState(() => _busy.add(id));
    try {
      await container.read(watchRepositoryProvider).uninstall(provider);
      container.invalidate(installedProvidersProvider);
    } on Object catch (e) {
      if (mounted) setState(() => _errors[id] = watchErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _removeSource(ProviderSource source) async {
    final ok = await showOctoConfirm(
      context,
      title: 'Remove ${source.author}?',
      message: 'Providers you installed from it stay installed, but they will not get updates.',
      confirm: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final container = ProviderScope.containerOf(context, listen: false);
    await container.read(watchRepositoryProvider).removeSource(source.author);
    container.invalidate(watchSourcesProvider);
    if (mounted) await _load();
  }

  bool _matchesType(ManifestEntry e) {
    if (_type == 0) return true;
    return e.type.toLowerCase() == providerTypes[_type - 1];
  }

  List<_Item> _items() {
    final sources = _sources;
    if (sources is! Loaded<List<ProviderSource>>) return const [];
    final items = <_Item>[];
    for (final source in sources.value) {
      items.add(_SourceHeader(source));
      switch (_manifests[source.author] ?? const Loading<List<ManifestEntry>>()) {
        case Loading():
          items.add(const _LoadingItem());
        case Failed(:final message):
          items.add(_NoteItem(source, message, error: true));
        case Loaded(:final value):
          final shown = value.where(_matchesType).toList();
          if (shown.isEmpty) {
            items.add(_NoteItem(source, value.isEmpty ? 'This source lists no providers' : 'No providers of this type'));
          }
          for (var i = 0; i < shown.length; i++) {
            items.add(_EntryItem(source, shown[i], first: i == 0, last: i == shown.length - 1));
          }
      }
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final installed = ref.watch(installedProvidersProvider).value ?? const <InstalledProvider>[];
    final byId = {for (final p in installed) p.id: p};
    final health = ref.watch(providerHealthProvider);
    final items = _items();
    final sources = _sources;
    return SubPageScaffold(
      title: 'Providers',
      onRefresh: () => _load(force: true),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
            child: OctoCard(
              radius: 28,
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                    child: Text(
                      'Octo downloads the Zenda-Cross providers on first start. Add another source here. Octo hosts no media.',
                      style: octoText(13, 18, color: const Color(0x99FFFFFF)),
                    ),
                  ),
                  AddSourceField(onAdded: (_) => _load()),
                ],
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: OctoChips(labels: _typeLabels, selected: _type, onSelected: (i) => setState(() => _type = i)),
          ),
        ),
        if (sources is Loading<List<ProviderSource>>)
          const SliverToBoxAdapter(child: _Spinner())
        else if (sources is Failed<List<ProviderSource>>)
          SliverToBoxAdapter(child: WatchErrorRow(message: sources.message, onRetry: _load, inset: 20))
        else if (items.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'No sources yet. Paste one above to see its providers.',
                textAlign: TextAlign.center,
                style: octoText(14, 20, color: const Color(0x99FFFFFF)),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, i) => switch (items[i]) {
              _SourceHeader(:final source) => _SourceTitle(source: source, onRemove: () => _removeSource(source)),
              _LoadingItem() => const _Spinner(),
              _NoteItem(:final text, :final error) => Padding(
                  padding: const EdgeInsets.fromLTRB(28, 4, 28, 12),
                  child: Text(text, style: octoText(13, 18, color: error ? OctoColors.error : const Color(0x99FFFFFF))),
                ),
              _EntryItem(:final source, :final entry, :final first, :final last) => _ProviderRow(
                  entry: entry,
                  installed: byId[_id(source.author, entry)],
                  site: _sites.cached(source.author, entry.value),
                  failing: switch (byId[_id(source.author, entry)]) {
                    final p? => health.isFailing(p),
                    null => false,
                  },
                  onSiteAddress: _siteAddress,
                  busy: _busy.contains(_id(source.author, entry)),
                  error: _errors[_id(source.author, entry)],
                  first: first,
                  last: last,
                  onInstall: () => _install(source, entry),
                  onUninstall: _uninstall,
                ),
            },
          ),
        SliverToBoxAdapter(child: _QualityCard(hidden: _hidden, onToggle: _toggleQuality)),
      ],
    );
  }
}

/// vega-app's Excluded Qualities: the qualities hidden from server lists and movie link groups.
class _QualityCard extends StatelessWidget {
  const _QualityCard({required this.hidden, required this.onToggle});

  final Set<String> hidden;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: OctoCard(
        radius: 28,
        padding: const EdgeInsets.fromLTRB(22, 18, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Hide qualities', style: octoText(15, 20, weight: FontWeight.w700, color: Colors.white)),
            const SizedBox(height: 4),
            Text(
              'Leave these out of server lists. When every server would be hidden, all are shown.',
              style: octoText(13, 18, color: const Color(0x99FFFFFF)),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final q in excludableQualities)
                  WatchPillButton(
                    label: q,
                    icon: hidden.contains(q) ? Icons.visibility_off_rounded : null,
                    height: 36,
                    filled: hidden.contains(q),
                    dark: !hidden.contains(q),
                    onTap: () => onToggle(q),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(20),
      child: Center(
        child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
      ),
    );
  }
}

class _SourceTitle extends StatelessWidget {
  const _SourceTitle({required this.source, required this.onRemove});

  final ProviderSource source;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 6, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(source.author, maxLines: 1, overflow: TextOverflow.ellipsis, style: octoText(15, 20, weight: FontWeight.w700, color: Colors.white)),
                Text(
                  source.manifestUrl.host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: octoText(12, 16, color: const Color(0x80FFFFFF)),
                ),
              ],
            ),
          ),
          WatchIconButton(
            icon: Icons.delete_outline_rounded,
            label: 'Remove source ${source.author}',
            size: 36,
            color: OctoColors.fieldButton,
            onTap: onRemove,
          ),
        ],
      ),
    );
  }
}

/// A manifest entry: icon, name, version and type, and Install, Update or Installed. Disabled
/// entries are greyed out and cannot be installed (Requirement 16.6).
class _ProviderRow extends StatelessWidget {
  const _ProviderRow({
    required this.entry,
    required this.installed,
    required this.busy,
    required this.error,
    required this.first,
    required this.last,
    required this.onInstall,
    required this.onUninstall,
    this.site,
    this.failing = false,
    this.onSiteAddress,
  });

  final ManifestEntry entry;
  final InstalledProvider? installed;

  /// The site address override of the installed provider.
  final SiteOverride? site;

  /// It failed this session (see [ProviderHealth]).
  final bool failing;
  final ValueChanged<InstalledProvider>? onSiteAddress;
  final bool busy;
  final String? error;
  final bool first;
  final bool last;
  final VoidCallback onInstall;
  final ValueChanged<InstalledProvider> onUninstall;

  @override
  Widget build(BuildContext context) {
    final current = installed;
    final update = current != null && isNewerVersion(entry.version, current.version);
    final String label;
    VoidCallback? onTap;
    if (entry.disabled) {
      label = 'Disabled';
    } else if (current == null) {
      label = 'Install';
      onTap = onInstall;
    } else if (update) {
      label = 'Update';
      onTap = onInstall;
    } else {
      label = 'Installed';
      onTap = () => onUninstall(current);
    }
    final type = entry.type.isEmpty ? '' : '${entry.type[0].toUpperCase()}${entry.type.substring(1)}';
    final version = update ? 'v${current.version} to v${entry.version}' : 'v${entry.version}';
    final radius = BorderRadius.vertical(
      top: Radius.circular(first ? 28 : 0),
      bottom: Radius.circular(last ? 28 : 0),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, last ? 20 : 0),
      child: DecoratedBox(
        decoration: BoxDecoration(color: _cardColor, borderRadius: radius),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, first ? 14 : 8, 12, last ? 14 : 8),
          child: Opacity(
            opacity: entry.disabled ? 0.4 : 1,
            child: Row(
              children: [
                ProviderIcon(url: entry.icon, name: entry.displayName),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: octoText(15, 20, color: Colors.white)),
                      Text(
                        [version, if (type.isNotEmpty) type].join('  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: octoText(12, 16, color: const Color(0x8CFFFFFF)),
                      ),
                      if (site != null)
                        Text(
                          'Site: ${site!.to.host}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: octoText(12, 16, color: const Color(0xB3FFFFFF)),
                        ),
                      if (failing)
                        Text("Not working right now", maxLines: 1, style: octoText(12, 16, color: OctoColors.error)),
                      if (error != null)
                        Text(error!, maxLines: 3, overflow: TextOverflow.ellipsis, style: octoText(12, 16, color: OctoColors.error)),
                    ],
                  ),
                ),
                if (current != null && onSiteAddress != null)
                  WatchIconButton(
                    icon: Icons.link_rounded,
                    label: 'Site address for ${entry.displayName}',
                    size: 34,
                    color: OctoColors.fieldButton,
                    onTap: () => onSiteAddress!(current),
                  ),
                const SizedBox(width: 8),
                _ActionPill(label: label, name: entry.displayName, busy: busy, onTap: onTap, accent: current == null || update),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({required this.label, required this.name, required this.busy, required this.onTap, required this.accent});

  final String label;
  final String name;
  final bool busy;
  final VoidCallback? onTap;

  /// Install and Update are white; Installed and Disabled are dark.
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final fill = accent && onTap != null ? Colors.white : OctoColors.fieldButton;
    final content = accent && onTap != null ? Colors.black : Colors.white;
    return PressBounce(
      pressedScale: 0.9,
      semanticLabel: '$label $name',
      onTap: busy ? null : onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Center(
          widthFactor: 1,
          child: Container(
            height: 34,
            constraints: const BoxConstraints(minWidth: 84),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(17)),
            alignment: Alignment.center,
            child: busy
                ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: content))
                : Text(label, style: octoText(13, 18, color: content)),
          ),
        ),
      ),
    );
  }
}
