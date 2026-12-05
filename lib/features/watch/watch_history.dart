/// Continue watching: what the player opened lately, with enough to show a card and play it
/// again, as vega-app@9ccc0c8 `src/lib/zustand/continueWatchingStore.ts` keeps it (30 items,
/// newest first, one per show). The position comes from [VideoProgressStore], which this
/// file only reads. Live channels are never recorded.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../playback/video_progress_store.dart';
import '../../watch/models.dart';
import '../../watch/provider_kinds.dart';

/// One thing the player opened.
@immutable
class WatchHistoryEntry {
  const WatchHistoryEntry({
    required this.author,
    required this.provider,
    required this.link,
    required this.type,
    required this.title,
    this.subtitle,
    this.image = '',
    this.infoLink,
    required this.at,
  });

  final String author;

  /// The provider's value.
  final String provider;

  /// The stream-level link, also the progress key.
  final String link;

  /// `movie` or `series`, for `getStream`.
  final String type;
  final String title;

  /// The episode, for a series.
  final String? subtitle;
  final String image;

  /// The details page's link, when the player was opened from one.
  final String? infoLink;
  final DateTime at;

  /// One card per show: the details link, or the stream link without one.
  String get key => '$author|$provider|${infoLink ?? link}';

  Map<String, dynamic> toJson() => {
        'author': author,
        'provider': provider,
        'link': link,
        'type': type,
        'title': title,
        if (subtitle != null) 'subtitle': subtitle,
        'image': image,
        if (infoLink != null) 'info': infoLink,
        'at': at.millisecondsSinceEpoch,
      };

  static WatchHistoryEntry? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final author = json['author'];
    final provider = json['provider'];
    final link = json['link'];
    final title = json['title'];
    if (author is! String || provider is! String || link is! String || link.isEmpty || title is! String) return null;
    final at = json['at'];
    return WatchHistoryEntry(
      author: author,
      provider: provider,
      link: link,
      type: json['type'] is String ? json['type'] as String : 'movie',
      title: title,
      subtitle: json['subtitle'] is String ? json['subtitle'] as String : null,
      image: json['image'] is String ? json['image'] as String : '',
      infoLink: json['info'] is String ? json['info'] as String : null,
      at: DateTime.fromMillisecondsSinceEpoch(at is int ? at : 0),
    );
  }
}

/// A [WatchHistoryEntry] with its saved progress, for the Continue watching row.
@immutable
class ContinueItem {
  const ContinueItem(this.entry, this.progress);

  final WatchHistoryEntry entry;
  final VideoProgress progress;

  double get fraction => progress.fraction;
}

/// The history in shared_preferences under [key].
class WatchHistoryStore {
  WatchHistoryStore(this._prefs, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const key = 'octo.watch.continue';
  static const maxEntries = 30;

  final SharedPreferences _prefs;
  final DateTime Function() _clock;

  List<WatchHistoryEntry> read() {
    final raw = _prefs.getString(key);
    if (raw == null) return const [];
    try {
      final json = jsonDecode(raw);
      if (json is! List) return const [];
      return [for (final item in json) ?WatchHistoryEntry.tryFromJson(item)];
    } on FormatException {
      return const [];
    }
  }

  /// Puts what the player opened at the top, replacing the show's older entry. Live providers
  /// are skipped.
  Future<void> record({
    required InstalledProvider provider,
    required String link,
    required String type,
    required String title,
    String? subtitle,
    String image = '',
    String? infoLink,
  }) async {
    if (isLiveProvider(provider) || link.isEmpty) return;
    final entry = WatchHistoryEntry(
      author: provider.author,
      provider: provider.value,
      link: link,
      type: type,
      title: title,
      subtitle: subtitle,
      image: image,
      infoLink: infoLink,
      at: _clock(),
    );
    final rest = read().where((e) => e.key != entry.key).take(maxEntries - 1);
    await _prefs.setString(key, jsonEncode([entry.toJson(), for (final e in rest) e.toJson()]));
  }

  Future<void> remove(WatchHistoryEntry entry) async {
    final rest = read().where((e) => e.key != entry.key);
    await _prefs.setString(key, jsonEncode([for (final e in rest) e.toJson()]));
  }

  /// The entries worth resuming, newest first: past 5 s and short of the end (see
  /// [resumePositionOf]).
  List<ContinueItem> continueItems(VideoProgressStore progress) => [
        for (final e in read())
          if (progress.read(e.link) case final p? when resumePositionOf(p) != null) ContinueItem(e, p),
      ];
}

/// Continue watching, newest first. Invalidate after the player closes.
final continueWatchingProvider = FutureProvider<List<ContinueItem>>((ref) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return WatchHistoryStore(prefs).continueItems(VideoProgressStore(prefs));
  } on Object {
    return const [];
  }
}, retry: (_, _) => null);
