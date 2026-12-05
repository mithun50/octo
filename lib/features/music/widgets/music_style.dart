import 'package:flutter/material.dart';

import '../../../core/design/theme.dart';
import '../../../core/design/tokens.dart';

/// Inter at [size]/[height] with Mochy's per-style tracking ([tracking] em).
TextStyle mText(
  double size,
  double height, {
  FontWeight weight = FontWeight.w600,
  Color? color,
  double tracking = -0.05,
}) =>
    octoText(size, height, weight: weight, color: color).copyWith(letterSpacing: tracking * size);

/// Colours of the music pages (HomeCards.kt, PlaylistDetail.kt, SearchDesign.kt).
abstract final class MusicColors {
  /// Section labels: white 69%.
  static const label = Color(0xB0FFFFFF);

  /// Section chevrons: white 55%.
  static const chevron = Color(0x8CFFFFFF);
  static const cardTitle = Color(0xEBFFFFFF);
  static const cardSubtitle = Color(0x80FFFFFF);
  static const trackTitle = Color(0xF0FFFFFF);
  static const trackSubtitle = Color(0x8CFFFFFF);
  static const pillFill = OctoColors.heroPillFill;
  static const pillContent = OctoColors.heroPillContent;
  static const tile = Color(0xFF121214);
  static const tileHigh = Color(0xFF1C1C1F);
  static const secondary = Color(0xFF9A9AA0);
  static const divider = Color(0xFF232326);
  static const menu = Color(0xFF1E1E1E);

  /// Swipe actions (ui-reference.md section 8).
  static const queueSwipe = Color(0xFF34C759);
  static const likeSwipe = Color(0xFFFF375F);
}

/// Mochy's text styles, white tones baked in.
abstract final class MusicText {
  static final label = mText(16, 19, weight: FontWeight.w700, tracking: -0.06, color: MusicColors.label);
  static final title = mText(24, 28, weight: FontWeight.w700, tracking: -0.06, color: Colors.white);
  static final cardTitle = mText(14, 17, tracking: -0.03, color: MusicColors.cardTitle);
  static final cardSubtitle = mText(12, 15, weight: FontWeight.w500, tracking: -0.02, color: MusicColors.cardSubtitle);
  static final rowTitle = mText(15, 18, tracking: -0.03, color: MusicColors.trackTitle);
  static final rowSubtitle = mText(12, 15, weight: FontWeight.w500, tracking: -0.02, color: MusicColors.trackSubtitle);
  static final stats = mText(12, 15, tracking: -0.02, color: const Color(0x9EFFFFFF));
  static final pill = mText(16, 20, weight: FontWeight.w700, tracking: -0.06, color: MusicColors.pillContent);
  static final strapline = mText(12, 15, weight: FontWeight.w500, tracking: -0.02, color: const Color(0x73FFFFFF));
}

/// Mochy's sizes for the music pages.
abstract final class MusicSizes {
  static const inset = OctoSizes.homeContentInset;
  static const card = OctoSizes.homeCardBig;
  static const cardRadius = OctoSizes.homeCardRadius;
  static const cardSpacing = OctoSizes.homeCardSpacing;
  static const sectionGap = OctoSizes.homeSectionGap;
  static const trackRow = 54.0;
  static const trackRowGap = 6.0;
  static const listThumb = OctoSizes.listThumb;
  static const artistCircle = 95.0;
  static const pill = 33.0;

  /// Room under the content for the mini pill and the nav pill.
  static double bottomPadding(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom + OctoSizes.navTotal + OctoSizes.miniPillHeight + 24;
}

/// The separator between parts of a subtitle ("Artist . 2013"), a middle dot.
const String kSep = ' \u00B7 ';

/// Joins the non-empty [parts] with [kSep].
String joinParts(Iterable<String?> parts) =>
    parts.where((p) => p != null && p.trim().isNotEmpty).map((p) => p!.trim()).join(kSep);

/// 3:07, or 1:02:03.
String formatDuration(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}
