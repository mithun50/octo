import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/design/motion.dart';
import 'card_moments.dart' show cardLayerTransform;
import 'onboarding_design.dart';
import 'profile_id_card.dart';

/// The Profile page: a username and a photo on the dark ID card.
class ProfilePage extends StatelessWidget {
  const ProfilePage({
    super.key,
    required this.username,
    required this.photoPath,
    required this.photoRevision,
    required this.onPhotoTap,
    required this.cardNumber,
    required this.joinedText,
    required this.onNext,
  });

  final TextEditingController username;
  final String? photoPath;

  /// Bumped on every new photo, which is always written to the same file, so the card reloads it.
  final int photoRevision;
  final VoidCallback onPhotoTap;
  final String cardNumber;
  final String joinedText;
  final VoidCallback onNext;

  static const usernameMaxLength = 32;

  @override
  Widget build(BuildContext context) {
    final label = onbText(18, weight: FontWeight.w700, color: Onb.muted);
    return OnboardingPage(
      badge: const PageBadge(Icons.person_rounded),
      title: "Let's create your profile!",
      content: [
        Text("what's your username?", style: label),
        const SizedBox(height: 10),
        OnbTextField(controller: username, placeholder: 'username', maxLength: usernameMaxLength),
        const SizedBox(height: 24),
        Text('Set a profile picture here!', style: label),
        const SizedBox(height: 12),
        TiltingCard(
          child: ListenableBuilder(
            listenable: username,
            builder: (context, _) => ProfileIdCard(
              key: ValueKey(photoRevision),
              username: username.text,
              photoPath: photoPath,
              cardNumber: cardNumber,
              joinedText: joinedText,
              onPhotoTap: onPhotoTap,
            ),
          ),
        ),
      ],
      footer: [
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(
            'Octo will never store your data online!',
            style: onbText(12, weight: FontWeight.w700, color: Onb.faint),
          ),
        ),
        ListenableBuilder(
          listenable: username,
          builder: (context, _) => OnbButton('Next', onPressed: onNext, enabled: username.text.trim().isNotEmpty),
        ),
      ],
    );
  }
}

/// Leans the card with a finger drag (0.12 degrees per pixel, up to 35) and springs it back on
/// release, standing in for Mochy's device-tilt lean. Still while untouched, so the page draws
/// nothing but the card's marquee when idle.
class TiltingCard extends StatefulWidget {
  const TiltingCard({super.key, required this.child});

  final Widget child;

  @override
  State<TiltingCard> createState() => _TiltingCardState();
}

class _TiltingCardState extends State<TiltingCard> with TickerProviderStateMixin {
  late final AnimationController _x = AnimationController.unbounded(vsync: this);
  late final AnimationController _y = AnimationController.unbounded(vsync: this);
  late final Listenable _tilt = Listenable.merge([_x, _y]);

  void _drag(DragUpdateDetails d) {
    _y.value = (_y.value + d.delta.dx * 0.12).clamp(-35.0, 35.0);
    _x.value = (_x.value - d.delta.dy * 0.12).clamp(-35.0, 35.0);
  }

  void _release() {
    final spring = OctoMotion.spring(0.45, 200);
    for (final c in [_x, _y]) {
      if (OctoMotion.enabled.value) {
        c.animateWith(SpringSimulation(spring, c.value, 0, 0));
      } else {
        c.value = 0;
      }
    }
  }

  Matrix4 _transform(Size size) => cardLayerTransform(rotationX: _x.value, rotationY: _y.value);

  @override
  void dispose() {
    _x.dispose();
    _y.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onPanUpdate: _drag,
      onPanEnd: (_) => _release(),
      onPanCancel: _release,
      child: LiveTransform(listenable: _tilt, transform: _transform, child: widget.child),
    );
  }
}

/// Only when the Hello page measured stutter: offers to turn blur off.
class BlurWarningPage extends StatelessWidget {
  const BlurWarningPage({
    super.key,
    required this.disableBlur,
    required this.onDisableBlurChange,
    required this.measured,
    required this.onContinue,
  });

  final bool disableBlur;
  final ValueChanged<bool> onDisableBlurChange;

