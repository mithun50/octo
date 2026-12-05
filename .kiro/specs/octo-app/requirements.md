# Requirements: Octo

## Introduction

Octo is an Android-first Flutter app with two halves that share one design system:

- **Music**: a YouTube Music based player modelled on Mochy Music (search, browse, play, synced lyrics, library, downloads).
- **Watch**: a host that runs Vega providers (JavaScript scraper modules from a source the user adds) to browse, search, open details and play video streams.

The whole app, including the Watch half, uses Mochy's visual language: dark only, frosted floating chrome, a 64dp nav pill, a 64dp mini pill, Inter SemiBold with tight tracking, spring-driven motion. Exact values live in [ui-reference.md](ui-reference.md); the architecture lives in [design.md](design.md); the build order lives in [tasks.md](tasks.md).

### Sources studied

| Repo | Ref | Date | Notes |
|---|---|---|---|
| realidkroo/Mochy-Music | `eafbbe6` (release 8.4.1) | 2026-11-14 | Kotlin/Compose, GPL-3.0 |
| Zenda-Cross/vega-providers | `745da4f` | 2026-11-14 | 66 manifest entries, no LICENSE file (package.json says ISC) |
| vega-org/vega-app | `2747241` (HEAD) and `9ccc0c8` | 2026-11-14 / 2026-10-02 | PolyForm Noncommercial after `9ccc0c8`; Apache-2.0 up to and including `9ccc0c8` |

### Milestones

| Milestone | Contents |
|---|---|
| **M1 Core** | Design system, shell, nav pill, mini pill, player sheet, Flagship-lite player, line and word-sweep lyrics, music home/search/album/artist/playlist, YouTube stream resolution (no PoToken), likes and history, Vega sources/install/update, sandbox, host services, Watch home/search/details/episodes, video playback (HLS/DASH/progressive, headers, subtitles, server fallback, resume), basic settings, diagnostics, licensing |
| **M2 Library and offline** | Local playlists, saved albums/artists, song downloads, offline mode, ClearKey DRM, provider settings UI, skip intervals and auto-next, sleep timer, speed, like burst, Classic player style, full settings |
| **M3 Parity** | PoToken and n-transform fallbacks, progressive blur shader, Ambient background shader, letter-motion lyrics with bloom, Poster/Timeline/Lyrics-stage styles, crossfade, equalizer, Android Auto, Widevine, picture-in-picture, video downloads, recap, settings search |

Each requirement below is tagged with the milestone it ships in. Criteria tagged with a later milestone than their parent ship in that later milestone.

### Assumptions (decided because the previous round's questions were not answered; any of these can be changed)

- **A1** Build M1 first, in the order in tasks.md.
- **A2** Providers run in a headless Android WebView, one Web Worker per call (the vega-app model).
- **A3** Five tabs in the nav pill: Home, Watch, Search, Library, Settings. Search has a Music / Watch switch.
- **A4** Android only through M3. minSdk 26, targetSdk 36. Platform code sits behind interfaces so iOS can follow.
- **A5** App name "Octo", applicationId `com.octo.app` (placeholder until the user picks one).
- **A6** License GPL-3.0-or-later, because the music half ports Mochy (GPL-3.0) code and constants.
- **A7** Flutter is upgraded from 3.44.8 (Dart 3.12.2) to 3.47.9 (Dart 3.13.7). Several chosen packages need Dart 3.13. This changes `C:\flutter` and needs the user's go-ahead.
- **A8** The app bundles no providers and no default source. The user adds a source. Development and automated tests use the Internet Archive provider (public-domain films).
- **A9** No account sign-in (YouTube, Spotify, Last.fm, Discord) before M3.
- **A10** The app has its own brand: an Octo logo replaces the Mochy logo in the Settings tab and the home header. Layout, motion and component design follow Mochy.

### Non-goals

iOS, desktop and TV builds; Mochy's module system (zip, APK and web modules, liquid glass, look modules); casting; torrent playback; crossmix beat matching; Spotify, Apple Music and Tidal import; Discord status; the iPod, Turntable, Bedside and Full-video player styles; floating lyrics bubble; car app service.

### Glossary

- **Chrome glass**: the frosted surface behind the nav pill and the mini pill.
- **Nav pill**: the floating 64dp stadium navigation bar.
- **Mini pill**: the collapsed player, a 64dp rounded rectangle above the nav pill.
- **Player sheet**: the full-screen player that the mini pill morphs into.
- **InnerTube**: YouTube's internal JSON API at `music.youtube.com/youtubei/v1/`.
- **Client**: an InnerTube client identity (name, version, user agent, device fields), for example `WEB_REMIX` or `VISIONOS`.
- **Client walk**: trying clients in a fixed order until one returns a stream URL that serves the whole file.
- **Source**: a URL or shorthand that points to a Vega `manifest.json` and its `dist/` folder.
- **Provider**: one manifest entry (`value`, `version`, ...) plus its JS modules `catalog`, `posts`, `meta`, `stream`, optional `episodes`, `settings`.
- **Author**: the identity of a source (`host + folder`, or the GitHub user). Cookies, key-value data and state are scoped per author.
- **Sandbox**: the headless WebView document plus the per-call Worker in which provider code runs.
- **Host RPC**: a request from provider code to the app (`fetch`, `kvGet`, `openWebView`, ...).
- **Watch item**: a provider post or detail page, keyed by `(author, provider value, link)`.

---

## Requirement 1: Design system foundation [M1]

