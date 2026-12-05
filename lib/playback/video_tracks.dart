// Logic follows vega-app@9ccc0c8 src/lib/hooks/useStream.ts (Apache-2.0).
/// The audio and video (quality) tracks of the playing media, as the player
/// lists them.
///
/// vega-app (`useVideoSettings`) keeps one entry per audio track label and
/// language, preferring the selected copy, and one entry per video bitrate
/// and height, highest first. The audio language picked last is chosen again
/// when a new stream loads (`lastAudioTrack` in `Player.tsx:2036-2052`).
library;

import 'package:video_player/video_player.dart';

/// [tracks] with one entry per label and language; when copies differ in
/// selection the selected one is kept, in the position of the first copy.
List<VideoAudioTrack> uniqueAudioTracks(List<VideoAudioTrack> tracks) {
  final byKey = <String, VideoAudioTrack>{};
  for (final track in tracks) {
    final key = '${track.label ?? ''}|${track.language ?? ''}';
    final existing = byKey[key];
    if (existing == null || (track.isSelected && !existing.isSelected)) {
      byKey[key] = track;
    }
  }
  return byKey.values.toList();
}

/// [tracks] with one entry per bitrate and height (width when there is no
/// height), sorted by height and then bitrate, highest first.
List<VideoTrack> uniqueVideoTracks(List<VideoTrack> tracks) {
  final seen = <String>{};
  final unique = [
    for (final t in tracks)
      if (seen.add('${t.bitrate}|${t.height ?? t.width}')) t,
  ];
  unique.sort((a, b) {
    final byHeight = (b.height ?? 0).compareTo(a.height ?? 0);
    return byHeight != 0 ? byHeight : (b.bitrate ?? 0).compareTo(a.bitrate ?? 0);
  });
  return unique;
}

/// The track whose language matches [remembered] (case-insensitive), or
/// null.
int? rememberedAudioIndex(List<VideoAudioTrack> tracks, String? remembered) {
  final want = remembered?.trim().toLowerCase() ?? '';
  if (want.isEmpty) return null;
  for (var i = 0; i < tracks.length; i++) {
    if ((tracks[i].language ?? '').trim().toLowerCase() == want) return i;
  }
  return null;
}

/// "English", "English (en)" or "Track 2".
String audioTrackLabel(VideoAudioTrack track, int index) {
  final label = track.label?.trim() ?? '';
  final language = track.language?.trim() ?? '';
  if (label.isNotEmpty && language.isNotEmpty && language != 'und' && label.toLowerCase() != language.toLowerCase()) {
    return '$label ($language)';
  }
  if (label.isNotEmpty) return label;
  if (language.isNotEmpty && language != 'und') return language;
  return 'Track ${index + 1}';
}

/// "1080p", the track label, "2.5 Mbps" or "Track 3".
String videoTrackLabel(VideoTrack track, int index) {
  final height = track.height;
  if (height != null && height > 0) return '${height}p';
  final label = track.label?.trim() ?? '';
  if (label.isNotEmpty) return label;
  final bitrate = track.bitrate;
  if (bitrate != null && bitrate > 0) return '${(bitrate / 1000000).toStringAsFixed(1)} Mbps';
  return 'Track ${index + 1}';
}
