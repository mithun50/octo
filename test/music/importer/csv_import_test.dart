import 'package:flutter_test/flutter_test.dart';
import 'package:octo/music/importer/csv_import.dart';

void main() {
  test('rows: quotes, doubled quotes, CRLF and a BOM', () {
    expect(parseCsvRows('﻿a,b\r\n"x, y","say ""hi"""\r\n'), [
      ['a', 'b'],
      ['x, y', 'say "hi"'],
    ]);
    expect(parseCsvRows('a;b\n1;2'), [
      ['a', 'b'],
      ['1', '2'],
    ]);
  });

  test('durations', () {
    expect(parseDurationMs('3:25'), 205000);
    expect(parseDurationMs('1:02:03'), 3723000);
    expect(parseDurationMs('90'), 90000);
    expect(parseDurationMs('abc'), isNull);
    expect(parseDurationMs(null), isNull);
  });

  test('a TuneMyMusic file: playlists, favourites, and followed albums left out', () {
    const csv = 'Track name,Artist name,Album,Playlist name,Type,ISRC\n'
        'Song A,Artist A,Album A,Road Trip,Playlist,X\n'
        'Song B,"Artist B, Artist C",Album B,Road Trip,Playlist,X\n'
        'Song C,Artist D,Album C,,Favorite,X\n'
        'Some Album,Artist E,,,Album,X\n'
        'Song D,Artist F,Album D,Chill,Playlist,X\n';
    final parsed = parseImportCsv(csv);
    expect([for (final p in parsed.playlists) p.name], ['Road Trip', 'Chill']);
    expect(parsed.playlists.first.tracks.length, 2);
    expect(parsed.playlists.first.tracks[1].artist, 'Artist B, Artist C');
    expect(parsed.liked.single.title, 'Song C');
    expect(parsed.totalSongs, 4);
  });

  test('an Exportify file goes into one playlist named after the file', () {
    const csv = 'Track URI,Track Name,Album Name,Artist Name(s),Duration (ms)\n'
        'spotify:track:1,Song A,Album A,"Artist A;Artist B",201000\n'
        'spotify:track:2,Song B,Album B,Artist C,180500\n';
    final parsed = parseImportCsv(csv, fallbackName: 'my_list');
    expect(parsed.playlists.single.name, 'my_list');
    final t = parsed.playlists.single.tracks.first;
    expect(t.title, 'Song A');
    expect(t.album, 'Album A');
    expect(t.durationMs, 201000);
  });

  test('rows without an artist are kept only with a video id', () {
    const csv = 'Title,Artist,Video ID,Duration\n'
        'No Artist,,,3:00\n'
        'Has Id,,dQw4w9WgXcQ,3:33\n'
        'Bad Id,Someone,nope,\n';
    final tracks = parseImportCsv(csv).playlists.single.tracks;
    expect([for (final t in tracks) t.title], ['Has Id', 'Bad Id']);
    expect(tracks[0].videoId, 'dQw4w9WgXcQ');
    expect(tracks[0].durationMs, 213000);
    expect(tracks[1].videoId, isNull);
  });

  test('a file without a title column, or empty, holds nothing', () {
    expect(parseImportCsv('foo,bar\n1,2').isEmpty, isTrue);
    expect(parseImportCsv('').isEmpty, isTrue);
  });
}
