import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/design/motion.dart';
import '../../music/models.dart';
import '../../watch/models.dart';
import 'artists_step.dart';
import 'blur_capability.dart';
import 'card_moments.dart';
import 'onboarding_design.dart';
import 'onboarding_pages.dart';
import 'onboarding_store.dart';
import 'profile_id_card.dart';
import 'providers_step.dart';
import 'welcome_step.dart';

export 'providers_step.dart' show defaultProviderSource;

/// The onboarding steps, in the order they normally come. Artists only shows when the flow can
/// suggest or search artists. When the flow can look provider sources up, Providers follows and
/// lists the built-in [defaultProviderSource], and Sources only opens from it to pick another
/// source; otherwise Sources follows and Providers never shows.
enum OnboardingStep { welcome, profile, hello, blurWarning, artists, sources, providers, lastOne, done }

/// The onboarding sheet's widest: its pages (at most [Onb.maxContentWidth]) and their margins.
const onboardingSheetMaxWidth = 640.0;

/// Pages that play once and move on by themselves; back never returns to them.
const _autoSteps = {OnboardingStep.hello, OnboardingStep.done};

enum _Transition { auto, forward, back }

class _Entry {
  const _Entry(this.id, this.step);

  final int id;
  final OnboardingStep step;
}

/// The onboarding flow (Mochy SetupWizardScreen.kt and SetupWizardContainer.kt): a sheet over
/// black that walks through welcome, profile, the hello card, a blur warning when the hello
/// card stuttered, favourite artists, the providers of the built-in movie source (or another
/// source), last settings and done.
///
/// The flow applies and stores nothing itself. It hands what was chosen to [onComplete]; the
/// caller applies the settings, downloads the chosen providers and saves the profile with
/// [OnboardingStore.save].
class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.onComplete,
    this.blurVerdictOverride,
    this.loadProviders,
    this.searchArtists,
    this.suggestedArtists,
    this.backSignal,
  });

  /// Notifies on a system back press when the flow sits above the app's Navigator, where its
  /// own PopScope has no route to register with.
  final Listenable? backSignal;

  final void Function(OnboardingResult) onComplete;

  /// Replaces the Hello page's frame probe verdict: true = laggy (shows the blur warning),
  /// false = fine. Null measures for real. For tests and debugging.
  final bool? blurVerdictOverride;

  /// Checks a provider source and returns its manifest; throws with a message for people when
  /// the source is no good. When set, the Providers page loads [defaultProviderSource] with it
  /// and the Sources page looks other sources up. Null keeps the Sources page to handing the
  /// source on, with no Providers page.
  final Future<List<ManifestEntry>> Function(String source)? loadProviders;

  /// Answers the Artists page's search field.
  final Future<List<ArtistItem>> Function(String query)? searchArtists;

  /// Popular artists the Artists page shows before the user types. When this and
  /// [searchArtists] are both null the Artists page is left out.
  final Future<List<ArtistItem>> Function()? suggestedArtists;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> with TickerProviderStateMixin {
  final List<OnboardingStep> _history = [OnboardingStep.welcome];
  int _nextId = 1;
  _Entry _current = const _Entry(0, OnboardingStep.welcome);
  _Entry? _previous;
  _Transition _transition = _Transition.forward;
  late final AnimationController _switch = AnimationController(vsync: this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed && _previous != null) setState(() => _previous = null);
    });

  // the sheet: slides up once (450 ms), and rubber-bands while its handle is dragged
  late final AnimationController _sheetIn = AnimationController(vsync: this, duration: OctoMotion.ms(450))
    ..forward();
  late final Animation<double> _sheetInCurve = _sheetIn.drive(CurveTween(curve: OctoCurves.fastOutSlowIn));
  late final AnimationController _drag = AnimationController.unbounded(vsync: this);
  late final Listenable _sheetMotion = Listenable.merge([_sheetInCurve, _drag]);

  // what the pages collect
  final TextEditingController _username = TextEditingController();
  final TextEditingController _source = TextEditingController();
  String? _photoPath;
  int _photoRevision = 0;
  bool _picking = false;
  String? _providerSource;
  bool _disableBlur = false;
  bool _animations = true;
  bool _pureBlack = false;
  FrameProbe? _probe;
  bool _completed = false;

  // the Artists page's picks, in the order they were made
  List<ArtistItem> _artists = const [];

  // the Providers page and the Sources lookup: the source the list is from (null until one
  // loaded), its downloadable providers, which of them are ticked, and what Download handed on.
  // One request counter covers both loads, so only the newest answer lands.
  bool _loadingProviders = false;
  String? _providersError;
  bool _findingProviders = false;
  String? _sourceError;
  String? _sourceErrorFor;
  int _providerRequest = 0;
  String? _manifestSource;
  List<ManifestEntry> _manifest = const [];
  Set<String> _providerSelection = const {};
  List<ManifestEntry> _providers = const [];

  late final String _cardNumber = _newCardNumber();
  final DateTime _joined = DateTime.now();
  late final String _joinedText = idCardJoinedText(_joined);

  /// Eleven digits, never starting with 0.
  static String _newCardNumber() {
    final random = math.Random();
    final digits = StringBuffer()..write(1 + random.nextInt(9));
    for (var i = 0; i < 10; i++) {
      digits.write(random.nextInt(10));
    }
    return digits.toString();
  }

  OnboardingStep get _step => _history.last;

  bool get _hasArtists => widget.searchArtists != null || widget.suggestedArtists != null;

  /// The movies step: the Providers page for the built-in source when the flow can look sources
  /// up, otherwise the Sources page.
  OnboardingStep get _movies => widget.loadProviders != null ? OnboardingStep.providers : OnboardingStep.sources;

  /// Where Hello and the blur warning lead.
  OnboardingStep get _afterHello => _hasArtists ? OnboardingStep.artists : _movies;

  @override
  void initState() {
    super.initState();
    _source.addListener(_onSourceEdited);
    widget.backSignal?.addListener(_back);
  }

  /// Editing the source clears the error about the old text.
  void _onSourceEdited() {
    if (_sourceError != null && _source.text.trim() != _sourceErrorFor) setState(() => _sourceError = null);
  }

  void _show(OnboardingStep step, _Transition kind) {
    final from = _current;
    // leaving the Providers page drops its running load
    if (from.step == OnboardingStep.providers && step != OnboardingStep.providers) _cancelProviderLoad();
    final to = _Entry(_nextId++, step);
    final auto = _autoSteps.contains(from.step) || _autoSteps.contains(step);
    final transition = auto ? _Transition.auto : kind;
    final duration = OctoMotion.ms(transition == _Transition.auto ? 520 : 380);
    setState(() {
      _current = to;
      _transition = transition;
      _previous = duration == Duration.zero ? null : from;
    });
    if (duration != Duration.zero) {
      _switch.duration = duration;
      _switch.forward(from: 0);
    }
    if (step == OnboardingStep.providers && _manifestSource == null && !_loadingProviders) _loadDefaultProviders();
  }

  /// Moves on from [from] to [next]. Ignored unless [from] is the page showing, so a second tap
  /// on a page that is already leaving can't skip a step.
  void _go(OnboardingStep from, OnboardingStep next, {bool replaceCurrent = false}) {
    if (_completed || _step != from) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (replaceCurrent && _history.length > 1) _history.removeLast();
    _history.add(next);
    _show(next, _Transition.forward);
  }

  void _back() {
    if (_history.length <= 1 || _autoSteps.contains(_step) || _completed) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_step == OnboardingStep.sources) _cancelFind();
    _history.removeLast();
    _show(_step, _Transition.back);
  }

  /// Leaves the Sources page for the Providers page it was opened from, without adding a
  /// second Providers page to the history, so back from Providers goes where it did before.
  void _returnToProviders() {
    if (_completed || _step != OnboardingStep.sources) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _history.removeLast();
    if (_step != OnboardingStep.providers) _history.add(OnboardingStep.providers);
    _show(OnboardingStep.providers, _Transition.forward);
  }

  /// Drops a running source lookup and its error, as the Sources page is left.
  void _cancelFind() {
    _providerRequest++;
    _findingProviders = false;
    _sourceError = null;
  }

  /// Drops a running load of the Providers page's list and its error, as the page is left.
  void _cancelProviderLoad() {
    _providerRequest++;
    _loadingProviders = false;
    _providersError = null;
  }

  /// Shows [providers] from [source] on the Providers page. Looking the same source up again
  /// keeps what was ticked; another source starts with its first few ticked.
  void _useManifest(String source, List<ManifestEntry> providers) {
    final values = {for (final p in providers) p.value};
    _providerSelection = source == _manifestSource
        ? _providerSelection.where(values.contains).toSet()
        : defaultProviderSelection(providers);
    _manifestSource = source;
    _manifest = providers;
  }

  /// Loads the built-in [defaultProviderSource] for the Providers page, which shows
  /// placeholders meanwhile and the error with a retry when it fails.
  Future<void> _loadDefaultProviders() async {
    final load = widget.loadProviders;
    if (load == null || _completed || _step != OnboardingStep.providers) return;
    final request = ++_providerRequest;
    setState(() {
      _loadingProviders = true;
      _providersError = null;
    });
    try {
      final providers = downloadableProviders(await load(defaultProviderSource));
      if (!mounted || request != _providerRequest || _step != OnboardingStep.providers) return;
      setState(() {
        _loadingProviders = false;
        _useManifest(defaultProviderSource, providers);
      });
    } catch (error) {
      if (!mounted || request != _providerRequest || _step != OnboardingStep.providers) return;
      setState(() {
        _loadingProviders = false;
        _providersError = onbErrorMessage(error);
      });
    }
  }

  /// Looks the typed source up and returns to the Providers page with what it offers, or shows
  /// why it could not under the field.
  Future<void> _findProviders() async {
    final load = widget.loadProviders;
    final source = _source.text.trim();
    if (load == null || source.isEmpty || _findingProviders || _completed || _step != OnboardingStep.sources) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final request = ++_providerRequest;
    setState(() {
      _findingProviders = true;
      _sourceError = null;
    });
    try {
      final providers = downloadableProviders(await load(source));
      if (!mounted || request != _providerRequest || _step != OnboardingStep.sources) return;
      setState(() {
        _findingProviders = false;
        _useManifest(source, providers);
      });
      _returnToProviders();
    } catch (error) {
      if (!mounted || request != _providerRequest) return;
      setState(() {
        _findingProviders = false;
        _sourceError = onbErrorMessage(error);
        _sourceErrorFor = source;
      });
    }
  }

  void _toggleArtist(ArtistItem artist) {
    if (_step != OnboardingStep.artists) return;
    setState(() {
      _artists = _artists.any((a) => a.id == artist.id)
          ? [for (final a in _artists) if (a.id != artist.id) a]
          : [..._artists, artist];
    });
  }

  /// The ticked providers, in manifest order.
  List<ManifestEntry> get _chosenProviders => [
        for (final p in _manifest)
          if (_providerSelection.contains(p.value)) p,
      ];

  void _download() {
    if (_step != OnboardingStep.providers) return;
    final chosen = _chosenProviders;
    if (chosen.isEmpty) return;
    _providerSource = _manifestSource;
    _providers = List.unmodifiable(chosen);
    _go(OnboardingStep.providers, OnboardingStep.lastOne);
  }

  /// Moves on with nothing to download. The built-in source is still handed on, so the caller
  /// adds it and its providers can be downloaded later.
  void _skipProviders() {
    if (_step != OnboardingStep.providers) return;
    _providerSource = defaultProviderSource;
    _providers = const [];
    _go(OnboardingStep.providers, OnboardingStep.lastOne);
  }

  Future<void> _pickPhoto() async {
    if (_picking) return;
    _picking = true;
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 92,
      );
      if (picked == null) return;
      final dir = await getApplicationDocumentsDirectory();
      final dest = File('${dir.path}${Platform.pathSeparator}profile.jpg');
      await File(picked.path).copy(dest.path);
      // same file name every time, so the old picture must leave the image cache
      await FileImage(dest).evict();
      if (!mounted) return;
      setState(() {
        _photoPath = dest.path;
        _photoRevision++;
      });
    } catch (error) {
      debugPrint('onboarding: could not set the profile picture: $error');
    } finally {
      _picking = false;
    }
  }

  void _onHelloFinished(FrameProbe probe) {
    _probe = probe;
    final laggy = widget.blurVerdictOverride ?? decideBlur(probe) == BlurVerdict.laggy;
    _go(
      OnboardingStep.hello,
      laggy ? OnboardingStep.blurWarning : _afterHello,
      replaceCurrent: true,
    );
  }

  void _finish() {
    if (_completed || _step != OnboardingStep.done) return;
    _completed = true;
    widget.onComplete(OnboardingResult(
      username: _username.text.trim(),
      photoPath: _photoPath,
      disableBlur: _disableBlur,
      pureBlack: _pureBlack,
      reduceMotion: !_animations,
      providerSource: _providerSource,
      providers: _providers,
      artists: List.unmodifiable(_artists),
      cardNumber: _cardNumber,
      joined: _joined,
    ));
  }

  void _onHandleDrag(DragUpdateDetails d) {
    _drag.stop();
    final offset = _drag.value;
    final resistance = 1 - (offset / 2000).clamp(0.0, 0.8);
    final next = offset + d.delta.dy * resistance;
    if (next > 0) _drag.value = next;
  }

  void _onHandleRelease() {
    if (!OctoMotion.enabled.value) {
      _drag.value = 0;
      return;
    }
    _drag.animateWith(SpringSimulation(OctoMotion.spring(0.8, 300), _drag.value, 0, 0));
  }

  @override
  void dispose() {
    widget.backSignal?.removeListener(_back);
    _providerRequest++;
    _switch.dispose();
    _sheetIn.dispose();
    _drag.dispose();
    _username.dispose();
    _source.removeListener(_onSourceEdited);
    _source.dispose();
    super.dispose();
  }

  Widget _page(OnboardingStep step) {
    switch (step) {
      case OnboardingStep.welcome:
        return WelcomeStep(onNext: () => _go(OnboardingStep.welcome, OnboardingStep.profile));
      case OnboardingStep.profile:
        return ProfilePage(
          username: _username,
          photoPath: _photoPath,
          photoRevision: _photoRevision,
          onPhotoTap: _pickPhoto,
          cardNumber: _cardNumber,
          joinedText: _joinedText,
          onNext: () {
            if (_username.text.trim().isNotEmpty) _go(OnboardingStep.profile, OnboardingStep.hello);
          },
        );
      case OnboardingStep.hello:
        return HelloCardStep(
          username: _username.text,
          photoPath: _photoPath,
          cardNumber: _cardNumber,
          joinedText: _joinedText,
          onFinished: _onHelloFinished,
        );
      case OnboardingStep.blurWarning:
        return BlurWarningPage(
          disableBlur: _disableBlur,
          onDisableBlurChange: (v) => setState(() => _disableBlur = v),
          measured: _probe?.summary,
          onContinue: () => _go(OnboardingStep.blurWarning, _afterHello),
        );
      case OnboardingStep.artists:
        return ArtistsPage(
          selected: _artists,
          onToggle: _toggleArtist,
          searchArtists: widget.searchArtists,
          suggestedArtists: widget.suggestedArtists,
          onContinue: () => _go(OnboardingStep.artists, _movies),
          onSkip: () {
            if (_step != OnboardingStep.artists) return;
            setState(() => _artists = const []);
            _go(OnboardingStep.artists, _movies);
          },
        );
      case OnboardingStep.sources:
        final findsProviders = widget.loadProviders != null;
        return SourcesPage(
          source: _source,
          findsProviders: findsProviders,
          loading: _findingProviders,
          error: _sourceError,
          onAdd: () {
            if (findsProviders) {
              _findProviders();
              return;
            }
            final source = _source.text.trim();
            if (source.isEmpty || _step != OnboardingStep.sources) return;
            _providerSource = source;
            _providers = const [];
            _go(OnboardingStep.sources, OnboardingStep.lastOne);
          },
          onSkip: () {
            if (_step != OnboardingStep.sources) return;
            if (findsProviders) {
              // opened from the Providers page: going back keeps its list
              _back();
              return;
            }
            _cancelFind();
            _providerSource = null;
            _providers = const [];
            _go(OnboardingStep.sources, OnboardingStep.lastOne);
          },
        );
      case OnboardingStep.providers:
        return ProvidersPage(
          source: _manifestSource ?? defaultProviderSource,
          providers: _manifest,
          selected: _providerSelection,
          loading: _loadingProviders,
          error: _providersError,
          onRetry: () {
            if (_step == OnboardingStep.providers && !_loadingProviders) _loadDefaultProviders();
          },
          onToggle: (value) {
            if (_step != OnboardingStep.providers) return;
            setState(() {
              final next = {..._providerSelection};
              if (!next.remove(value)) next.add(value);
              _providerSelection = next;
            });
          },
          onSelectMany: (values, select) {
            if (_step != OnboardingStep.providers) return;
            setState(() {
              _providerSelection = select
                  ? {..._providerSelection, ...values}
                  : _providerSelection.difference(values.toSet());
            });
          },
          onDownload: _download,
          onSkip: _skipProviders,
          onOtherSource: () => _go(OnboardingStep.providers, OnboardingStep.sources),
        );
      case OnboardingStep.lastOne:
        return LastOnePage(
          animations: _animations,
          onAnimationsChange: (v) => setState(() => _animations = v),
          pureBlack: _pureBlack,
          onPureBlackChange: (v) => setState(() => _pureBlack = v),
          onNext: () => _go(OnboardingStep.lastOne, OnboardingStep.done),
        );
      case OnboardingStep.done:
        final downloads = _providers.length;
        return DoneStep(
          username: _username.text,
          photoPath: _photoPath,
          cardNumber: _cardNumber,
          joinedText: _joinedText,
          onFinished: _finish,
          detail: downloads == 0
              ? null
              : 'Downloading $downloads ${downloads == 1 ? 'provider' : 'providers'} in the background',
        );
    }
  }

  /// One page in the switcher (Compose AnimatedContent with Mochy's transition specs). The
  /// wrappers never change type, so a page keeps its state when its transition starts or ends.
  /// A leaving page takes no touches and its tickers stop, so it holds still while it fades.
  Widget _layer(_Entry entry, {required bool outgoing}) {
    Animation<double> opacity = kAlwaysCompleteAnimation;
    Animation<double> scale = kAlwaysCompleteAnimation;
    Animation<Offset> slide = const AlwaysStoppedAnimation(Offset.zero);
    if (_previous != null) {
      final total = _transition == _Transition.auto ? 520.0 : 380.0;
      // Compose tweens default to FastOutSlowInEasing
      Animatable<double> part(double ms) => CurveTween(curve: Interval(0, ms / total, curve: OctoCurves.fastOutSlowIn));
      switch (_transition) {
        case _Transition.auto:
          // fadeIn(420) + scaleIn(520, 0.96) togetherWith fadeOut(260)
          if (outgoing) {
            opacity = _switch.drive(Tween(begin: 1.0, end: 0.0).chain(part(260)));
          } else {
            opacity = _switch.drive(part(420));
            scale = _switch.drive(Tween(begin: 0.96, end: 1.0).chain(part(520)));
          }
        case _Transition.forward:
        case _Transition.back:
          // slideIn(380) by a third + fadeIn(320) togetherWith slideOut(380) by a quarter + fadeOut(220)
          final sign = _transition == _Transition.forward ? 1.0 : -1.0;
          if (outgoing) {
            opacity = _switch.drive(Tween(begin: 1.0, end: 0.0).chain(part(220)));
            slide = _switch.drive(Tween(begin: Offset.zero, end: Offset(-sign / 4, 0)).chain(part(380)));
          } else {
            opacity = _switch.drive(part(320));
            slide = _switch.drive(Tween(begin: Offset(sign / 3, 0), end: Offset.zero).chain(part(380)));
          }
      }
    }
    return KeyedSubtree(
      key: ValueKey(entry.id),
      child: TickerMode(
        enabled: !outgoing,
        child: IgnorePointer(
          ignoring: outgoing,
          child: FadeTransition(
            opacity: opacity,
            child: SlideTransition(
              position: slide,
              transformHitTests: false,
              child: ScaleTransition(scale: scale, child: _page(entry.step)),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Mochy's sheet sits 8 + 12 dp under the status bar
    final topEdge = MediaQuery.paddingOf(context).top + 20;
    final previous = _previous;
    final sheet = ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      child: ColoredBox(
        color: Onb.page,
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          child: Stack(
            children: [
              Positioned.fill(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (previous != null) _layer(previous, outgoing: true),
                    _layer(_current, outgoing: false),
                  ],
                ),
              ),
              // the sheet's own handle; dragging it rubber-bands the whole sheet
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 40,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: _onHandleDrag,
                  onVerticalDragEnd: (_) => _onHandleRelease(),
                  onVerticalDragCancel: _onHandleRelease,
                  child: Center(
                    child: Container(
                      width: 100,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Material(
        color: Colors.black,
        child: DefaultTextStyle(
          style: onbText(16),
          child: Padding(
            padding: EdgeInsets.only(top: topEdge),
            child: LayoutBuilder(builder: (context, constraints) {
              final height = constraints.maxHeight;
              // on tablets and in landscape the sheet stops growing and sits centred on the black
              final sheetWidth = math.min(constraints.maxWidth, onboardingSheetMaxWidth);
              return LiveTransform(
                listenable: _sheetMotion,
                transform: (_) {
                  final progress = _sheetInCurve.value;
                  final drag = _drag.value;
                  // the sheet's top edge follows the progress, as Mochy's animated top padding
                  final effective = progress * (1 - drag / 1200).clamp(0.0, 1.0);
                  final y = (1 - progress) * height * 1.15 + drag - topEdge * (1 - effective);
                  return Matrix4.translationValues(0, y, 0);
                },
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(width: sheetWidth, child: sheet),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}
