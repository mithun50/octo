import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/theme.dart';
import '../../core/design/widgets.dart';
import '../../music/music_providers.dart';
import '../../watch/watch_providers.dart';
import '../watch/watch_widgets.dart';
import 'sub_page_scaffold.dart';

final _queryPattern = RegExp(r'(https?://[^\s?#]+)\?[^\s#]*');
final _secretPattern = RegExp(
  r'\b(cookie|set-cookie|authorization|token|access_token|key|sig|signature)(["\x27]?\s*[:=]\s*)([^\s,;&]+)',
  caseSensitive: false,
);

/// Hides URL query strings and anything that looks like a cookie, token or key before a log
/// line is shown or copied (Requirement 27.3).
String redactLogLine(String line) => line
    .replaceAllMapped(_queryPattern, (m) => '${m[1]}?<redacted>')
    .replaceAllMapped(_secretPattern, (m) => '${m[1]}${m[2]}<redacted>');

enum _Log { playback, providers, console }

/// Settings > Diagnostics (Requirement 30): the playback log, the provider log and the provider
/// sandbox console, newest first, with Copy for the visible log or all three.
class DiagnosticsPage extends ConsumerStatefulWidget {
  const DiagnosticsPage({super.key});

  @override
  ConsumerState<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends ConsumerState<DiagnosticsPage> {
  _Log _log = _Log.playback;
  late Map<_Log, List<String>> _lines = _read();

  Map<_Log, List<String>> _read() {
    List<String> safe(List<String> Function() read) {
      try {
        return [for (final line in read()) redactLogLine(line)];
      } on Object catch (e) {
        return ['Could not read this log (${e.runtimeType})'];
      }
    }

    return {
      _Log.playback: safe(() => [for (final e in ref.read(streamResolverProvider).log) e.toString()]),
      _Log.providers: safe(() => [for (final e in ref.read(watchRepositoryProvider).log) '${e.time.toIso8601String()} $e']),
      _Log.console: safe(() => ref.read(sandboxHostProvider).consoleLines),
    };
  }

  static String _title(_Log log) => switch (log) {
        _Log.playback => 'Playback log',
        _Log.providers => 'Provider log',
        _Log.console => 'Sandbox console',
      };

  Future<void> _copy({required bool all}) async {
    final logs = all ? _Log.values : [_log];
    final text = [
      for (final log in logs) ...['== ${_title(log)} (${_lines[log]!.length}) ==', ..._lines[log]!, ''],
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showOctoMessage(context, all ? 'All logs copied' : '${_title(_log)} copied');
  }

  @override
  Widget build(BuildContext context) {
    final lines = _lines[_log]!.reversed.toList();
    return SubPageScaffold(
      title: 'Diagnostics',
      onRefresh: () async => setState(() => _lines = _read()),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OctoSegmented(
                  labels: const ['Playback', 'Providers', 'Console'],
                  selected: _log.index,
                  onChanged: (i) => setState(() => _log = _Log.values[i]),
                ),
                const SizedBox(height: 14),
                LayoutBuilder(builder: (context, constraints) {
                  final note = Text(
                    '${lines.length} entries, newest first. Stays on this phone until you copy it.',
                    style: octoText(12, 16, color: const Color(0x8CFFFFFF)),
                  );
                  final buttons = Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      WatchPillButton(label: 'Copy', icon: Icons.copy_rounded, height: 36, dark: true, onTap: () => _copy(all: false)),
                      WatchPillButton(label: 'Copy all', height: 36, dark: true, onTap: () => _copy(all: true)),
                    ],
                  );
                  // the buttons go under the note when they would squeeze it (small phones, large text)
                  if (constraints.maxWidth >= MediaQuery.textScalerOf(context).scale(190) + 130) {
                    return Row(children: [Expanded(child: note), buttons]);
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [note, const SizedBox(height: 8), Align(alignment: Alignment.centerRight, child: buttons)],
                  );
                }),
              ],
            ),
          ),
        ),
        if (lines.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Nothing logged yet', textAlign: TextAlign.center, style: octoText(14, 20, color: const Color(0x99FFFFFF))),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverList.builder(
              itemCount: lines.length,
              itemBuilder: (context, i) => Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: const Color(0xFF141416), borderRadius: BorderRadius.circular(14)),
                child: SelectableText(
                  lines[i],
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.35, color: Color(0xCCFFFFFF)),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
