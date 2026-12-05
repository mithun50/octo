import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/page_route.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../watch/models.dart';
import '../../watch/watch_errors.dart';
import '../../watch/watch_providers.dart';
import '../../watch/watch_repository.dart';
import 'details_page.dart';
import 'provider_manager_page.dart';
import 'watch_common.dart';
import 'watch_widgets.dart';

/// One Watch search: `getSearchPosts` on every provider, 2 at a time, each with a 25 s
/// deadline (Requirement 22). Results are published per provider as each one finishes.
class WatchSearchSession extends ChangeNotifier {
  WatchSearchSession(this._repo, this.query, this.providers) {
    for (final p in providers) {
      _results[p] = const Loading();
    }
    for (final p in providers) {
      _run(p);
    }
  }

  static const deadline = Duration(seconds: 25);

  final WatchRepository _repo;
  final String query;
  final List<InstalledProvider> providers;
  final _pool = CallPool(2);
  final _cancel = WatchCancel();
  final _results = <InstalledProvider, Load<List<Post>>>{};
  bool _disposed = false;

  Load<List<Post>> resultFor(InstalledProvider p) => _results[p] ?? const Loading();

  /// Every provider finished, whether with posts, nothing or an error.
  bool get done => providers.every((p) => _results[p] is! Loading);

  /// True when every provider finished and none found anything (vega-app SearchResults.tsx
  /// shows "No results found" then).
  bool get nothingFound =>
      done &&
      providers.every((p) => switch (_results[p]) {
            Loaded(:final value) => value.isEmpty,
            _ => true,
          });

  Future<void> _run(InstalledProvider p) async {
    Load<List<Post>> result;
    try {
      final posts = await _pool.run(
        () => runWithDeadline(
          deadline,
          _cancel,
          (cancel) => _repo.search(p, query, 1, cancel: cancel),
          timeoutMessage: '${p.displayName} did not answer within ${deadline.inSeconds} s',
        ),
        cancel: _cancel,
      );
      result = Loaded(uniquePosts(posts, p.value));
    } on Object catch (e) {
      if (_disposed || isCancelledError(e) && _cancel.isCancelled) return;
      result = Failed(e);
    }
    if (_disposed) return;
    _results[p] = result;
    notifyListeners();
  }

  /// Searches [p] again after it failed.
  void retry(InstalledProvider p) {
    if (_disposed) return;
    _results[p] = const Loading();
    notifyListeners();
    _run(p);
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel.cancel();
    super.dispose();
  }
}

/// The family key of [watchSearchProvider]: the query and the providers it runs on.
@immutable
class WatchSearchKey {
  const WatchSearchKey(this.query, this.providers);

  final String query;
  final List<InstalledProvider> providers;

  @override
  bool operator ==(Object other) => other is WatchSearchKey && other.query == query && listEquals(other.providers, providers);

  @override
  int get hashCode => Object.hash(query, Object.hashAll(providers));
}

/// A search session per query, disposed (and its calls cancelled) once nothing shows it.
final watchSearchProvider = Provider.autoDispose.family<WatchSearchSession, WatchSearchKey>((ref, key) {
  final session = WatchSearchSession(ref.watch(watchRepositoryProvider), key.query, key.providers);
  ref.onDispose(session.dispose);
  return session;
});

/// The Watch half of the Search tab: a row per installed provider, in provider order, each
/// showing bones until its search finishes, its posters, or its error with Retry.
class WatchSearchResults extends ConsumerWidget {
  const WatchSearchResults({super.key, required this.query});

  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bottom = MediaQuery.paddingOf(context).bottom + OctoSizes.navTotal + OctoSizes.miniPillHeight + 24;
    final q = query.trim();
    final installed = ref.watch(installedProvidersProvider);
    final providers = installed.value;
    if (providers == null) {
      if (installed.hasError) {
        return ListView(
          padding: EdgeInsets.fromLTRB(0, 16, 0, bottom),
          children: [
            WatchErrorRow(
              message: watchErrorMessage(installed.error!),
              onRetry: () => ref.invalidate(installedProvidersProvider),
              inset: 20,
            ),
          ],
        );
      }
      return ListView(
        padding: EdgeInsets.fromLTRB(0, 16, 0, bottom),
        children: const [_LoadingRow(title: '')],
      );
    }
    if (providers.isEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(20, 16, 20, bottom),
        children: [
          Text(
            'Install a provider to search movies and shows.',
            textAlign: TextAlign.center,
            style: octoText(15, 20, color: const Color(0x99FFFFFF)),
          ),
          const SizedBox(height: 14),
          Center(
            child: WatchPillButton(
              label: 'Providers',
              icon: Icons.extension_rounded,
              dark: true,
              onTap: () => pushPage(context, const ProviderManagerPage()),
            ),
          ),
        ],
      );
    }
    if (q.isEmpty) return ListView(padding: EdgeInsets.only(bottom: bottom));
    final session = ref.watch(watchSearchProvider(WatchSearchKey(q, providers)));
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) => ListView.builder(
        padding: EdgeInsets.fromLTRB(0, 16, 0, bottom),
        itemCount: providers.length + (session.nothingFound ? 1 : 0),
        itemBuilder: (context, index) {
          if (session.nothingFound) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Text(
                  'No results for "$q"',
                  textAlign: TextAlign.center,
                  style: octoText(17, 22, weight: FontWeight.w700, color: const Color(0x99FFFFFF)),
                ),
              );
            }
            index--;
          }
          final i = index;
          final p = providers[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: 28),
            child: switch (session.resultFor(p)) {
              Loading() => _LoadingRow(title: p.displayName),
              Failed(:final title, :final message) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ProviderTitle(provider: p),
                    WatchErrorRow(title: title, message: message, onRetry: () => session.retry(p), inset: 20),
                  ],
                ),
              Loaded(:final value) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ProviderTitle(provider: p, count: value.length),
                    if (value.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: OctoSizes.homeContentInset),
                        child: Text('No results', style: octoText(14, 20, color: const Color(0x80FFFFFF))),
                      )
                    else
                      PosterRow(
                        posts: value,
                        onOpen: (post) => pushPage(
                          context,
                          DetailsPage(provider: p, link: post.link, title: post.title, image: post.image),
                        ),
                      ),
                  ],
                ),
            },
          );
        },
      ),
    );
  }
}

class _ProviderTitle extends StatelessWidget {
  const _ProviderTitle({required this.provider, this.count});

  final InstalledProvider provider;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(OctoSizes.homeContentInset - 12, 0, OctoSizes.homeContentInset, 12),
      child: Row(
        children: [
          ProviderIcon(url: provider.icon, name: provider.displayName, size: 24),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              provider.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: octoText(19, 24, color: const Color(0xB0FFFFFF)),
            ),
          ),
          if (count != null && count! > 0) ...[
            const SizedBox(width: 8),
            Text('$count', style: octoText(14, 20, color: const Color(0x66FFFFFF))),
          ],
        ],
      ),
    );
  }
}

class _LoadingRow extends StatelessWidget {
  const _LoadingRow({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(OctoSizes.homeContentInset, 0, OctoSizes.homeContentInset, 12),
          child: title.isEmpty
              ? const Bone(width: 120, height: 16, radius: 8)
              : Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: octoText(19, 24, color: const Color(0x66FFFFFF)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Color(0x99FFFFFF)),
                    ),
                  ],
                ),
        ),
        const PosterBonesRow(count: 4),
      ],
    );
  }
}
