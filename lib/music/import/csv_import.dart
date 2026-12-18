/// Reads a playlist exported as CSV, for example by Exportify. The way in for
/// Liked Songs and playlists longer than a Spotify link gives.
library;

import 'import_models.dart';

/// The rows of [text], with quoted fields, doubled quotes and line breaks
/// inside quotes (RFC 4180).
List<List<String>> parseCsvRows(String text, {String separator = ','}) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var quoted = false;
  void endField() {
    row.add(field.toString());
    field.clear();
  }

  void endRow() {
    endField();
    if (row.any((f) => f.trim().isNotEmpty)) rows.add(row);
    row = [];
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        field.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && field.isEmpty) {
      quoted = true;
    } else if (c == separator) {
      endField();
    } else if (c == '\n') {
      endRow();
    } else if (c != '\r') {
      field.write(c);
    }
  }
  if (field.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

String _header(String h) => h.toLowerCase().replaceAll(RegExp('[^a-z]'), '');

/// The playlist in [text]; [name] is usually the file's name. Throws an
/// [ImportException] when there is no title and artist column.
ImportSource parseCsvPlaylist(String text, {required String name}) {
  if (text.startsWith('\ufeff')) text = text.substring(1);
  final firstLine = text.split('\n').first;
  final separator =
      ';'.allMatches(firstLine).length > ','.allMatches(firstLine).length ? ';' : ',';
  final rows = parseCsvRows(text, separator: separator);
  final headers = rows.isEmpty ? const <String>[] : rows.first.map(_header).toList();
  int column(List<String> names) {
    for (final n in names) {
      final i = headers.indexOf(n);
      if (i >= 0) return i;
    }
    return -1;
  }

  final title = column(const ['trackname', 'title', 'name', 'track', 'song', 'songname']);
  final artist = column(const ['artistnames', 'artistname', 'artists', 'artist']);
  final album = column(const ['albumname', 'album']);
  final ms = column(const ['durationms', 'trackdurationms']);
  final explicit = column(const ['explicit']);
  if (title < 0 || artist < 0) {
    throw const ImportException(
      'That file has no "Track Name" and "Artist Name" columns. Export the '
      'playlist as CSV, for example with Exportify.',
    );
  }

  final tracks = <ImportTrack>[];
  for (final row in rows.skip(1)) {
    String? at(int i) {
      final v = i < 0 || i >= row.length ? '' : row[i].trim();
      return v.isEmpty ? null : v;
    }

    final t = at(title);
    if (t == null) continue;
    final artists = at(artist) ?? '';
    final duration = int.tryParse(at(ms) ?? '');
    tracks.add(
      ImportTrack(
        title: t,
        artists: [
          for (final a in artists.split(artists.contains(';') ? ';' : ','))
            if (a.trim().isNotEmpty) a.trim(),
        ],
        album: at(album),
        durationSec: duration == null || duration <= 0 ? null : (duration / 1000).round(),
        explicit: switch (at(explicit)?.toLowerCase()) {
          'true' => true,
          'false' => false,
          _ => null,
        },
      ),
    );
  }
  if (tracks.isEmpty) throw const ImportException('There are no songs in that file.');
  return ImportSource(name: name, tracks: tracks);
}