**User story:** As a user, I want Octo to look and move like Mochy Music, so that it feels like one polished app.

#### Acceptance criteria

1. THE app SHALL render in dark mode only, with the color scheme in ui-reference.md section 1 (background and surface #000000, primary #E0E0E0, surfaceVariant #1A1A1A).
2. THE app SHALL use Inter for all UI text, with every style at weight 600 and letter spacing -0.05em, using the type scale in ui-reference.md section 1.
3. THE app SHALL draw covers, cards and rows with the corner radii in ui-reference.md, and SHALL provide a superellipse (exponent 4) shape for surfaces that Mochy draws with `SmoothCornerShape`.
4. THE app SHALL drive every animation from a single motion scale with steps 0.5, 0.75, 1, 1.25, 1.5, 1.75 and 2. WHEN the user turns animations off, or the system animator scale is 0, THE app SHALL jump every animation to its end state.
5. THE app SHALL convert Compose springs to Flutter springs with the same damping ratio and stiffness at mass 1, and Compose tweens to Flutter curves with the same cubic control points.
6. THE app SHALL offer a "pure black" option that makes the chrome glass foundation black instead of #131313.
7. WHERE the design shows icon-only controls, THE app SHALL use the Mochy SVG and vector icons converted to SVG, except the brand mark (A10).

## Requirement 2: Frosted chrome glass [M1]

**User story:** As a user, I want the nav pill and mini pill to look like frosted dark glass over the content, so that content stays visible behind them.

#### Acceptance criteria

1. THE chrome glass SHALL layer, bottom to top: a foundation of #131313, the blurred backdrop, a tint of #131313 at 78% alpha, an optional accent wash, and grain.
2. THE chrome glass SHALL blur the backdrop with the radius-48 blur from ui-reference.md section 2, converted to a Flutter sigma.
3. WHILE blur quality is HIGH, THE chrome glass SHALL draw a 64px grain tile at 3.5% alpha. WHILE blur quality is LOW, THE chrome glass SHALL omit the grain.
4. THE chrome glass SHALL draw a 2 physical pixel hairline of white at 5% just inside its edge, and a shadow of black at 12% with 6.3dp radius and 2dp spread.
5. WHEN blur is disabled in settings, THE chrome glass SHALL draw the foundation and tint only, keeping the hairline and shadow.
6. ON first launch THE app SHALL choose blur quality HIGH on devices with media performance class 31 or higher, or one of the SoCs listed in ui-reference.md section 2, and LOW otherwise. THE user SHALL be able to change it.
7. WHEN a page with an accent color (album, playlist, artist, watch details) is on screen, THE chrome glass SHALL wash that color over itself at 55% alpha, easing in and out over 500 ms and keeping the hue while fading out.
8. THE nav pill and mini pill SHALL share one backdrop capture (one BackdropGroup) so that two glass surfaces cost one capture.

## Requirement 3: Navigation pill and tab shell [M1]

**User story:** As a user, I want a floating tab bar that remembers where I was in each tab, so that I can move around quickly.

#### Acceptance criteria

1. THE nav pill SHALL be 64dp tall, stadium shaped, inset 24dp horizontally and 8dp vertically from the bottom safe area, and SHALL show the tabs Home, Watch, Search, Library and Settings with no text labels.
2. THE nav pill SHALL show one highlight (white at 10%) behind the selected tab, inset 8dp, with a 4dp gap between slots. WHEN the selection changes, THE leading edge SHALL move with spring (0.82, 700) and the trailing edge with spring (0.82, 320), so the highlight stretches toward the new tab.
3. EACH tab SHALL cross-fade its outline icon (alpha 0.7) to its filled icon over 200 ms, and SHALL scale to 0.85 while pressed.
4. WHEN the user taps a different tab, THE app SHALL show that tab's own back stack where the user left it.
5. WHEN the user taps the selected tab on a nested page, THE app SHALL pop to that tab's root. WHEN the user taps the selected tab on its root, THE app SHALL scroll the root to the top.
6. WHEN the user taps Search twice within the system double-tap timeout, THE app SHALL focus the search field and open the keyboard.
7. THE selected tab SHALL be the tab whose root lies under the visible page in the back stack, not the last tab tapped.
8. WHILE the player sheet opens, THE nav pill SHALL slide down off screen in proportion to the sheet's progress.
9. WHEN switching tabs, THE content SHALL slide in by one eighth of the width in the direction of the tab order and fade in over 200 ms.

## Requirement 4: Mini pill [M1]

**User story:** As a listener, I want a compact player above the tabs, so that I can control music from any page.

#### Acceptance criteria

1. WHILE the queue is not empty, THE mini pill SHALL sit directly above the nav pill: 64dp tall, 20dp corner radius, same side insets as the nav pill, chrome glass background.
2. THE mini pill SHALL show 48x48dp artwork 8dp from its start, the title in 14sp/20 weight 600 white, a subtitle "artist - album" in 12sp/16 onSurfaceVariant, each one line with an end fade from 82% to 100% of the width, and 36dp play/pause and next buttons.
3. WHEN the user swipes the mini pill sideways by more than one third of its width, or by more than 50px faster than 2px/ms, or flicks faster than 500dp/s, THE app SHALL skip to the previous (swipe right) or next (swipe left) item. OTHERWISE THE pill SHALL spring back with spring (0.92, 90).
4. WHEN the user drags the mini pill up faster than 300dp/s, or slower but more than 36dp, THE player sheet SHALL open. OTHERWISE it SHALL settle back.
5. WHEN the user drags the mini pill down more than 48dp in total, THE app SHALL stop playback and clear the queue.
6. WHILE pressed, THE mini pill SHALL scale to 0.97 and tilt up to 6 degrees toward the touch point with spring (no bounce, 420).
7. WHEN the play state changes, THE play/pause glyph SHALL swap with fade 160 ms + scale from 0.6 over 220 ms, and fade 120 ms + scale to 0.6 over 160 ms on the way out.

## Requirement 5: Player sheet transitions [M1]

**User story:** As a listener, I want the mini pill to grow smoothly into the full player and back, following my finger.

#### Acceptance criteria

1. THE player sheet SHALL have three anchors: dismissed, collapsed (the mini pill) and expanded.
2. WHILE the user drags the sheet, THE sheet SHALL follow the finger 1:1. WHEN released, THE sheet SHALL settle with a critically damped spring whose angular frequency is max(8.94, release speed / remaining distance), capped at 42, starting from the finger's velocity.
3. WHEN the user flicks down on the open sheet faster than 900dp/s after at least 12dp of travel, THE sheet SHALL collapse.
4. WHEN the user releases the open sheet faster than 300dp/s downward, or slower after more than 36dp downward, THE sheet SHALL collapse; OTHERWISE it SHALL spring back open.
5. WHILE opening, THE pill's corner radius and side insets SHALL interpolate to 0, the artwork SHALL move from its pill slot to its full-player slot, and the hairline and shadow SHALL be gone by progress 0.08.
6. THE player background SHALL scale from 1.10 at progress 0 to 1.0 at progress 1, and the full-player controls SHALL fade in as (progress - 0.25) / 0.60, clamped to 0..1.
7. WHEN opened or closed from code (tap, back button), THE sheet SHALL animate with spring (0.96, 80).
8. THE system back gesture SHALL collapse an open sheet before popping any page.

## Requirement 6: Full player [M1, styles M2/M3]

**User story:** As a listener, I want a large player with artwork, controls, a seek bar and access to queue and lyrics.

#### Acceptance criteria

1. THE Flagship-lite style [M1] SHALL show, top to bottom: a 100x5dp handle, the artwork (squared, 22dp corner), title (bold) and artist (white 70%) with a marquee for long titles, a format badge "CODEC · SAMPLE kHz" outlined pill, like and chevron circular buttons, the seek bar, elapsed and total time, the transport (previous, play/pause, next) and the bottom card stack.
2. THE seek bar SHALL be a 28dp touch target with no thumb, inactive track white at 24%, and SHALL stretch up to 26dp tall with spring (0.45, 420) while dragged; the times SHALL drop 4dp and grow 10% while seeking.
3. THE transport buttons SHALL be sized 0.21 x width clamped to 64..96dp with gaps of 0.09 x width clamped to 22..40dp, using the Mochy transport glyphs.
4. THE bottom card stack SHALL show an "up next" card (54dp tall, 28dp corner) with peeking cards behind it; tapping it SHALL open the queue page and a lyrics button SHALL open the lyrics page.
5. THE player background [M1] SHALL be a gradient from the artwork's two highest-luminance scored colors, plus the blurred artwork, cross-fading over 650 ms when the track changes.
6. WHEN the user long-presses next or previous, THE playback speed SHALL be 2x or 0.5x while held.
7. THE queue and lyrics pages SHALL open with spring (0.82, 230) and close with spring (1.0, 280), with rows sliding in from 120dp plus 26dp per row.
8. [M2] THE app SHALL offer the Classic style and the like burst animation from ui-reference.md section 5.
9. [M3] THE app SHALL offer the Ambient background shader and the Poster, Timeline and Lyrics-stage styles.
10. THE player SHALL respect the pure black setting and SHALL keep text contrast at 4.5:1 or better over any artwork-derived background, darkening background colors whose HSV value exceeds 0.45.

## Requirement 7: Queue [M1]

**User story:** As a listener, I want to see and change what plays next.

#### Acceptance criteria

1. THE queue page SHALL list the queue with the current item highlighted, and SHALL let the user reorder by drag, remove by swipe, and jump to any item by tap.
2. THE app SHALL support "play next", "add to queue", shuffle and repeat (off, all, one) from song rows, menus and the player.
3. WHILE "infinite queue" is on (default on), WHEN fewer than 3 items remain after the current one, THE app SHALL append the next page of the radio or watch-next list for the current queue.
4. WHILE "persistent queue" is on (default on), THE app SHALL restore the queue, index, position, shuffle and repeat on next launch, paused.
5. THE app SHALL not insert a song into the queue twice in a row when the user adds the same song repeatedly (duplicate guard on "add to queue").

## Requirement 8: Lyrics [M1, letter motion M3]

**User story:** As a listener, I want time-synced lyrics that highlight as the song plays.

#### Acceptance criteria

1. THE app SHALL fetch lyrics from BetterLyrics (TTML, word synced), SimpMusic (rich sync), LRCLIB (line synced), KuGou (line synced) and the YouTube Music lyrics tab (plain), in a user-orderable priority with each provider individually switchable.
2. THE app SHALL query enabled providers with a 35 s timeout each, choose the best result (word synced over line synced over plain, matching duration within the provider's tolerance), and cache it per song.
3. THE lyrics page SHALL render lines at 32sp/40 with alpha 1 (active), 0.5 (upcoming), 0.24 (past), 0.38 (other), scale 1.06/0.98/0.93/0.95, easing alpha, scale and color over 600 ms, bold when active.
4. THE active line SHALL sit at 5.5% of the page height (at least 72dp from the top), and SHALL recenter over 950 ms with cubic (0.5, 0.45, 0, 1). WHEN the user scrolls, THE page SHALL stop auto-following and resume 3.5 s after the last touch.
5. WHERE word timing exists, THE active line SHALL show a left-to-right sweep from unsung (alpha 0.58) to sung (alpha 1) with a 26px soft edge.
6. THE lines SHALL blur by distance from the active line (0, 5, 12 px stages, eased over 350 ms) WHILE element blur is on.
7. WHEN the user taps a line, THE player SHALL seek to that line's start time.
8. WHEN a gap between lines is 4000 ms or longer, THE page SHALL show the three interlude dots from ui-reference.md section 6 filling over the gap.
9. THE user SHALL be able to shift lyrics timing per song in 100 ms steps, stored with the song.
10. WHEN no provider returns lyrics, THE page SHALL show a "No lyrics found" state and SHALL not query again for that song until the user asks to refresh.
11. [M3] Word-synced lines SHALL use the letter rise, held-note swell and bloom described in ui-reference.md section 6.

## Requirement 9: Music home [M1]

**User story:** As a listener, I want a home page with recommendations and my recent music.

#### Acceptance criteria

1. THE home page SHALL show a hero carousel 0.6 of the screen height, auto-advancing every 5500 ms with a 1150 ms slide, each page showing a full-bleed image, a "Because you listen to [artist]" style label, a title and a "View" pill.
2. BELOW the hero THE home page SHALL show, in order: mood/genre chips, Recently played (local history), Quick picks, then the YouTube Music home sections, loading further sections by continuation as the user scrolls.
3. Section headers SHALL be labels in white 69% with an 18dp chevron at 55%, and sections SHALL be separated by 34dp.
4. WHILE content loads, THE page SHALL show bones (#D9D9D9 at 22%, 20dp shape, 2000 ms wave) in the final layout.
5. WHEN tapping a mood chip, THE page SHALL load that chip's home variant.
6. WHEN the network is unavailable, THE home page SHALL show local sections only and an offline banner.

## Requirement 10: Music search [M1]

**User story:** As a listener, I want to find songs, albums, artists, playlists and videos.

#### Acceptance criteria

1. WHILE the user types, THE app SHALL show query suggestions and suggested items, debounced by 250 ms.
2. WHEN the user submits, THE app SHALL show the summary page (top result card and shelves) and filter chips Songs, Videos, Albums, Artists, Community playlists, Featured playlists.
3. WHEN a filter is chosen, THE app SHALL list that filter's results and load more by continuation at the end of the list.
4. THE app SHALL keep a search history and SHALL not record new entries WHILE "pause search history" is on.
5. THE Search tab SHALL have a Music / Watch switch at the top; the field, history and suggestions SHALL belong to the selected half.

## Requirement 11: Album, artist and playlist pages [M1]

**User story:** As a listener, I want detail pages for albums, artists and playlists.

#### Acceptance criteria

1. Album and playlist pages SHALL show a header with the cover, a gradient from black 25% to the accent at 70%, title, author, song count, and Play, Shuffle and Radio actions, then the track list.
2. THE top bar SHALL morph from transparent to a 140dp collapsed glass bar over 1000 ms once the header scrolls 48dp, using cubic (0.59, 0.53, 0, 1).
3. Artist pages SHALL show a full-bleed banner, a round artist photo, the name in display style, subscriber and monthly audience text, Play and follow buttons, a "New release" card, Top songs, Albums, Singles, Videos and related artists.
4. Playlist and album track lists SHALL load all pages by continuation and SHALL stop at repeated tokens.
5. EACH track row SHALL show a 48dp cover, title, artists, and a menu with play next, add to queue, like, go to album, go to artist; swiping a row SHALL offer queue and like actions with the colors in ui-reference.md section 8.

## Requirement 12: Music playback engine [M1, extras M2/M3]

**User story:** As a listener, I want reliable background playback with system controls.

#### Acceptance criteria

1. THE app SHALL keep playing with the screen off and the app in the background, with a media notification, lock screen controls and headset button handling.
2. THE app SHALL hold audio focus while playing, pause on permanent loss, pause and resume on transient loss, duck to 20% volume on "may duck" loss, and pause when headphones disconnect.
3. WHILE normalization is on (default on), THE app SHALL apply a loudness gain of -loudnessDb x 100 millibels from the stream's loudness data, clamped to the platform limits.
4. WHILE skip silence is on (default off), THE app SHALL skip silent passages.
5. WHEN a stream fails to load, THE app SHALL show a top toast with a plain reason (no internet, timeout, bot check, premium only, rate limited, unavailable), and SHALL move to the next item unless "don't skip on failure" is on.
6. WHEN 5 consecutive items fail, THE app SHALL stop and show the error rather than walking the whole queue.
7. [M2] THE app SHALL provide a sleep timer (minutes, or end of current song) and playback speed and pitch.
8. [M3] THE app SHALL provide crossfade (auto 5 s, manual 1 to 30 s, off for gapless albums) and a 10-band equalizer.
9. [M3] THE app SHALL expose a browse tree and search to Android Auto.

## Requirement 13: YouTube stream resolution [M1, fallbacks M3]

**User story:** As a listener, I want songs to start fast and play to the end.

#### Acceptance criteria

1. THE resolver SHALL ask the VISIONOS client first, using its own minted visitor id. WHEN VISIONOS returns a bot check, THE resolver SHALL mint a fresh visitor id and ask once more; on a second bot check it SHALL skip VISIONOS for 30 minutes.
2. THE resolver SHALL then walk the fallback clients in the order in design.md section 9, skipping clients that need login while signed out, and [M1] skipping clients whose URLs need a PoToken or n-parameter transform.
3. THE resolver SHALL rank audio formats exactly as in design.md section 9 (direct URL first, YouTube quality label, channels, bitrate, codec, sample rate), with targets LOW 70,000 bps, MEDIUM 135,000 bps, HIGH unlimited, AUTO meaning MEDIUM on metered networks and HIGH otherwise, and data saver forcing LOW.
4. THE resolver SHALL accept a URL only after a ranged GET of its last byte (or a fixed probe offset when the length is unknown) returns 2xx or 206, sending the client's stream headers.
5. THE resolver SHALL cache each resolved URL with its headers until `expiresInSeconds` has passed, and SHALL re-resolve on expiry or on an HTTP 403 during playback, resuming at the same position.
6. THE resolver SHALL store the chosen format (itag, mime, codecs, bitrate, sample rate, content length, loudness) per song.
7. THE resolver SHALL classify failures as rate limited, bot check, premium only, restricted, network or unknown, and SHALL record each client attempt in the playback log.
8. [M3] THE resolver SHALL mint PoTokens with BotGuard in a WebView and solve the n parameter with the player script, enabling WEB_REMIX and the TV clients.

## Requirement 14: Library [M1 likes and history, M2 the rest]

**User story:** As a listener and viewer, I want my liked songs, history, playlists and watch progress in one place.

#### Acceptance criteria

1. THE user SHALL be able to like a song from the player, rows and menus; liked songs SHALL appear in a "Liked" playlist sorted by date liked by default.
2. THE app SHALL record a play event (song, timestamp, played ms) once a song has played for 30 s or to the end, and SHALL show history grouped by day, unless "pause listen history" is on.
3. THE Library tab SHALL have a title, a search field over the library, chips All, Music, Watch, Downloaded, and sections Liked, Playlists, Albums, Artists, Continue watching and Watchlist.
4. [M2] THE user SHALL be able to create, rename, reorder, delete local playlists and add or remove songs.
5. [M2] THE user SHALL be able to save albums and follow artists locally.
6. THE Library SHALL show "Continue watching" from watch progress between 5% and 85%, newest first.
7. THE user SHALL be able to add Watch items to a watchlist from the details page.

## Requirement 15: Downloads and offline [M2, video M3]

**User story:** As a listener, I want to download songs and play them without a connection.

#### Acceptance criteria

1. THE user SHALL be able to download a song, an album or a playlist; downloads SHALL continue in the background with progress in a notification and resume after interruption.
2. THE app SHALL download the format chosen by the download quality setting and store it as a file in app storage, with its metadata, artwork and lyrics.
3. WHILE offline mode is on, or the network is down, THE app SHALL play downloaded songs only and SHALL skip items that are not downloaded.
4. THE Settings > Storage page SHALL show the size of downloads, image cache and provider data, and SHALL let the user clear each.
5. [M3] THE user SHALL be able to download Watch streams that are progressive files or HLS without DRM.

## Requirement 16: Provider sources [M1]

**User story:** As a viewer, I want to add a provider source so that the Watch tab has content.

#### Acceptance criteria

1. THE user SHALL be able to add a source as a GitHub, Codeberg, Bitbucket or GitLab repo or raw URL, any http(s) manifest URL, or a short name `author` (GitHub), `author@cb`, `author@bb`, `author@gl`; short names SHALL resolve to repo `vega-providers`, branch `main`.
2. THE app SHALL derive the source author, base URL and manifest URL exactly as in design.md section 14, and SHALL reject a provider `path` containing `\`, `?`, `#`, `%2e`, a URL scheme, `.` or `..` segments.
3. THE user SHALL be able to attach an access token to a private source; THE app SHALL send `Authorization: token <t>` only to https URLs inside that source's folder.
4. THE app SHALL fetch a source's manifest with a 10 s timeout, cache it for 24 h, force-refresh on pull-to-refresh with cache-busting, and fall back to the cache on error.
5. WHEN a manifest fetch fails with 401, 403 or 404 for a source with a token, THE app SHALL say access was denied; WITH 403 or 429 otherwise, THE app SHALL say the host is rate limiting.
6. THE provider list SHALL show each provider's icon, name, version and type, SHALL filter by type (global, english, india, italy, anime, drama), and SHALL show disabled providers greyed out and not installable.

## Requirement 17: Provider install and update [M1]

**User story:** As a viewer, I want to install providers and keep them current.

#### Acceptance criteria

1. WHEN installing, THE app SHALL download `posts`, `meta`, `stream` and `catalog` (required) and `episodes`, `settings` (optional) in parallel with a 15 s timeout each and cache-busting query `?v=<version>&t=<now>-<attempt>`.
2. THE app SHALL tolerate a missing optional module only on HTTP 404 or 410, and SHALL fail the install on any other error.
3. THE app SHALL read the `// @vega-provider <value>` and `// @vega-version <version>` header in the first 512 characters of each module; WHEN present, it SHALL match the manifest entry, OTHERWISE the install SHALL retry once and then fail. A set mixing stamped and unstamped modules SHALL fail.
4. THE app SHALL reject any module larger than 2,000,000 bytes.
5. THE app SHALL check installed providers for updates every 6 h and on demand, comparing versions numerically by dot-separated parts, and SHALL apply updates automatically WHILE auto-update is on (default off), otherwise show an update badge.
6. AN update SHALL replace a provider's code and version together, and SHALL be abandoned if the provider was uninstalled or a newer version was installed meanwhile.
7. WHEN the user uninstalls a provider, THE app SHALL delete its modules, key-value data, settings and in-memory state.
8. Installed providers SHALL be keyed by (author, value); THE active provider for a value SHALL be the one the user picked.

## Requirement 18: Provider sandbox [M1]

**User story:** As a user, I want third-party provider code to run isolated from the app and from each other.

#### Acceptance criteria

1. THE app SHALL run provider code only inside a Web Worker created in a headless WebView whose document is loaded from inline HTML with origin `https://provider-sandbox.invalid`.
2. THE worker SHALL have no direct network, storage or messaging capability: `fetch`, `XMLHttpRequest`, `WebSocket`, `EventSource`, `importScripts`, `Worker`, `SharedWorker`, `BroadcastChannel`, `indexedDB`, `caches` and `navigator` SHALL be removed, and `fetch` and axios SHALL be routed through host RPC.
3. EACH provider call SHALL get a fresh worker that is terminated when the call finishes, fails, times out or is cancelled.
4. THE WebView SHALL refuse all navigations and all subresource requests outside the sandbox origin.
5. THE sandbox SHALL run at most 2 calls at once, queue up to 64, fail a call that waited more than 60 s in the queue, and time out a running call after 120 s (native backstop 125 s, after which the WebView is reloaded).
6. THE sandbox SHALL inject provider modules as CommonJS with `require` returning `{}`, and SHALL pass `providerContext` = { axios, cheerio, Crypto, commonHeaders, getBaseUrl, openWebView, getCookies, kvStore }.
7. Results crossing back to the app SHALL be JSON-serializable; anything else SHALL be dropped by a JSON round trip.
8. THE sandbox SHALL keep each provider's `providerGlobal` state in memory per (author, value), up to 256,000 bytes, and SHALL reject larger state.
9. THE sandbox SHALL relay provider console output to the app log, at most 32 messages of 2000 characters per call.
10. WHEN the user leaves a screen that started a call, THE app SHALL cancel the call by terminating its worker.

## Requirement 19: Host services for providers [M1]

**User story:** As a provider author, I want the documented `providerContext` to behave like the Vega app's.

#### Acceptance criteria

1. Host `fetch` SHALL accept only http and https URLs without credentials and SHALL refuse private hosts (localhost, `.local`, `.internal`, `.localhost`, 10/8, 127/8, 0/8, 169.254/16, 172.16/12, 192.168/16, 100.64/10, 224/4 and up, IPv6 loopback, fc/fd, fe80-febf).
2. Host `fetch` SHALL follow at most 10 redirects itself, re-validating every hop, switching to GET without a body on 303 and on 301/302 for non-GET methods, and dropping `Authorization` on cross-host hops.
3. Host `fetch` SHALL start from the common headers (Android Chrome 120 user agent, `sec-ch-ua*`, `Accept-Language: en-US,en;q=0.9`), let provider headers override them, drop `Set-Cookie` request headers, and reject header names or values containing CR or LF.
4. Host `fetch` SHALL time out after 30 s and SHALL fail responses larger than 32 MiB.
5. Host `fetch` SHALL send the author's cookie jar for the URL merged with the provider's own `Cookie` header (provider wins), SHALL store every hop's `Set-Cookie` in the author's jar, and SHALL expose `set-cookie` also as `x-set-cookie`.
6. THE cookie jar SHALL match by domain, hold at most 500 cookies per author, and expire session cookies after 12 h.
7. Host requests SHALL be rate limited per registrable domain to 20 per second with a burst of 30, at most 12 concurrent per host and 48 in total, waiting at most 20 s for capacity with at most 64 queued per host.
8. `kvStore` SHALL store JSON values up to 1,000,000 characters under keys up to 256 characters, scoped as `{author}/{value}:{key}`; `set(key, undefined)` SHALL delete the key.
9. `Crypto` SHALL support `digestStringAsync` with MD5, SHA-1, SHA-256, SHA-384 and SHA-512 on inputs up to 5 MiB, and `getRandomBytesAsync` for 1 to 1024 bytes.
10. `getCookies(url)` SHALL return the author's jar cookies for the URL as a name-to-value map.
11. `getBaseUrl(value)` SHALL return an empty string unless a base URL override for that value has been stored by the user, matching the Vega app (providers fetch `urls.json` themselves).
12. WHEN a provider calls `openWebView`, THE app SHALL return immediately if `waitForCookie` is already in the jar and `force` is not set; OTHERWISE THE app SHALL ask the user for consent, then show the page in a Mochy-styled sheet with the provider's user agent, wait for the cookie or the user, honour `timeoutMs`, and return `{data, cookies, cookieMap, userAgent, url, cookie}`. Concurrent calls for the same author and host SHALL share one dialog.
13. `openWebView` SHALL fail without showing anything WHEN the call did not start from a user action on a visible screen (for example a background update check).

## Requirement 20: Provider calls and validation [M1]

**User story:** As a viewer, I want broken providers to fail clearly instead of breaking the app.

#### Acceptance criteria

1. THE app SHALL call `catalog` (reading `catalog` and `genres`, each an array or a function returning one), `posts.getPosts({filter, page, providerValue})`, `posts.getSearchPosts({searchQuery, page, providerValue})`, `meta.getMeta({link, provider})`, `episodes.getEpisodes({url})`, `stream.getStream({link, type, isDownload})`, `settings.getSettingsSchema()` and `settings.onSettingsAction({key})`.
2. WHEN a call that must return an array returns anything else, THE app SHALL fail it with "Provider X op returned T, expected an array".
3. THE app SHALL validate results against the Post, Info, Link, EpisodeLink and Stream shapes in design.md section 17; invalid items SHALL be dropped and logged, and an Info without a title, type or linkList SHALL fail the call.
4. THE app SHALL validate every stream's `drm` (type widevine, playready, clearkey or fairplay; clearKeys only for clearkey, with 32-hex-digit ids and keys and no license server; otherwise an http(s) licenseServer) and SHALL drop invalid DRM streams.
5. WHEN fetching streams for download, THE app SHALL drop streams with `drm`.
6. THE app SHALL add the author's jar cookies as a `Cookie` header to http(s) streams that have no `Cookie` header of their own.

## Requirement 21: Watch home [M1]

**User story:** As a viewer, I want a Watch home that looks like the music home.

#### Acceptance criteria

1. THE Watch tab SHALL show a chips row of installed providers (selected chip 20dp corner, others 8dp, spring medium bouncy) and SHALL remember the selected provider.
2. THE Watch home SHALL show a hero carousel built from the first catalog row, enriched with Cinemeta logo and background when the provider supplies an IMDb id, and catalog rows below it.
3. THE app SHALL load catalog rows with at most 2 concurrent `getPosts` calls, show bones per row while loading, and show a per-row error with retry when a row fails.
4. Poster cards SHALL use the post's `aspectRatio` (default 2:3) and `borderRadius` when given, the home card width (104dp, 137dp in big mode), the title below, and `tag`/`cornerTag` as small badges.
5. THE app SHALL cache a provider's home rows for 5 minutes and refresh on pull-to-refresh.
6. EACH row SHALL open a "see all" grid that pages through `getPosts` until an empty page.
7. THE Watch home SHALL show a genres section from `genres` when the provider has any.
8. WHEN no source or provider is installed, THE Watch tab SHALL show an empty state that opens Settings > Providers.

## Requirement 22: Watch search [M1]

**User story:** As a viewer, I want to search all my providers at once.

#### Acceptance criteria

1. WHEN the user submits a Watch search, THE app SHALL call `getSearchPosts` on every installed, enabled provider with at most 2 at a time and a 25 s deadline per provider.
2. THE results SHALL appear as one row per provider as each provider finishes, in provider order, with a loading row while pending and an error row with retry when failed.
3. WHILE a WAF or consent dialog is open, THE provider's deadline SHALL pause.
4. THE app SHALL drop duplicate posts per provider by (provider, link).

## Requirement 23: Watch details and episodes [M1]

**User story:** As a viewer, I want a details page with seasons, episodes and qualities.

#### Acceptance criteria

1. THE details page SHALL show the backdrop (Cinemeta background, else the provider image), the title logo when Cinemeta has one (fitted in 260dp, fading in over 350 ms once loaded, the title text until then), year, rating, tags, synopsis (expandable), cast, and Play and Watchlist buttons.
2. FOR movies, THE page SHALL list the linkList entries by title and quality; Play SHALL use the first entry, or the one the user picks.
3. FOR series, THE page SHALL show seasons as chips; a season with `directLinks` SHALL list them; a season with `episodesLink` SHALL call `getEpisodes` when first selected and cache the result for the session.
4. EACH episode row SHALL show its image (16:9) when present, title, description, a progress bar from watch progress, and a watched mark at 85% or more.
5. THE page SHALL derive its accent color from the backdrop and wash the chrome glass with it (Requirement 2.7).
6. THE app SHALL cache details for 5 minutes and Cinemeta data for 1 hour.
7. WHEN `getMeta` fails, THE page SHALL show the provider's error message and a retry button.

## Requirement 24: Video playback [M1, extras M2/M3]

**User story:** As a viewer, I want to play provider streams with good controls and recovery.

#### Acceptance criteria

1. WHEN the user plays an item, THE app SHALL call `getStream`, show the returned servers with quality and tags, and start the first stream in provider order unless the user picked a server before for this provider.
2. THE app SHALL play type `m3u8` as HLS, `mpd` as DASH, and any other type as a progressive file, sending the stream's `headers` on every media request.
3. THE app SHALL load the stream's subtitle tracks (SRT, VTT, TTML) and the media's embedded text and audio tracks, and SHALL let the user pick a subtitle track, an audio track and a video quality.
4. WHEN playback fails with a network, IO or decoder error, THE app SHALL retry the same stream once, then switch to the next stream; the retry budget SHALL reset after 60 s of playback.
5. THE app SHALL save the position every 5 s and on exit, and SHALL resume from it (when over 5 s and under 85%, as vega-app does) next time; switching servers SHALL keep the position.
6. THE player SHALL be full screen landscape with Mochy-style controls: back chevron, title and a format badge (quality · container), the Mochy seek bar, transport glyphs, and glass pills for Server, Subtitles, Audio, Speed and Episodes; controls SHALL hide after 3 s of no input.
7. Double tapping the left or right third SHALL seek -10 s / +10 s; vertical drags on the left and right halves SHALL change brightness and volume.
8. WHILE video plays, THE app SHALL pause music playback, and SHALL keep the screen on.
9. [M2] THE player SHALL show a "Skip" pill during skip intervals (default label "Intro") that seeks to the interval end, and SHALL offer the next episode with a 10 s countdown at the end.
10. [M2] THE player SHALL play ClearKey DASH streams by converting `clearKeys` to a JSON Web Key license.
11. [M3] THE player SHALL play Widevine streams with `licenseServer` and `drm.headers`, and SHALL support picture-in-picture.
12. THE app SHALL open a stream in an external player on request, passing only http(s) URLs.

## Requirement 25: Provider settings [M2]

**User story:** As a viewer, I want to change a provider's options.

#### Acceptance criteria

1. WHEN a provider has a settings module, THE provider page SHALL render its schema: text, toggle, select, multiselect, number (with min/max) and button fields, with label and description.
2. THE app SHALL load each field from `kvStore` (JSON) or its `defaultValue`, and SHALL save edits as JSON under the provider's kv scope; saving `undefined` SHALL delete the key.
3. A button field SHALL run `onSettingsAction({key})` after checking that the key is a button in the schema, showing success or the thrown error.
4. THE page SHALL offer "Reset" (delete stored values) and "Clear provider data" (delete all kv keys and state).

## Requirement 26: Settings [M1 core, M2 full, M3 search]

**User story:** As a user, I want a Mochy-style settings tab.

#### Acceptance criteria

1. THE Settings root SHALL show a greeting with the user's chosen nickname, a profile card with a local id, total listening time ("3h | 5m" style), and a version card with "About app".
2. Settings groups SHALL be: Appearance, Player and audio, Lyrics, Content, Providers, Storage, Privacy, Diagnostics, About.
3. EACH setting in design.md section 20 SHALL be available with the listed default.
4. Sub-pages SHALL use the collapsing title scaffold from ui-reference.md section 8.
5. [M3] A search field SHALL find any setting by name and take the user to it with the row highlighted.

## Requirement 27: Security and privacy [M1]

**User story:** As a user, I want the app to protect my device and data from untrusted providers and sites.

#### Acceptance criteria

1. THE app SHALL treat all provider output, manifests and scraped pages as untrusted data and SHALL never evaluate them outside the sandbox worker.
2. THE app SHALL open URLs from providers or metadata externally only when their scheme is http or https.
3. THE app SHALL never write cookies, tokens, DRM keys or license URLs with query strings to logs.
4. THE app SHALL store source access tokens in Android encrypted storage, never in plain preferences or the database.
5. THE app SHALL send no analytics or crash reports; diagnostics stay on the device until the user exports them.
6. THE app SHALL escape every value injected into the sandbox document as a JSON string literal, including U+2028 and U+2029.
7. THE WAF sheet SHALL show the page's host, and SHALL keep its cookies only in the requesting author's jar.

## Requirement 28: Performance [M1]

**User story:** As a user, I want smooth scrolling and quick start.

#### Acceptance criteria

1. ON the reference mid-range device (design.md section 23), scrolling the home page with both glass pills visible SHALL keep 95% of frames under the display's frame budget in profile mode, with blur quality LOW.
2. Cold start to an interactive home page with cached data SHALL take under 2.0 s on the reference device.
3. THE app SHALL extract artwork colors off the UI thread from a bitmap no larger than 200x200 px.
4. THE sandbox WebView SHALL be created lazily on the first provider call and released after 5 minutes without calls.
5. THE image memory cache SHALL be capped at 150 MB and the disk cache at 512 MB by default.

## Requirement 29: Accessibility and localization [M1]

**User story:** As a user with different needs, I want the app to be usable.

#### Acceptance criteria

1. EVERY icon-only control SHALL have a semantic label.
2. EVERY touch target SHALL be at least 48x48dp, even where the visible glyph is smaller.
3. Key screens (home, player, details, settings) SHALL lay out without clipping at a text scale of 1.3.
4. THE app SHALL honour the system "remove animations" setting (Requirement 1.4).
5. ALL user-facing strings SHALL come from ARB files, English first.

## Requirement 30: Diagnostics [M1]

**User story:** As a user and developer, I want to see why something failed.

#### Acceptance criteria

1. THE app SHALL keep a playback log of the last 500 entries (client tried, status, chosen format, validation result, errors).
2. THE app SHALL keep a provider log of the last 500 calls (provider, operation, duration, item count, error, relayed console lines).
3. Settings > Diagnostics SHALL show both logs and SHALL export them as a text file through the share sheet, with secrets redacted (Requirement 27.3).

## Requirement 31: Licensing and attribution [M1]

**User story:** As the project owner, I want the app's license to be valid for the code it reuses.

#### Acceptance criteria

1. THE repository SHALL be licensed GPL-3.0-or-later with a NOTICE file crediting Mochy Music (GPL-3.0), and its upstreams named in Mochy's README for any code we port from them.
2. THE sandbox JavaScript runtime SHALL derive only from vega-app at commit `9ccc0c8` or earlier (Apache-2.0), SHALL keep its license header and a NOTICE entry, and SHALL contain no code from later vega-app commits.
3. THE app SHALL not bundle any vega-providers code.
4. THE About page SHALL list open source licenses, including Inter (OFL-1.1), the public suffix list (MPL-2.0) and all Dart packages.
5. THE About page SHALL state that the app is unaffiliated with YouTube, Google, the Vega project, Mochy and any provider site, and that it hosts no media.
