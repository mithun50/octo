import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/page_route.dart';
import '../../core/design/widgets.dart';
import '../../library/library_store.dart';
import '../../music/import/csv_import.dart';
import '../../music/import/import_models.dart';
import '../../music/import/playlist_importer.dart';
import '../../music/import/track_matcher.dart';
import '../../music/models.dart';
import '../music/collection_page.dart';
import '../music/widgets/art.dart';
import '../music/widgets/inline_error.dart';
import '../music/widgets/music_style.dart';
import '../music/widgets/pills.dart';
import '../music/widgets/section_header.dart';
import '../music/widgets/toast.dart';
import '../settings/sub_page_scaffold.dart';

/// Asks for a CSV file; null when the user backs out. Tests replace it.
final csvPickerProvider = Provider<Future<({String name, String text})?> Function()>((ref) => _pickCsv);

const _maxCsvBytes = 20 * 1024 * 1024;

Future<({String name, String text})?> _pickCsv() async {
  // phones label CSV files in many ways, so any file can be picked; reading it decides
  final file = await openFile();
  if (file == null) return null;
  if (await file.length() > _maxCsvBytes) throw const ImportException('That file is too large for a playlist.');
  try {
    return (name: file.name, text: await file.readAsString());
  } on FormatException {
    throw const ImportException("That file isn't a CSV text file.");
  }
}

