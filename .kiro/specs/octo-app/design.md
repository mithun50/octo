# Design: Octo

This document explains how Octo is built. [requirements.md](requirements.md) says what it must do; [ui-reference.md](ui-reference.md) holds every visual constant; [tasks.md](tasks.md) is the build order.

Upstream references are cited as `mochy:path:line`, `vega-app@<sha>:path:line` and `vega-providers:path:line`, relative to the local clones in `.reference/` (shallow clones made with `gh repo clone`, not part of the app).

---

## 1. Overview

Octo is one Flutter app with two content halves that share a shell:

```
┌──────────────────────────────── Octo (Flutter, Android) ────────────────────────────────┐
│ Shell: tab stacks, nav pill, mini pill, player sheet, top toast, popup sheets           │
├───────────────────────────────┬─────────────────────────────────────────────────────────┤
│ Music half                    │ Watch half                                              │
│  InnerTube client (Dart port) │  Source + manifest + module store                       │
│  Stream resolver (client walk)│  Sandbox host (headless WebView, 1 Worker per call)     │
│  Lyrics service (5 providers) │  Host RPC (fetch, cookies, kv, crypto, WAF sheet)       │
│  Audio handler (just_audio +  │  ProviderManager (validation, DRM checks)               │
│  audio_service)               │  Cinemeta enrichment                                    │
│                               │  Video player (better_player_plus, Media3)              │
├───────────────────────────────┴─────────────────────────────────────────────────────────┤
│ Shared: design system, drift DB, preferences, HTTP (Cronet), image cache, logs          │
└─────────────────────────────────────────────────────────────────────────────────────────┘
```

Principles:

1. **Mochy is the visual source of truth.** Every number in ui-reference.md comes from Mochy's Compose source. When a value is missing, we measure Mochy 8.4.1 on the reference device rather than invent one.
2. **Vega is the behavioural source of truth for providers.** A provider that works in vega-app must work unchanged in Octo. We reimplement the host contract; we do not bundle provider code.
3. **Untrusted code stays in the sandbox.** Provider JS never runs in the Dart isolate or in a WebView with network access.
4. **Pure Dart where possible, platform plugins where needed.** InnerTube, resolution, lyrics, queue logic and provider validation are plain Dart with unit tests. Media, WebView and downloads use maintained plugins.

## 2. Key decisions

| # | Decision | Choice | Alternatives considered | Why |
|---|---|---|---|---|
| D1 | Flutter version | 3.47.9 / Dart 3.13.7 | stay on 3.44.8; 3.50.0 | better_player_plus 2.0.1, background_downloader 9.6.6, freezed 4.0.3, xml 7.1.0 and riverpod_lint 3.2.0 need Dart >= 3.13. 3.50.0 shipped 2026-11-11 and is a .0 release; 3.47.9 is the latest patch of the previous minor. |
| D2 | State management | Riverpod 3 with code generation | Bloc, Provider | Async providers with caching, cancellation (`ref.onDispose`) and `keepAlive` timers map directly onto "cache home rows 5 min" and "cancel the provider call when the user leaves". |
| D3 | Routing | go_router 18 `StatefulShellRoute.indexedStack` | Navigator 2 by hand | Per-tab stacks that survive tab switches, which is Mochy's `navigateToTab` (mochy:ui/component/AppNavigation.kt:66-75). |
| D4 | Database | drift 2.35 | Isar, sqflite | Typed SQL, tested migrations, reactive queries for library and history. Mochy's Room schema ports almost 1:1. |
| D5 | HTTP for InnerTube, lyrics, manifests | dio 5.11 with `native_dio_adapter` (Cronet) | dart:io HttpClient | Cronet is Chrome's network stack: HTTP/2, QUIC, brotli and a Chrome TLS fingerprint, which matters for googlevideo and WAF-protected hosts. |
| D6 | HTTP for provider `fetch` | `cronet_http` client used directly | dio | We need `followRedirects = false` to re-validate every hop. cronet_http honours it (dart-lang/http `cronet_client.dart`, `onRedirectReceived`). We also need raw header pairs and byte bodies. |
| D7 | Provider sandbox | `flutter_inappwebview` `HeadlessInAppWebView` + one Web Worker per call | `flutter_js` (QuickJS) | Runs the same axios and cheerio bundles vega-app runs, in a real browser engine. `HeadlessInAppWebView` needs no widget in the tree, and `Worker.terminate()` stops runaway loops. QuickJS lacks the browser APIs axios and cheerio expect, and isolates providers from each other less well. Cost: about 30 to 50 MB while alive, reduced by lazy creation and a 5 minute idle release. |
| D8 | Sandbox runtime source | Derive from vega-app@`9ccc0c8` (Apache-2.0) | write from scratch; use HEAD | HEAD is PolyForm Noncommercial, which GPL-3.0 cannot absorb. `9ccc0c8` already has the worker, document, protocol, rate limiter and URL guard (checked with `git ls-tree 9ccc0c8 -- src/lib/sandbox`). |
| D9 | Music engine | `just_audio` 0.10.6 + `audio_service` 0.18.19 + `audio_session` 0.2.4 | native Media3 service in Kotlin | Covers background playback, the notification, gapless, skip silence, the Android loudness enhancer and equalizer, and a browse tree for Android Auto. Lazy URL resolution is handled with a sliding window in Dart (section 10). A native Media3 service would reproduce Mochy's `ResolvingDataSource` and `SimpleCache` exactly, but it adds a second language and needs a Flutter engine started on every cold service launch. Revisit only if spike S2 fails. |
| D10 | Video engine | `better_player_plus` 2.0.1 (Media3 1.11.1) | media_kit, video_player, own Media3 plugin | Has HLS, DASH, progressive files, request headers, SRT/VTT and HLS subtitles, audio and quality tracks, ClearKey and Widevine on Android (confirmed in `better_player_drm_type.dart`), PiP and caching. media_kit has no DRM and its last release was 2025-12-13. video_player has no DRM or track selection. |
| D11 | Media3 coexistence | Force `androidx.media3:*:1.11.1` app-wide | separate processes | just_audio pins Media3 1.4.1 and better_player_plus pins 1.11.1. Gradle resolves to 1.11.1 anyway; spike S3 must prove just_audio still plays. Fallback: a thin Media3 video plugin of our own built against just_audio's version. |
| D12 | Color extraction | `material_color_utilities` (QuantizerCelebi + Score) on a 200 px bitmap in an isolate | palette_generator | palette_generator is discontinued on pub.dev. Mochy ranks colours with materialkolor `Score`, which is the same algorithm (mochy:ui/theme/Theme.kt:108-133). |
| D13 | Downloads | `background_downloader` 9.6.6 | flutter_downloader, Media3 DownloadManager | Background, resumable, notification progress, plain files. Mochy stores downloads as cache spans; plain files are simpler and can be exported. |
| D14 | Models | freezed 4 + json_serializable | hand-written | Sealed unions for failures and results, value equality for Riverpod. |
| D15 | Glass blur | `BackdropFilter.grouped` inside one `BackdropGroup` | one `BackdropFilter` per widget; shader | One backdrop capture for both pills; Impeller blurs on the GPU. Progressive top-bar blur waits for M3 (`ImageFilter.shader`). |
| D16 | Icons | Mochy SVGs (`res/raw`) and vector drawables converted to SVG, drawn with flutter_svg | Material icons | The chunky transport glyphs and nav icons are part of the look. They are GPL-3.0 assets, compatible with assumption A6. |

### 2.1 Changes made during implementation (M1)

These override the rows above until the deferred items are picked up again.

| # | Was | Now | Why |
|---|---|---|---|
| D1 | Flutter 3.47.9 / Dart 3.13.7 | Stayed on Flutter 3.44.8 / Dart 3.12.2 | Upgrading needs the owner's go-ahead. Nothing in M1 needs Dart 3.13 once better_player_plus, freezed 4 and background_downloader are deferred. |
| D2, D14 | Riverpod codegen, freezed | Plain Riverpod providers, hand-written models | Faster to build and no build_runner step. Revisit if model count grows. |
| D4 | drift | One JSON file per store (`lib/library/library_store.dart`, `WatchStore`) | M1 data is small (library, history, installed providers). drift returns with downloads and listen history at scale. |
| D7 | `flutter_inappwebview` `HeadlessInAppWebView` | `webview_flutter` 4.14.1, a 1x1 `SandboxHostView` at opacity 0.01 in the shell | flutter_inappwebview 6.1.5's Android build.gradle calls `getDefaultProguardFile('proguard-android.txt')`, which the current AGP rejects, so the app would not build. webview_flutter has no headless mode, so the view is mounted. JS to host uses `addJavaScriptChannel('octoSandbox')`; host to JS uses `window.__sandboxReceive("<base64 JSON>")`. A CSP in the sandbox document replaces request interception. |
| D10, D11 | `better_player_plus` (Media3 1.11.1) | `video_player` 2.14 behind `VideoSession` | No DRM in M1, so the Media3 version clash in D11 does not arise. better_player_plus stays the planned DRM option. |
| Navigation | go_router child routes for details | `pushPage(context, page)` / `OctoPageRoute` on the current tab's navigator | Avoids route-table conflicts between the five branches; the per-tab stacks still come from `StatefulShellRoute.indexedStack`. |
| Stream resolver | Client list per section 10 | VISIONOS first, then IPADOS, then ANDROID_VR; each URL checked with a ranged GET of its last byte | VISIONOS served itag 251 (OPUS, about 146 kbps) without PoToken or deciphering in the live test. |
| Watch fetch and play (2026-11-15) | Single getStream call, no retries; resume under 95% | Follows vega-app@9ccc0c8: 45 s per getStream try with 2 retries, an empty list is a failure, hidden qualities, retries for meta (1), episodes (2) and the home (3), a note when playback moves to the next server, subtitles, audio and quality pickers, resume under 85% | Owner asked for vega-app's fetching, playing and error handling. Details and the remaining gaps in [vega-parity.md](vega-parity.md). |

