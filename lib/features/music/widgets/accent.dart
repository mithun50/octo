import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/design/artwork_color.dart';
import '../../../core/design/chrome_glass.dart';

/// How pages get a cover's colours. Tests override it (there is no image decoding there).
final artworkColorsLoaderProvider = Provider<Future<ArtworkColors> Function(String url)>((ref) => artworkColors);

/// Darkens an accent for a page background behind white text, the way Mochy's cover theme
/// colour is pushed dark.
Color pageTint(Color accent, {double darken = 0.62}) => Color.lerp(accent, Colors.black, darken)!;

class _AccentOwner {
  Color? color;
  bool visible = true;
}

/// The accent washed over the chrome glass while a detail page shows (Requirement 2.7).
///
/// Every open detail page owns an entry; the glass takes the colour of the newest one whose tab
/// is showing, and goes back to what it was before the first page opened once none is left.
class PageAccents {
  PageAccents._();

  static final _owners = <_AccentOwner>[];
  static Color? _base;
  static bool _scheduled = false;

  /// Runs after the current frame's work: the glass listeners rebuild widgets, which must not
  /// happen while the tree is building or tearing down.
  static void _apply() {
    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      for (final o in _owners.reversed) {
        if (o.visible && o.color != null) {
          GlassSettings.accent.value = o.color;
          return;
        }
      }
      GlassSettings.accent.value = _base;
    });
  }
}

/// Mixed into a detail page's state: call [setPageAccent] once the cover's colour is known.
mixin PageAccentMixin<T extends StatefulWidget> on State<T> {
  final _owner = _AccentOwner();

  @override
  void initState() {
    super.initState();
    if (PageAccents._owners.isEmpty && !PageAccents._scheduled) PageAccents._base = GlassSettings.accent.value;
    PageAccents._owners.add(_owner);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _owner.visible) {
      _owner.visible = visible;
      PageAccents._apply();
    }
  }

  void setPageAccent(Color? color) {
    _owner.color = color;
    PageAccents._apply();
  }

  @override
  void dispose() {
    PageAccents._owners.remove(_owner);
    PageAccents._apply();
    super.dispose();
  }
}
