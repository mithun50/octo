import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/design/motion.dart';
import '../../core/design/tokens.dart';
import '../../music/models.dart';
import 'onboarding_design.dart';

/// How long the search field waits after the last keystroke before it searches.
const artistSearchDebounce = Duration(milliseconds: 300);

/// Octo's own step after Hello: the user picks favourite artists to seed the first
/// recommendations. Popular artists show until the user types; then the search results do.
/// The flow keeps the picks, so they survive a trip back.
class ArtistsPage extends StatefulWidget {
  const ArtistsPage({
    super.key,
    required this.selected,
    required this.onToggle,
    required this.onContinue,
    required this.onSkip,
    this.searchArtists,
    this.suggestedArtists,
  });

  /// The picked artists, in the order they were picked.
  final List<ArtistItem> selected;
  final ValueChanged<ArtistItem> onToggle;
  final VoidCallback onContinue;
  final VoidCallback onSkip;

  /// Answers the search field; without it the field is hidden.
  final Future<List<ArtistItem>> Function(String query)? searchArtists;

  /// The artists shown before the user types.
  final Future<List<ArtistItem>> Function()? suggestedArtists;

  @override
  State<ArtistsPage> createState() => _ArtistsPageState();
}

class _ArtistsPageState extends State<ArtistsPage> {
  final TextEditingController _query = TextEditingController();
  Timer? _debounce;

  /// The trimmed field text last acted on, so cursor moves don't search again.
  String _lastQuery = '';

  /// The query [_items] or [_error] answer; empty for the suggestions.
  String _shownQuery = '';
  List<ArtistItem> _items = const [];
  bool _loading = false;
  String? _error;

