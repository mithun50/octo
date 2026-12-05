import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/shell/octo_shell.dart';
import '../../core/brand/octo_mark.dart';
import '../../core/design/chrome_glass.dart';
import '../../core/design/motion.dart';
import '../../core/design/page_route.dart';
import '../../core/design/press.dart';
import '../../core/design/responsive.dart';
import '../../core/design/theme.dart';
import '../../core/design/tokens.dart';
import '../../core/settings/app_settings.dart';
import '../../library/library_store.dart';
import '../../watch/watch_providers.dart';
import '../onboarding/onboarding_store.dart';
import '../onboarding/profile_id_card.dart';
import '../onboarding/profile_provider.dart';
import '../watch/provider_manager_page.dart';
import '../watch/watch_widgets.dart';
import '../library/import_page.dart';
import 'diagnostics_page.dart';
import 'settings_widgets.dart';

/// The app version shown on the version card (the pubspec version, year.month.day).
const octoVersion = '2026.12.5';

/// What the About dialog says (Requirement 31).
const octoDisclaimer =
    'Octo is not affiliated with YouTube, Google, Vega, Mochy or any provider site. Octo hosts no '
    'media: music is streamed from YouTube Music, and movies and shows come only from provider '
    'sources you add yourself.';

/// Mochy's page card (ProfileScreen.kt PageCard).
const _pageCard = Color(0xFF0F0F0F);

/// "3h | 5m": whole hours and the minutes left over in [ms].
({int hours, int minutes}) splitListenTime(int ms) {
  final minutes = ms <= 0 ? 0 : ms ~/ 60000;
  return (hours: minutes ~/ 60, minutes: minutes % 60);
}

/// The Settings tab root in the look of Mochy's profile page (f288): greeting, the dark ID
/// card, total listening time and the version card, then the grouped settings.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _scroll = ScrollController();
  late Future<OnboardingResult?> _profile = OnboardingStore.load();

  @override
  void initState() {
    super.initState();
    TabScrollRegistry.controllers[4] = _scroll;
  }

  @override
  void dispose() {
    if (identical(TabScrollRegistry.controllers[4], _scroll)) TabScrollRegistry.controllers.remove(4);
    _scroll.dispose();
    super.dispose();
  }

  void _about() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => OctoDialog(
        title: 'Octo $octoVersion',
        message: octoDisclaimer,
        actions: [
          OctoDialogAction(
            label: 'Licenses',
            onTap: () {
              Navigator.of(dialogContext).pop();
              showLicensePage(
                context: context,
                applicationName: 'Octo',
                applicationVersion: octoVersion,
                useRootNavigator: true,
              );
            },
          ),
          OctoDialogAction(label: 'Close', onTap: () => Navigator.of(dialogContext).pop()),
        ],
      ),
    );
  }

  Future<void> _resetOnboarding() async {
    final ok = await showOctoConfirm(
      context,
      title: 'Reset onboarding?',
      message: 'Your profile card is cleared and onboarding runs again the next time you open Octo.',
      confirm: 'Reset',
      destructive: true,
    );
    if (!ok) return;
    await OnboardingStore.reset();
    if (!mounted) return;
    ref.invalidate(profileProvider);
    setState(() => _profile = OnboardingStore.load());
    showOctoMessage(context, 'Done. Restart the app to run onboarding again.');
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final listenMs = ref.watch(libraryProvider.select((s) => s.totalListenMs));
    final installed = ref.watch(installedProvidersProvider).value;
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverToBoxAdapter(
          child: FutureBuilder<OnboardingResult?>(
            future: _profile,
            builder: (context, snapshot) => _ProfileHeader(profile: snapshot.data, top: padding.top),
          ),
        ),
        // the settings stop growing at a comfortable width and sit centred on wide screens
        SliverContentWidth(
          sliver: SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverList.list(
              children: [
                const SizedBox(height: 24),
                _ListeningTimeCard(totalMs: listenMs),
                const SizedBox(height: 16),
                _VersionCard(onAbout: _about),
                const SizedBox(height: 28),
                Padding(
                  padding: const EdgeInsets.only(left: 2, bottom: 6),
                  child: Text('Settings', style: octoText(15, 20, weight: FontWeight.w700, color: Colors.white)),
                ),
                const _AppearanceGroup(),
                SettingsGroup(
                  title: 'Library',
                  children: [
                    SettingsRow(
                      icon: Icons.download_rounded,
                      title: 'Import music',
                      subtitle: 'Playlists from Spotify, Apple Music, Deezer, YouTube Music or a CSV file',
                      trailing: const Icon(Icons.chevron_right_rounded, color: Color(0x80FFFFFF)),
                      onTap: () => pushPage(context, const ImportPage()),
                    ),
                  ],
                ),
                SettingsGroup(
                  title: 'Providers',
                  children: [
                    SettingsRow(
                      icon: Icons.extension_rounded,
                      title: 'Provider sources',
                      subtitle: installed == null
                          ? 'Sources and providers for movies and shows'
                          : '${installed.length} installed',
                      trailing: const Icon(Icons.chevron_right_rounded, color: Color(0x80FFFFFF)),
                      onTap: () => pushPage(context, const ProviderManagerPage()),
                    ),
                  ],
                ),
                SettingsGroup(
                  title: 'Diagnostics',
                  children: [
                    SettingsRow(
                      icon: Icons.receipt_long_rounded,
                      title: 'Logs',
                      subtitle: 'Playback log, provider log and sandbox console',
                      trailing: const Icon(Icons.chevron_right_rounded, color: Color(0x80FFFFFF)),
                      onTap: () => pushPage(context, const DiagnosticsPage()),
                    ),
                  ],
                ),
                SettingsGroup(
                  title: 'About',
                  children: [
                    SettingsRow(
                      icon: Icons.info_outline_rounded,
                      title: 'About Octo',
                      subtitle: 'Version, licenses and disclaimer',
                      onTap: _about,
                    ),
                    SettingsRow(
                      icon: Icons.restart_alt_rounded,
                      title: 'Reset onboarding',
                      subtitle: 'Run the first-launch setup again',
                      onTap: _resetOnboarding,
                    ),
                  ],
                ),
              ],
          ),
          ),
        ),
        SliverToBoxAdapter(
          child: SizedBox(height: padding.bottom + OctoSizes.navTotal + OctoSizes.miniPillHeight + 24),
        ),
      ],
    );
  }
}