## 3. Runtime architecture

```
                         ┌──────────────── UI isolate ─────────────────┐
  user ──► widgets ──►   │ Riverpod providers (feature controllers)     │
                         │   │            │                │           │
                         │   ▼            ▼                ▼           │
                         │ MusicRepo   WatchRepo       LibraryRepo      │
                         │   │            │                │           │
                         │ InnerTube   ProviderManager   drift DB       │
                         │ Resolver      │                              │
                         │ Lyrics        ▼                              │
                         │           SandboxHost ◄──► HostRpcRouter     │
                         │               │  ▲           │  │  │  │      │
                         └───────────────┼──┼───────────┼──┼──┼──┼──────┘
                                         │  │           │  │  │  └ WafSheet (InAppWebView)
            evaluateJavascript(frame) ───┘  └── WebMessageListener("octoSandbox")
                                         │                fetch kv crypto cookies
                         ┌───────────────▼─────────────────────────────────────────┐
                         │ HeadlessInAppWebView  origin https://provider-sandbox.invalid │
                         │  document: queue, timers, worker pool                   │
                         │  Worker (fresh per call): axios + cheerio,              │
                         │   provider module, no ambient network                   │
                         └─────────────────────────────────────────────────────────┘

  audio_service (Android media session) ◄──► OctoAudioHandler ──► just_audio (Media3)
  better_player_plus (Media3) ◄── VideoSession
```

Isolates: JSON decoding of large InnerTube pages and colour quantization run in `Isolate.run`. Everything else runs on the UI isolate; network and media work is asynchronous in native code.

## 4. Project layout

```
octo/
  android/                      app module
  assets/
    fonts/inter/                Inter static TTFs 100..900 (OFL-1.1)
    fonts/bbh_bartle/           display font (OFL-1.1)
    icons/mochy/                SVGs copied or converted from Mochy res/raw and res/drawable
    sandbox/runtime.js          built sandbox bundle (generated, committed)
    psl/public_suffix_list.dat  Mozilla public suffix list (MPL-2.0)
  lib/
    main.dart, bootstrap.dart
    app/                        router, shell, theme wiring, l10n
    core/
      design/                   tokens, OctoTheme, ChromeGlass, SmoothCornerBorder, motion, press feedback, bones
      net/                      dio factory, Cronet engine, user agents, retry, PSL matcher
      storage/                  prefs, secure store, paths
      log/                      ring-buffer logs, redaction
      util/                     result types, debounce, time parsing
    music/
      innertube/                clients, context, endpoints, renderer parsers, models
      resolver/                 client walk, format ranking, url cache, probe
      lyrics/                   providers, LRC/TTML parsers, best pick, cache
      repo/                     MusicRepository (home, search, album, artist, playlist, next, related)
    playback/
      audio/                    OctoAudioHandler, QueueController, PlayerWindow, persistence, ListenTracker
      video/                    VideoSession, stream mapping, DRM mapping, resume, skip
    watch/
      sources/                  source parsing, manifest fetch, module store, version stamps, updates
      sandbox/                  SandboxHost, protocol, frame escaping
      host/                     HostRpcRouter, ProviderFetch, CookieJar, KvStore, Crypto, RateLimiter, UrlGuard, WafCoordinator
      provider/                 ProviderManager, result validators, DRM validator
      cinemeta/                 Cinemeta client
    library/                    drift database, DAOs, LibraryRepository, DownloadService
    features/
      home/ search/ library/ settings/ player/ lyrics/ queue/ album/ artist/ playlist/
      watch_home/ watch_details/ watch_player/ providers/ diagnostics/ about/
  test/                         unit and widget tests, mirroring lib/
  test/goldens/                 alchemist goldens
  integration_test/             patrol tests (device)
  tool/
    sandbox/                    package.json, src/ (TS derived from vega-app@9ccc0c8), build.mjs, NOTICE
    icons/convert_vectors.dart  Android VectorDrawable XML -> SVG
    fixtures/record.dart        records InnerTube responses as test fixtures
  .reference/                   upstream clones (gitignored)
  LICENSE (GPL-3.0), NOTICE
```

## 5. Toolchain and dependencies

Versions were checked on pub.dev on 2026-11-14.

| Package | Version | Use |
|---|---|---|
| flutter_riverpod / riverpod_annotation / riverpod_generator | 3.5.0 / 4.0.8 / 4.0.10 | state |
| go_router | 18.1.4 | routing |
| dio / native_dio_adapter / cronet_http | 5.11.1 / 1.8.0 / 1.10.1 | HTTP |
| drift / drift_flutter / drift_dev | 2.35.4 / 0.3.1 / 2.35.3 | database |
| just_audio / audio_service / audio_session | 0.10.6 / 0.18.19 / 0.2.4 | music |
| better_player_plus | 2.0.1 | video |
| flutter_inappwebview | 6.1.5 | sandbox, WAF sheet |
| material_color_utilities | 0.13.1 | artwork colours |
| cached_network_image / flutter_cache_manager | 4.0.7 / 3.5.0 | images |
| flutter_svg | 2.4.0 | icons |
| background_downloader | 9.6.6 | downloads (M2) |
| freezed / json_serializable / build_runner | 4.0.3 / 6.15.2 / 2.17.1 | models |
| crypto | 3.0.8 | provider Crypto |
| xml | 7.1.0 | TTML lyrics |
| youtube_explode_dart | 3.1.0 | last-resort stream fallback, validated like any client |
| shared_preferences / flutter_secure_storage | 2.5.6 / 11.2.0 | settings, tokens |
| path_provider / connectivity_plus / share_plus / permission_handler | 2.1.6 / 7.3.2 / 13.3.1 / 13.0.2 | platform |
| wakelock_plus / screen_brightness / flutter_volume_controller | 1.8.2 / 2.1.11 / 2.0.2 | video player |
| mocktail / alchemist / patrol | 1.0.5 / 0.14.1 / 4.11.0 | tests |
| flutter_lints / riverpod_lint | 6.0.0 / 3.2.0 | lints |

Sandbox bundle (Node 24.14.1 and npm 11.11.0 are installed): esbuild ^0.25.10, axios ^1.13.2, cheerio ^1.0.0-rc.10, matching `vega-app@9ccc0c8:package.json`.

Android: minSdk 26, targetSdk 36, compileSdk 36, Gradle/AGP/Kotlin as generated by Flutter 3.47.9, JDK 17 at `C:\Program Files\Java\jdk-17`. Avoid AGP 8.6 and 8.7 (the just_audio README reports a release-mode ExoPlayer bug in them).

## 6. Design system implementation

All constants are in ui-reference.md. This section explains how they are realised in Flutter.

### 6.1 Theme and type

`OctoTheme.dark()` builds `ThemeData` with a dark `ColorScheme` from ui-reference.md section 1 and a `TextTheme` where every style uses `fontFamily: 'Inter'`, `fontWeight: FontWeight.w600`, `letterSpacing: -0.05 * fontSize` and `height: lineHeight / fontSize`. Flutter letter spacing is in logical pixels, while Compose's `-0.05.em` is relative to the font size, hence the multiplication. Text scaling goes through `MediaQuery.textScalerOf`.

### 6.2 Units and motion conversion

- dp maps 1:1 to logical pixels; sp maps to logical pixels times the text scaler.
- Compose `spring(dampingRatio = z, stiffness = k)` becomes `SpringDescription.withDampingRatio(mass: 1, stiffness: k, ratio: z)`. Compose velocities are in dp/s and Flutter's in logical px/s, so they carry over unchanged.
- Compose `tween(ms, CubicBezierEasing(a, b, c, d))` becomes `Duration(milliseconds: ms)` with `Cubic(a, b, c, d)`. `FastOutSlowInEasing` is `Curves.fastOutSlowIn`, which is `Cubic(0.4, 0.0, 0.2, 1.0)`.
- `OctoMotion.speed` (0.5 to 2) divides every duration and multiplies every spring stiffness by `speed^2`, because a spring's period scales with 1/sqrt(k). When animations are off (setting, or `MediaQuery.disableAnimationsOf`), the motion helpers return `Duration.zero` and jump to targets.

### 6.3 Chrome glass

Mochy draws the chrome by recording the whole app into a RenderNode and redrawing it blurred under each glass surface (mochy:ui/component/GlassKit.kt:142-175, 437-518). Flutter's `BackdropFilter` already samples what is painted behind it, including content outside its clip, which matches Mochy's `bleed = true` mode.

`ChromeGlass`, bottom to top:

1. `ClipRRect` (or `ClipPath`) to the surface shape.
2. `BackdropFilter.grouped(filter: ImageFilter.blur(sigmaX: s, sigmaY: s, tileMode: TileMode.clamp))`, only when blur is on.
3. A `#131313` foundation, painted only when blur is off. When blur is on, Mochy paints the foundation under the blurred backdrop, which is opaque, so the foundation is never visible.
4. `#131313` at alpha 0.78 (black in pure black mode).
5. The accent wash at its animated alpha (up to 0.55).
6. Grain: a 64x64 `ui.Image` generated once and painted with `ImageShader` (`TileMode.repeated`) at alpha 0.035, HIGH quality only. To match Mochy's tile pixel for pixel, the generator ports `java.util.Random(0x6A55)`: the seed scramble `(seed ^ 0x5DEECE66D) & (2^48 - 1)`, `next(bits)`, `nextInt(256)` and `nextBoolean()` (mochy:ui/component/FrostedGlass.kt:52-67).
7. Hairline: a `CustomPainter` strokes a rounded rect inset by half the stroke, width `2 / devicePixelRatio` logical px (2 physical px), white at 0.05.
8. Shadow: `BoxShadow(color: black 12%, blurRadius: 6.3, spreadRadius: 2)` painted outside the clip.

**Blur radius to sigma.** Android `RenderEffect.createBlurEffect(radius)` turns a radius in physical pixels into a Gaussian sigma with Skia's `ConvertRadiusToSigma`: `sigma = 0.57735 * radius + 0.5`. Flutter sigmas are in logical pixels. So:

```
radiusPx   = 48 * (blurStrengthPx / 25)          // blurStrengthPx default 25
radiusPx   = min(radiusPx, 54) when API <= 34    // Mochy BlurEffectCache clamp
sigmaPx    = 0.57735 * radiusPx + 0.5
sigmaLogic = sigmaPx / devicePixelRatio          // 10.75 on the reference device (DPR 2.625)
```

Spike S4 checks this against a side-by-side capture of Mochy 8.4.1 on the same phone. If it needs correcting, it is one constant.

**Accent wash.** `ChromeAccent` is an inherited `ValueNotifier<Color?>` that detail pages set. The glass animates its wash with a 500 ms tween. When the accent clears it fades the alpha only, keeping the last hue, as Mochy does.

**Blur quality default.** A small Kotlin method channel returns `Build.VERSION.MEDIA_PERFORMANCE_CLASS` and `Build.SOC_MODEL`; the list of strong SoCs is in ui-reference.md section 2. The reference device (MT6878, no performance class) defaults to LOW, exactly as Mochy would on it.

### 6.4 Shapes

`SmoothCornerBorder(radius, exponent = 4)` is an `OutlinedBorder` whose path is the 12-step superellipse corner from mochy:ui/component/SmoothCornerShape.kt:31-90. Surfaces that Mochy draws with plain `RoundedCornerShape` stay plain `RoundedRectangleBorder`.

### 6.5 Press feedback

- `PressBounce` (tabs, buttons): on press, spring (1.0, 1600) to `pressedScale`; on release, a 70 ms tween to the pressed value, then spring (0.38, 520) back to 1.
- `Press3D` (nav pill, mini pill): a `Transform` with perspective `setEntry(3, 2, 1 / (width * 3))`, `rotateX(-ny * tilt * t)`, `rotateY(nx * tilt * t)` and scale `1 - (1 - pressedScale) * t`, driven by spring (no bounce, 420).
- `RoundedHighlight`: white 12% fill, in over 90 ms, out over 70 + 340 ms.

### 6.6 Icons

`tool/icons/convert_vectors.dart` reads Android VectorDrawable XML (`android:pathData`, `fillColor`, `strokeColor`, `strokeWidth`, `viewportWidth/Height`, `<group>` transforms) and writes SVG. Converted: `transport_play`, `transport_skip`, `transport_play_small`, `transport_skip_small`, `pause`, `heart`, `ic_heart_outline`, `shuffle(_on)`, `repeat(_on)`, `repeat_one(_on)`, `lyrics`, `queue_music`, `chevron_*`, `arrow_forward`. Copied unchanged: `home(_filled).svg`, `search(_filled).svg`, `lib(_fill).svg`. New, drawn in the same rounded-stroke style: `watch(_filled).svg` and the Octo mark.

## 7. Shell, navigation and the player sheet

### 7.1 Router

```dart
StatefulShellRoute.indexedStack(
  builder: (ctx, state, shell) => OctoShell(shell: shell),
  branches: [home, watch, search, library, settings], // one StatefulShellBranch each
)
```

- `OctoShell` stacks, inside one `BackdropGroup`: tab content, `PlayerSheet`, `NavPill`, `TopToastHost`, `PopupSheetHost`.
- Tab tap: `shell.goBranch(i, initialLocation: i == shell.currentIndex)` gives "pop to root". When the branch is already at its root, a per-branch `ScrollController` registry scrolls to the top (Requirement 3.5).
- Search double tap: `NavPill` keeps the last tap time and compares it with `kDoubleTapTimeout` (300 ms); the second tap sets `searchFocusRequested`.
- Tab slide (Requirement 3.9): a transition keyed on the branch index runs a slide of 1/8 width in tab order plus a 200 ms fade.
- The selected tab is the branch index. That is the owning tab by construction, because pages are pushed inside their branch. Cross-tab jumps (for example "go to artist" from Watch search) push into the current branch, matching Mochy's rule that a page belongs to the tab it was opened from.

### 7.2 Nav pill

`NavPill` is a `Stack` of a stadium `ChromeGlass` and a `Row` of five `NavTab`s. A `CustomPainter` paints the highlight from two `AnimationController.unbounded` values, `start` and `end`, each driven by a `SpringSimulation`. When moving right, `start` uses the trail spring and `end` the lead spring; moving left reverses them (mochy:ui/component/AppNavigation.kt:296-349). The painter listens to the controllers directly (`repaint: Listenable.merge([start, end, shown])`), so the slide never rebuilds widgets. Geometry and alphas are in ui-reference.md section 3.

### 7.3 Player sheet

`PlayerSheetController` owns:

- `value`: an `AnimationController.unbounded` holding the sheet's top offset in logical px, with anchors `dismissedBound`, `collapsedBound` and `expandedBound` computed from the screen height, the safe insets, the nav height (80dp) and the pill height (64dp).
- `progress = (value - collapsedBound) / (expandedBound - collapsedBound)`, clamped to 0..1.
- `horizontalOffset`: a second controller for sideways swipes on the pill.

Gestures use a raw `Listener` and a `VelocityTracker`, because the sheet has to choose between vertical (open/close), horizontal (skip) and nested scroll (queue list) by summed travel, with the thresholds from Requirements 4 and 5:

```
onDown: record start; startedOpen = progress > 0.9; dragSum = 0
onMove: dragSum += delta
  if holding: value follows the finger 1:1; return
  vertical = |dragSum.y| > |dragSum.x|
  if collapsed and not vertical and |dragSum.x| > slop: horizontal mode
  if vertical and |dragSum.y| > commit (8dp, doubled when open): holding = true
onUp(velocity):
  horizontal mode: skip if |off| > w/3, or |off| > 50px and |v| > 2px/ms, or |v| > 500dp/s;
                   then spring (0.92, 90) back to 0
  flick close: startedOpen and dragSum.y > 12dp and v.y > 900dp/s
  held from mini: open if v.y < -300dp/s, or |v.y| <= 300 and upward travel > 36dp
  held from open: close if v.y > 300dp/s, or |v.y| <= 300 and downward travel > 36dp
  dismiss: from mini, total downward drag > 48dp
  release(target, v): omega = min(max(8.94, speedTowardTarget / distance), 42)
                      SpringDescription(mass: 1, stiffness: omega^2, damping: 2 * omega)  // critically damped
```

Nested scrolling on the lyrics page uses a `NotificationListener<OverscrollNotification>` that hands downward overscroll at the list top to the sheet. On the queue page this hand-off is off, as in Mochy (mochy:ui/component/BottomSheet.kt:1028-1032).

`MorphingCover` is a single widget in the sheet's `Stack`, positioned with `Rect.lerp(pillArtRect, fullArtRect, curve(progress))` and `BorderRadius.lerp`. The same `Image` instance animates from the pill into the player, with no hero flight and no reload.

Back handling: a `PopScope` at the shell collapses an open sheet first, then closes the queue or lyrics page, then lets the branch navigator pop.

### 7.4 Top toast and popup sheets

`TopToast` and `PopupSheet` follow ui-reference.md section 8. They live in the shell overlay, so they float above the player too.

## 8. InnerTube client and music models

This is a Dart port of `mochy:providers/innertube`, limited to the calls Octo uses.

### 8.1 Transport

