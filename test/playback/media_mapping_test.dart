import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:octo/music/models.dart';
import 'package:octo/playback/media_mapping.dart';
import 'package:octo/playback/playback_models.dart';
import 'package:octo/playback/queue_controller.dart';

const _song = SongItem(
  id: 'vid1',
  title: 'Song',
  artists: [ArtistRef('A', 'UC1'), ArtistRef('B')],
  album: AlbumRef('Album', 'MPREb_1'),
  durationSec: 215,
  thumbnail: 'https://lh3.googleusercontent.com/abc=w60-h60-l90-rj',
);

void main() {
  group('mediaItemFor', () {
    test('carries the song details and a 544 px cover', () {
      final item = mediaItemFor(_song, serial: 7);
      expect(item.id, 'vid1');
      expect(item.title, 'Song');
      expect(item.artist, 'A & B');
      expect(item.album, 'Album');
      expect(item.duration, const Duration(seconds: 215));
      expect(
        item.artUri,
        Uri.parse('https://lh3.googleusercontent.com/abc=w544-h544-l90-rj'),
      );
      expect(item.extras?[queueSerialKey], 7);
      expect(serialOfTag(item), 7);
    });

    test('a known player duration wins over the listed one', () {
      final item = mediaItemFor(_song, duration: const Duration(seconds: 216));
      expect(item.duration, const Duration(seconds: 216));
      expect(item.extras?.containsKey(queueSerialKey), isFalse);
    });

    test('a bare song has no artist, album, cover or duration', () {
      final item = mediaItemFor(const SongItem(id: 'x', title: 'T'));
      expect(item.artist, isNull);
      expect(item.album, isNull);
      expect(item.artUri, isNull);
      expect(item.duration, isNull);
    });

    test('marks music videos', () {
      final item = mediaItemFor(
        const SongItem(id: 'x', title: 'T', isVideo: true),
      );
      expect(item.extras?['isVideo'], isTrue);
    });
  });

  group('serialOfTag', () {
    test('is null for anything but a tagged MediaItem', () {
      expect(serialOfTag(null), isNull);
      expect(serialOfTag('qid'), isNull);
      expect(serialOfTag(const MediaItem(id: 'x', title: 'T')), isNull);
      expect(
        serialOfTag(
          const MediaItem(id: 'x', title: 'T', extras: {queueSerialKey: 'no'}),
        ),
        isNull,
      );
    });
  });

  test('songFromMediaItem keeps id, title, artist and duration', () {
    final song = songFromMediaItem(
      MediaItem(
        id: 'x',
        title: 'T',
        artist: 'Someone',
        duration: const Duration(seconds: 90),
        artUri: Uri.parse('https://i.ytimg.com/vi/x/hqdefault.jpg'),
      ),
    );
    expect(song.id, 'x');
    expect(song.title, 'T');
    expect(song.artistsText, 'Someone');
    expect(song.durationSec, 90);
    expect(song.thumbnail, 'https://i.ytimg.com/vi/x/hqdefault.jpg');
  });

  group('processingStateFor', () {
    test('maps every player state', () {
      expect(
        processingStateFor(ProcessingState.idle),
        AudioProcessingState.idle,
      );
      expect(
        processingStateFor(ProcessingState.loading),
        AudioProcessingState.loading,
      );
      expect(
        processingStateFor(ProcessingState.buffering),
        AudioProcessingState.buffering,
      );
      expect(
        processingStateFor(ProcessingState.ready),
        AudioProcessingState.ready,
      );
      expect(
        processingStateFor(ProcessingState.completed),
        AudioProcessingState.completed,
      );
    });

    test('resolving a stream shows as loading', () {
      expect(
        processingStateFor(ProcessingState.ready, resolving: true),
        AudioProcessingState.loading,
      );
    });

    test('a completed item with more to play shows as loading', () {
      expect(
        processingStateFor(ProcessingState.completed, hasNext: true),
        AudioProcessingState.loading,
      );
    });
  });

  test('repeat modes map both ways', () {
    for (final mode in RepeatMode.values) {
      expect(repeatModeFromService(serviceRepeatModeFor(mode)), mode);
      expect(repeatModeFromLoop(loopModeFor(mode)), mode);
    }
    expect(repeatModeFromService(AudioServiceRepeatMode.group), RepeatMode.all);
    expect(loopModeFor(RepeatMode.one), LoopMode.one);
  });

  group('NowPlaying', () {
    test('current is the song at index', () {
      const now = NowPlaying(queue: [_song, SongItem(id: 'b', title: 'B')], index: 1);
      expect(now.current?.id, 'b');
      expect(now.hasNext, isFalse);
    });

    test('an empty or idle snapshot has no current song', () {
      expect(NowPlaying.idle.current, isNull);
      expect(const NowPlaying(queue: [_song], index: 3).current, isNull);
      expect(NowPlaying.idle.repeat, LoopMode.off);
    });
  });
}