  /// Bumped by every load, so a slow answer to an old query is dropped.
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _query.addListener(_onQueryChanged);
    _start('');
  }

  void _onQueryChanged() {
    final query = _query.text.trim();
    if (query == _lastQuery) return;
    _lastQuery = query;
    _debounce?.cancel();
    if (query.isEmpty) {
      _load('');
    } else {
      _debounce = Timer(artistSearchDebounce, () => _load(query));
    }
  }

  void _load(String query) {
    if (mounted) setState(() => _start(query));
  }

  /// Starts answering [query]. Changes state directly, so call it from initState or setState.
  void _start(String query) {
    final request = ++_request;
    _error = null;
    final search = widget.searchArtists;
    final Future<List<ArtistItem>> Function()? fetch =
        query.isEmpty ? widget.suggestedArtists : (search == null ? null : () => search(query));
    if (fetch == null) {
      _shownQuery = query;
      _items = const [];
      _loading = false;
      return;
    }
    _loading = true;
    _run(request, query, fetch);
  }

  Future<void> _run(int request, String query, Future<List<ArtistItem>> Function() fetch) async {
    try {
      final items = await fetch();
      if (!mounted || request != _request) return;
      final seen = <String>{};
      setState(() {
        _shownQuery = query;
        _items = [for (final item in items) if (seen.add(item.id)) item];
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _shownQuery = query;
        _error = onbErrorMessage(error);
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _request++;
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Widget _body() {
    if (_loading) return const _ArtistBones();
    final error = _error;
    if (error != null) {
      return _ErrorLine(
        message: _shownQuery.isEmpty ? "Couldn't load artists. $error" : "Couldn't search. $error",
        onRetry: () => _load(_lastQuery),
      );
    }
    if (_items.isEmpty) {
      final String text;
      if (_shownQuery.isNotEmpty) {
        text = 'No artists found for "$_shownQuery".';
      } else if (widget.searchArtists != null) {
        text = 'Search for the artists you like.';
      } else {
        text = 'No suggestions right now.';
      }
      return Text(text, style: onbText(15, weight: FontWeight.w700, color: Onb.muted));
    }
    final picked = {for (final artist in widget.selected) artist.id};
    return _ThreeAcross(
      count: _items.length,
      item: (i) {
        final artist = _items[i];
        return _ArtistBubble(
          key: ValueKey(artist.id),
          artist: artist,
          selected: picked.contains(artist.id),
          onTap: () => widget.onToggle(artist),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.selected.length;
    return OnboardingPage(
      badge: const PageBadge(Icons.music_note_rounded),
      title: 'Who do you listen to?',
      subtitle: 'Pick a few artists. Octo uses them for your first recommendations. You can skip this.',
      content: [
        if (widget.searchArtists != null) ...[
          OnbTextField(controller: _query, placeholder: 'Search artists', autocorrect: false),
          const SizedBox(height: 16),
        ],
        if (widget.selected.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final artist in widget.selected)
                _ArtistChip(key: ValueKey(artist.id), artist: artist, onRemove: () => widget.onToggle(artist)),
            ],
          ),
          const SizedBox(height: 18),
        ],
        _body(),
      ],
      footer: [
        OnbButton(count == 0 ? 'Continue' : 'Continue with $count', onPressed: widget.onContinue),
        OnbButton('Skip', onPressed: widget.onSkip, style: OnbButtonStyle.secondary),
      ],
    );
  }
}

/// [count] cells laid out three to a row, all the same width.
class _ThreeAcross extends StatelessWidget {
  const _ThreeAcross({required this.count, required this.item});

  final int count;
  final Widget Function(int index) item;

  static const _gap = 14.0;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var row = 0; row * 3 < count; row++) ...[
          if (row > 0) const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var col = 0; col < 3; col++) ...[
                if (col > 0) const SizedBox(width: _gap),
                Expanded(child: row * 3 + col < count ? item(row * 3 + col) : const SizedBox.shrink()),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

/// Clamps an unbounded spring value to 0..1 for opacities and pop-in scales.
class _Clamp01 extends Animatable<double> {
  const _Clamp01();

  @override
  double transform(double t) => t.clamp(0.0, 1.0);
}

/// A round artist picture with the name under it. Picking it springs it down to 0.92 and
/// brings in a white ring and a check badge (spring damping 0.6, stiffness 500). Still unless
/// its pick changes.
class _ArtistBubble extends StatefulWidget {
  const _ArtistBubble({super.key, required this.artist, required this.selected, required this.onTap});

  final ArtistItem artist;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ArtistBubble> createState() => _ArtistBubbleState();
}

class _ArtistBubbleState extends State<_ArtistBubble> with SingleTickerProviderStateMixin {
  /// 0 is not picked and 1 picked; the spring overshoots a little either way.
  late final AnimationController _pick = AnimationController.unbounded(vsync: this, value: widget.selected ? 1 : 0);
  late final Animation<double> _scale = _pick.drive(Tween(begin: 1.0, end: 0.92));
  late final Animation<double> _shown = _pick.drive(const _Clamp01());

  @override
  void didUpdateWidget(_ArtistBubble old) {
    super.didUpdateWidget(old);
    if (old.selected == widget.selected) return;
    final target = widget.selected ? 1.0 : 0.0;
    if (OctoMotion.enabled.value) {
      _pick.animateWith(SpringSimulation(OctoMotion.spring(0.6, 500), _pick.value, target, _pick.velocity));
    } else {
      _pick.value = target;
    }
  }

  @override
  void dispose() {
    _pick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final artist = widget.artist;
    return Semantics(
      button: true,
      selected: widget.selected,
      label: artist.title,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Column(
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: ScaleTransition(
                scale: _scale,
                child: Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.none,
                  children: [
                    ClipOval(child: OnbNetImage(url: artist.thumbnail, name: artist.title)),
                    FadeTransition(
                      opacity: _shown,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.fromBorderSide(BorderSide(color: Colors.white, width: 3)),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: ScaleTransition(scale: _shown, child: const _CheckBadge()),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              artist.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: onbText(
                13,
                lineHeight: 16,
                weight: FontWeight.w700,
                color: widget.selected ? Colors.white : Onb.subtitle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The white check on a picked bubble, edged in the page colour so it reads over any picture.
class _CheckBadge extends StatelessWidget {
  const _CheckBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: Onb.page, width: 2),
      ),
      alignment: Alignment.center,
      child: const Icon(Icons.check_rounded, size: 16, color: Onb.page),
    );
  }
}

/// A picked artist above the grid; tapping it unpicks the artist.
class _ArtistChip extends StatelessWidget {
  const _ArtistChip({super.key, required this.artist, required this.onRemove});

  final ArtistItem artist;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Remove ${artist.title}',
      excludeSemantics: true,
      onTap: onRemove,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onRemove,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
          decoration: const ShapeDecoration(color: Onb.card, shape: StadiumBorder()),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  artist.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: onbText(13, lineHeight: 18, weight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.close_rounded, size: 16, color: Onb.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Still placeholder bubbles while artists load.
class _ArtistBones extends StatelessWidget {
  const _ArtistBones();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading artists',
      child: _ThreeAcross(
        count: 6,
        item: (_) => const Column(
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: DecoratedBox(decoration: BoxDecoration(color: OctoColors.bones, shape: BoxShape.circle)),
            ),
            SizedBox(height: 10),
            FractionallySizedBox(
              widthFactor: 0.6,
              child: SizedBox(
                height: 12,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: OctoColors.bones,
                    borderRadius: BorderRadius.all(Radius.circular(6)),
                  ),
                ),
              ),
            ),
          ],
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
