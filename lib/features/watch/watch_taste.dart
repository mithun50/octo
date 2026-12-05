/// What the user likes to watch, learned from the pages they open and the things they play:
/// a score per genre and per provider that fades with time. The movies home leads with the
/// providers watched most and adds "Because you watch Action" rows from it.
///
/// Providers describe a title with free-form tags ("Action", "2021", "Hindi dubbed", "1080p"),
/// so only tags that name a known genre count.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../watch/models.dart';
import '../../watch/watch_providers.dart';
import 'watch_common.dart';

/// Genres as providers and their genre lists name them, by a normalised key.
const _genres = <String, String>{
  'action': 'Action',
  'adventure': 'Adventure',
  'animation': 'Animation',
  'animated': 'Animation',
  'anime': 'Anime',
  'biography': 'Biography',
  'comedy': 'Comedy',
  'crime': 'Crime',
  'documentary': 'Documentary',
  'drama': 'Drama',
  'family': 'Family',
  'fantasy': 'Fantasy',
  'history': 'History',
  'historical': 'History',
  'horror': 'Horror',
  'kdrama': 'K-Drama',
  'koreandrama': 'K-Drama',
  'music': 'Music',
  'musical': 'Music',
  'mystery': 'Mystery',
  'romance': 'Romance',
  'romantic': 'Romance',
  'scifi': 'Sci-Fi',
  'sciencefiction': 'Sci-Fi',
  'sport': 'Sport',
  'sports': 'Sport',
  'superhero': 'Superhero',
  'thriller': 'Thriller',
  'war': 'War',
  'western': 'Western',
};

final _notLetters = RegExp(r'[^a-z]+');

/// The display name of the genre [tag] names ("Science Fiction" gives "Sci-Fi"), or null when
/// it is not a genre (a year, a language, a quality).
String? genreOf(String tag) => _genres[tag.toLowerCase().replaceAll(_notLetters, '')];

@immutable
class TasteScore {
  const TasteScore(this.score, this.at);

  final double score;
  final DateTime at;

  /// The score after [WatchTaste.halfLife] decay up to [now].
  double valueAt(DateTime now) {
    final days = now.difference(at).inMinutes / (60 * 24);
    return days <= 0 ? score : score * math.pow(0.5, days / WatchTaste.halfLife.inDays);
  }
}

/// Genre and provider scores. Immutable; [record] returns the new one.
@immutable
class WatchTaste {
  const WatchTaste({this.genres = const {}, this.providers = const {}});

  /// A title opened, played, or saved counts this much.
  static const double opened = 1;
  static const double played = 3;
  static const double saved = 3;

  /// A score halves in this long, so last month's phase gives way to this week's.
  static const halfLife = Duration(days: 30);

  /// At most this many of each are kept.
  static const maxEntries = 40;

  /// By genre display name.
  final Map<String, TasteScore> genres;

  /// By provider id (`author/value`).
  final Map<String, TasteScore> providers;

  bool get isEmpty => genres.isEmpty && providers.isEmpty;

  WatchTaste record({required Iterable<String> tags, required String providerId, required double weight, required DateTime now}) {
    Map<String, TasteScore> bump(Map<String, TasteScore> map, Iterable<String> keys) {
      final out = Map.of(map);
      for (final k in keys) {
        out[k] = TasteScore((out[k]?.valueAt(now) ?? 0) + weight, now);
      }
      if (out.length > maxEntries) {
        final sorted = out.entries.toList()..sort((a, b) => b.value.valueAt(now).compareTo(a.value.valueAt(now)));
        return Map.fromEntries(sorted.take(maxEntries));
      }
      return out;
    }

    return WatchTaste(
      genres: bump(genres, {for (final t in tags) ?genreOf(t)}),
      providers: bump(providers, [providerId]),
    );
  }

  double providerScore(String providerId, DateTime now) => providers[providerId]?.valueAt(now) ?? 0;

