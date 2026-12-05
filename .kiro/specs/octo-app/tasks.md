# Implementation plan: Octo

Each task lists the requirements it covers and how it is verified. "Verify" means run it: `flutter analyze`, `flutter test`, and where stated a debug build on the reference device (CMF A001) with screenshots compared against `.reference/mochy-shots/`.

Toolchain note: development starts on the installed Flutter 3.44.8 / Dart 3.12.2, letting pub pick versions that support it. Moving to Flutter 3.47.9 (design D1) is task 0.7 and needs the user's go-ahead, because it changes `C:\flutter`.

## Status (2026-11-15)

A tick means the code is written, `flutter analyze` is clean and its tests pass (520 offline tests in all). Device checks still open on ticked tasks: onboarding end to end, a song playing past 60 s with lock-screen controls, Internet Archive install and playback in the sandbox, and the WebView `ready` frame. Design changes made while building are in design.md section 2.1. Spikes 0.3 and 0.4 stay open until their device exits pass; 0.5 is deferred with better_player_plus (video_player is used for M1, no DRM). 0.6 has frame timings (0 to 5% slow frames on the reference phone) but no side-by-side sigma comparison with Mochy yet.

## Phase 0: foundation and spikes

- [x] 0.1 Create the Flutter project (`--org com.octo`, Android only), set applicationId `com.octo.app`, minSdk 26, app label "Octo", `.gitignore` with `.reference/`
  - _Requirements: A4, A5_
  - Verify: `flutter build apk --debug` succeeds and installs.
