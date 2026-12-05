import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show PlayerException;
import 'package:octo/music/innertube/innertube.dart' show InnerTubeFormatException;
import 'package:octo/music/models.dart';
import 'package:octo/music/resolver/stream_resolver.dart';
import 'package:octo/playback/playback_messages.dart';

const _song = SongItem(id: 'vid', title: 'Paper Boats');

DioException _dio(DioExceptionType type) => DioException(requestOptions: RequestOptions(path: '/'), type: type);

void main() {
  test('every failure class gets a plain sentence without technical detail', () {
    const attempts = ['visionOS: HTTP 403', 'iPadOS: itag 251 probe HTTP 403'];
    final cases = <Object, String>{
      const RateLimited(attempts): 'YouTube is limiting requests from this network. Try again in a few minutes.',
      const BotCheck('visionOS: LOGIN_REQUIRED', attempts):
          'YouTube wants a bot check from this network right now. Try again in a few minutes, or switch '
              'between Wi-Fi and mobile data.',
      const PremiumOnly('x', attempts): 'YouTube only plays "Paper Boats" for Music Premium members.',
      const Restricted('AGE_CHECK_REQUIRED', 'Sign in', attempts):
          'YouTube won\'t play "Paper Boats" without a sign-in or an age check.',
      const Unavailable(attempts): 'YouTube wouldn\'t stream "Paper Boats".',
      const NetworkFailure('visionOS: no connection'): 'Couldn\'t reach YouTube to play "Paper Boats".',
      PlayerException(0, 'Source error', 0): 'Couldn\'t play "Paper Boats": its stream stopped working.',
      _dio(DioExceptionType.receiveTimeout): 'YouTube took too long to answer for "Paper Boats".',
      _dio(DioExceptionType.connectionError): 'Couldn\'t reach YouTube to play "Paper Boats".',
      const InnerTubeFormatException('no visitorData'):
          'YouTube sent an answer for "Paper Boats" that Octo couldn\'t read.',
      StateError('boom'): 'Couldn\'t play "Paper Boats".',
    };
    for (final MapEntry(key: error, value: text) in cases.entries) {
      final message = songFailureMessage(_song, error);
      expect(message, text, reason: '${error.runtimeType}');
      for (final technical in ['HTTP', 'itag', 'visionOS', 'Exception', 'Source error', 'boom']) {
        expect(message, isNot(contains(technical)), reason: '${error.runtimeType}');
      }
    }
  });

  test('long titles are shortened so the toast stays within three lines', () {
    final long = SongItem(id: 'v', title: 'A' * 120);
    final message = songFailureMessage(long, const Unavailable([]));
    expect(message.length, lessThan(90));
    expect(message, contains('...'));
    expect(songFailureMessage(const SongItem(id: 'v', title: ' '), const Unavailable([])), contains('this song'));
  });

  test('the log keeps the detail', () {
    const failure = Unavailable(['visionOS: HTTP 403', 'iPadOS: no audio formats']);
    expect(technicalDetail(failure), contains('visionOS: HTTP 403; iPadOS: no audio formats'));
    expect(technicalDetail(PlayerException(2004, 'Response code: 403', 1)), 'player error 2004 at index 1: Response code: 403');
  });

  test('skip and stop wording', () {
    expect(skippingMessage('X.'), 'X. Playing the next song.');
    expect(stoppedAfterFailuresMessage(5), '5 songs in a row couldn\'t be played, so playback stopped.');
  });
}
