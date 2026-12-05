import 'package:flutter_test/flutter_test.dart';
import 'package:octo/playback/video_tracks.dart';
import 'package:video_player/video_player.dart';

void main() {
  group('uniqueAudioTracks', () {
    test('one entry per label and language, the selected copy wins', () {
      final tracks = uniqueAudioTracks(const [
        VideoAudioTrack(id: 'a', isSelected: false, label: 'English', language: 'en'),
        VideoAudioTrack(id: 'b', isSelected: false, label: 'Hindi', language: 'hi'),
        VideoAudioTrack(id: 'c', isSelected: true, label: 'English', language: 'en'),
      ]);
      expect(tracks.map((t) => t.id), ['c', 'b']);
    });
  });

  group('uniqueVideoTracks', () {
    test('one entry per bitrate and height, highest height then bitrate first', () {
      final tracks = uniqueVideoTracks(const [
        VideoTrack(id: '1', isSelected: false, height: 720, bitrate: 2000000),
        VideoTrack(id: '2', isSelected: false, height: 1080, bitrate: 4000000),
        VideoTrack(id: '3', isSelected: false, height: 1080, bitrate: 6000000),
        VideoTrack(id: '4', isSelected: false, height: 1080, bitrate: 6000000),
        VideoTrack(id: '5', isSelected: false, bitrate: 100000, width: 320),
      ]);
      expect(tracks.map((t) => t.id), ['3', '2', '1', '5']);
    });
  });

  test('the remembered audio language', () {
    const tracks = [
      VideoAudioTrack(id: 'a', isSelected: true, language: 'en'),
      VideoAudioTrack(id: 'b', isSelected: false, language: 'HI'),
    ];
    expect(rememberedAudioIndex(tracks, 'hi'), 1);
    expect(rememberedAudioIndex(tracks, ''), isNull);
    expect(rememberedAudioIndex(tracks, 'fr'), isNull);
  });

  test('labels', () {
    expect(audioTrackLabel(const VideoAudioTrack(id: 'a', isSelected: false, label: 'English', language: 'en'), 0), 'English (en)');
    expect(audioTrackLabel(const VideoAudioTrack(id: 'a', isSelected: false, language: 'und'), 1), 'Track 2');
    expect(audioTrackLabel(const VideoAudioTrack(id: 'a', isSelected: false, language: 'ta'), 0), 'ta');
    expect(videoTrackLabel(const VideoTrack(id: 'v', isSelected: false, height: 1080), 0), '1080p');
    expect(videoTrackLabel(const VideoTrack(id: 'v', isSelected: false, bitrate: 2500000), 0), '2.5 Mbps');
    expect(videoTrackLabel(const VideoTrack(id: 'v', isSelected: false), 2), 'Track 3');
  });
}