- [x] 0.2 Logo assets: launcher icon (adaptive, from the user's logo), in-app tile image, white mark mask for the nav tab; animated logo intro
  - _Requirements: A10, 1.4_
  - Verify: launcher icon on the device; intro plays once on cold start; screenshot.
- [ ] 0.3 Spike S1: sandbox in `HeadlessInAppWebView` runs Internet Archive `catalog`, `getPosts`, `getMeta`, `getStream` with host `fetch` over RPC
  - _Requirements: 18, 19.1-19.5_
  - Exit: a stream URL is returned on device; Blob worker, WebMessageListener and request interception behaviour recorded in design.md 15.2.
- [ ] 0.4 Spike S2: InnerTube VISIONOS player call from Dart, format ranking, last-byte probe, full song plays in just_audio with headers
  - _Requirements: 13.1-13.4_
  - Exit: a 3+ minute song plays past 1 minute on device.
- [ ] 0.5 Spike S3: just_audio and better_player_plus together on Media3 1.11.1: audio, HLS with headers, MKV, SRT, Axinom ClearKey DASH
  - _Requirements: 24.2, 24.3, 24.10, D11_
  - Exit: all five play; otherwise switch to the fallback in D11.
- [ ] 0.6 Spike S4: glass fidelity and cost: nav and mini pill over a scrolling grid, BackdropGroup, sigma formula vs a Mochy capture on the same phone
  - _Requirements: 2, 28.1_
  - Exit: frame timings recorded; sigma constant confirmed or corrected.
- [ ] 0.7 Upgrade Flutter to 3.47.9 after user approval; re-run all tests
  - _Requirements: D1_
- [x] 0.8 LICENSE (GPL-3.0-or-later), NOTICE (Mochy, vega-app@9ccc0c8 Apache-2.0, Inter OFL, PSL MPL-2.0)
  - _Requirements: 31_

## Phase 1: M1 Core

### 1. Design system
- [x] 1.1 Tokens, `OctoTheme`, Inter type scale with -0.05em tracking
  - _Requirements: 1.1, 1.2_ ; Verify: golden of a type specimen.
- [x] 1.2 Motion: spring/tween conversion, `OctoMotion` speed scale, animations-off handling
  - _Requirements: 1.4, 1.5_ ; Verify: unit tests for conversion and scaling.
- [x] 1.3 `ChromeGlass` (blur sigma formula, tint, grain from ported java.util.Random, hairline, shadow, accent wash) and blur quality default via method channel
  - _Requirements: 2_ ; Verify: golden with blur off; device screenshot with blur on.
- [x] 1.4 `SmoothCornerBorder`, `PressBounce`, `Press3D`, `RoundedHighlight`, bones and shimmer
  - _Requirements: 1.3_ ; Verify: path unit test, widget tests.
- [x] 1.5 Icon conversion tool and icon set
  - _Requirements: 1.7_ ; Verify: converted SVGs render in a golden.

### 2. Shell
- [x] 2.1 go_router `StatefulShellRoute` with five branches, tab slide transition, back handling
  - _Requirements: 3.4, 3.5, 3.7, 3.9, 5.8_
- [x] 2.2 Nav pill with lead/trail spring highlight, icon cross-fade, press bounce, search double tap, scroll-to-top
  - _Requirements: 3.1-3.6_ ; Verify: widget test of highlight geometry mid-animation; device check.
- [x] 2.3 Top toast and popup sheet hosts
  - _Requirements: 12.5, 21_

### 3. Music data
- [x] 3.1 InnerTube transport, clients table, context, visitor data
  - _Requirements: 13.1_ ; Verify: unit tests with a fake HTTP client; one network test.
- [x] 3.2 Renderer parsers and models; fixture recorder; fixtures for home, search, album, artist, playlist, next
  - _Requirements: 9, 10, 11_ ; Verify: fixture tests.
- [x] 3.3 MusicRepository: home with continuation, search summary and filters, suggestions, album, artist, playlist, next, related
  - _Requirements: 9.2, 10.1-10.3, 11.4_
- [x] 3.4 StreamResolver: walk, ranking, probe, URL cache, stream headers, failure classes, playback log
  - _Requirements: 13.1-13.7, 30.1_ ; Verify: ranking and probe unit tests; device playback.

### 4. Watch host
- [x] 4.1 Source parsing and paths (port vega-app@9ccc0c8 helpers and their cases), secure token storage
  - _Requirements: 16.1-16.3, 27.4_
- [x] 4.2 Manifest fetch and cache, provider list with type filter
  - _Requirements: 16.4-16.6_
- [x] 4.3 Module store: install, stamps, size cap, update job, uninstall
  - _Requirements: 17_
- [x] 4.4 Sandbox runtime build (`tool/sandbox`, derived from 9ccc0c8, bridge swap) and `SandboxHost` with limits and cancellation
  - _Requirements: 18, 27.6, 31.2_ ; Verify: device test that a `while(true){}` provider times out and the next call works.
- [x] 4.5 Host RPC: UrlGuard, PSL, rate limiter, cookie jar, fetch with redirect walk, kv, crypto, getBaseUrl, getCookies
  - _Requirements: 19.1-19.11_ ; Verify: unit tests ported from vega-app cases.
- [x] 4.6 WAF coordinator and sheet with consent
  - _Requirements: 19.12, 19.13, 27.7_
- [x] 4.7 ProviderManager with validators, DRM validator, jar cookies on streams; provider log
  - _Requirements: 20, 30.2_ ; Verify: contract test against Internet Archive on device.

### 5. Playback
- [x] 5.1 QueueController (pure Dart): shuffle, repeat, window, duplicate guard, infinite queue, persistence
  - _Requirements: 7_ ; Verify: unit tests.
- [x] 5.2 OctoAudioHandler with PlayerWindow, focus, noisy, normalization, skip silence, error policy, ListenTracker
  - _Requirements: 12.1-12.6, 14.2_ ; Verify: device test plays to 60 s; lock screen controls.
- [x] 5.3 VideoSession: source and DRM mapping, subtitles, track pickers, retry and switch, resume, external player
  - _Requirements: 24.1-24.8, 24.12_

### 6. Music UI
- [x] 6.1 Mini pill: layout, glyph swap, swipe skip, press tilt, dismiss
  - _Requirements: 4_
- [x] 6.2 Player sheet controller and MorphingCover; Flagship-lite player; seek bar; transport; card stack; cover gradient background
  - _Requirements: 5, 6.1-6.7, 6.10_
- [x] 6.3 Queue page
  - _Requirements: 7.1, 7.2_
- [x] 6.4 Lyrics service and lyrics page (line states, blur stages, word sweep, tap seek, interlude dots, offset)
  - _Requirements: 8.1-8.10_
- [x] 6.5 Home (hero carousel, chips, sections, bones, top glow, offline)
  - _Requirements: 9_
- [x] 6.6 Search (Music/Watch switch, suggestions, summary, filters, history)
  - _Requirements: 10, 22_
- [x] 6.7 Album, artist, playlist pages with collapsing bar and accent wash
  - _Requirements: 11, 2.7_
- [x] 6.8 Library: liked, history, continue watching, watchlist, chips, search
  - _Requirements: 14.1-14.3, 14.6, 14.7_

### 7. Watch UI
- [x] 7.1 Providers settings: sources, list, install, update badges
  - _Requirements: 16, 17_
- [x] 7.2 Watch home: provider chips, hero, rows, see-all grid, genres, empty state
  - _Requirements: 21_
- [x] 7.3 Watch details: Cinemeta, seasons, episodes, progress, watchlist
  - _Requirements: 23_
- [x] 7.4 Video player controls in Mochy style, gestures, server/subtitle/audio/speed pills
  - _Requirements: 24.6-24.8_

### 8. App-wide
- [x] 8.1 Settings root (Mochy page) and M1 setting groups
  - _Requirements: 26.1-26.4_
- [x] 8.2 Diagnostics page and export with redaction
  - _Requirements: 30, 27.3_
- [x] 8.3 About page, licenses, disclaimer
  - _Requirements: 31.4, 31.5_
- [ ] 8.4 Accessibility pass (labels, 48dp targets, 1.3 text scale) and ARB strings
  - _Requirements: 29_
- [ ] 8.5 Performance pass on the reference device
  - _Requirements: 28_

## Phase 2: M2 Library and offline
- [ ] 9.1 Local playlists, saved albums, followed artists. _Requirements: 14.4, 14.5_
- [ ] 9.2 Downloads and offline mode, storage page. _Requirements: 15.1-15.4_
- [ ] 9.3 ClearKey playback. _Requirements: 24.10_
- [ ] 9.4 Provider settings UI. _Requirements: 25_
- [ ] 9.5 Skip intervals and auto-next. _Requirements: 24.9_
- [ ] 9.6 Sleep timer, speed and pitch, like burst, Classic style. _Requirements: 12.7, 6.8_
- [ ] 9.7 Full settings set. _Requirements: 26.3_

## Phase 3: M3 Parity
- [ ] 10.1 PoToken and deciphering behind interfaces. _Requirements: 13.8_
- [ ] 10.2 Progressive bar blur and Ambient background shaders. _Requirements: 6.9_
- [ ] 10.3 Letter-motion lyrics and bloom shader. _Requirements: 8.11_
- [ ] 10.4 Poster, Timeline, Lyrics-stage styles. _Requirements: 6.9_
- [ ] 10.5 Crossfade and equalizer. _Requirements: 12.8_
- [ ] 10.6 Android Auto. _Requirements: 12.9_
- [ ] 10.7 Widevine and PiP. _Requirements: 24.11_
- [ ] 10.8 Video downloads. _Requirements: 15.5_
- [ ] 10.9 Settings search. _Requirements: 26.5_
