import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/design/chrome_glass.dart';
import '../../core/design/tokens.dart';
import '../../core/settings/app_settings.dart';
import '../../features/player/listen_tracker.dart';
import '../../features/player/playback_toast.dart';
import '../../features/player/player_sheet.dart';
import '../../watch/sandbox/sandbox_host.dart';
import '../../watch/watch_providers.dart';
import 'app_tabs.dart';
import 'branch_stacks.dart';
import 'mode_island.dart';
import 'nav_pill.dart';

/// Scroll controllers of each tab's root page, by branch index (see [OctoBranch]), so tapping
/// the lit tab can scroll it to the top.
class TabScrollRegistry {
  TabScrollRegistry._();
  static final controllers = <int, ScrollController>{};
}

/// Raised when Search is double-tapped: the search page focuses its field.
final searchFocusRequest = ValueNotifier<int>(0);

/// The app's frame around the tabs: the nav pill (showing the current mode's tabs), the mode
/// island at the top, the player sheet and the overlays.
class OctoShell extends StatefulWidget {
  const OctoShell({super.key, required this.shell, required this.stacks});

  final StatefulNavigationShell shell;

  /// Each branch's Navigator, followed so the island can hide on detail pages.
  final BranchStacks stacks;

  @override
  State<OctoShell> createState() => _OctoShellState();
}

class _OctoShellState extends State<OctoShell> {
  /// The island shows on a tab's root page with the player closed.
  late final ValueNotifier<bool> _islandVisible = ValueNotifier(_islandShouldShow());
  late final Listenable _pillInputs = Listenable.merge([GlassSettings.accent, AppSettings.mode]);
  late final Listenable _islandInputs = Listenable.merge([_islandVisible, AppSettings.mode, GlassSettings.accent]);

  @override
  void initState() {
    super.initState();
    AppSettings.mode.addListener(_showModeBranch);
    for (final o in widget.stacks.observers) {
      o.canPop.addListener(_updateIsland);
    }
    playerSheetProgress.addListener(_updateIsland);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showModeBranch();
    });
  }

  @override
  void didUpdateWidget(OctoShell old) {
    super.didUpdateWidget(old);
    // a new branch may have a detail page open
    _updateIsland();
  }

  @override
  void dispose() {
    AppSettings.mode.removeListener(_showModeBranch);
    for (final o in widget.stacks.observers) {
      o.canPop.removeListener(_updateIsland);
    }
    playerSheetProgress.removeListener(_updateIsland);
    _islandVisible.dispose();
    super.dispose();
  }

  /// The island hides as soon as the player starts to open. The threshold is above zero because
  /// the mini pill's arrival spring overshoots to about 0.0002, which would blink the island.
  static const _playerOpening = 0.01;

  bool _islandShouldShow() =>
      !widget.stacks.canPop(widget.shell.currentIndex).value && playerSheetProgress.value < _playerOpening;

  void _updateIsland() => _islandVisible.value = _islandShouldShow();

  /// When the mode hides the open tab, opens the mode's first tab instead.
  void _showModeBranch() {
    final branches = branchesFor(AppSettings.mode.value);
    if (!branches.contains(widget.shell.currentIndex)) widget.shell.goBranch(branches.first);
  }

  void _onTab(int branch) {
    final shell = widget.shell;
    if (branch != shell.currentIndex) {
      shell.goBranch(branch);
      return;
    }
    // the lit tab: pop the pages pushed over its root, or scroll the root to the top
    if (widget.stacks.popToRoot(branch)) return;
    final location = GoRouter.of(context).routerDelegate.currentConfiguration.uri.path;
    if (location != OctoBranch.paths[branch]) {
      shell.goBranch(branch, initialLocation: true);
    } else {
      final c = TabScrollRegistry.controllers[branch];
      if (c != null && c.hasClients) {
        c.animateTo(0, duration: const Duration(milliseconds: 600), curve: Curves.easeOutCubic);
      }
    }
  }

  void _onSearchDoubleTap() {
    final shell = widget.shell;
    if (shell.currentIndex != OctoBranch.search) shell.goBranch(OctoBranch.search);
    searchFocusRequest.value++;
  }

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: OctoColors.background,
      body: BackdropGroup(
        child: Stack(
          // expand: the listen tracker and the toast are zero-size, non-positioned children,
          // and a loose Stack would shrink to them and squash every positioned layer to 0x0
          fit: StackFit.expand,
          children: [
            Positioned.fill(child: shell),
            // the provider sandbox's WebView: 1x1 and invisible, mounted so its JS timers run at full speed
            Positioned(
              left: 0,
              top: 0,
              child: Consumer(builder: (context, ref, _) => SandboxHostView(host: ref.watch(sandboxHostProvider))),
            ),
            // the soft dark strip behind the floating bars
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: bottom + OctoSizes.navTotal + OctoSizes.miniPillHeight + 40,
              child: const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x00000000), Color(0x8C000000)],
                    ),
                  ),
                ),
              ),
            ),
            // the player: the mini pill that opens into the full player, above the content and under the nav pill
            const Positioned.fill(child: PlayerSheet()),
            Positioned(
              left: 0,
              right: 0,
              bottom: bottom,
              // the nav pill slides down out of the way as the full player opens
              child: ValueListenableBuilder<double>(
                valueListenable: playerSheetProgress,
                builder: (context, progress, pill) {
                  final p = progress.clamp(0.0, 1.0);
                  if (p == 0) return pill!;
                  return IgnorePointer(
                    ignoring: p > 0.5,
                    child: Transform.translate(offset: Offset(0, (bottom + OctoSizes.navTotal + 16) * p), child: pill),
                  );
                },
                child: ListenableBuilder(
                  listenable: _pillInputs,
                  builder: (context, _) {
                    // the pill shows the mode's tabs; its slots map to branch indexes
                    final branches = branchesFor(AppSettings.mode.value);
                    final slot = branches.indexOf(shell.currentIndex);
                    return NavPill(
                      tabs: [for (final b in branches) octoTabs[b]],
                      selected: slot < 0 ? 0 : slot,
                      searchSlot: branches.indexOf(OctoBranch.search),
                      accent: GlassSettings.accent.value,
                      onTap: (s) => _onTab(branches[s]),
                      onSearchDoubleTap: _onSearchDoubleTap,
                    );
                  },
                ),
              ),
            ),
            // the Music / Movies / Everything switch, on tab roots only
            Positioned.fill(
              child: ListenableBuilder(
                listenable: _islandInputs,
                builder: (context, _) => ModeIsland(
                  mode: AppSettings.mode.value,
                  visible: _islandVisible.value,
                  accent: GlassSettings.accent.value,
                  onSelected: AppSettings.setMode,
                ),
              ),
            ),
            // counts listens (draws nothing) and shows playback problems at the top
            const ListenTracker(),
            const PlaybackErrorToast(),
          ],
        ),
      ),
    );
  }
}
