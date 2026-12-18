/// Plain sentences for the top toast (Requirement 12.5): no exception text,
/// URLs, HTTP codes or client names. The technical detail goes to the
/// playback log instead ([technicalDetail]), which Settings > Diagnostics
/// shows. Wording follows Mochy's strings.xml (`error_bot_check`,
/// `error_rate_limited`, `error_premium_only`, lines 238-246).
library;

import 'package:just_audio/just_audio.dart' show PlayerException;

import '../music/innertube/failures.dart';
import '../music/innertube/innertube.dart' show InnerTubeFormatException;
import '../music/models.dart';
import '../music/resolver/stream_resolver.dart';

/// Shown once when a song could not load for lack of a connection.
const String offlineWaitMessage =
    "Can't reach YouTube: your connection is off or too weak. Playback "
    'continues by itself when it is back.';

/// Shown when the connection stayed away too long and the player stopped
/// waiting.
const String offlineGaveUpMessage =
    'Still no internet connection, so playback stopped. Press play to try again.';

/// Shown when every song of a short queue failed.
const String nothingPlayableMessage =
    "None of the songs in the queue could be played, so playback stopped.";

/// Shown when [count] songs in a row failed (Requirement 12.6).
String stoppedAfterFailuresMessage(int count) =>
    "$count songs in a row couldn't be played, so playback stopped.";

/// [message] for a failed song that is skipped.
String skippingMessage(String message) => '$message Playing the next song.';

const int _maxTitle = 48;

String _quoted(String title) {
  final t = title.trim();
  if (t.isEmpty) return 'this song';
  final short = t.length > _maxTitle ? '${t.substring(0, _maxTitle - 3).trimRight()}...' : t;
  return '"$short"';
}

/// Why [song] could not be played, in plain words.
String songFailureMessage(SongItem song, Object error) {
  final t = _quoted(song.title);
  return switch (error) {
    RateLimited() =>
      'YouTube is limiting requests from this network. Try again in a few minutes.',
    BotCheck() =>
      'YouTube wants a bot check from this network right now. Try again in a few '
          'minutes, or switch between Wi-Fi and mobile data.',
    PremiumOnly() => 'YouTube only plays $t for Music Premium members.',
    Restricted() => "YouTube won't play $t without a sign-in or an age check.",
    NetworkFailure() => "Couldn't reach YouTube to play $t.",
    Unavailable() => "YouTube wouldn't stream $t.",
    PlayerException() => "Couldn't play $t: its stream stopped working.",
    InnerTubeFormatException() || FormatException() =>
      "YouTube sent an answer for $t that Octo couldn't read.",
    _ when isTimeoutFailure(error) => 'YouTube took too long to answer for $t.',
    _ when isTransportFailure(error) => "Couldn't reach YouTube to play $t.",
    _ => "Couldn't play $t.",
  };
}

/// The detail for the playback log: what each client said, the player's
/// error code, or the exception itself.
String technicalDetail(Object error) => switch (error) {
  StreamFailure(:final message, :final attempts) =>
    attempts.length <= 1 ? message : '$message [${attempts.join('; ')}]',
  PlayerException(:final code, :final message, :final index) =>
    'player error $code at index $index: ${message ?? 'no message'}',
  _ => '$error',
};
