// Renders the app's main screens to PNG files, to look at layouts on sizes no device is at
// hand for (desktop windows). Images are placeholders. Run with:
//   flutter test test/tool/render_screens_test.dart --tags record --update-goldens
@Tags(['record'])
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo/core/settings/app_settings.dart';
import 'package:octo/watch/models.dart';

import '../app/shell_test_support.dart';
import '../features/watch/fake_watch_repository.dart' hide pumpFor;

Future<void> loadFonts() async {
  Future<ByteData> file(String path) async => ByteData.sublistView(await File(path).readAsBytes());
  final inter = FontLoader('Inter');
  for (final w in ['regular', 'medium', 'semibold', 'bold', 'extrabold']) {
    inter.addFont(file('assets/fonts/inter/Inter-$w.ttf'));
  }
  await inter.load();
  // .../bin/cache/dart-sdk/bin/dart(.exe) or .../bin/cache/artifacts/engine/<os>/flutter_tester
  var dir = File(Platform.resolvedExecutable).parent;
  while (dir.parent.path != dir.path && !Directory('${dir.path}/artifacts/material_fonts').existsSync()) {
    dir = dir.parent;
  }
  final icons = File('${dir.path}/artifacts/material_fonts/materialicons-regular.otf');
  if (icons.existsSync()) {
    final loader = FontLoader('MaterialIcons')..addFont(file(icons.path));
    await loader.load();
  }
}

FakeWatchRepository watchRepo() {
  final names = ['Vega', 'MoviesDrive', 'ShowBox', 'AnimeHub'];
  final repo = FakeWatchRepository();
  for (final n in names) {
    final p = fakeProvider(n.toLowerCase(), displayName: n);
    repo.installedList.add(p);
    repo.catalogs[p.value] = const [
      Catalog(title: 'Trending', filter: 'trending'),
      Catalog(title: 'Latest', filter: 'latest'),
      Catalog(title: 'Top rated', filter: 'top'),
    ];
    repo.genreLists[p.value] = const [
      Catalog(title: 'Action', filter: 'action'),
      Catalog(title: 'Comedy', filter: 'comedy'),
      Catalog(title: 'Drama', filter: 'drama'),
    ];
  }
  repo.onPosts = (p, filter, page) async => [
        for (var i = 0; i < 14; i++) fakePost('${p.displayName} $filter movie ${i + 1}'),
      ];
  return repo;
}

const sizes = {
  'desktop': Size(1440, 900),
  'laptop': Size(1100, 700),
  'phone': Size(411, 914),
};

void main() {
  setUpAll(loadFonts);

  for (final entry in sizes.entries) {
    for (final tab in [0, 1, 3]) {
      testWidgets('${entry.key} tab $tab', (tester) async {
        // desktop sizes are drawn as a Mac draws them (the desktop zoom applies)
        if (entry.key != 'phone') debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        final h = await pumpShell(tester, size: entry.value, watch: watchRepo(), mode: AppMode.everything);
        final phone = entry.key == 'phone';
        tester.view.devicePixelRatio = phone ? 2 : 1;
        tester.view.physicalSize = entry.value * (phone ? 2.0 : 1.0);
        tester.view.padding = phone ? const FakeViewPadding(top: 48, bottom: 32) : FakeViewPadding.zero;
        await pumpFor(tester, const Duration(milliseconds: 400));
        if (tab != 0) await h.tapSlot(tab);
        await pumpFor(tester, const Duration(seconds: 6));
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('renders/${entry.key}_tab$tab.png'));
        debugDefaultTargetPlatformOverride = null;
        // let pending timers (retries, expiry) finish
        await tester.pumpWidget(const SizedBox());
        await pumpFor(tester, const Duration(seconds: 1));
      });
    }
  }
}