/// Imports a playlist: paste a link (or pick a CSV file), watch the songs being found on
/// YouTube Music, look over the unsure ones, then keep it as a playlist or like every song.
class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key});

  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  final _link = TextEditingController();

  bool _reading = false;
  ImportSource? _source;

  /// Matches so far by track index.
  Map<int, TrackMatch> _matches = {};
  bool _matching = false;

  /// Unsure matches the user turned off.
  final Set<int> _rejected = {};
  Object? _error;

  /// Bumped when a new import starts or the page goes away; older work stops.
  int _run = 0;

  @override
  void dispose() {
    _run++;
    _link.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    if (!mounted || text == null || text.isEmpty) return;
    _link.text = text;
    await _readLink();
  }

  Future<void> _readLink() {
    FocusManager.instance.primaryFocus?.unfocus();
    final text = _link.text;
    return _read(() => ref.read(playlistImporterProvider).read(text));
  }

  Future<void> _readCsv() => _read(() async {
        final file = await ref.read(csvPickerProvider)();
        if (file == null) return null;
        final name = file.name.replaceFirst(RegExp(r'\.(csv|txt)$', caseSensitive: false), '').replaceAll('_', ' ').trim();
        return parseCsvPlaylist(file.text, name: name.isEmpty ? 'Imported playlist' : name);
      });

  Future<void> _read(Future<ImportSource?> Function() load) async {
    if (_reading) return;
    final run = ++_run;
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final source = await load();
      if (!mounted || run != _run) return;
      setState(() {
        _reading = false;
        if (source == null) return;
        _source = source;
        _matches = {};
        _rejected.clear();
      });
      if (source != null) await _match();
    } on Object catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        _reading = false;
        _error = e;
      });
    }
  }

  Future<void> _match() async {
    final source = _source;
    if (source == null || source.tracks.isEmpty || _matching) return;
    final run = _run;
    setState(() {
      _matching = true;
      _error = null;
    });
    Object? error;
    try {
      await ref.read(playlistImporterProvider).matchAll(
            source.tracks,
            _matches,
            onProgress: () {
              if (mounted && run == _run) setState(() {});
            },
            cancelled: () => run != _run,
          );
    } on Object catch (e) {
      error = e;
    }
    if (!mounted || run != _run) return;
    setState(() {
      _matching = false;
      _error = error;
    });
  }

  void _startOver() => setState(() {
        _run++;
        _source = null;
        _matches = {};
        _matching = false;
        _error = null;
        _link.clear();
      });

  /// The songs to keep, in the playlist's order, each once.
  List<SongItem> get _songs {
    final source = _source;
    if (source == null) return const [];
    final seen = <String>{};
    return [
      for (final s in source.songs)
        if (seen.add(s.id)) s,
      for (var i = 0; i < source.tracks.length; i++)
        if (_matches[i]?.song case final song? when !_rejected.contains(i) && seen.add(song.id)) song,
    ];
  }

  void _savePlaylist() {
    final source = _source!;
    final playlist = ref
        .read(libraryProvider.notifier)
        .addPlaylist(name: source.name, author: source.author, cover: source.cover, songs: _songs);
    Navigator.of(context).pushReplacement(
      OctoPageRoute<void>(builder: (_) => CollectionPage.local(playlistId: playlist.id)),
    );
  }

  void _likeAll() {
    final added = ref.read(libraryProvider.notifier).likeAll(_songs);
    showMusicToast(
      Overlay.of(context, rootOverlay: true),
      added == 0 ? 'Already in Liked' : 'Added $added ${added == 1 ? 'song' : 'songs'} to Liked',
      icon: Icons.favorite_rounded,
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    return SubPageScaffold(
      title: 'Import',
      slivers: source == null ? _inputSlivers() : _resultSlivers(source),
    );
  }

  Widget _text(String text, {double top = 0}) => Padding(
        padding: EdgeInsets.fromLTRB(24, top, 24, 0),
        child: Text(text, style: mText(14, 20, weight: FontWeight.w500, color: MusicColors.secondary)),
      );

  Widget? _errorBox(VoidCallback retry) {
    final error = _error;
    if (error == null) return null;
    if (error is! ImportException) return InlineError(error: error, what: 'the playlist', onRetry: retry);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: MusicColors.tile, borderRadius: BorderRadius.circular(16)),
        child: Text(error.message, style: mText(14, 20, color: Colors.white)),
      ),
    );
  }

  List<Widget> _inputSlivers() {
    final error = _errorBox(_readLink);
    return [
      SliverList.list(
        children: [
          _text('Paste a link to a public Spotify playlist, album or song, or to a YouTube playlist. '
              'Octo finds the same songs on YouTube Music.'),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: OctoSearchField(hint: 'Playlist link', controller: _link, onSubmitted: (_) => _readLink()),
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: _reading
                ? const Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 3)),
                  )
                : Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      LightPill(label: 'Import', icon: Icons.arrow_downward_rounded, onTap: _readLink),
                      LightPill(label: 'Paste link', icon: Icons.content_paste_rounded, onTap: _paste),
                      LightPill(label: 'CSV file', icon: Icons.description_outlined, onTap: _readCsv),
                    ],
                  ),
          ),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 18), child: error),
          const Padding(padding: EdgeInsets.only(top: 30), child: SectionHeader(title: 'Spotify Liked Songs', inset: 24)),
          _text(PlaylistImporter.likedHelp),
          const Padding(
            padding: EdgeInsets.only(top: 24),
            child: SectionHeader(title: 'More than 100 songs', inset: 24),
          ),
          _text('A Spotify link only gives the first 100 songs. Export the playlist as a CSV file, for example with '
              'Exportify, and import that instead.'),
        ],
      ),
    ];
  }

  List<Widget> _resultSlivers(ImportSource source) {
    final tracks = source.tracks;
    final songs = _songs;
    final done = _matches.length;
    final finished = !_matching && done == tracks.length;
    final unsure = [
      for (var i = 0; i < tracks.length; i++)
        if (_matches[i]?.needsReview ?? false) i,
    ];
    final missing = [
      for (var i = 0; i < tracks.length; i++)
        if (_matches[i] case final m? when m.song == null) m.track,
    ];
    final total = tracks.length + source.songs.length;
    final error = _errorBox(_match);
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            children: [
              Art.square(url: source.cover ?? songs.firstOrNull?.thumbnail, size: 72, radius: 12, fallbackName: source.name),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: mText(19, 24, weight: FontWeight.w700, color: Colors.white),
                    ),
                    Text(
                      finished ? '${songs.length} of $total songs ready' : 'Finding songs: $done of ${tracks.length}',
                      style: mText(14, 20, weight: FontWeight.w500, color: MusicColors.secondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      if (!finished && error == null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: done / math.max(1, tracks.length),
                minHeight: 6,
                color: Colors.white,
                backgroundColor: MusicColors.tile,
              ),
            ),
          ),
        ),
      if (source.truncated || (source.total == null && tracks.length == 100))
        SliverToBoxAdapter(
          child: _text(
            source.total == null
                ? 'A Spotify link gives at most 100 songs. If the playlist is longer, import it as a CSV file.'
                : 'Spotify only gives the first ${tracks.length} of ${source.total} songs through a link. '
                    'Import the playlist as a CSV file to get all of them.',
            top: 16,
          ),
        ),
      if (error != null) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.only(top: 18), child: error)),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (finished && songs.isNotEmpty) ...[
                LightPill(label: 'Save playlist', icon: Icons.check_rounded, onTap: _savePlaylist),
                LightPill(label: 'Add to Liked', icon: Icons.favorite_rounded, onTap: _likeAll),
              ],
              LightPill(
                label: finished ? 'Import another' : 'Cancel',
                icon: finished ? Icons.playlist_add_rounded : Icons.close_rounded,
                onTap: _startOver,
              ),
            ],
          ),
        ),
      ),
      if (finished && unsure.isNotEmpty) ...[
        const SliverToBoxAdapter(
          child: Padding(padding: EdgeInsets.only(top: 28), child: SectionHeader(title: 'Check these', inset: 24)),
        ),
        SliverList.builder(
          itemCount: unsure.length,
          itemBuilder: (context, at) {
            final i = unsure[at];
            final match = _matches[i]!;
            return CheckboxListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              value: !_rejected.contains(i),
              onChanged: (keep) => setState(() => keep == true ? _rejected.remove(i) : _rejected.add(i)),
              secondary: Art.square(url: match.song!.thumbnail, size: 48, radius: 6),
              title: Text(
                joinParts([match.song!.title, match.song!.artistsText]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MusicText.rowTitle,
              ),
              subtitle: Text(
                'For: ${joinParts([match.track.title, match.track.artistsText])}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MusicText.rowSubtitle,
              ),
            );
          },
        ),
      ],
      if (finished && missing.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 28),
            child: SectionHeader(title: 'Not found (${missing.length})', inset: 24),
          ),
        ),
        SliverList.builder(
          itemCount: missing.length,
          itemBuilder: (context, i) => _text(joinParts([missing[i].title, missing[i].artistsText]), top: i == 0 ? 0 : 8),
        ),
      ],
    ];
  }
}
