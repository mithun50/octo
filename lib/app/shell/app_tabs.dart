import '../../core/settings/app_mode.dart';

/// The shell's go_router branches. Their indexes never change; a mode only hides some of them.
abstract final class OctoBranch {
  static const home = 0;
  static const watch = 1;
  static const search = 2;
  static const library = 3;
  static const settings = 4;

  static const count = 5;

  /// Each branch's root location, by branch index.
  static const paths = ['/home', '/watch', '/search', '/library', '/settings'];
}

/// The branches the nav pill shows in [mode], in slot order: slot `i` opens `branchesFor(mode)[i]`.
List<int> branchesFor(AppMode mode) => switch (mode) {
      AppMode.music => const [OctoBranch.home, OctoBranch.search, OctoBranch.library, OctoBranch.settings],
      AppMode.movies => const [OctoBranch.watch, OctoBranch.search, OctoBranch.library, OctoBranch.settings],
      AppMode.everything => const [
          OctoBranch.home,
          OctoBranch.watch,
          OctoBranch.search,
          OctoBranch.library,
          OctoBranch.settings,
        ],
    };