/// The dark, dotted header: the Octo mark, "Hello again, name!" and the ID card.
class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.profile, required this.top});

  final OnboardingResult? profile;
  final double top;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final name = p?.username.trim() ?? '';
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(36)),
        child: ColoredBox(
          color: _pageCard,
          child: CustomPaint(
            painter: const _DotGridPainter(),
            child: Padding(
              padding: EdgeInsets.fromLTRB(24, top + 16, 24, 28),
              child: ContentWidth(
                maxWidth: OctoLayout.contentMaxWidth - 48,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const OctoMark(size: 30),
                    const SizedBox(height: 18),
                    Text(
                      'Hello again, ${name.isEmpty ? 'there' : name}!',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: octoText(23, 28, weight: FontWeight.w700, color: Colors.white).copyWith(letterSpacing: -0.6),
                    ),
                    if (p != null) ...[
                      const SizedBox(height: 20),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        // the card scales with its width; past a phone's it would only get big
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: ProfileIdCard(
                            username: p.username,
                            photoPath: p.photoPath,
                            cardNumber: p.cardNumber,
                            joinedText: idCardJoinedText(p.joined),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The faint dot grid behind Mochy's profile header. Static: one points call, cached in its
/// own layer so scrolling does not repaint it.
class _DotGridPainter extends CustomPainter {
  const _DotGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const step = 16.0;
    final points = <double>[];
    for (var y = step / 2; y < size.height; y += step) {
      for (var x = step / 2; x < size.width; x += step) {
        points
          ..add(x)
          ..add(y);
      }
    }
    final paint = Paint()
      ..color = const Color(0x0FFFFFFF)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawRawPoints(ui.PointMode.points, Float32List.fromList(points), paint);
  }

  @override
  bool shouldRepaint(_DotGridPainter oldDelegate) => false;
}

class _Figure extends StatelessWidget {
  const _Figure(this.value, this.unit);

  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(value, style: octoText(44, 48, weight: FontWeight.w700, color: Colors.white).copyWith(letterSpacing: -2)),
        Padding(
          padding: const EdgeInsets.only(left: 1, bottom: 6),
          child: Text(unit, style: octoText(18, 22, weight: FontWeight.w700, color: Colors.white)),
        ),
      ],
    );
  }
}

/// "3h | 5m" and "Total Listening time" (ProfileScreen.kt ListeningTimeCard).
class _ListeningTimeCard extends StatelessWidget {
  const _ListeningTimeCard({required this.totalMs});

  final int totalMs;

  @override
  Widget build(BuildContext context) {
    final t = splitListenTime(totalMs);
    return Semantics(
      label: 'Total listening time ${t.hours} hours ${t.minutes} minutes',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(color: _pageCard, borderRadius: BorderRadius.circular(22)),
        child: Row(
          children: [
            Flexible(
              flex: 3,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Figure('${t.hours}', 'h'),
                    Container(
                      width: 1,
                      height: 34,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                      color: const Color(0x66FFFFFF),
                    ),
                    _Figure('${t.minutes}', 'm'),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              flex: 2,
              child: Text(
                'Total Listening\ntime',
                textAlign: TextAlign.end,
                style: TextStyle(fontFamily: 'monospace', fontSize: 14, height: 18 / 14, color: Color(0xFF8A8A8A)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Version & about app", the version and the About capsule (ProfileScreen.kt VersionCard).
class _VersionCard extends StatelessWidget {
  const _VersionCard({required this.onAbout});

  final VoidCallback onAbout;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(color: _pageCard, borderRadius: BorderRadius.circular(22)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Version & about app', style: octoText(13, 18, color: const Color(0xFF9A9A9A))),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    octoVersion,
                    style: octoText(44, 50, weight: FontWeight.w700, color: Colors.white).copyWith(letterSpacing: -2),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          PressBounce(
            pressedScale: 0.9,
            semanticLabel: 'About app',
            onTap: onAbout,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Center(
                widthFactor: 1,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(color: const Color(0xFF4D4D4D), borderRadius: BorderRadius.circular(20)),
                  child: Text('About app', style: octoText(13, 18, color: Colors.white)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Blur, high quality blur, pure black, animations and the animation speed.
class _AppearanceGroup extends StatefulWidget {
  const _AppearanceGroup();

  @override
  State<_AppearanceGroup> createState() => _AppearanceGroupState();
}

class _AppearanceGroupState extends State<_AppearanceGroup> {
  static String _speedLabel(double s) => '${s}x';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        GlassSettings.blur,
        GlassSettings.highQuality,
        GlassSettings.pureBlack,
        OctoMotion.speed,
        OctoMotion.enabled,
      ]),
      builder: (context, _) {
        final blur = GlassSettings.blur.value;
        final animations = AppSettings.userAnimations;
        final speeds = OctoMotion.speeds;
        var index = 0;
        for (var i = 0; i < speeds.length; i++) {
          if ((speeds[i] - OctoMotion.speed.value).abs() < (speeds[index] - OctoMotion.speed.value).abs()) index = i;
        }
        return SettingsGroup(
          title: 'Appearance',
          children: [
            SettingsSwitchRow(
              switchKey: const ValueKey('settings.blur'),
              icon: Icons.blur_on_rounded,
              title: 'Blur',
              subtitle: 'Frosted glass behind the floating bars',
              value: blur,
              onChanged: (v) => GlassSettings.blur.value = v,
            ),
            SettingsSwitchRow(
              switchKey: const ValueKey('settings.blurHigh'),
              icon: Icons.auto_awesome_rounded,
              title: 'High quality blur',
              subtitle: 'Adds grain to the glass; uses more power',
              value: GlassSettings.highQuality.value,
              enabled: blur,
              onChanged: (v) => GlassSettings.highQuality.value = v,
            ),
            SettingsSwitchRow(
              switchKey: const ValueKey('settings.pureBlack'),
              icon: Icons.contrast_rounded,
              title: 'Pure black',
              subtitle: 'Black bars instead of dark grey',
              value: GlassSettings.pureBlack.value,
              onChanged: (v) => GlassSettings.pureBlack.value = v,
            ),
            SettingsSwitchRow(
              switchKey: const ValueKey('settings.animations'),
              icon: Icons.animation_rounded,
              title: 'Animations',
              subtitle: "The system's remove animations setting also turns them off",
              value: animations,
              onChanged: (v) async {
                await AppSettings.setAnimations(v);
                if (mounted) setState(() {});
              },
            ),
            SettingsSliderRow(
              icon: Icons.speed_rounded,
              title: 'Animation speed',
              steps: speeds.length,
              index: index,
              label: _speedLabel(speeds[index]),
              enabled: animations,
              onChanged: (i) => OctoMotion.speed.value = speeds[i],
            ),
          ],
        );
      },
    );
  }
}
