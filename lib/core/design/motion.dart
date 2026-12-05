import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';

/// App-wide motion settings: Mochy's animation speed (0.5..2) and the animations-off switch.
class OctoMotion {
  OctoMotion._();

  static const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

  static final ValueNotifier<double> speed = ValueNotifier(1.0);
  static final ValueNotifier<bool> enabled = ValueNotifier(true);

  /// A Compose tween duration at the current speed; zero when animations are off.
  static Duration ms(int milliseconds) {
    if (!enabled.value) return Duration.zero;
    return Duration(microseconds: (milliseconds * 1000 / speed.value).round());
  }

  /// A Compose `spring(dampingRatio, stiffness)` at mass 1. Faster speeds stiffen the spring by
  /// speed squared, because a spring's period scales with 1 / sqrt(stiffness).
  static SpringDescription spring(double dampingRatio, double stiffness) =>
      composeSpring(dampingRatio, stiffness, speed: speed.value);

  /// A critically damped spring with angular frequency [omega] (rad/s), as Mochy's sheet release.
  static SpringDescription critical(double omega) {
    final w = omega * speed.value;
    return SpringDescription(mass: 1, stiffness: w * w, damping: 2 * w);
  }
}

/// Converts a Compose spring to a Flutter spring. Kept separate from [OctoMotion] for tests.
SpringDescription composeSpring(double dampingRatio, double stiffness, {double speed = 1}) =>
    SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: stiffness * speed * speed,
      ratio: dampingRatio,
    );

/// Compose easing curves used across Mochy.
abstract final class OctoCurves {
  static const fastOutSlowIn = Cubic(0.4, 0.0, 0.2, 1.0);
  static const heroSlide = Cubic(0.32, 0.0, 0.15, 1.0);
  static const lyricsRecenter = Cubic(0.5, 0.45, 0.0, 1.0);
  static const detailBar = Cubic(0.59, 0.53, 0.0, 1.0);
  static const toast = Cubic(0.2, 0.0, 0.0, 1.0);
  static const menu = Cubic(0.22, 1.0, 0.36, 1.0);
  static const pageSwitch = Cubic(0.4, 0.0, 0.2, 1.0);
  static const likeTravel = Cubic(0.3, 1.22, 0.5, 1.0);
  static const pop = Cubic(0.34, 1.56, 0.64, 1.0);
}

/// Springs used by more than one component, as (dampingRatio, stiffness).
abstract final class OctoSprings {
  static SpringDescription get navLead => OctoMotion.spring(0.82, 700);
  static SpringDescription get navTrail => OctoMotion.spring(0.82, 320);
  static SpringDescription get pressIn => OctoMotion.spring(1.0, 1600);
  static SpringDescription get pressOut => OctoMotion.spring(0.38, 520);
  static SpringDescription get tilt => OctoMotion.spring(1.0, 420);
  static SpringDescription get sheetCode => OctoMotion.spring(0.96, 80);
  static SpringDescription get pillReturn => OctoMotion.spring(0.92, 90);
  static SpringDescription get chip => OctoMotion.spring(0.5, 1500);
}
