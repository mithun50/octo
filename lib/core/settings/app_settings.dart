import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design/chrome_glass.dart';
import '../design/motion.dart';
import 'app_mode.dart';

export 'app_mode.dart';

/// The appearance settings that the design system reads through notifiers. Loaded before the
/// first frame and saved whenever they change.
class AppSettings {
  AppSettings._();

  static const _blur = 'blurEnabled';
  static const _blurHigh = 'blurHighQuality';
  static const _pureBlack = 'pureBlack';
  static const _animations = 'animationsEnabled';
  static const _speed = 'animationSpeed';
  static const modeKey = 'appMode';

  static SharedPreferences? _prefs;

  /// User choice for animations; the system "remove animations" switch also turns them off.
  static bool userAnimations = true;

  static final ValueNotifier<AppMode> _mode = ValueNotifier(AppMode.everything);

  /// Music, Movies or Everything: which tabs the nav pill shows and which half Search offers.
  /// Defaults to [AppMode.everything], the app as it was before modes existed.
  static ValueListenable<AppMode> get mode => _mode;

  static Future<void> load() async {
    final p = _prefs = await SharedPreferences.getInstance();
    GlassSettings.blur.value = p.getBool(_blur) ?? true;
    GlassSettings.highQuality.value = p.getBool(_blurHigh) ?? false;
    GlassSettings.pureBlack.value = p.getBool(_pureBlack) ?? false;
    userAnimations = p.getBool(_animations) ?? true;
    OctoMotion.speed.value = p.getDouble(_speed) ?? 1.0;
    OctoMotion.enabled.value = userAnimations;
    _mode.value = AppMode.parse(p.getString(modeKey));

    GlassSettings.blur.addListener(() => p.setBool(_blur, GlassSettings.blur.value));
    GlassSettings.highQuality.addListener(() => p.setBool(_blurHigh, GlassSettings.highQuality.value));
    GlassSettings.pureBlack.addListener(() => p.setBool(_pureBlack, GlassSettings.pureBlack.value));
    OctoMotion.speed.addListener(() => p.setDouble(_speed, OctoMotion.speed.value));
  }

  static Future<void> setAnimations(bool on) async {
    userAnimations = on;
    OctoMotion.enabled.value = on;
    await (_prefs ??= await SharedPreferences.getInstance()).setBool(_animations, on);
  }

  /// Switches the app to [m] at once and saves it.
  static Future<void> setMode(AppMode m) async {
    _mode.value = m;
    await (_prefs ??= await SharedPreferences.getInstance()).setString(modeKey, m.name);
  }

  /// Puts the mode back to the default and forgets the cached preferences, so a test can start
  /// from `SharedPreferences.setMockInitialValues`.
  @visibleForTesting
  static void debugReset() {
    _mode.value = AppMode.everything;
    _prefs = null;
  }
}
