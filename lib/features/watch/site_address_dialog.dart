import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../watch/host/site_override.dart';
import '../../watch/models.dart';
import '../../watch/watch_providers.dart';
import 'watch_common.dart';
import 'watch_widgets.dart';

/// Asks for the new address of [provider]'s site and saves it as a site address override
/// (see [SiteOverrides]). [failedUrl], from the error that brought the user here, fills the old
/// address. When the old site's home page links to a new domain with the same name, that
/// domain is offered with a "Use it" button; it is never filled in without a tap.
///
/// True when an override was saved or removed, so the caller loads the provider again.
Future<bool> showSiteAddressDialog(BuildContext context, {required InstalledProvider provider, Uri? failedUrl}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => SiteAddressDialog(provider: provider, failedUrl: failedUrl),
  );
  return result ?? false;
}

class SiteAddressDialog extends ConsumerStatefulWidget {
  const SiteAddressDialog({super.key, required this.provider, this.failedUrl});

  final InstalledProvider provider;
  final Uri? failedUrl;

  @override
  ConsumerState<SiteAddressDialog> createState() => _SiteAddressDialogState();
}

class _SiteAddressDialogState extends ConsumerState<SiteAddressDialog> {
  final _from = TextEditingController();
  final _to = TextEditingController();
  SiteOverride? _current;
  Uri? _suggestion;
  bool _looking = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final failed = widget.failedUrl;
    if (failed != null) _from.text = failed.host;
    _init();
  }

  Future<void> _init() async {
    final repo = ref.read(watchRepositoryProvider);
    final p = widget.provider;
    SiteOverride? current;
    try {
      current = await repo.siteOverrides.forProvider(p.author, p.value);
    } on Object {
      current = null;
    }
    if (!mounted) return;
    setState(() {
      _current = current;
      if (current != null) {
        if (_from.text.isEmpty) _from.text = current.fromHost;
        _to.text = current.to.host;
      }
    });
    final failed = widget.failedUrl;
    // the error came from the new address already: nothing to look up on the old one
    if (failed == null || (current != null && current.to.host == failed.host)) return;
    setState(() => _looking = true);
    Uri? suggestion;
    try {
      suggestion = await repo.suggestSiteAddress(failed);
    } on Object {
      suggestion = null;
    }
    if (!mounted) return;
    setState(() {
      _looking = false;
      _suggestion = suggestion;
    });
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_from.text.trim().isEmpty) {
      setState(() => _error = 'Enter the old address, the one that stopped working');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(watchRepositoryProvider).setSiteAddress(widget.provider, from: _from.text, to: _to.text);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = watchErrorMessage(e);
      });
    }
  }

  Future<void> _reset() async {
    setState(() => _busy = true);
    try {
      await ref.read(watchRepositoryProvider).clearSiteAddress(widget.provider);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = watchErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final suggestion = _suggestion;
    final old = _from.text.trim();
    return Dialog(
      backgroundColor: OctoColors.field,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 22, 14, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  'Site address for ${widget.provider.displayName}',
                  style: octoText(20, 26, weight: FontWeight.w700, color: Colors.white),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  'If its site moved, enter the new address. Octo then sends this provider\'s '
                  'requests for the old address to the new one.',
                  style: octoText(14, 20, color: const Color(0xB3FFFFFF)),
                ),
              ),
              const SizedBox(height: 16),
              _Label('Old address'),
              OctoSearchField(controller: _from, hint: 'world4ufree.vu'),
              const SizedBox(height: 12),
              _Label('New address'),
              OctoSearchField(controller: _to, hint: 'new.example.com', onSubmitted: (_) => _save()),
              if (_looking)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 8, 0),
                  child: Row(
                    children: [
                      const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text('Looking for a new address on $old', style: octoText(13, 18, color: const Color(0x99FFFFFF))),
                      ),
                    ],
                  ),
                )
              else if (suggestion != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 0, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$old links to ${suggestion.host}',
                          style: octoText(13, 18, color: const Color(0xCCFFFFFF)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      WatchPillButton(
                        label: 'Use it',
                        height: 34,
                        dark: true,
                        onTap: () => setState(() => _to.text = originText(suggestion)),
                      ),
                    ],
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 8, 0),
                  child: Text(_error!, style: octoText(13, 18, color: OctoColors.error)),
                ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                children: [
                  if (_current != null) _Action('Reset', onTap: _busy ? null : _reset, destructive: true),
                  _Action('Cancel', onTap: () => Navigator.of(context).pop(false)),
                  _Action('Save', onTap: _busy ? null : _save),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
        child: Text(text, style: octoText(13, 18, weight: FontWeight.w700, color: const Color(0x99FFFFFF))),
      );
}

class _Action extends StatelessWidget {
  const _Action(this.label, {required this.onTap, this.destructive = false});

  final String label;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: destructive ? OctoColors.error : Colors.white,
          minimumSize: const Size(64, 48),
        ),
        child: Text(label, style: octoText(15, 20)),
      );
}
