import 'dart:convert';
import 'dart:io' show Platform;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/page_route.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../library/library_store.dart';
import '../../music/importer/import_controller.dart';
import '../music/collection_page.dart';
import '../music/widgets/art.dart';
import '../music/widgets/music_style.dart';
import '../music/widgets/pills.dart';
import '../settings/settings_widgets.dart';
import '../settings/sub_page_scaffold.dart';

/// Opens the system file picker for a text file. Answers its name and text, or null when the
/// user backs out. Replaced in tests.
typedef PickTextFile = Future<({String? name, String text})?> Function();

const _files = MethodChannel('octo/files');

/// The text of a picked file. Spreadsheet apps on Windows save CSV as UTF-16 or Windows-1252 as
/// often as UTF-8, so the encoding is worked out from the bytes.
String decodeImportText(List<int> bytes) {
  if (bytes.length >= 2 && ((bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
    final little = bytes[0] == 0xFF;
    final units = <int>[
      for (var i = 2; i + 1 < bytes.length; i += 2)
        little ? bytes[i] | (bytes[i + 1] << 8) : (bytes[i] << 8) | bytes[i + 1],
    ];
    return String.fromCharCodes(units);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

Future<({String? name, String text})?> pickTextFile() async {
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
    final file = await openFile(
      acceptedTypeGroups: const [XTypeGroup(label: 'CSV', extensions: ['csv', 'txt'])],
    );
    if (file == null) return null;
    if (await file.length() > 8 * 1024 * 1024) {
      throw PlatformException(code: 'read', message: 'That file is too large');
    }
    return (name: file.name, text: decodeImportText(await file.readAsBytes()));
  }
  final picked = await _files.invokeMapMethod<String, Object?>('pickText');
  final text = picked?['text'];
  if (picked == null || text is! String) return null;
  return (name: picked['name'] as String?, text: text);
}

/// Import music from another service (Mochy's "Import & sync"): paste a public Spotify, Apple
/// Music, Deezer or YouTube Music link, or open a CSV file. Every track is matched to a song
/// and the result is saved as a playlist in the library.
class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key, this.pickFile = pickTextFile});

  final PickTextFile pickFile;

  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  final _link = TextEditingController();
  String? _fileError;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  void _read() {
    final text = _link.text.trim();
    if (text.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _fileError = null);
    ref.read(importProvider.notifier).readLink(text);
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted || text.isEmpty) return;
    _link.text = text;
    _read();
  }

  Future<void> _pickFile() async {
    setState(() => _fileError = null);
    try {
      final file = await widget.pickFile();
      if (!mounted || file == null) return;
      ref.read(importProvider.notifier).readCsv(file.text, fileName: file.name);
    } on PlatformException catch (e) {
      if (mounted) setState(() => _fileError = e.message ?? "Couldn't read that file.");
    } on MissingPluginException {
      if (mounted) setState(() => _fileError = "Files can't be opened on this device.");
    } on Object {
      if (mounted) setState(() => _fileError = "Couldn't read that file.");
    }
  }

  void _again() {
    _link.clear();
    setState(() => _fileError = null);
    ref.read(importProvider.notifier).reset();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(importProvider);
    return SubPageScaffold(
      title: 'Import music',
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverList.list(
            children: switch (state.stage) {
              ImportStage.idle || ImportStage.reading => _start(state),
              ImportStage.ready => _ready(state),
              ImportStage.running => _running(state),
              ImportStage.done => _done(state),
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _start(ImportState state) {
    final reading = state.stage == ImportStage.reading;
    final error = state.error ?? _fileError;
    return [
      const SizedBox(height: 8),
      Text(
        'Bring a playlist or album over from Spotify, Apple Music, Deezer or YouTube Music. '
        'Octo finds each song and saves the list in your library.',
        style: octoText(14, 20, color: OctoColors.onSurfaceVariant),
      ),
      const SizedBox(height: 18),
      OctoSearchField(hint: 'Paste a playlist or album link', controller: _link, onSubmitted: (_) => _read()),
      const SizedBox(height: 12),
      Row(
        children: [
          LightPill(
            label: reading ? 'Reading...' : 'Read link',
            icon: Icons.link_rounded,
            height: 40,
            onTap: reading ? null : _read,
          ),
          const SizedBox(width: 10),
          CircleAction(
            icon: Icons.content_paste_rounded,
            semanticLabel: 'Paste',
            size: 40,
            onTap: reading ? null : _paste,
          ),
          if (reading) ...[
            const SizedBox(width: 14),
            const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            ),
          ],
        ],
      ),
      if (error != null) ...[
        const SizedBox(height: 14),
        Text(error, style: octoText(14, 20, weight: FontWeight.w500, color: OctoColors.error)),
      ],
      const SizedBox(height: 26),
      SettingsGroup(
        title: 'From a file',
        children: [
          SettingsRow(
            icon: Icons.description_rounded,
            title: 'Open a CSV file',
            subtitle: 'For private or long playlists. Export one with TuneMyMusic or Exportify.',
            trailing: const Icon(Icons.chevron_right_rounded, color: Color(0x80FFFFFF)),
            enabled: !reading,
            onTap: _pickFile,
          ),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        'Links only work for public playlists. Spotify shares at most the first 100 songs of a '
        'playlist through a link.',
        style: octoText(12, 17, color: OctoColors.onSurfaceVariant.withValues(alpha: 0.6)),
      ),
    ];
  }

  List<Widget> _ready(ImportState state) {
    final parsed = state.parsed!;
    return [
      const SizedBox(height: 8),
      Text(
        'Found on ${parsed.source.label}',
        style: octoText(13, 18, weight: FontWeight.w600, color: OctoColors.onSurfaceVariant),
      ),
      const SizedBox(height: 10),
      if (parsed.liked.isNotEmpty) _FoundTile(name: 'Liked songs', count: parsed.liked.length, liked: true),
      for (final p in parsed.playlists.take(_maxListed))
        _FoundTile(name: p.name, count: p.tracks.length, cover: p.cover),
      if (parsed.playlists.length > _maxListed)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'and ${parsed.playlists.length - _maxListed} more playlists',
            style: octoText(13, 18, color: OctoColors.onSurfaceVariant),
          ),
        ),
      for (final w in parsed.warnings) ...[
        const SizedBox(height: 12),
        Text(w, style: octoText(13, 18, color: const Color(0xFFFFC857))),
      ],
      const SizedBox(height: 20),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          LightPill(
            label: 'Import ${_songs(parsed.totalSongs)}',
            icon: Icons.download_rounded,
            height: 40,
            onTap: () => ref.read(importProvider.notifier).start(),
          ),
          TextButton(onPressed: _again, child: const Text('Choose something else')),
        ],
      ),
    ];
  }

  List<Widget> _running(ImportState state) {
    return [
      const SizedBox(height: 8),
      Text(
        'Finding ${_songs(state.total)}',
        style: octoText(17, 22, weight: FontWeight.w700, color: Colors.white),
      ),
      const SizedBox(height: 14),
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
          value: state.progress,
          minHeight: 6,
          color: Colors.white,
          backgroundColor: OctoColors.fieldButton,
        ),
      ),
      const SizedBox(height: 10),
      Text(
        '${state.processed} of ${state.total} checked, ${state.matched} found',
        style: octoText(13, 18, color: OctoColors.onSurfaceVariant),
      ),
      const SizedBox(height: 6),
      Text(
        'You can leave this page; the import carries on.',
        style: octoText(12, 17, color: OctoColors.onSurfaceVariant.withValues(alpha: 0.6)),
      ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => ref.read(importProvider.notifier).cancel(),
          child: const Text('Stop and keep what was found'),
        ),
      ),
    ];
  }

  List<Widget> _done(ImportState state) {
    final playlists = [
      for (final id in state.playlistIds) ?ref.watch(libraryProvider.select((s) => s.playlist(id))),
    ];
    final nothing = state.matched == 0;
    return [
      const SizedBox(height: 8),
      Text(
        nothing
            ? 'No songs could be found'
            : '${state.matched} of ${_songs(state.processed)} imported',
        style: octoText(19, 24, weight: FontWeight.w700, color: Colors.white),
      ),
      if (state.cancelled) ...[
        const SizedBox(height: 4),
        Text(
          'Stopped early: ${state.total - state.processed} songs were not checked.',
          style: octoText(13, 18, color: OctoColors.onSurfaceVariant),
        ),
      ],
      if (state.likedAdded > 0) ...[
        const SizedBox(height: 4),
        Text(
          '${_songs(state.likedAdded)} added to your liked songs.',
          style: octoText(13, 18, color: OctoColors.onSurfaceVariant),
        ),
      ],
      const SizedBox(height: 14),
      for (final p in playlists.take(_maxListed))
        _FoundTile(
          name: p.name,
          count: p.songs.length,
          cover: p.artwork,
          onTap: () => pushPage<void>(context, CollectionPage.saved(playlistId: p.id)),
        ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: LightPill(label: 'Import another', icon: Icons.add_rounded, height: 40, onTap: _again),
      ),
      if (state.unmatched.isNotEmpty) ...[
        const SizedBox(height: 26),
        Text(
          'Not found (${state.unmatched.length})',
          style: octoText(15, 20, weight: FontWeight.w700, color: Colors.white),
        ),
        const SizedBox(height: 6),
        for (final u in state.unmatched.take(_maxUnmatched))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text(
              u.track.artist.isEmpty ? u.track.title : '${u.track.title}$kSep${u.track.artist}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: octoText(13, 18, color: OctoColors.onSurfaceVariant),
            ),
          ),
        if (state.unmatched.length > _maxUnmatched)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              'and ${state.unmatched.length - _maxUnmatched} more',
              style: octoText(13, 18, color: OctoColors.onSurfaceVariant.withValues(alpha: 0.6)),
            ),
          ),
      ],
    ];
  }
}

const _maxListed = 12;
const _maxUnmatched = 60;

String _songs(int n) => '$n ${n == 1 ? 'song' : 'songs'}';

/// A playlist row on the import page: cover, name, song count.
class _FoundTile extends StatelessWidget {
  const _FoundTile({required this.name, required this.count, this.cover, this.liked = false, this.onTap});

  final String name;
  final int count;
  final String? cover;
  final bool liked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          if (liked) const LikedArt(size: 52, radius: 10) else Art.square(url: cover, size: 52, radius: 10),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: octoText(16, 21, weight: FontWeight.w600, color: Colors.white),
                ),
                const SizedBox(height: 2),
                Text(_songs(count), style: octoText(13, 17, color: OctoColors.onSurfaceVariant)),
              ],
            ),
          ),
          if (onTap != null) const Icon(Icons.chevron_right_rounded, color: Color(0x80FFFFFF)),
        ],
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: row),
    );
  }
}