  /// The genres liked most, best first. One open is not a taste: a genre needs [min] points.
  List<String> topGenres(DateTime now, {int max = 3, double min = 2}) {
    final scored = [
      for (final e in genres.entries)
        if (e.value.valueAt(now) >= min) (e.key, e.value.valueAt(now)),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final e in scored.take(max)) e.$1];
  }

  /// [providers] with the ones watched most first; the rest keep their order.
  List<InstalledProvider> orderProviders(List<InstalledProvider> providers, DateTime now) {
    if (this.providers.isEmpty) return providers;
    final indexed = [for (var i = 0; i < providers.length; i++) (i, providers[i])];
    indexed.sort((a, b) {
      final byScore = providerScore(b.$2.id, now).compareTo(providerScore(a.$2.id, now));
      return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
    });
    return [for (final e in indexed) e.$2];
  }

  /// A genre row for each liked genre a provider offers: the first provider (in [genres]'
  /// order) that lists it. At most [max].
  List<TastePick> picks(List<(InstalledProvider, Catalog)> genres, DateTime now, {int max = 2}) {
    final out = <TastePick>[];
    for (final liked in topGenres(now, max: 6)) {
      for (final (provider, catalog) in genres) {
        if (genreOf(catalog.title) == liked) {
          out.add(TastePick(liked, provider, catalog));
          break;
        }
      }
      if (out.length >= max) break;
    }
    return out;
  }

  Map<String, dynamic> toJson() {
    Map<String, dynamic> enc(Map<String, TasteScore> m) => {
          for (final e in m.entries) e.key: [e.value.score, e.value.at.millisecondsSinceEpoch],
        };
    return {'genres': enc(genres), 'providers': enc(providers)};
  }

  static WatchTaste fromJson(Object? json) {
    Map<String, TasteScore> dec(Object? m) => {
          if (m is Map)
            for (final e in m.entries)
              if (e.key is String && e.value is List && (e.value as List).length == 2)
                if ((e.value as List)[0] is num && (e.value as List)[1] is int)
                  e.key as String: TasteScore(
                    ((e.value as List)[0] as num).toDouble(),
                    DateTime.fromMillisecondsSinceEpoch((e.value as List)[1] as int),
                  ),
        };
    if (json is! Map) return const WatchTaste();
    return WatchTaste(genres: dec(json['genres']), providers: dec(json['providers']));
  }
}

/// A liked genre and the provider row that shows it.
@immutable
class TastePick {
  const TastePick(this.genre, this.provider, this.catalog);

  final String genre;
  final InstalledProvider provider;
  final Catalog catalog;

  @override
  bool operator ==(Object other) =>
      other is TastePick && other.genre == genre && other.provider.id == provider.id && other.catalog == catalog;

  @override
  int get hashCode => Object.hash(genre, provider.id, catalog);
}

/// The taste, kept in shared_preferences.
class WatchTasteNotifier extends Notifier<WatchTaste> {
  static const prefsKey = 'octo.watch.taste';

  @override
  WatchTaste build() {
    _load();
    return const WatchTaste();
  }

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(prefsKey);
      if (raw == null) return;
      final loaded = WatchTaste.fromJson(jsonDecode(raw));
      // nothing was recorded in the few milliseconds before this: the loaded taste wins
      if (state.isEmpty) state = loaded;
    } on Object {
      // an unreadable taste starts over
    }
  }

  /// Counts a title of [provider] with [tags] as opened, played or saved ([weight]).
  void record(InstalledProvider provider, Iterable<String> tags, double weight) {
    state = state.record(tags: tags, providerId: provider.id, weight: weight, now: DateTime.now());
    final text = jsonEncode(state.toJson());
    SharedPreferences.getInstance().then((p) => p.setString(prefsKey, text)).catchError((Object _) => false);
  }
}

final watchTasteProvider = NotifierProvider<WatchTasteNotifier, WatchTaste>(WatchTasteNotifier.new);

/// The first page of a liked genre's row. Kept while the home shows it.
final tastePostsProvider = FutureProvider.autoDispose.family<List<Post>, TastePick>((ref, pick) async {
  final posts = await ref.watch(watchRepositoryProvider).posts(pick.provider, pick.catalog.filter, 1);
  return uniquePosts(posts, pick.provider.value);
}, retry: (_, _) => null);
