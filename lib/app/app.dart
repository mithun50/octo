import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/brand/octo_intro.dart';
import '../core/design/chrome_glass.dart';
import '../core/design/motion.dart';
import '../core/design/responsive.dart';
import '../core/design/theme.dart';
import '../core/settings/app_settings.dart';
import '../features/onboarding/onboarding_flow.dart';
import '../features/onboarding/onboarding_store.dart';
import '../features/onboarding/profile_provider.dart';
import '../music/models.dart';
import '../music/music_providers.dart';
import '../watch/watch_providers.dart';
import 'onboarding_finish.dart';
import 'router.dart';

class OctoApp extends ConsumerStatefulWidget {
  const OctoApp({super.key, this.onboarded = true, this.showIntro = true});

  /// False on first launch: the onboarding flow covers the app until it completes.
  final bool onboarded;
  final bool showIntro;

  @override
  ConsumerState<OctoApp> createState() => _OctoAppState();
}

class _OctoAppState extends ConsumerState<OctoApp> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final GoRouter _router = buildRouter();
  late bool _onboarded = widget.onboarded;

  /// Slides the finished onboarding sheet away, revealing the app underneath. Created in
  /// initState, not lazily: a lazy controller would first be built inside dispose(), where
  /// looking up TickerMode throws.
  late final AnimationController _leave;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _leave = AnimationController(vsync: this, duration: OctoMotion.ms(620));
    // the intro's mark flies into the home header; during onboarding the Welcome page shows it instead
    if (!widget.showIntro || !widget.onboarded) OctoIntro.done.value = true;
    // an install from before providers came built in gets them on its next start
    if (widget.onboarded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) installDefaultProviders(ref);
      });
    }
  }

  /// Bumped on a system back press while onboarding covers the app.
  final _onboardingBack = ValueNotifier<int>(0);

  /// The app under the onboarding sheet comes alive when the sheet starts to leave.
  bool _leaving = false;

  /// Registered before the router's own back dispatcher, so it is asked first: during
  /// onboarding, back steps the flow back instead of reaching the app underneath.
  @override
  Future<bool> didPopRoute() async {
    if (_onboarded) return false;
    _onboardingBack.value++;
    return true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _onboardingBack.dispose();
    _leave.dispose();
    _router.dispose();
    super.dispose();
  }

  Future<void> _complete(OnboardingResult result) async {
    try {
      await OnboardingStore.save(result);
    } catch (e) {
      // a failed write must not leave the last page stuck; onboarding shows again next launch
      debugPrint('onboarding save failed: $e');
    }
    ref.invalidate(profileProvider);
    GlassSettings.blur.value = !result.disableBlur;
    GlassSettings.pureBlack.value = result.pureBlack;
    await AppSettings.setAnimations(!result.reduceMotion);
    finishOnboarding(ref, result);
    installDefaultProviders(ref);
    if (mounted) setState(() => _leaving = true);
    await _leave.forward();
    if (mounted) setState(() => _onboarded = true);
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: MaterialApp.router(
        title: 'Octo',
        debugShowCheckedModeBanner: false,
        theme: octoTheme(),
        // carousels and chip rows also drag with a mouse or trackpad on desktop
        scrollBehavior: const MaterialScrollBehavior().copyWith(dragDevices: PointerDeviceKind.values.toSet()),
        routerConfig: _router,
        builder: (context, child) => DesktopZoom(child: Builder(builder: (context) {
          // the system "remove animations" setting turns Octo's motion off too
          OctoMotion.enabled.value = AppSettings.userAnimations && !MediaQuery.disableAnimationsOf(context);
          final app = child ?? const SizedBox.shrink();
          if (!_onboarded) {
            return Stack(
              fit: StackFit.expand,
              children: [
                // covered by the sheet: no animations, and nothing for a screen reader to find
                TickerMode(
                  enabled: _leaving,
                  child: ExcludeSemantics(excluding: !_leaving, child: app),
                ),
                AnimatedBuilder(
                  animation: _leave,
                  builder: (context, flow) {
                    final p = OctoCurves.fastOutSlowIn.transform(_leave.value);
                    return Transform.translate(
                      offset: Offset(0, MediaQuery.sizeOf(context).height * p),
                      child: flow,
                    );
                  },
                  // The sheet sits above the router's Navigator, so it brings its own Overlay:
                  // text fields need one for their selection handles and toolbar.
                  child: Overlay.wrap(
                    child: Material(
                      color: Colors.black,
                      child: OnboardingFlow(
                        backSignal: _onboardingBack,
                        onComplete: _complete,
                        loadProviders: (input) async {
                          final repo = ref.read(watchRepositoryProvider);
                          final source = await repo.addSource(input);
                          return repo.manifest(source.author);
                        },
                        searchArtists: (q) async =>
                            (await ref.read(musicRepositoryProvider).search(q, SearchFilter.artists))
                                .items
                                .whereType<ArtistItem>()
                                .toList(),
                        suggestedArtists: () => onboardingSuggestedArtists(ref.read(musicRepositoryProvider)),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }
          if (!widget.showIntro || !widget.onboarded) return app;
          return OctoIntro(child: app);
        })),
      ),
    );
  }
}
