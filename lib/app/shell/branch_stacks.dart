import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'app_tabs.dart';

/// Follows one tab's Navigator: [canPop] is true while anything sits above the tab's root page
/// (a detail page from `pushPage`, or a sheet or menu shown on that Navigator).
class BranchObserver extends NavigatorObserver {
  final ValueNotifier<bool> _canPop = ValueNotifier(false);
  bool _scheduled = false;

  ValueListenable<bool> get canPop => _canPop;

  /// Reads the Navigator now. The callbacks below defer this to the end of the frame: they can
  /// run while the Navigator builds, where notifying listeners would rebuild mid-build, and by
  /// then a popped route has left the history for good.
  void refresh() {
    _canPop.value = navigator?.canPop() ?? false;
  }

  void _changed() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _scheduled = false;
        refresh();
      })
      ..ensureVisualUpdate();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _changed();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _changed();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _changed();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _changed();
}

/// One [BranchObserver] per shell branch, by branch index. The router hands each to its
/// branch's Navigator; the shell reads them to hide the mode island on detail pages and to pop a
/// re-tapped tab back to its root.
class BranchStacks {
  BranchStacks() : observers = List.unmodifiable([for (var i = 0; i < OctoBranch.count; i++) BranchObserver()]);

  final List<BranchObserver> observers;

  /// True while [branch] shows something above its root page.
  ValueListenable<bool> canPop(int branch) => observers[branch].canPop;

  /// Pops [branch] back to its root page. False when there was nothing to pop.
  bool popToRoot(int branch) {
    final nav = observers[branch].navigator;
    if (nav == null || !nav.canPop()) return false;
    nav.popUntil((route) => route.isFirst);
    return true;
  }
}
