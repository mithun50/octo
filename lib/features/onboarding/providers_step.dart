import 'package:flutter/material.dart';

import '../../core/design/tokens.dart';
import '../../watch/models.dart';
import '../../watch/provider_kinds.dart';
import 'onboarding_design.dart';

/// The provider source Octo comes with. Onboarding offers its providers first, and finishing
/// onboarding always adds it, so movies and shows work without typing a source.
const defaultProviderSource = 'Zenda-Cross';

/// How many providers the Providers page ticks when it opens.
const providersPreselected = 6;

/// What a manifest offers to download: its entries without the disabled ones, in order.
List<ManifestEntry> downloadableProviders(List<ManifestEntry> entries) => [
      for (final entry in entries)
        if (!entry.disabled) entry,
    ];

/// The values the Providers page starts with ticked: the first [providersPreselected] of
/// [providers], and the live TV and sports providers ([liveProviderValues]) wherever they are.
Set<String> defaultProviderSelection(List<ManifestEntry> providers) => {
      for (final entry in providers.take(providersPreselected)) entry.value,
      for (final entry in providers)
        if (isLiveProviderValue(entry.value)) entry.value,
    };

/// The heading the Providers page puts over the live providers.
const liveProvidersLabel = 'Live TV and Sports';

/// The types [providers] use, in the order they first appear.
List<String> providerTypesIn(List<ManifestEntry> providers) => [
      ...{for (final entry in providers) entry.type},
    ];

/// Octo's own movies step: lists what a provider source offers, the built-in
/// [defaultProviderSource] unless the user picked another one, and lets the user pick which
/// providers to download. The flow loads the list and keeps the selection, so it survives a
/// trip back.
class ProvidersPage extends StatefulWidget {
  const ProvidersPage({
    super.key,
    required this.source,
    required this.providers,
    required this.selected,
    required this.onToggle,
    required this.onSelectMany,
    required this.onDownload,
    required this.onSkip,
    required this.onOtherSource,
    required this.onRetry,
    this.loading = false,
    this.error,
  });

  /// The source the list is from, as the user typed it, or [defaultProviderSource].
  final String source;

  /// The downloadable providers, already without the disabled ones.
  final List<ManifestEntry> providers;

  /// The values of the ticked providers.
  final Set<String> selected;

  /// Flips one provider, by value. The flow applies it to its own selection, so two taps in
  /// one frame both count.
  final ValueChanged<String> onToggle;

  /// Ticks ([select] true) or unticks every provider in [values].
  final void Function(Iterable<String> values, bool select) onSelectMany;
  final VoidCallback onDownload;

  /// Moves on without downloading anything.
  final VoidCallback onSkip;

  /// Opens the Sources page to look up a different source.
  final VoidCallback onOtherSource;

  /// Loads the list again after [error].
  final VoidCallback onRetry;

  /// The list is loading: placeholder cards show in its place.
  final bool loading;

  /// Why the list could not load, for people.
  final String? error;

  @override
  State<ProvidersPage> createState() => _ProvidersPageState();
}

class _ProvidersPageState extends State<ProvidersPage> {
  /// The type filter; null shows every type.
  String? _type;

