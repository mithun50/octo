/// Reads playlist CSV files from TuneMyMusic and Exportify.
///
/// A port of mochy:importer/CsvImport.kt. Columns are found by header name, so their order
/// does not matter.
library;

import 'import_models.dart';

final RegExp _youtubeId = RegExp(r'^[A-Za-z0-9_-]{11}$');
final RegExp _headerSpaces = RegExp(r'[\s_]+');

String _header(String name) =>
    name.replaceFirst('﻿', '').trim().toLowerCase().replaceAll(_headerSpaces, ' ');

/// The playlists and favourites in [text]. Rows without a playlist column go into one playlist
/// named [fallbackName].
ParsedImport parseImportCsv(String text, {String fallbackName = 'Imported playlist'}) {
  final rows = [
    for (final row in parseCsvRows(text))
      if (row.any((c) => c.trim().isNotEmpty)) row,
  ];
  if (rows.isEmpty) return const ParsedImport();

  final header = [for (final h in rows.first) _header(h)];
  int column(List<String> names) {
    for (final n in names) {
      final i = header.indexOf(_header(n));
      if (i >= 0) return i;
    }
    return -1;
  }

  final titleIdx = column(['Track name', 'Track', 'Title', 'Song', 'Song name', 'Name']);
  final artistIdx = column(['Artist name', 'Artist name(s)', 'Artist', 'Artists', 'Artist names']);
  final albumIdx = column(['Album', 'Album name', 'Album title']);
  final playlistIdx = column(['Playlist name', 'Playlist']);
  final typeIdx = column(['Type']);
  final durationMsIdx = column(['Duration (ms)', 'Duration ms', 'Track duration (ms)']);
  final durationIdx = column(['Duration', 'Length', 'Time']);
  final videoIdIdx = column(['Video ID', 'YouTube ID', 'VideoId']);
  final thumbnailIdx = column(['Thumbnail', 'Thumbnail URL']);
  if (titleIdx < 0) return const ParsedImport();

  final liked = <ImportedTrack>[];
  final playlists = <String, List<ImportedTrack>>{};

  for (final row in rows.skip(1)) {
    String? cell(int idx) {
      if (idx < 0 || idx >= row.length) return null;
      final v = row[idx].trim();
      return v.isEmpty ? null : v;
    }

    final type = cell(typeIdx)?.toLowerCase();
    final isLiked = type == 'favorite' || type == 'favorites' || type == 'liked' || type == 'liked songs';
    // TuneMyMusic also lists followed albums and artists; only songs can be imported
    if (type != null && !isLiked && type != 'playlist' && type != 'track' && type != 'song') continue;

    final title = cell(titleIdx);
    if (title == null) continue;
    final rawId = cell(videoIdIdx);
    final videoId = rawId != null && _youtubeId.hasMatch(rawId) ? rawId : null;
    final artist = cell(artistIdx) ?? '';
    // without an artist a search is a guess; such rows are kept only when the exact id is known
    if (artist.isEmpty && videoId == null) continue;

    final thumb = cell(thumbnailIdx);
    final track = ImportedTrack(
      title: title,
      artist: artist,
      album: cell(albumIdx),
      durationMs: int.tryParse(cell(durationMsIdx) ?? '') ?? parseDurationMs(cell(durationIdx)),
      videoId: videoId,
      thumbnail: thumb != null && thumb.startsWith('https://') ? thumb : null,
    );
    if (isLiked) {
      liked.add(track);
    } else {
      playlists.putIfAbsent(cell(playlistIdx) ?? fallbackName, () => []).add(track);
    }
  }

  return ParsedImport(
    liked: liked,
    playlists: [for (final e in playlists.entries) ImportedPlaylist(name: e.key, tracks: e.value)],
  );
}

/// "3:25", "1:02:03" or plain seconds.
int? parseDurationMs(String? text) {
  if (text == null) return null;
  final parts = <int>[];
  for (final p in text.split(':')) {
    final n = int.tryParse(p.trim());
    if (n == null) return null;
    parts.add(n);
  }
  final seconds = switch (parts.length) {
    1 => parts[0],
    2 => parts[0] * 60 + parts[1],
    3 => parts[0] * 3600 + parts[1] * 60 + parts[2],
    _ => 0,
  };
  return seconds > 0 ? seconds * 1000 : null;
}

/// The rows of a CSV file: quoted fields, doubled quotes, and semicolons when the header uses
/// more of them than commas (Excel in some locales).
List<List<String>> parseCsvRows(String text) {
  final content = text.startsWith('﻿') ? text.substring(1) : text;
  final lineEnd = content.indexOf('\n');
  final headerLine = lineEnd < 0 ? content : content.substring(0, lineEnd);
  final delimiter = ';'.allMatches(headerLine).length > ','.allMatches(headerLine).length ? ';' : ',';

  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;

  void endField() {
    row.add(field.toString());
    field.clear();
  }

  void endRow() {
    endField();
    rows.add(row);
    row = <String>[];
  }

  for (var i = 0; i < content.length; i++) {
    final c = content[i];
    if (inQuotes) {
      if (c == '"' && i + 1 < content.length && content[i + 1] == '"') {
        field.write('"');
        i++;
      } else if (c == '"') {
        inQuotes = false;
      } else {
        field.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
    } else if (c == delimiter) {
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
