import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'onboarding_store.dart';

/// The profile saved by onboarding, or null before it completes. Invalidate it after
/// [OnboardingStore.save] or [OnboardingStore.reset].
final profileProvider = FutureProvider<OnboardingResult?>((ref) => OnboardingStore.load());

/// The letter shown when there is no profile picture: the username's first letter, upper case,
/// or "O" for Octo when there is no name.
String profileInitial(String? username) {
  final name = username?.trim() ?? '';
  if (name.isEmpty) return 'O';
  return String.fromCharCodes(name.runes.take(1)).toUpperCase();
}