- Base `https://music.youtube.com/youtubei/v1/`. Every call adds `prettyPrint=false`. There is no API key.
- Headers per call: `Content-Type: application/json`, `Accept: application/json`, `Accept-Language: en-US,en;q=0.9`, `Cache-Control: no-cache`, `X-Goog-Api-Format-Version`, `X-YouTube-Client-Name` (the numeric id), `X-YouTube-Client-Version`, `X-Origin` and `Referer` (only when the client has no `platform`), `X-Goog-Visitor-Id` and `User-Agent`.
- Retry: 3 attempts on I/O errors, starting at 500 ms and doubling. Timeouts: connect 30 s, receive 60 s.
- `context`: `client{clientName, clientVersion, clientScreen?, platform?, osName?, osVersion?, deviceMake?, deviceModel?, androidSdkVersion?, gl, hl, visitorData, utcOffsetMinutes (0, only with clientScreen)}`, `thirdParty{embedUrl}` for embedded clients, `request{internalExperimentFlags: [], useSsl: true}`, `user{lockedSafetyMode: false}`.
- `gl` and `hl` come from the "content country" and "content language" settings, defaulting to the device locale.
- Visitor data: `GET https://music.youtube.com/sw.js_data`, drop the first 5 characters, parse the JSON, and take the first string in `[0][2]` that matches `^Cg[t|s]`. It is stored in preferences and refreshed when empty or after a guest playback failure. Clients with `ownVisitorId` (VISIONOS) mint their own with `POST {apiOrigin}/youtubei/v1/visitor_id` and read `responseContext.visitorData`.

### 8.2 Clients ported

All values come from mochy:providers/innertube/src/main/kotlin/com/music/innertube/models/YouTubeClient.kt:49-280.

| Client | name / version / id | apiOrigin | flags | Octo use |
|---|---|---|---|---|
| WEB_REMIX | WEB_REMIX / 1.20260707.12.00 / 67 | music | login, sigTs, webPoTokens | all browse, search and next calls; player only in M3 |
| VISIONOS | VISIONOS / 1.04 / 101 | www | apiFormat 2, clientScreen WATCH, platform MOBILE, ownVisitorId | first stream client |
| IPADOS | IOS / 21.03.3 / 5 | music | none | fallback, validated |
| ANDROID_VR_1_43_32, _1_61_48, _1_65_10, _NO_AUTH | ANDROID_VR / various / 28 | music | none | fallback, validated |
| TVHTML5_SIMPLY_EMBEDDED_PLAYER | same name / 2.0 / 85 | music | sigTs, embedded | M3 (needs deciphering) |
| WEB, WEB_CREATOR, TVHTML5, ANDROID_CREATOR, MOBILE | see the source | | | M3 |

The client definitions live in one Dart file (`clients.dart`) with user agents copied verbatim, so a version bump is a one-line change.

### 8.3 Endpoints

| Call | Endpoint | Client |
|---|---|---|
| home | `browse` with `FEmusic_home` (plus chip `params`); continuation in the body | WEB_REMIX |
| explore, moods, new releases, charts | `browse` with `FEmusic_explore`, `FEmusic_moods_and_genres`, `FEmusic_new_releases_albums`, `FEmusic_charts` (params `ggMGCgQIgAQ%3D`) | WEB_REMIX |
| album / playlist / artist | `browse` with `MPRE...` / `VL{id}` / `UC...` | WEB_REMIX |
| search | `search` with a `params` filter; continuation via the query params `continuation=` and `ctoken=` | WEB_REMIX |
| suggestions | `music/get_search_suggestions` with `{input}` | WEB_REMIX |
| next, radio, lyrics tab | `next` with `{videoId, playlistId, playlistSetVideoId, index, params, continuation}`; lyrics through the `tabs[1]` browse endpoint | WEB_REMIX |
| queue by ids | `music/get_queue` with `{videoIds, playlistId}` | WEB_REMIX |
| player | `{apiOrigin}/youtubei/v1/player` with `{videoId, playlistId, playbackContext?, serviceIntegrityDimensions?, contentCheckOk: true, racyCheckOk: true}` | resolver walk |

Search filter params (mochy:.../YouTube.kt:1533-1538): songs `EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D`, videos `EgWKAQIQAWoKEAkQChAFEAMQBA%3D%3D`, albums `EgWKAQIYAWoKEAkQChAFEAMQBA%3D%3D`, artists `EgWKAQIgAWoKEAkQChAFEAMQBA%3D%3D`, featured playlists `EgeKAQQoADgBagwQDhAKEAMQBRAJEAQ%3D`, community playlists `EgeKAQQoAEABagoQAxAEEAoQCRAF`.

### 8.4 Parsing

Responses are decoded to `Map<String, dynamic>` and walked with a small path helper (`j.at(['contents', 'tabbedSearchResultsRenderer', 'tabs', 0, ...])`), rather than generating classes for the whole InnerTube schema. Renderer-level parsers are ported from `mochy:providers/innertube/.../pages/*.kt`: `MusicResponsiveListItemRenderer`, `MusicTwoRowItemRenderer`, `PlaylistPanelVideoRenderer`, `MusicCarouselShelfRenderer`, `MusicShelfRenderer`, `MusicCardShelfRenderer` and `ChipCloudChipRenderer`. Their JSON paths are copied into doc comments. Continuations accept both `continuations[].nextContinuationData.continuation` and a trailing `continuationItemRenderer.continuationEndpoint.continuationCommand.token`. Every parser has fixture tests built from recorded responses (`tool/fixtures/record.dart`), so a YouTube layout change shows up as a failing test.

Models (freezed):
- `SongItem{id, title, artists[{name, id?}], album?{name, id}, durationSec?, thumbnail, explicit, isVideo, setVideoId?}`
- `AlbumItem{browseId, playlistId?, title, artists, year?, thumbnail, explicit}`
- `ArtistItem{id, title, thumbnail?, shuffle?, radio?}`
- `PlaylistItem{id, title, author?, songCountText?, thumbnail?, play?, shuffle?, radio?, isEditable}`
- Pages: `HomePage{chips, sections, continuation}`, `SearchSummaryPage`, `AlbumPage`, `ArtistPage`, `PlaylistPage`, `NextResult{title, items, currentIndex, lyricsEndpoint, relatedEndpoint, continuation}`.

Thumbnail URLs are rewritten to the size being displayed (the `=w{n}-h{n}` suffix) before loading.

## 9. Stream resolution

`StreamResolver.resolve(videoId, quality, metered)` returns `ResolvedStream{url, headers, expiresAt, format, loudnessDb?, client}`.

```
if visitorData is empty: refresh visitorData
cached = urlCache[videoId]; if cached and cached.expiresAt > now: return cached

clients = [VISIONOS unless resting] + M1_FALLBACKS
  M1_FALLBACKS = [IPADOS, ANDROID_VR_1_43_32, ANDROID_VR_1_61_48, ANDROID_VR_1_65_10, ANDROID_VR_NO_AUTH]
  M3 inserts WEB_REMIX, WEB, WEB_CREATOR after VISIONOS, and appends
     TVHTML5_SIMPLY_EMBEDDED_PLAYER, TVHTML5, ANDROID_CREATOR, MOBILE
  (Mochy's order: mochy:utils/YTPlayerUtils.kt STREAM_FALLBACK_CLIENTS)

for client in clients:
  resp = player(client, videoId)
    VISIONOS bot check -> mint a fresh visitor id and ask again;
                          a second bot check rests VISIONOS for 30 min
    HTTP 429 -> stop the walk: RateLimited
  if status != OK: record the reason; a premium-only reason marks PremiumOnly; continue
  for format in rankFormats(resp.adaptiveFormats, quality, metered):
    if format.url is null: continue                       // ciphered; handled only in M3
    if probe(format.url, client.streamHeaders, format.contentLength): accept and stop
  on accept: cache with expiresAt = now + streamingData.expiresInSeconds
if nothing was accepted: youtube_explode_dart manifest -> rank -> probe (M1 last resort)
on failure: report the most specific reason, PremiumOnly > BotCheck > Restricted > Unavailable
```

Mochy's own comments explain why the walk validates: IOS, IPADOS and ANDROID_VR return clean-looking URLs that stop at about 786 KB without a PoToken, while VISIONOS serves the whole file (mochy:utils/YTPlayerUtils.kt:111-130). M1 therefore depends on VISIONOS; the fallbacks only help when YouTube serves them fully.

**Format ranking**, a port of `selectAudioFormatCandidates`:

1. Keep audio adaptive formats with bitrate > 0 and a URL or cipher. Prefer `isOriginal` (not auto-dubbed) formats when any exist.
2. Effective quality: data saver active means LOW; AUTO means MEDIUM on a metered network, HIGH otherwise; anything above HIGH means HIGH.
3. Target bitrate: LOW 70,000; MEDIUM 135,000; HIGH none.
4. "Higher" order, all descending: direct URL first, then the `audioQuality` label (HIGH 3, MEDIUM 2, LOW 1, else 0), channels (default 2), bitrate, codec (opus 3, mp4a 2, other 1), sample rate.
5. With a target: formats at or below it in "higher" order, then formats above it by ascending bitrate.

**Probe.** `GET url` with `Range: bytes=N-N`, where N is contentLength - 1 when known and 1,048,576 otherwise, sending the client's stream headers. Success means 2xx, 206, or 416 when the length is unknown. Never `HEAD`: googlevideo answers it with 403.

**Stream headers.** The client's `User-Agent`, `Accept: */*`, `Accept-Language: en-US,en;q=0.9`, and `Origin`/`Referer` of `https://music.youtube.com` for WEB_REMIX, `https://studio.youtube.com` for WEB_CREATOR, `https://www.youtube.com` for everything else. The player receives these headers with the URL.

**Loudness.** `playerConfig.audioConfig.loudnessDb ?? perceptualLoudnessDb` is stored in `formats` and drives normalization.

