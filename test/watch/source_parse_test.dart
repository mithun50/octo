import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/models.dart';

void main() {
  void expectSource(String input, String author, String base, [String? manifest]) {
    final source = ProviderSource.parse(input);
    expect(source.author, author, reason: input);
    expect(source.baseUrl.toString(), base, reason: input);
    expect(source.manifestUrl.toString(), manifest ?? '$base/manifest.json', reason: input);
  }

  group('ProviderSource.parse, forms of vega-app@9ccc0c8 createProviderSource', () {
    test('a short name resolves to vega-providers on main', () {
      expectSource(
        'Zenda-Cross',
        'Zenda-Cross',
        'https://raw.githubusercontent.com/Zenda-Cross/vega-providers/main',
      );
    });

    test('a leading @ and surrounding spaces are ignored', () {
      expectSource(
        '  @Zenda-Cross ',
        'Zenda-Cross',
        'https://raw.githubusercontent.com/Zenda-Cross/vega-providers/main',
      );
    });

    test('raw.githubusercontent.com with refs/heads/<branch>', () {
      expectSource(
        'https://raw.githubusercontent.com/alice/my-providers/refs/heads/dev',
        'alice',
        'https://raw.githubusercontent.com/alice/my-providers/dev',
      );
      expectSource(
        'https://raw.githubusercontent.com/alice/my-providers/refs/heads/feature/x',
        'alice',
        'https://raw.githubusercontent.com/alice/my-providers/feature/x',
      );
    });

    test('raw.githubusercontent.com with a branch and manifest.json', () {
      expectSource(
        'https://raw.githubusercontent.com/Zenda-Cross/vega-providers/main/manifest.json',
        'Zenda-Cross',
        'https://raw.githubusercontent.com/Zenda-Cross/vega-providers/main',
      );
    });

    test('github.com repo URL defaults to main', () {
      expectSource(
        'https://github.com/alice/vega-providers',
        'alice',
        'https://raw.githubusercontent.com/alice/vega-providers/main',
      );
      expectSource(
        'https://github.com/alice/vega-providers.git',
        'alice',
        'https://raw.githubusercontent.com/alice/vega-providers/main',
      );
    });

    test('github.com tree URL keeps the branch', () {
      expectSource(
        'https://github.com/alice/vega-providers/tree/release/2',
        'alice',
        'https://raw.githubusercontent.com/alice/vega-providers/release/2',
      );
    });
  });

  group('ProviderSource.parse, Octo additions (design.md 14.1)', () {
    test('host suffixes', () {
      expectSource('alice@cb', 'alice@cb', 'https://codeberg.org/alice/vega-providers/raw/branch/main');
      expectSource('alice@bb', 'alice@bb', 'https://bitbucket.org/alice/vega-providers/raw/main');
      expectSource('alice@gl', 'alice@gl', 'https://gitlab.com/alice/vega-providers/-/raw/main');
      expectSource('alice@gh', 'alice', 'https://raw.githubusercontent.com/alice/vega-providers/main');
    });

    test('repo URLs of the other hosts', () {
      expectSource(
        'https://codeberg.org/alice/prov/src/branch/dev',
        'alice@cb',
        'https://codeberg.org/alice/prov/raw/branch/dev',
      );
      expectSource(
        'https://gitlab.com/group/sub/prov/-/tree/dev',
        'group/sub@gl',
        'https://gitlab.com/group/sub/prov/-/raw/dev',
      );
      expectSource(
        'https://bitbucket.org/alice/prov/src/dev/',
        'alice@bb',
        'https://bitbucket.org/alice/prov/raw/dev',
      );
    });

    test('a custom manifest URL', () {
      expectSource(
        'https://Example.com/folder/manifest.json?x=1',
        'example.com/folder',
        'https://example.com/folder',
        'https://example.com/folder/manifest.json?x=1',
      );
    });

    test('rejects bad input', () {
      for (final input in ['', '   ', 'alice@zz', 'bad name!', 'https://github.com/alice', 'https://user:pw@example.com/m.json']) {
        expect(() => ProviderSource.parse(input), throwsFormatException, reason: input);
      }
    });

    test('filesUrl uses dist/<value> unless the entry has a valid path', () {
      final source = ProviderSource.parse('Zenda-Cross');
      expect(
        source.filesUrl('internetArchive').toString(),
        'https://raw.githubusercontent.com/Zenda-Cross/vega-providers/main/dist/internetArchive',
      );
      expect(
        source.filesUrl('x', path: 'builds/x/').toString(),
        'https://raw.githubusercontent.com/Zenda-Cross/vega-providers/main/builds/x',
      );
      expect(
        source.filesUrl('x', path: '../escape').toString(),
        'https://raw.githubusercontent.com/Zenda-Cross/vega-providers/main/dist/x',
      );
    });

    test('round trips through JSON', () {
      final source = ProviderSource.parse('alice@gl');
      expect(ProviderSource.tryFromJson(source.toJson()), source);
    });
  });
}