  /// "12% slow frames at 60 Hz", or null when nothing was measured.
  final String? measured;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final bottom = onbBottomInset(context);
    return LayoutBuilder(builder: (context, constraints) {
      final side = onbSidePadding(constraints.maxWidth);
      final barHeight = 132 + bottom;
      return Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Onb.maxContentWidth),
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(side, Onb.topClearance + 18, side, barHeight),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Align(alignment: Alignment.centerLeft, child: PageBadge(Icons.warning_rounded)),
                    const SizedBox(height: 22),
                    const OnbTitle('Warning'),
                    const SizedBox(height: 10),
                    const OnbSubtitle(
                      'Your phone may be too weak to run blurs. Do you want to disable blur? '
                      'You can always change this in Settings.',
                    ),
                    const SizedBox(height: 22),
                    OnbToggleCard(
                      title: 'Disable Blur',
                      description: measured == null ? '' : 'Measured: $measured',
                      checked: disableBlur,
                      onChanged: onDisableBlurChange,
                      leading: Container(
                        width: 22,
                        height: 22,
                        decoration: const BoxDecoration(color: Onb.badge, shape: BoxShape.circle),
                      ),
                    ),
                    const SizedBox(height: 18),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: barHeight,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xB31C1C1C), Onb.page],
                  stops: [0, 0.5, 1],
                ),
              ),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: Onb.maxContentWidth),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(side, 18, side, 18 + bottom),
                    child: OnbButton(disableBlur ? 'continue' : 'no, continue', onPressed: onContinue),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    });
  }
}

/// Octo's own step for a provider source of movies and shows. When the flow can look a source
/// up ([findsProviders]) this is the Providers page's "Use another source": the primary button
/// finds the typed source's providers and the Providers page lists them instead of the
/// built-in ones. Otherwise the flow only hands the source on and the caller adds it after
/// onboarding.
class SourcesPage extends StatelessWidget {
  const SourcesPage({
    super.key,
    required this.source,
    required this.onAdd,
    required this.onSkip,
    this.findsProviders = false,
    this.loading = false,
    this.error,
  });

  final TextEditingController source;

  /// The primary button: "Find providers" or "Add source".
  final VoidCallback onAdd;

  /// The secondary button: back to the Providers page when [findsProviders], otherwise Skip.
  final VoidCallback onSkip;
  final bool findsProviders;

  /// A lookup is running: the primary button spins.
  final bool loading;

  /// Why the last lookup failed, shown under the field.
  final String? error;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    return OnboardingPage(
      badge: const PageBadge(Icons.movie_rounded),
      title: findsProviders ? 'Another source' : 'Movies and shows',
      subtitle: findsProviders
          ? 'Got another provider source? Enter it to see what it offers.'
          : 'Octo plays movies and shows from providers you download. Add a provider source '
              'and Octo adds it when setup is done. You can also add one later.',
      content: [
        OnbTextField(
          controller: source,
          placeholder: 'GitHub user name or manifest link',
          keyboardType: TextInputType.url,
          autocorrect: false,
        ),
        if (error != null) ...[
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(error, style: onbText(13, lineHeight: 18, color: Onb.error)),
          ),
        ],
      ],
      footer: [
        ListenableBuilder(
          listenable: source,
          builder: (context, _) => OnbButton(
            findsProviders ? 'Find providers' : 'Add source',
            onPressed: onAdd,
            enabled: source.text.trim().isNotEmpty,
            loading: loading,
          ),
        ),
        OnbButton(findsProviders ? 'hell nah, go back' : 'Skip', onPressed: onSkip, style: OnbButtonStyle.secondary),
      ],
    );
  }
}

/// The last settings before Done.
class LastOnePage extends StatelessWidget {
  const LastOnePage({
    super.key,
    required this.animations,
    required this.onAnimationsChange,
    required this.pureBlack,
    required this.onPureBlackChange,
    required this.onNext,
  });

  final bool animations;
  final ValueChanged<bool> onAnimationsChange;
  final bool pureBlack;
  final ValueChanged<bool> onPureBlackChange;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return OnboardingPage(
      badge: const PageBadge(Icons.tune_rounded),
      title: 'Last one',
      subtitle: "Disable anything that you don't like",
      content: [
        OnbToggleCard(
          title: 'Animations',
          description: 'Springy motion everywhere. Turn off to reduce motion',
          checked: animations,
          onChanged: onAnimationsChange,
        ),
        const SizedBox(height: 12),
        OnbToggleCard(
          title: 'Pure black',
          description: 'Make the floating bars pure black instead of dark glass',
          checked: pureBlack,
          onChanged: onPureBlackChange,
        ),
      ],
      footer: [OnbButton('next', onPressed: onNext)],
    );
  }
}