**M3 additions.** PoToken: a hidden WebView runs BotGuard (port of mochy:utils/potoken), keyed by visitor data and minted lazily when a `useWebPoTokens` client is reached; `pot=` is appended to the stream URL. Signature and n-parameter deciphering: the player script is fetched and run in a separate WebView realm (never the provider sandbox), then URLs are rewritten. Both sit behind `PoTokenProvider` and `CipherSolver` interfaces, which M1 implements as "unsupported".

## 10. Audio playback

### 10.1 Components

- `OctoAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler` (audio_service). It owns the `AudioPlayer` and publishes `queue`, `mediaItem` and `playbackState` to the media session.
- `QueueController`: pure Dart, no plugins. Holds items, current index, shuffle order, repeat mode, the infinite-queue source (`NextResult.continuation` or the related endpoint) and the duplicate guard. Fully unit tested.
- `PlayerWindow`: keeps the just_audio playlist at `[current, next]`, both resolved.

### 10.2 Sliding window

just_audio needs a URI when a source is created, and YouTube URLs expire, so the whole queue cannot be handed to the player up front.

```
play(index):
  cur = await resolver.resolve(queue[index])
  nxt = queue.nextIndex(index)             // honours shuffle and repeat-all
  sources = [uriSource(cur)] + (nxt != null ? [uriSource(await resolveOrNull(nxt))] : [])
  player.setAudioSources(sources, initialIndex: 0)

player.currentIndexStream emits 1:         // the gapless hand-off happened
  queue.advance(); player.removeAudioSourceAt(0)
  after = queue.nextIndex(queue.current)
  if after != null: player.addAudioSource(uriSource(await resolve(after)))

skipTo(i), previous with position <= 3 s, shuffle change, or a queue edit touching current or next:
  rebuild the window with play(i) semantics, keeping the position where that makes sense
```

`uriSource(r)` is `AudioSource.uri(r.url, headers: r.headers, tag: mediaItem)` on an `AudioPlayer(useProxyForRequestHeaders: false)`, so Android passes headers natively without just_audio's localhost proxy. Downloaded songs use `AudioSource.file`.

Prefetch: as soon as the current item starts, the next item is resolved into the window, so gapless playback works.

| Error | Action |
|---|---|
| HTTP 403 or 410 on the current item | drop its URL cache entry, re-resolve, rebuild the window at the same position (once per item) |
| resolve failure | top toast with the classified reason; skip to next unless "don't skip on failure" is on; stop after 5 consecutive failures (Mochy `MAX_CONSECUTIVE_ERR = 5`, MusicService.kt:5398) |
| network down | pause, wait for connectivity (connectivity_plus), retry up to 10 times (Mochy `MAX_RETRY_COUNT = 10`) |

### 10.3 Audio session and effects

- `audio_session` is configured for music (`AndroidAudioAttributes(usage: media, contentType: music)`), with `androidWillPauseWhenDucked: false`. Octo ducks itself to 20% on a duck interruption.
- `becomingNoisyEventStream` pauses playback.
- Normalization: `AudioPipeline(androidAudioEffects: [loudnessEnhancer])` with `setTargetGain(clamp(-loudnessDb, -15.0, 3.0))` in dB. That equals Mochy's `-loudnessDb * 100` mB clamped to [-1500, 300] mB (MusicService.kt:5407-5408). It is off when there is no loudness data.
- Skip silence: `player.setSkipSilenceEnabled`.
- [M3] Equalizer: `AndroidEqualizer` in the same pipeline. Crossfade: a second `AudioPlayer` starts `crossfadeDuration` before the end, the volumes ramp linearly, and the window is handed over at the end. Crossfade is skipped between tracks of an album marked gapless.

### 10.4 Persistence

The queue (ids plus serialized `MediaItem` extras), index, position, shuffle order and repeat mode are written to `queue_state` every 10 s while playing and on every pause, and restored paused on launch.

### 10.5 Play events

`ListenTracker` counts played milliseconds of the current item, excluding seeks. At 30 s, or at the end of an item, it writes an `events` row and adds to `songs.total_play_ms`. When listen history is paused, the write is skipped.

## 11. Lyrics

### 11.1 Providers

| Provider | Request | Sync | Notes |
|---|---|---|---|
| BetterLyrics | `GET https://lyrics-api.boidu.dev/getLyrics?s=&a=&d=&al=` returns `{ttml}` | word, agents, background vocals | TTML: `p@begin/end`, `span@begin/end`, `ttm:agent`, `role="x-bg"`; skip `x-translation` and `x-roman` spans |
| SimpMusic | `GET https://api-lyrics.simpmusic.org/v1/{videoId}`, fallback `https://musicfy-yt-music-server.onrender.com/v1/{videoId}` | rich (word), line, plain | duration within 10 s |
| LRCLIB | `GET https://lrclib.net/api/search?track_name=&artist_name=&album_name=`, then title only, `q=artist title`, `q=title` | line | closest duration; UA `Octo (+<repo url>)` |
| KuGou | `mobileservice.kugou.com/api/v3/search/song`, then `lyrics.kugou.com/search` by hash, then `lyrics.kugou.com/download` (base64 LRC) | line | duration within 8 s; trusted only for Chinese songs when ranking |
| YouTube Music | `next`, then the `tabs[1]` browse endpoint, then `musicDescriptionShelfRenderer` | plain | last resort |

Default order: BetterLyrics, SimpMusic, LRCLIB, YouTube Music, KuGou. All enabled providers run concurrently with a 35 s timeout each. The first word-synced result in priority order wins at once; otherwise, once all have settled or timed out, the best result wins by sync kind (word over line over plain), then by priority.

### 11.2 Model and parsing

`Lyrics{lines: [LyricLine{startMs, endMs?, text, words: [Word{text, startMs, endMs}]?, agent?, isBackground}], sync: word | line | plain, provider}`.

Parsers:
- LRC, with `((\[\d\d:\d\d\.\d{2,3}\] ?)+)(.+)`.
- Rich-sync LRC with `<m:ss.xx>` word tags and `{agent:X}` / `{bg}` prefixes, Mochy's internal format (mochy:lyrics/LyricsUtils.kt:16-24).
- TTML via `package:xml`.

Metadata lines (`[ar:]`, `[ti:]`, credit lines) are dropped. Every parser has fixture tests, including Arabic and CJK lines.

Results are cached in `lyrics` (song id, provider, raw text, sync kind). A `LYRICS_NOT_FOUND` sentinel prevents repeated lookups (Requirement 8.10). The per-song offset is `songs.lyrics_offset_ms`.

### 11.3 Rendering

