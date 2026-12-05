import 'dart:convert';
import 'dart:io';

/// Recorded InnerTube answers, see tool/record_fixtures_test.dart.
const String fixturesDir = 'test/music/fixtures';

Map<String, dynamic> loadFixture(String name) =>
    jsonDecode(File('$fixturesDir/$name').readAsStringSync())
        as Map<String, dynamic>;

String loadFixtureText(String name) =>
    File('$fixturesDir/$name').readAsStringSync();
