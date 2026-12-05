import 'package:shared_preferences/shared_preferences.dart';

import '../../music/models.dart';
import '../../watch/models.dart';

/// What the onboarding flow collected. The flow hands this to its caller, which applies and
/// persists the settings; [OnboardingStore] keeps the profile part.
class OnboardingResult {
  const OnboardingResult({
    required this.username,
    this.photoPath,
    this.disableBlur = false,
    this.pureBlack = false,
    this.reduceMotion = false,
    this.providerSource,
    this.providers = const [],
    this.artists = const [],
    required this.cardNumber,
    required this.joined,
  });

  final String username;

  /// The profile picture, copied into the app documents directory as profile.jpg.
  final String? photoPath;
  final bool disableBlur;
  final bool pureBlack;
  final bool reduceMotion;

  /// The provider source to add: the built-in one or one the user typed on the Sources page.
  /// Null when the flow had no Providers page and the Sources page was skipped.
  final String? providerSource;

  /// Providers from [providerSource] the user chose to download.
  final List<ManifestEntry> providers;

  /// Artists the user picked as favourites; they seed the recommendations.
  final List<ArtistItem> artists;

  /// The 11 digits printed on the profile card as USR#.
  final String cardNumber;
  final DateTime joined;

  @override
  String toString() => 'OnboardingResult(username: $username, photoPath: $photoPath, '
      'disableBlur: $disableBlur, pureBlack: $pureBlack, reduceMotion: $reduceMotion, '
      'providerSource: $providerSource, cardNumber: $cardNumber, joined: $joined)';
}

/// The onboarding's own keys in shared_preferences: whether it ran, and the profile card.
///
/// Only the profile is stored here. The settings in [OnboardingResult] (blur, pure black,
/// motion, provider source) belong to the caller's settings store, so [load] returns them as
/// their defaults.
class OnboardingStore {
  OnboardingStore._();

  static const completedKey = 'setupCompleted';
  static const usernameKey = 'username';
  static const photoKey = 'profilePicPath';
  static const cardNumberKey = 'profileCardNumber';
  static const joinedKey = 'profileJoinedMs';

  static Future<bool> isCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(completedKey) ?? false;
  }

  /// Stores the profile and marks onboarding as done.
  static Future<void> save(OnboardingResult r) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(usernameKey, r.username);
    final photo = r.photoPath;
    if (photo == null) {
      await prefs.remove(photoKey);
    } else {
      await prefs.setString(photoKey, photo);
    }
    await prefs.setString(cardNumberKey, r.cardNumber);
    await prefs.setInt(joinedKey, r.joined.millisecondsSinceEpoch);
    await prefs.setBool(completedKey, true);
  }

  /// The saved profile, or null when onboarding has not completed or the profile is missing.
  static Future<OnboardingResult?> load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool(completedKey) ?? false)) return null;
    final username = prefs.getString(usernameKey);
    final cardNumber = prefs.getString(cardNumberKey);
    final joinedMs = prefs.getInt(joinedKey);
    if (username == null || cardNumber == null || joinedMs == null) return null;
    return OnboardingResult(
      username: username,
      photoPath: prefs.getString(photoKey),
      cardNumber: cardNumber,
      joined: DateTime.fromMillisecondsSinceEpoch(joinedMs),
    );
  }

  /// Forgets the profile and the completed flag, so onboarding runs again.
  static Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in const [completedKey, usernameKey, photoKey, cardNumberKey, joinedKey]) {
      await prefs.remove(key);
    }
  }
}