  List<Widget> _list(List<ManifestEntry> providers, Set<String> selected) {
    if (providers.isEmpty) {
      return [
        Text(
          'This source has no providers to download.',
          style: onbText(15, weight: FontWeight.w700, color: Onb.muted),
        ),
      ];
    }
    final types = providerTypesIn(providers);
    final type = types.contains(_type) ? _type : null;
    final visible = type == null ? providers : [for (final p in providers) if (p.type == type) p];
    final count = providers.where((p) => selected.contains(p.value)).length;
    final allVisible = visible.isNotEmpty && visible.every((p) => selected.contains(p.value));
    // live TV and sports go last, under their own heading
    final regular = [for (final p in visible) if (!isLiveProviderValue(p.value)) p];
    final live = [for (final p in visible) if (isLiveProviderValue(p.value)) p];
    return [
      // one type alone filters nothing, so the chips only show for two or more
      if (types.length > 1) ...[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            children: [
              OnbChip('All', selected: type == null, onTap: () => setState(() => _type = null)),
              for (final t in types) ...[
                const SizedBox(width: 8),
                OnbChip(_typeLabel(t), selected: type == t, onTap: () => setState(() => _type = t)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
      ],
      Row(
        children: [
          Expanded(
            child: Text(
              '$count of ${providers.length} selected',
              style: onbText(13, lineHeight: 18, weight: FontWeight.w700, color: Onb.muted),
            ),
          ),
          _TextLink(
            allVisible ? 'Select none' : 'Select all',
            onTap: () => widget.onSelectMany([for (final p in visible) p.value], !allVisible),
          ),
        ],
      ),
      const SizedBox(height: 6),
      for (var i = 0; i < regular.length; i++) ...[
        if (i > 0) const SizedBox(height: 10),
        _ProviderCard(
          key: ValueKey(regular[i].value),
          entry: regular[i],
          checked: selected.contains(regular[i].value),
          onTap: () => widget.onToggle(regular[i].value),
        ),
      ],
      if (live.isNotEmpty) ...[
        if (regular.isNotEmpty) const SizedBox(height: 18),
        Semantics(
          header: true,
          child: Text(liveProvidersLabel, style: onbText(13, lineHeight: 18, weight: FontWeight.w700, color: Onb.muted)),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < live.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _ProviderCard(
            key: ValueKey(live[i].value),
            entry: live[i],
            checked: selected.contains(live[i].value),
            onTap: () => widget.onToggle(live[i].value),
          ),
        ],
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final providers = widget.providers;
    final selected = widget.selected;
    final error = widget.error;
    final count = providers.where((p) => selected.contains(p.value)).length;
    final builtIn = widget.source == defaultProviderSource;

    return OnboardingPage(
      badge: const PageBadge(Icons.download_rounded),
      title: 'Download providers',
      subtitle: builtIn
          ? 'Octo comes with $defaultProviderSource. Pick which of its providers to download. '
              'Each one adds movies and shows from a site.'
          : 'Pick what Octo should download from ${widget.source}. '
              'Each one adds movies and shows from a site.',
      content: [
        Align(
          alignment: Alignment.centerLeft,
          child: _TextLink('Use another source', onTap: widget.onOtherSource, alignment: Alignment.centerLeft),
        ),
        const SizedBox(height: 8),
        if (widget.loading)
          const _ProviderBones()
        else if (error != null)
          _ErrorLine(message: "Couldn't load providers. $error", onRetry: widget.onRetry)
        else
          ..._list(providers, selected),
      ],
      footer: [
        OnbButton('Download $count', onPressed: widget.onDownload, enabled: count > 0 && !widget.loading),
        OnbButton('Skip for now', onPressed: widget.onSkip, style: OnbButtonStyle.secondary),
      ],
    );
  }

  static String _typeLabel(String type) =>
      type.isEmpty ? type : '${type[0].toUpperCase()}${type.substring(1)}';
}

/// Bold text that acts as a link, such as "Select all", with a finger-sized hit area.
class _TextLink extends StatelessWidget {
  const _TextLink(this.text, {required this.onTap, this.alignment = Alignment.centerRight});

  final String text;
  final VoidCallback onTap;

  /// Which side of the hit area the text sits on; the spare padding goes on the other side.
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final leftAligned = alignment.x < 0;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40, minWidth: 48),
          child: Padding(
            padding: leftAligned ? const EdgeInsets.only(right: 12) : const EdgeInsets.only(left: 12),
            child: Align(
              alignment: alignment,
              widthFactor: 1,
              heightFactor: 1,
              child: Text(text, style: onbText(14, lineHeight: 18, weight: FontWeight.w700, color: Onb.subtitle)),
            ),
          ),
        ),
      ),
    );
  }
}

/// An inline error with a retry link.
class _ErrorLine extends StatelessWidget {
  const _ErrorLine({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(message, style: onbText(14, lineHeight: 19, color: Onb.error))),
        const SizedBox(width: 12),
        Semantics(
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onRetry,
            child: Container(
              constraints: const BoxConstraints(minHeight: 40, minWidth: 48),
              alignment: Alignment.center,
              child: Text('Retry', style: onbText(14, lineHeight: 18, weight: FontWeight.w700)),
            ),
          ),
        ),
      ],
    );
  }
}

/// Still placeholder cards, shaped like [_ProviderCard], while the list loads.
class _ProviderBones extends StatelessWidget {
  const _ProviderBones();

  static const _count = 5;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading providers',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < _count; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            const _ProviderBone(),
          ],
        ],
      ),
    );
  }
}

class _ProviderBone extends StatelessWidget {
  const _ProviderBone();

  static Widget _bar(double height, double widthFactor) => FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: widthFactor,
        child: SizedBox(
          height: height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: OctoColors.bones,
              borderRadius: BorderRadius.circular(height / 2),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: Onb.card, borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            const SizedBox.square(
              dimension: 40,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: OctoColors.bones,
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _bar(14, 0.55),
                  const SizedBox(height: 8),
                  _bar(10, 0.3),
                ],
              ),
            ),
            const SizedBox(width: 12),
            const SizedBox(
              width: 52,
              height: 32,
              child: DecoratedBox(
                decoration: ShapeDecoration(color: OctoColors.bones, shape: StadiumBorder()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One provider: its icon, name, version and type, and a switch. Tapping the card flips it.
class _ProviderCard extends StatelessWidget {
  const _ProviderCard({super.key, required this.entry, required this.checked, required this.onTap});

  final ManifestEntry entry;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      toggled: checked,
      label: entry.displayName,
      excludeSemantics: true,
      onTap: onTap,
      child: OnbCard(
        radius: 20,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox.square(
                  dimension: 40,
                  child: OnbNetImage(url: entry.icon, name: entry.displayName, fallback: Onb.buttonPrimary),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: onbText(16, lineHeight: 20, weight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      // the dot is U+00B7
                      'v${entry.version} \u00B7 ${isLiveProviderValue(entry.value) ? liveProvidersLabel : entry.type}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: onbText(12, lineHeight: 16, color: Onb.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OnbSwitch(checked: checked),
            ],
          ),
        ),
      ),
    );
  }
}
