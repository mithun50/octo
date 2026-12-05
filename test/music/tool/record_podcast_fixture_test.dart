// Records the YouTube Music home feed filtered by its Podcasts chip into
// test/music/fixtures/home_podcasts.json, the real shape of podcast shelves
// that the podcast filter in parsers.dart is tested against.
//
// Not part of the normal test run. To re-record:
//   $env:OCTO_RECORD_FIXTURES = '1'
//   flutter test test/music/tool/record_podcast_fixture_test.dart
@Tags(['network', 'record'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/innertube/innertube.dart';
import 'package:octo/music/innertube/json_path.dart';

const _dir = 'test/music/fixtures';

bool get _enabled => Platform.environment['OCTO_RECORD_FIXTURES'] == '1';

void main() {
  test(
    'record the Podcasts chip feed',
    () async {
      final it = InnerTube();
      addTearDown(it.close);
      await it.ensureVisitorData();
      final home = await it.browse(browseId: 'FEmusic_home');
      final chips = jMaps(home, const [
        'contents',
        'singleColumnBrowseResultsRenderer',
        'tabs',
        0,
        'tabRenderer',
        'content',
        'sectionListRenderer',
        'header',
        'chipCloudRenderer',
        'chips',
      ]).toList();
      String? params;
      for (final c in chips) {
        final title = jStr(c, const [
          'chipCloudChipRenderer',
          'text',
          'runs',
          0,
          'text',
        ]);
        if (title == 'Podcasts') {
          params = jStr(c, const [
            'chipCloudChipRenderer',
            'navigationEndpoint',
            'browseEndpoint',
            'params',
          ]);
        }
      }
      expect(params, isNotNull, reason: 'no Podcasts chip on the live home');
      final feed = await it.browse(browseId: 'FEmusic_home', params: params);
      final f = File('$_dir/home_podcasts.json');
      f.writeAsStringSync(jsonEncode(feed));
      // ignore: avoid_print
      print('saved home_podcasts.json (${f.lengthSync()} bytes)');
    },
    skip: _enabled ? false : 'set OCTO_RECORD_FIXTURES=1 to record',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
