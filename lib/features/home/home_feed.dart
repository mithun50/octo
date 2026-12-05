/// The YouTube Music half of the home page: mood chips and the feed's sections, paged by
/// continuation.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../music/models.dart';
import '../../music/music_providers.dart';
import '../music/reco/reco_providers.dart';

class HomeFeed {
  const HomeFeed({
    this.chips = const [],
    this.sections = const [],
    this.continuation,
    this.loadingMore = false,
    this.moreError,
  });

  /// The base feed's chips, kept while a chip is selected.
  final List<HomeChip> chips;
  final List<HomeSection> sections;

  /// Null once the last page is in (or a token came back twice).
  final String? continuation;
  final bool loadingMore;
  final Object? moreError;

  HomeFeed copyWith({
    List<HomeSection>? sections,
    String? Function()? continuation,
    bool? loadingMore,
    Object? Function()? moreError,
  }) =>
      HomeFeed(
        chips: chips,
        sections: sections ?? this.sections,
        continuation: continuation == null ? this.continuation : continuation(),
        loadingMore: loadingMore ?? this.loadingMore,
        moreError: moreError == null ? this.moreError : moreError(),
      );
}

/// The selected mood chip, null for the plain feed.
final homeChipProvider = NotifierProvider<HomeChipController, HomeChip?>(HomeChipController.new);

class HomeChipController extends Notifier<HomeChip?> {
  @override
  HomeChip? build() => null;

  /// Selects [chip], or goes back to the plain feed when it is already selected.
  void toggle(HomeChip chip) => state = state?.title == chip.title ? null : chip;

  void clear() => state = null;
}

/// The feed for the selected chip (Requirement 9.2, 9.5).
final homeFeedProvider = AsyncNotifierProvider<HomeFeedController, HomeFeed>(
  HomeFeedController.new,
  retry: noProviderRetry,
);

class HomeFeedController extends AsyncNotifier<HomeFeed> {
  int _generation = 0;
  final _seenTokens = <String>{};

  @override
  Future<HomeFeed> build() async {
    _generation++;
    _seenTokens.clear();
    final chip = ref.watch(homeChipProvider);
    final base = ref.watch(ytHomeProvider.future);
    if (chip == null || chip.params == null) {
      final page = await base;
      return HomeFeed(chips: page.chips, sections: page.sections, continuation: page.continuation);
    }
    final repo = ref.watch(musicRepositoryProvider);
    final cache = ref.watch(recoCacheProvider);
    final page = await cache.get<HomePage>('home:${chip.params}', () => repo.home(params: chip.params));
    List<HomeChip> chips;
    try {
      chips = (await base).chips;
    } catch (_) {
      chips = page.chips;
    }
    return HomeFeed(chips: chips, sections: page.sections, continuation: page.continuation);
  }

  /// Loads the next page of sections, once, when the end of the feed comes into view.
  Future<void> loadMore() async {
    final current = state.value;
    final token = current?.continuation;
    if (current == null || token == null || current.loadingMore) return;
    if (!_seenTokens.add(token)) {
      state = AsyncData(current.copyWith(continuation: () => null));
      return;
    }
    final gen = _generation;
    state = AsyncData(current.copyWith(loadingMore: true, moreError: () => null));
    try {
      final next = await ref.read(musicRepositoryProvider).home(continuation: token);
      if (!ref.mounted || gen != _generation) return;
      final latest = state.value ?? current;
      final nextToken = next.continuation;
      state = AsyncData(latest.copyWith(
        sections: [...latest.sections, ...next.sections],
        continuation: () => nextToken == null || _seenTokens.contains(nextToken) ? null : nextToken,
        loadingMore: false,
      ));
    } catch (e) {
      if (!ref.mounted || gen != _generation) return;
      _seenTokens.remove(token);
      state = AsyncData((state.value ?? current).copyWith(loadingMore: false, moreError: () => e));
    }
  }
}
