import 'package:flutter_test/flutter_test.dart';
import 'package:octo/watch/host/cookie_jar.dart';
import 'package:octo/watch/store/watch_store.dart';

void main() {
  late MemoryWatchStore store;
  late DateTime now;
  late ProviderCookieJar jar;

  setUp(() {
    store = MemoryWatchStore();
    now = DateTime.utc(2026, 1, 1, 12);
    jar = ProviderCookieJar(store, clock: () => now);
  });

  final site = Uri.parse('https://www.example.com/a/b');

  test('host-only cookies match the exact host', () async {
    await jar.setCookie('alice', site, 'sid=1; Path=/; HttpOnly');
    expect(await jar.cookieHeader('alice', Uri.parse('https://www.example.com/other')), 'sid=1');
    expect(await jar.cookieHeader('alice', Uri.parse('https://example.com/')), '');
    expect(await jar.cookieHeader('alice', Uri.parse('https://cdn.www.example.com/')), '');
  });

  test('Domain cookies match the domain and its subdomains', () async {
    await jar.setCookie('alice', site, 'cf=2; Domain=.example.com');
    for (final url in ['https://example.com/', 'https://cdn.example.com/', 'https://www.example.com/']) {
      expect(await jar.cookieHeader('alice', Uri.parse(url)), 'cf=2', reason: url);
    }
    expect(await jar.cookieHeader('alice', Uri.parse('https://notexample.com/')), '');
  });

  test('matching ignores the path, as vega-app does', () async {
    await jar.setCookie('alice', site, 'p=1; Path=/deep/only');
    expect(await jar.cookieHeader('alice', Uri.parse('https://www.example.com/')), 'p=1');
  });

  test('rejects cookies for another site or a bare suffix', () async {
    await jar.setCookie('alice', site, 'x=1; Domain=evil.com');
    await jar.setCookie('alice', site, 'y=1; Domain=com');
    expect(await jar.count('alice'), 0);
  });

  test('jars are per author', () async {
    await jar.setCookie('alice', site, 'sid=a');
    await jar.setCookie('bob', site, 'sid=b');
    expect(await jar.cookieMap('alice', site), {'sid': 'a'});
    expect(await jar.cookieMap('bob', site), {'sid': 'b'});
  });

  test('Secure cookies are not sent over http', () async {
    await jar.setCookie('alice', site, 's=1; Secure');
    expect(await jar.cookieHeader('alice', Uri.parse('http://www.example.com/')), '');
    expect(await jar.cookieHeader('alice', site), 's=1');
  });

  test('session cookies expire after 12 hours', () async {
    await jar.setCookie('alice', site, 'sid=1');
    now = now.add(const Duration(hours: 11, minutes: 59));
    expect(await jar.cookieHeader('alice', site), 'sid=1');
    now = now.add(const Duration(minutes: 2));
    expect(await jar.cookieHeader('alice', site), '');
  });

  test('Max-Age wins over Expires; Max-Age=0 deletes', () async {
    await jar.setCookie('alice', site, 'a=1; Max-Age=60; Expires=Wed, 01 Jan 2031 00:00:00 GMT');
    now = now.add(const Duration(seconds: 61));
    expect(await jar.cookieHeader('alice', site), '');

    await jar.setCookie('alice', site, 'b=1; Max-Age=3600');
    await jar.setCookie('alice', site, 'b=1; Max-Age=0');
    expect(await jar.cookieHeader('alice', site), '');
  });

  test('Expires is honoured, including the dashed format', () async {
    await jar.setCookie('alice', site, 'a=1; Expires=Thu, 01 Jan 2026 13:00:00 GMT');
    await jar.setCookie('alice', site, 'b=2; expires=Thu, 01-Jan-2026 14:00:00 GMT');
    await jar.setCookie('alice', site, 'c=3; Expires=Wed, 31 Dec 2025 00:00:00 GMT');
    expect(await jar.cookieMap('alice', site), {'a': '1', 'b': '2'});
    now = now.add(const Duration(hours: 1, minutes: 30));
    expect(await jar.cookieMap('alice', site), {'b': '2'});
  });

  test('a cookie with the same name, domain and path is replaced', () async {
    await jar.setCookie('alice', site, 'sid=1');
    await jar.setCookie('alice', site, 'sid=2');
    expect(await jar.cookieHeader('alice', site), 'sid=2');
    expect(await jar.count('alice'), 1);
  });

  test('keeps at most 500 cookies per author, evicting the oldest', () async {
    await jar.setCookies('alice', site, [for (var i = 0; i < 510; i++) 'c$i=$i']);
    expect(await jar.count('alice'), ProviderCookieJar.maxCookiesPerAuthor);
    final names = (await jar.cookieMap('alice', site)).keys.toSet();
    expect(names.contains('c0'), isFalse);
    expect(names.contains('c9'), isFalse);
    expect(names.contains('c10'), isTrue);
    expect(names.contains('c509'), isTrue);
  });

  test('ignores malformed cookies', () async {
    for (final bad in ['novalue', '=1', 'a b=1', 'a=1\r\nX: y', 'a=b;c']) {
      await jar.setCookie('alice', site, bad);
    }
    expect(await jar.cookieMap('alice', site), {'a': 'b'});
  });

  test('persists through the store and loads again', () async {
    await jar.setCookie('alice', site, 'sid=1; Domain=example.com; Max-Age=3600');
    await jar.flush();
    expect(store.cookies.keys, ['alice']);
    final reloaded = ProviderCookieJar(store, clock: () => now);
    expect(await reloaded.cookieHeader('alice', Uri.parse('https://cdn.example.com/')), 'sid=1');
    await reloaded.clearAuthor('alice');
    await reloaded.flush();
    expect(store.cookies, isEmpty);
  });

  test('forStore shares one jar per store', () {
    expect(identical(ProviderCookieJar.forStore(store), ProviderCookieJar.forStore(store)), isTrue);
    expect(identical(ProviderCookieJar.forStore(store), ProviderCookieJar.forStore(MemoryWatchStore())), isFalse);
  });

  test('splitSetCookieHeader undoes comma folding without splitting dates', () {
    expect(
      splitSetCookieHeader('a=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT; Path=/,b=2, c=3; HttpOnly'),
      ['a=1; Expires=Wed, 21 Oct 2015 07:28:00 GMT; Path=/', 'b=2', 'c=3; HttpOnly'],
    );
  });

  test('mergeCookieHeaders lets the provider win per name', () {
    expect(mergeCookieHeaders('a=mine; b=2', 'a=jar; c=3'), 'a=mine; b=2; c=3');
    expect(mergeCookieHeaders(null, 'a=1'), 'a=1');
    expect(mergeCookieHeaders('a=1', ''), 'a=1');
  });
}