- `LyricsView` is a `ListView` with top padding of 5.5% of its height (at least 72dp) and bottom padding of 55%. The active index comes from the player position sampled by a `Ticker` at the display rate, not from a rebuild per frame.
- Line states, alphas, scales and blur stages come from ui-reference.md section 6. Each line is a `RepaintBoundary`, so one moving line repaints alone (Mochy's `damageBoundary`).
- Stage blur uses `ImageFiltered(ImageFilter.blur(sigma, tileMode: TileMode.decal))`, with the stage radii converted as in section 6.3.
- Word sweep: the active line is painted twice, unsung (white 58%) and sung (white 100%). The sung copy sits under a `ShaderMask` with a `LinearGradient` whose stop follows the current word's progress, with a 26 px feather and a 6 px lead. Word x positions come from `TextPainter.getBoxesForSelection`; within a word, the position is interpolated from time.
- Recentering uses `ScrollController.animateTo` over 950 ms with `Cubic(0.5, 0.45, 0, 1)`.
- [M3] Letter rise and held-note swell paint glyph slices with `Canvas.drawParagraph` and clips. The bloom is a GLSL fragment shader (`FragmentProgram`) ported from Mochy's `BloomAgsl` (mochy:ui/player/LyricsGlowLine.kt, after line 840).

## 12. Database (drift)

Schema version 1. All tables `STRICT`; timestamps are milliseconds UTC.

| Table | Key columns |
|---|---|
| `songs` | id PK, title, duration_sec, thumbnail_url, album_id, album_name, explicit, is_video, liked_at, in_library_at, total_play_ms, lyrics_offset_ms, downloaded_path, date_added |
| `artists` | id PK, name, thumbnail_url, followed_at |
| `albums` | id PK, playlist_id, title, year, thumbnail_url, song_count, saved_at |
| `song_artists` | song_id FK, artist_id FK, position; PK (song_id, artist_id) |
| `playlists` | id PK (`LP` + 8 chars for local ones), name, thumbnail_url, created_at, updated_at, remote_browse_id |
| `playlist_songs` | id PK auto, playlist_id FK cascade, song_id FK cascade, position |
| `events` | id PK auto, song_id FK, at, played_ms |
| `formats` | song_id PK, itag, mime, codecs, bitrate, sample_rate, content_length, loudness_db |
| `lyrics` | song_id PK, provider, sync, raw, fetched_at |
| `search_history` | id, half (music or watch), query, at; UNIQUE (half, query) |
| `queue_state` | single row: JSON blob, updated_at |
| `provider_sources` | author PK, url, manifest_url, added_at, has_token |
| `manifest_cache` | author PK, json, fetched_at |
| `installed_providers` | (author, value) PK, display_name, version, type, icon, has_settings, path, installed_at, active |
| `provider_kv` | key PK (`{author}/{value}:{key}`, author and value URL-encoded), json |
| `provider_cookies` | (author, domain, name) PK, value, expires_at, created_at |
| `watch_items` | (author, provider, link) PK, title, image, type, imdb_id |
| `watch_progress` | key PK (stream-level link), item ref, position_ms, duration_ms, updated_at |
| `watchlist` | (author, provider, link) PK, added_at |
| `downloads` | id PK, kind (song or video), ref, path, bytes, status, created_at |

Provider module code is stored as files, not rows: `{appSupport}/providers/{sha1(author)}/{value}/{version}/{module}.js`. The install is written to the database only after every file is on disk.

Migrations: every schema change adds a `stepByStep` migration, a schema snapshot (`drift_dev schema dump`) and a generated migration test (`schema verify`).

## 13. Downloads [M2]

`DownloadService` wraps background_downloader.

- Songs: resolve with the download quality, then enqueue `DownloadTask(url, headers: streamHeaders, filename: '{id}.{ext}', directory: 'music', updates: statusAndProgress, retries: 3, allowPause: true)`. If the URL expires mid-download (HTTP 403), the service re-resolves and resumes with a `Range` request.
- Artwork and lyrics are saved next to the file.
- Videos [M3]: a progressive stream is one task. HLS downloads the highest-bandwidth variant's segments into a folder and writes a local playlist, porting the logic of vega-app@9ccc0c8 `hlsDownloader2.ts` (Apache-2.0). DRM streams are never offered (Requirement 20.5).

## 14. Vega sources, manifests and modules

### 14.1 Source parsing

`ProviderSource.parse(input)` returns `{author, baseUrl, manifestUrl}`. It ports `createProviderSource`, `getProviderFilesUrl` and `isValidProviderPath` from vega-app@9ccc0c8 `src/lib/utils/helpers.ts`.

| Input | author | baseUrl |
|---|---|---|
| `alice` | `alice` | GitHub raw base of `alice/vega-providers` at `main` |
| `alice@cb` | `alice@cb` | `https://codeberg.org/alice/vega-providers/raw/branch/main` |
| `alice@bb` | `alice@bb` | `https://bitbucket.org/alice/vega-providers/raw/main` |
| `alice@gl` | `alice@gl` | GitLab raw base of `alice/vega-providers` at `main` |
| GitHub, Codeberg, Bitbucket or GitLab repo, tree or raw URL | owner, plus the host suffix | that repo's raw base at the given branch |
| any other `https://host/folder/manifest.json?x` | `host/folder` (host lowercased) | `https://host/folder` |

Files URL: `{baseUrl}/dist/{value}`, unless the manifest entry has a valid `path`, then `{baseUrl}/{path}`. The exact GitHub and GitLab raw templates are read from vega-app@9ccc0c8 `URL_PARSERS` in task 4.1 and locked with test cases.

### 14.2 Manifest

`ManifestEntry{value, displayName, version, icon, type (global | english | india | italy | anime | drama, default global), disabled, hasSettings, path?}`. Unknown keys such as `moduleVersionHeader` are ignored, as in vega-app. Entries with an invalid `path` are skipped. Manifests are cached for 24 h in `manifest_cache`; a forced fetch adds `?t=<now>` and `Cache-Control: no-cache`.

### 14.3 Install, verify, update

```
install(author, entry):
  modules: posts, meta, stream, catalog (required); episodes, settings (optional)
  for attempt in 1..2:
    GET {filesUrl}/{m}.js?v={version}&t={now}-{attempt} for all modules in parallel, 15 s timeout,
        with the source token only when the URL is inside the source folder
    optional module 404 or 410 -> absent; any other error -> fail
    size > 2,000,000 bytes -> fail
    stamp = first 512 chars matching ^// @vega-provider (\S+)\n// @vega-version (\S+)
    a stamp that does not match the entry -> next attempt (stale CDN); after attempt 2 -> VersionMismatch
    some modules stamped and some not -> fail
  write files to {dir}/{version}.tmp, rename to {dir}/{version}
  upsert installed_providers, then delete older version folders
```

Updates: a job runs every 6 h while the app is open, on start when the last check is older than 6 h, and on demand. It groups installed providers by author, fetches each manifest, and compares versions numerically by dot-separated parts (so 2.10 is newer than 2.9). With auto-update on it installs; otherwise it sets an update badge. An update is dropped if the provider was uninstalled, or a newer version was installed, while it ran.

## 15. Sandbox runtime

### 15.1 JS side

`tool/sandbox/src/` holds `sandboxDocument.ts`, `sandboxWorker.ts`, `runtimeSupport.ts`, `protocol.ts` and `base64.ts`, copied from vega-app@`9ccc0c8` with their Apache-2.0 notice. There is one change: the document's bridge to the host. vega-app posts through `window.ReactNativeWebView.postMessage` (sandboxDocument.ts:18-26 at 9ccc0c8); Octo posts through a `WebMessageListener` object.

```ts
// octoBridge.ts (new file, GPL-3.0-or-later)
const bridge = (window as any).octoSandbox;   // injected by addWebMessageListener
export const postToHost = (msg: unknown) => bridge.postMessage(JSON.stringify(msg));
```

`build.mjs` runs the same two esbuild passes as vega-app's `scripts/build-sandbox-runtime.mjs`: first the worker bundle (axios and cheerio included) as an es2020 IIFE, then the document with `__WORKER_SOURCE__` defined as that bundle's source. The output goes to `assets/sandbox/runtime.js`. The build is run by hand (`npm run build` in `tool/sandbox`) and its output is committed; a test checks that the committed asset's SHA-256 matches a fresh build.

### 15.2 Dart side: `SandboxHost`

```dart
HeadlessInAppWebView(
  initialData: InAppWebViewInitialData(
    data: '<!doctype html><meta charset=utf-8><script>$runtimeJs</script>',
    baseUrl: WebUri('https://provider-sandbox.invalid'),
  ),
  initialSettings: InAppWebViewSettings(
    javaScriptEnabled: true, incognito: true, cacheEnabled: false,
    thirdPartyCookiesEnabled: false, allowFileAccess: false, allowContentAccess: false,
    useShouldOverrideUrlLoading: true, useShouldInterceptRequest: true,
    isInspectable: kDebugMode,
  ),
  shouldOverrideUrlLoading: (_, __) async => NavigationActionPolicy.CANCEL,
  shouldInterceptRequest: (_, req) async =>
      _isSandboxOrBlob(req.url) ? null : _forbiddenResponse,
  onWebViewCreated: (c) => c.addWebMessageListener(WebMessageListener(
    jsObjectName: 'octoSandbox',
    allowedOriginRules: {'https://provider-sandbox.invalid'},
    onPostMessage: (msg, origin, isMainFrame, reply) => _onFrame(msg?.data),
  )),
)
```

Frames to JS: `controller.evaluateJavascript(source: 'window.__sandboxReceive(${jsString(jsonEncode(frame))})')`, where `jsString` JSON-encodes the string a second time and replaces U+2028 and U+2029 with `\u2028` and `\u2029` (Requirement 27.6).

Spike S1 checks three assumptions before anything else is built on them:
1. A Blob-URL worker starts in a document loaded with a base URL, on API 35.
2. `addWebMessageListener` accepts that origin. If not, the fallback is `addJavaScriptHandler` with the same frame format.
3. Whether `shouldInterceptRequest` sees requests from the worker. If not, the removed `fetch` in the worker is the only barrier, which is the vega-app model.

### 15.3 Protocol and limits

Message types are vega-app's `protocol.ts` unchanged.
- Host to sandbox: `invoke{token, moduleCode, exportName?, args, state, timeoutMs}`, `cancel{token}`, `rpc-result{token, id, result? | error?}`.
- Sandbox to host: `ready`, `rpc{token, id, operation, args}`, `result{token, result? | error?, state?}`, `log{level, message}`.

| Limit | Value |
|---|---|
| concurrent invokes | 2 |
| queued invokes | 64; reject beyond that |
| queue wait | 60 s |
| ready timeout | 15 s |
| invoke timeout (sent to the document) | 120 s |
| native backstop | 125 s, then fail the call and reload the WebView |
| module size | 2,000,000 bytes |
| state size | 256,000 bytes |
| idle release | dispose the WebView after 5 min without invokes |

`invoke` completes a Dart `Future` with the decoded result. A cancel token wired to Riverpod's `ref.onDispose` sends `cancel`. State returned with each result is kept in memory per `(author, value)` and not persisted, as in vega-app.

## 16. Host RPC services

`HostRpcRouter.handle(author, value, operation, args)`. Errors return to the sandbox as `rpc-result.error` strings.

### 16.1 fetch

```
validate(url)                          // UrlGuard: http/https, no userinfo, not a private host
await rateLimiter.acquire(url)         // per registrable domain
headers = commonHeaders merged with provider headers (provider wins, case-insensitive)
drop Set-Cookie and Set-Cookie2; reject CR or LF in any header name or value
cookie = jar(author).headerFor(url) merged with the provider Cookie (provider wins per name)
for hop in 0..10:
  res = cronet.send(method, url, headers + cookie, body, followRedirects: false, timeout 30 s)
  store every Set-Cookie of res in jar(author)
  if res.status in {301, 302, 303, 307, 308} and redirect == follow:
    next = resolve(Location against url); validate(next)
    if status == 303, or status in {301, 302} and method != GET: method = GET, body = none
    if next.host != url.host: drop Authorization
    url = next; recompute cookie; continue
  break
read the body up to 32 MiB (abort beyond) and base64 it
return {status, statusText, url, headers: raw pairs plus x-set-cookie copies, bodyBase64}
```

Common headers on Android, from vega-app `providers/headers.ts`: `User-Agent: Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36`, the matching `sec-ch-ua`, `sec-ch-ua-mobile: ?1`, `sec-ch-ua-platform: "Android"`, and `Accept-Language: en-US,en;q=0.9`.

`UrlGuard` ports vega-app@9ccc0c8 `urlGuard.ts` (hostname checks, no DNS lookup), together with its test cases. Registrable domains, used by the rate limiter and the WAF same-site check, come from the bundled public suffix list (`assets/psl/public_suffix_list.dat`) and a small trie matcher in `core/net/psl.dart`.

### 16.2 Cookie jar

One jar per author, persisted in `provider_cookies`. Matching is by domain only, as in vega-app. At most 500 cookies per author (oldest evicted). Session cookies expire 12 h after creation; `Max-Age` and `Expires` are honoured. `getCookies(url)` returns `{name: value}`.

### 16.3 kv, crypto, getBaseUrl

- **kv**: rows in `provider_kv`. Keys up to 256 characters, JSON values up to 1,000,000 characters. `get` returns the parsed JSON, or the raw string if it does not parse. `set` with `undefined` arrives as a missing value and deletes the key.
- **crypto**: `digestStringAsync(algorithm, data, {encoding})` with `package:crypto` (MD5, SHA-1, SHA-256, SHA-384, SHA-512), hex or base64 output, input up to 5 MiB. `getRandomBytesAsync(n)` with `Random.secure()`, 1 to 1024 bytes, returned as base64.
- **getBaseUrl**: returns the user's override for that value (Settings > Providers > provider > base URL override), or `''`.

### 16.4 openWebView (WAF)

`WafCoordinator.open(author, url, options)`:

1. Validate the URL. Coalesce concurrent requests per `author|host`.
2. If `waitForCookie` is already in the jar and `force` is false, return `{data: '', cookies, cookieMap, userAgent, url, cookie}` at once.
3. Fail with `WAF_NOT_ALLOWED` if no user-started screen is in the foreground, for example when the call came from a background update or prefetch.
4. Show a consent sheet ("<host> needs a browser check. Open it?"). Declining fails with `WAF_DIALOG_CANCELLED`.
5. Open `WafSheet`: a Mochy `PopupSheet` holding an `InAppWebView` with the user agent from `options.headers['User-Agent']` or the common UA, `options.headers` on the first request, a host label and a close button. Inject a script that posts `document.documentElement.outerHTML` after each load. Poll `CookieManager.getCookies(url)` every 500 ms for `waitForCookie`. Close on success, on `timeoutMs`, or when the user closes it.
6. Copy the WebView's cookies for that site into the author's jar, delete them from the WebView cookie store, and return the page HTML and the cookies.
7. While the sheet is open, the Watch search deadline for that provider is paused (Requirement 22.3).

## 17. ProviderManager and result shapes

```dart
class ProviderManager {
  Future<List<Catalog>> catalog(ProviderRef p);   // catalog module, no export name -> exports.catalog
  Future<List<Catalog>> genres(ProviderRef p);    // exports.genres
  Future<List<Post>> posts(ProviderRef p, String filter, int page);
  Future<List<Post>> search(ProviderRef p, String query, int page);
  Future<Info> meta(ProviderRef p, String link);
  Future<List<EpisodeLink>> episodes(ProviderRef p, String url);
  Future<List<Stream>> streams(ProviderRef p, String link, String type, {bool forDownload = false});
  Future<List<SettingsField>> settingsSchema(ProviderRef p);
  Future<void> settingsAction(ProviderRef p, String key);
}
```

Validation ports the zod schemas in vega-providers `tests/test-providers.js`, extended with `drm` and `skip` from `providers/types.ts`:

| Shape | Required | Optional |
|---|---|---|
| Post | title, link, image (non-empty strings) | tag, cornerTag, provider, aspectRatio (number or "w/h" string), borderRadius |
| Info | title, type (non-empty), linkList (array) | image, poster, logo, synopsis, imdbId, tmdbId, tags[], cast[], rating, quickDownload, webUrl |
| Link | title | quality, episodesLink, directLinks[{title, link, type?, description?, image?, skip?[]}] |
| EpisodeLink | title, link | description, image, skip[] |
| Stream | server, link, type (non-empty) | quality, tag, tags[], subtitles[{title, language, type, uri}], headers (string map), drm, skip[{title?, from, to}] |

Invalid list items are dropped and logged with the provider and field. An Info that fails its required fields fails the call. DRM validation follows vega-app@9ccc0c8 `player/streamDrm.ts` (Requirement 20.4). `streams()` adds jar cookies (Requirement 20.6) and drops DRM streams when `forDownload` is true.

`ProviderRef{author, value, version}`. Module code is read from disk once per version per session and kept in an LRU of 20 modules.

## 18. Watch features

- **Watch home** (a Riverpod provider kept alive for 5 min): `catalog` gives the rows; `posts(filter, 1)` runs through a pool of 2. The first row's first 6 posts feed the hero. Posts carry no IMDb ids, so the hero shows Cinemeta logos only for items whose details were opened before and cached.
- **Cinemeta**: `GET https://v3-cinemeta.strem.io/meta/{movie|series}/{imdbId}.json` returns `meta{name, logo, background, poster, description, releaseInfo, imdbRating, genres, cast, videos[{season, episode, name, thumbnail, overview, released}]}`. Cached 1 h in memory and 24 h on disk. Used for the details backdrop, title logo, cast and episode thumbnails when the provider has none.
- **Watch search**: a `SearchSession` runs providers through a pool of 2. Each has a 25 s deadline, implemented as a pausable timer that pauses while `WafCoordinator` shows UI for that author. Results stream to the UI as `Map<ProviderRef, AsyncValue<List<Post>>>`.
- **Details**: `meta()`, then Cinemeta when there is an `imdbId`. The accent colour comes from the backdrop with the section 6 extraction. Seasons come from `linkList`; `episodes()` runs when a season is first selected.
- **Identity**: a Watch item is `(author, value, link)`. Progress keys are the stream-level link (a movie's direct link or an episode link), as vega-app does with `watchProgressStorage.getProgress(link)`.

## 19. Video playback

### 19.1 Source mapping

| Stream.type | BetterPlayerVideoFormat |
|---|---|
| `m3u8` | hls |
| `mpd` (also accept `dash`) | dash |
| anything else (`mp4`, `mkv`, `webm`, ...) | other (progressive) |

```dart
BetterPlayerDataSource(
  BetterPlayerDataSourceType.network, stream.link,
  videoFormat: mapType(stream.type),
  headers: stream.headers,                 // already includes the jar Cookie (20.6)
  subtitles: [for (final s in stream.subtitles)
    BetterPlayerSubtitlesSource(type: BetterPlayerSubtitlesSourceType.network, name: s.title, urls: [s.uri])],
  drmConfiguration: mapDrm(stream.drm),    // M2 clearkey, M3 widevine
  cacheConfiguration: const BetterPlayerCacheConfiguration(useCache: false),
)
```

DRM mapping:
- `clearkey`: `BetterPlayerDrmConfiguration(drmType: clearKey, clearKey: jwk)`, where `jwk = {"keys": [{"kty": "oct", "kid": b64url(hex(kid)), "k": b64url(hex(key))}, ...], "type": "temporary"}`. This is the same JWK that vega-app builds (`streamDrm.ts`).
- `widevine` [M3]: `drmType: widevine, licenseUrl: licenseServer, headers: drm.headers`.
- `playready` and `fairplay` are rejected on Android with a clear message.

TTML subtitles are converted to VTT in Dart before loading, because better_player_plus parses SRT and VTT.

Spike S3 must prove, on the reference device and while just_audio still works: HLS with request headers, a progressive MKV, an SRT sidecar, and the Axinom ClearKey DASH test vector.

### 19.2 Session

`VideoSession` holds the stream list, the current index, the retry budget and the progress writer.

```
start(streams): index = the server remembered for this provider, else 0; open(index)
onError(e):
  if e is network, IO or decoder, the stream was not retried yet, and budget remains:
    mark retried; reopen the same stream at the position
  else: index++; open(index) at the position, or show "No working server" with the list
after 60 s of clean playback: reset the budget
every 5 s and on dispose: write watch_progress(link, position, duration)
resume: if saved position > 5 s and < 85%: seek before play
skip intervals [M2]: merge the episode, stream and directLink skip lists;
                     show "Skip <title or Intro>" while from <= t < to
end of episode [M2]: show the next-episode card with a 10 s countdown
```

Controls are Octo widgets over `BetterPlayer` with `showControls: false`. They reuse the Mochy seek bar, transport glyphs, glass pills and top toast. Brightness uses screen_brightness and volume uses flutter_volume_controller, both drawn in the Mochy volume bar style. `wakelock_plus` keeps the screen on. Opening the player pauses `OctoAudioHandler`.

## 20. Settings and preferences

Stored with `SharedPreferencesAsync` under typed keys (`core/storage/prefs.dart`). Defaults follow Mochy where Mochy has the same setting.

| Group | Setting | Default |
|---|---|---|
| Appearance | Pure black | off |
| | Blur | on |
| | Blur quality | device default (section 6.3) |
| | Blur strength | 25 |
| | Element blur (lyrics, titles) | on |
| | Progressive bar blur [M3] | on |
| | Animation speed | 1.0 |
| | Cover corner radius | 6dp lists, 12dp grids |
| | Grid size | big |
| | Default tab | Home |
| Player and audio | Player style | Flagship (M1 ships Flagship-lite) |
| | Player background | cover gradient |
| | Audio quality | auto |
| | Data saver / mobile data only | off / on |
| | Normalization | on |
| | Skip silence | off |
| | Persistent queue | on |
| | Infinite queue | on |
| | Don't skip on failure | off |
| | Remember shuffle and repeat | on |
| | Stop when the app is swiped away | off |
| | Crossfade [M3] | off, 5 s |
| Lyrics | Show lyrics in player | off |
| | Provider order and switches | section 11.1 |
| | Alignment | start |
| | Text size / line spacing | 32sp / 1.25 |
| Content | Content language / country | device |
| | Hide explicit | off |
| | Hide video songs | off |
| | Hide shorts | on |
| | Watch: preferred quality | auto |
| | Watch: subtitles on by default | off |
| | Watch: skip intros automatically [M2] | off |
| Providers | Sources, installed providers, update check, auto-update | auto-update off |
| Storage | Image cache max | 512 MB |
| | Download quality [M2] | high |
| | Offline mode [M2] | off |
| Privacy | Pause listen history | off |
| | Pause search history | off |
| Diagnostics | Playback log, provider log, export | |
| About | Version, licenses, disclaimer | |

## 21. Error handling

```dart
sealed class OctoFailure { const OctoFailure(); }
// network
final class NoConnection extends OctoFailure { ... }
final class Timeout extends OctoFailure { ... }
final class HttpStatus extends OctoFailure { final int code; final String host; ... }
// music
final class RateLimited ...; final class BotCheck ...; final class PremiumOnly ...;
final class Restricted ...; final class StreamUnavailable { final List<String> attempts; }
// watch
final class ProviderError { final ProviderRef p; final String op, message; }
final class ProviderInvalidResult { final ProviderRef p; final String op, detail; }
final class SandboxTimeout ...; final class SandboxUnavailable ...;
final class WafCancelled ...; final class WafNotAllowed ...;
final class VersionMismatch ...; final class AccessDenied ...; final class SourceRateLimited ...;
// video
final class NoWorkingServer ...; final class DrmUnsupported { final String type; }
```

Where failures appear:
- Transient failures: `TopToast` in the error colour #EE5A52.
- Page loads: an inline error with retry, in the page's own layout.
- Playback: a toast, plus an entry in the playback log.
- Provider failures: per-row or per-provider error rows.

Every failure has a plain-English message in the ARB file and a stable code for logs.

## 22. Security model

| Threat | Mitigation |
|---|---|
| Provider JS reads app data or another provider's data | worker per call, no ambient capabilities, kv and cookies scoped by author, state scoped by (author, value), JSON-only results |
| Provider JS reaches the LAN or localhost (SSRF) | UrlGuard on every redirect hop. DNS rebinding is not covered (same as vega-app): residual risk. |
| Provider JS spins forever or floods requests | 120 s timeout with worker terminate, 125 s backstop, rate limiter, 64-call queue cap |
| Malicious page in the WAF sheet | consent first; the sheet shows the host; cookies go only to the requesting author's jar; that page gets no JS bridge beyond the outerHTML post |
| Provider links that open intents (`intent://`, `market://`, `javascript:`) | `isSafeExternalUrl` allows only http and https |
| Header injection | CR/LF rejected; Set-Cookie request headers dropped |
| Frame injection into the sandbox document | double JSON encoding; U+2028 and U+2029 escaped |
| Tampered module from a CDN | version stamp check and size cap; modules run sandboxed anyway. Vega has no signatures, so neither does Octo. |
| Token leak | source tokens in flutter_secure_storage, sent only inside the source folder over https, redacted from logs |
| Secrets in logs | `Redactor` strips `Cookie`, `Authorization`, `pot=`, `sig=`, `key=`, DRM `clearKeys` and license query strings |

Content policy: Octo ships with no sources, providers or links. Users add sources themselves. The About page carries the disclaimer in Requirement 31.5.

## 23. Performance plan

**Reference device**, connected over adb on 2026-11-14: Nothing / CMF model A001, MediaTek MT6878 (Dimensity 7300 class), Android 15 (API 35), 1080x2392 px at 420 dpi (DPR 2.625), 120 Hz, no media performance class, so blur quality defaults to LOW.

| Area | Budget or tactic |
|---|---|
| Frame time | 95% of frames under 8.3 ms (build + raster) at 120 Hz in profile mode while scrolling Home with both pills (Requirement 28.1). Measured from `FrameTiming` in a patrol test, or a `flutter drive --profile` timeline summary. |
| Glass | one `BackdropGroup`; `RepaintBoundary` around scrolling content and around animated lyric lines; no `Opacity` widgets over glass (colour alpha instead) |
| Images | cached_network_image with `memCacheWidth` = displayed width x DPR; thumbnails requested at that size |
| Lists | `ListView.builder` / `SliverList` everywhere; home rows build lazily |
| Colour extraction | 200x200 decode, Celebi quantize to 128 colours, Score, all in `Isolate.run`; memoized per image URL |
| Startup | deferred: sandbox WebView, resolver warm-up, update check. First frame uses cached home data. drift runs in a background isolate (`drift_flutter`). |
| Memory | sandbox WebView released after 5 idle minutes; video controller disposed on exit; image cache caps (Requirement 28.5) |

## 24. Testing strategy

| Layer | What | Tool |
|---|---|---|
| Unit | InnerTube parsers (recorded fixtures), continuation helpers, format ranking, probe decision, URL cache expiry, QueueController (shuffle, repeat, window), LRC and TTML parsers, lyrics best pick, source parsing (vega-app's cases), version stamps and numeric compare, UrlGuard (vega-app's cases), redirect walker (fake client), cookie jar, rate limiter (fake clock), PSL matcher, kv limits, DRM validator, result validators, JWK conversion, spring and tween conversion, superellipse path | `flutter test`, mocktail |
| Widget | nav pill highlight geometry at rest and mid-animation, mini pill swipe thresholds, sheet release physics, lyrics line states, provider settings rendering | `flutter test` with fake clocks |
| Golden | nav pill, mini pill, home cards, album header, Flagship-lite player, lyrics page, Watch details, video controls; fixed images and fonts | alchemist, reviewed side by side with the Mochy screenshots in `.reference/mochy-shots/` |
| Contract | for a chosen provider: catalog, posts, meta, episodes, stream, validated with the section 17 shapes. Runs on a device because the sandbox needs a WebView. Default target: Internet Archive. | patrol, `integration_test/provider_contract_test.dart --dart-define=PROVIDER=internetArchive` |
| Integration | play a song for 60 s and check the position; open the player, lyrics and queue; download and play offline [M2]; add a source, install Internet Archive, open a film, play 30 s, reopen and check resume | patrol on the reference device |
| Database | schema snapshots and migration tests | drift_dev `schema verify` |
| Regression | every bug fix adds a test that fails before the fix | |

Network-dependent tests are tagged `@Tags(['network'])` and excluded from the default run. Fixtures are re-recorded with `dart run tool/fixtures/record.dart`.

## 25. Risks and open questions

| Risk | Impact | Mitigation |
|---|---|---|
| YouTube changes client versions, or starts requiring a PoToken for VISIONOS | music stops playing | one-file client table; the probe catches cut-offs; the playback log shows which client failed; M3 adds PoToken and deciphering; youtube_explode_dart fallback |
| Media3 1.4.1 vs 1.11.1 clash | build failure or runtime crash | spike S3 first; fallback: our own Media3 video plugin |
| flutter_inappwebview's latest stable is from 2024-10 (6.2 is still beta) | WebView bugs on new Android versions | pin 6.1.5; spike S1 on API 35; `SandboxHost` sits behind an interface so webview_flutter 4.14.1 can replace it (it has no headless mode, so it would need an offstage 1x1 widget) |
| Glass blur cost on mid-range GPUs | jank | LOW default on the reference device, BackdropGroup, measured in spike S4 |
| Providers rely on vega-app behaviour we did not reproduce | some providers fail | contract test, provider log, behaviour taken from 9ccc0c8 and compared against the HEAD behaviour described in this research (no HEAD code copied) |
| GPL-3.0 vs PolyForm Noncommercial | license violation | only 9ccc0c8 code; NOTICE entries; review in task 0.6 |
| better_player_plus maintenance | video regressions | `VideoEngine` interface; spike S3 |

Open questions for the user (defaults in brackets):

1. App name and applicationId [Octo, `com.octo.app`].
2. Five tabs, or a Music/Watch mode switch [five tabs].
3. Upgrade Flutter to 3.47.9 now [yes].
4. GitHub repository name, and whether to push [none yet; nothing is pushed until asked].
5. Should Watch rows also appear on the music Home [no].
