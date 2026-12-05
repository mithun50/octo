import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/validation.dart';
import 'package:octo/watch/watch_errors.dart';

const _key = '0123456789abcdef0123456789abcdef';
const _id = 'fedcba9876543210fedcba9876543210';

void main() {
  group('requireArray', () {
    test('passes lists through', () {
      expect(requireArray([1], 'demo', 'getPosts'), [1]);
    });

    test('names the provider, operation and JavaScript type', () {
      for (final (value, type) in [(null, 'null'), ({'a': 1}, 'object'), ('x', 'string'), (3, 'number'), (true, 'boolean')]) {
        expect(
          () => requireArray(value, 'demo', 'getPosts'),
          throwsA(
            isA<WatchFailure>()
                .having((f) => f.code, 'code', WatchFailure.invalidResult)
                .having((f) => f.message, 'message', 'Provider demo getPosts returned $type, expected an array'),
          ),
        );
      }
    });
  });

  group('validatePosts', () {
    test('drops items without title, link or image and records why', () {
      final result = validatePosts([
        {'title': 'A', 'link': 'a', 'image': 'https://i/a.jpg', 'tag': 'HD', 'aspectRatio': '2/3'},
        {'title': '', 'link': 'b', 'image': 'x'},
        {'title': 'C', 'image': 'x'},
        {'title': 'D', 'link': 'd', 'image': 7},
        'not a map',
      ], providerValue: 'demo');
      expect(result.value.map((p) => p.title), ['A']);
      expect(result.value.single.provider, 'demo');
      expect(result.value.single.aspectRatio, closeTo(2 / 3, 1e-9));
      expect(result.issues.map((i) => i.path), ['[1].title', '[2].link', '[3].image', '[4]']);
      expect(result.issues[1].reason, 'link is missing');
    });

    test('ignores optional fields of the wrong type', () {
      final result = validatePosts([
        {'title': 'A', 'link': 'a', 'image': 'i', 'aspectRatio': 'wide', 'tag': {'x': 1}},
      ]);
      expect(result.value.single.aspectRatio, isNull);
      expect(result.value.single.tag, isNull);
      expect(result.issues, isEmpty);
    });
  });

  group('validateCatalog', () {
    test('needs a title and a string filter', () {
      final result = validateCatalog([
        {'title': 'Trending', 'filter': 'trending'},
        {'title': 'Home', 'filter': ''},
        {'title': 'Bad', 'filter': 3},
        {'filter': 'x'},
      ]);
      expect(result.value.map((c) => c.filter), ['trending', '']);
      expect(result.issues.length, 2);
    });
  });

  group('validateInfo', () {
    Map<String, dynamic> info([Map<String, dynamic> extra = const {}]) => {
      'title': 'Night of the Living Dead',
      'type': 'movie',
      'image': 'https://i/x.jpg',
      'synopsis': 's',
      'imdbId': 'tt0063350',
      'linkList': [
        {
          'title': '1080p',
          'quality': 1080,
          'directLinks': [
            {'title': 'Movie', 'link': 'l1', 'type': 'movie'},
            {'title': '', 'link': 'l2'},
            {'title': 'Odd type', 'link': 'l3', 'type': 'trailer'},
          ],
        },
        {'quality': '720'},
        {'title': 'Season 1', 'episodesLink': 'eps'},
      ],
      ...extra,
    };

    test('keeps valid links, drops bad ones and records why', () {
      final result = validateInfo(info(), providerValue: 'demo');
      final value = result.value;
      expect(value.title, 'Night of the Living Dead');
      expect(value.imdbId, 'tt0063350');
      expect(value.linkList.map((l) => l.title), ['1080p', 'Season 1']);
      expect(value.linkList.first.quality, '1080');
      expect(value.linkList.first.directLinks.map((d) => d.link), ['l1', 'l3']);
      expect(value.linkList.first.directLinks.last.type, isNull);
      expect(value.linkList.last.episodesLink, 'eps');
      expect(result.issues.map((i) => i.path), ['linkList[0].directLinks[1].title', 'linkList[1].title']);
    });

    test('fails without title, type or linkList', () {
      for (final broken in [
        info({'title': ''}),
        info({'type': null}),
        info({'linkList': 'nope'}),
        {'title': 'x', 'type': 'movie'},
      ]) {
        expect(
          () => validateInfo(broken, providerValue: 'demo'),
          throwsA(isA<WatchFailure>().having((f) => f.code, 'code', WatchFailure.invalidResult)),
        );
      }
      expect(
        () => validateInfo([], providerValue: 'demo'),
        throwsA(isA<WatchFailure>().having((f) => f.message, 'message', contains('expected an object'))),
      );
    });
  });

  group('validateEpisodes', () {
    test('needs title and link', () {
      final result = validateEpisodes([
        {'title': 'E1', 'link': 'e1', 'skip': [{'from': 0, 'to': 90, 'title': 'Intro'}, {'from': 5, 'to': 1}]},
        {'title': 'E2'},
      ]);
      expect(result.value.single.skip.single.to, 90);
      expect(result.issues.single.path, '[1].link');
    });
  });

  group('validateStreams', () {
    Map<String, dynamic> stream([Map<String, dynamic> extra = const {}]) => {
      'server': 'Archive',
      'link': 'https://archive.org/download/x/x.mp4',
      'type': 'mp4',
      ...extra,
    };

    test('drops streams without server, link or type', () {
      final result = validateStreams([
        stream(),
        stream({'server': ''}),
        stream({'type': null}),
      ]);
      expect(result.value.length, 1);
      expect(result.issues.map((i) => i.path), ['[1].server', '[2].type']);
    });

    test('keeps string headers, drops subtitles without uri', () {
      final result = validateStreams([
        stream({
          'headers': {'Referer': 'https://a', 'X-Bad': 'a\r\nb', 'X-Num': 5},
          'subtitles': [
            {'title': 'English', 'language': 'en', 'type': 'text/vtt', 'uri': 'https://s/en.vtt'},
            {'title': 'No uri', 'language': 'fr', 'type': 'text/vtt'},
          ],
        }),
      ]);
      final s = result.value.single;
      expect(s.headers, {'Referer': 'https://a', 'X-Num': '5'});
      expect(s.subtitles.single.language, 'en');
      expect(result.issues.single.path, '[0].subtitles[1]');
    });

    test('drops streams with invalid DRM and keeps valid DRM', () {
      final result = validateStreams([
        stream({'drm': {'type': 'widevine', 'licenseServer': 'https://lic.example/wv?token=secret'}}),
        stream({'drm': {'type': 'widevine'}}),
        stream({'drm': {'type': 'clearkey', 'clearKeys': {_id: _key}}}),
        stream({'drm': {'type': 'nagra', 'licenseServer': 'https://x'}}),
      ]);
      expect(result.value.length, 2);
      expect(result.value.first.drm, {'type': 'widevine', 'licenseServer': 'https://lic.example/wv?token=secret'});
      expect(result.issues.map((i) => i.path), ['[1].drm', '[3].drm']);
      // Reasons name the rule, never the value.
      for (final issue in result.issues) {
        expect(issue.reason, isNot(contains('secret')));
      }
    });

    test('drops DRM streams for downloads', () {
      final result = validateStreams([
        stream(),
        stream({'drm': {'type': 'widevine', 'licenseServer': 'https://lic.example/wv'}}),
      ], forDownload: true);
      expect(result.value.length, 1);
      expect(result.value.single.drm, isNull);
    });
  });

  group('validateDrm (Requirement 20.4)', () {
    String? errorOf(Object? drm) => validateDrm(drm).error;

    test('valid configurations', () {
      for (final type in ['widevine', 'playready', 'fairplay', 'clearkey']) {
        expect(errorOf({'type': type, 'licenseServer': 'https://lic.example/x'}), isNull, reason: type);
      }
      expect(errorOf({'type': 'clearkey', 'clearKeys': {_id: _key}}), isNull);
      expect(errorOf({'type': 'Widevine', 'licenseServer': 'http://lic.example', 'headers': {'X-Auth': 't'}}), isNull);
    });

    test('normalises and keeps only known keys', () {
      final result = validateDrm({
        'type': 'ClearKey',
        'clearKeys': {_id.toUpperCase(): _key.toUpperCase()},
        'multiDrm': true,
        'contentId': 'c1',
        'unknown': 'dropped',
      });
      expect(result.drm, {
        'type': 'clearkey',
        'clearKeys': {_id: _key},
        'multiDrm': true,
        'contentId': 'c1',
      });
    });

    test('invalid configurations', () {
      final cases = <Object?>[
        'widevine',
        {'licenseServer': 'https://x'},
        {'type': 'nagra', 'licenseServer': 'https://x'},
        {'type': 'widevine'},
        {'type': 'widevine', 'licenseServer': 'ftp://x'},
        {'type': 'widevine', 'licenseServer': 'javascript:alert(1)'},
        {'type': 'widevine', 'licenseServer': 'https://u:p@x'},
        {'type': 'widevine', 'clearKeys': {_id: _key}},
        {'type': 'clearkey', 'clearKeys': {}},
        {'type': 'clearkey', 'clearKeys': {'short': _key}},
        {'type': 'clearkey', 'clearKeys': {_id: 'zz${_key.substring(2)}'}},
        {'type': 'clearkey', 'clearKeys': {_id: _key}, 'licenseServer': 'https://x'},
        {'type': 'clearkey'},
        {'type': 'widevine', 'licenseServer': 'https://x', 'headers': {'a': 'b\nc'}},
        {'type': 'widevine', 'licenseServer': 'https://x', 'headers': 'nope'},
        {'type': 'widevine', 'licenseServer': 'https://x', 'certificateUrl': 'file:///c'},
      ];
      for (final drm in cases) {
        expect(errorOf(drm), isNotNull, reason: '$drm');
      }
    });
  });
}
