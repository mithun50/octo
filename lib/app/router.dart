import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/settings/app_settings.dart';
import '../features/home/home_page.dart';
import '../features/library/library_page.dart';
import '../features/search/search_page.dart';
import '../features/settings/settings_page.dart';
import '../features/watch/watch_page.dart';
import '../features/watch/watch_search.dart';
import 'shell/app_tabs.dart';
import 'shell/branch_stacks.dart';
import 'shell/mode_island.dart';
import 'shell/octo_shell.dart';
import 'shell/tab_switcher.dart';

/// The app's routes: one shell with a branch per tab. [stacks] follows each branch's Navigator;
/// tests pass their own to look at it. The first location is the saved mode's first tab.
GoRouter buildRouter({BranchStacks? stacks}) {
  final s = stacks ?? BranchStacks();
  return GoRouter(
    initialLocation: OctoBranch.paths[branchesFor(AppSettings.mode.value).first],
    routes: [
      StatefulShellRoute(
        builder: (context, state, shell) => OctoShell(shell: shell, stacks: s),
        navigatorContainerBuilder: (context, shell, children) =>
            TabSwitcher(index: shell.currentIndex, children: children),
        branches: [
          // Home's and Watch's logo and avatar sit either side of the mode island (Watch puts
          // its empty state's title below it itself); the other roots start with a title, which
          // moves down below the island
          _branch(s, OctoBranch.home, const HomePage()),
          _branch(s, OctoBranch.watch, const WatchPage()),
          _branch(
            s,
            OctoBranch.search,
            IslandInset(child: SearchPage(watchResultsBuilder: (context, query) => WatchSearchResults(query: query))),
          ),
          _branch(s, OctoBranch.library, const IslandInset(child: LibraryPage())),
          _branch(s, OctoBranch.settings, const IslandInset(child: SettingsPage())),
        ],
      ),
    ],
  );
}

StatefulShellBranch _branch(BranchStacks stacks, int index, Widget page) => StatefulShellBranch(
      observers: [stacks.observers[index]],
      routes: [GoRoute(path: OctoBranch.paths[index], builder: (context, state) => page)],
    );
