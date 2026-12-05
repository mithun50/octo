import 'package:flutter/material.dart';

/// Colours and sizes from Mochy 8.4.1 (see .kiro/specs/octo-app/ui-reference.md).
abstract final class OctoColors {
  static const background = Color(0xFF000000);
  static const primary = Color(0xFFE0E0E0);
  static const primaryContainer = Color(0xFF333333);
  static const secondary = Color(0xFFB0B0B0);
  static const secondaryContainer = Color(0xFF2C2C2C);
  static const surfaceVariant = Color(0xFF1A1A1A);
  static const onSurfaceVariant = Color(0xB3FFFFFF);

  /// The floating chrome (nav pill, mini pill), GlassKit.kt GlassChromeColor.
  static const chrome = Color(0xFF131313);
  static const chromeHighlight = Color(0x1AFFFFFF);
  static const chromeHairline = Color(0x0DFFFFFF);
  static const chromeShadow = Color(0x1F000000);

  static const field = Color(0xFF1C1C1E);
  static const fieldButton = Color(0xFF2C2C2E);
  static const toast = Color(0xFF1E1E1E);
  static const error = Color(0xFFEE5A52);
  static const like = Color(0xFFFF2D55);
  static const bones = Color(0x38D9D9D9);
  static const heroPillFill = Color(0xA3FFFFFF);
  static const heroPillContent = Color(0xFF2F2F2F);
}

abstract final class OctoSizes {
  static const navBarHeight = 64.0;
  static const navOuterHorizontal = 24.0;
  static const navOuterVertical = 8.0;
  static const navTotal = navBarHeight + navOuterVertical * 2; // 80
  static const navHighlightInset = 8.0;
  static const navHighlightGap = 4.0;
  static const navRowPadding = navHighlightInset - navHighlightGap / 2; // 6

  static const miniPillHeight = 64.0;
  static const miniPillRadius = 20.0;
  static const miniArt = 48.0;
  static const miniButton = 36.0;

  static const homeContentInset = 36.0;
  static const homeCardSpacing = 15.0;
  static const homeCard = 104.0;
  static const homeCardBig = 137.0;
  static const homeCardRadius = 25.0;
  static const homeSectionGap = 34.0;

  static const listThumb = 48.0;
  static const thumbRadius = 6.0;
  static const gridRadius = 12.0;
}
