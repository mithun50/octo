# Watch parity with vega-app@9ccc0c8

How Octo's movie side compares with vega-app at commit 9ccc0c8 (Apache-2.0; later commits are
PolyForm Noncommercial and were not read). vega-app paths are under `src/`. "Octo before" is
the code as it was before this pass (2026-11-15); "Octo now" lists what changed. Line numbers
are for the files as they are after the change unless marked "before".

## Fetching streams

| Behaviour | vega-app@9ccc0c8 | Octo before | Octo now |
|---|---|---|---|
| All servers in one call | `lib/services/ProviderManager.ts:278-313` one `getStream`, result must be an array | `lib/watch/watch_repository.dart:792-812` same call, `requireArray`; invalid items dropped and the rest kept (`lib/watch/validation.dart:265`) | No change. Partial results were already kept. |
| Deadline per try | `lib/hooks/useStream.ts:469-471` 45 s abort | None in the page; only the sandbox invoke limit of 120 s (`lib/watch/sandbox/sandbox_host.dart:64`) | 45 s per try: `lib/watch/stream_loader.dart:16,34-40` |
| Retries | `useStream.ts:526-532` 2 more tries, wait `min(1 s * 2^n, 10 s)` | None (`lib/features/watch/video_player_page.dart:132-150` before) | Same policy: `lib/watch/watch_retry.dart:37-40`, used by `stream_loader.dart:23`. The page shows "Finding servers, try 2 of 3" (`video_player_page.dart:855`). Octo does not retry failures that cannot change (cancelled, blocked URL, missing module, disabled provider, browser check): `watch_retry.dart:65-78`. |
| Empty list | `useStream.ts:507-512` throws "No streams available", so it is retried | Session ended with "The provider returned no servers", no retry | Empty counts as a `no_streams` failure and is retried: `stream_loader.dart:42-47`, new code `no_streams` in `lib/watch/watch_errors.dart:62` |
| Ordering | Provider order; a downloaded copy first (`useStream.ts:502-505`) | Provider order, starting at the server last picked for the provider (Requirement 24.1) | No change. Octo has no downloads. |
| Excluded qualities | `useStream.ts:480-487` drop `quality + 'p'` in the excluded list, keep all if none would be left; same for link groups in `screens/home/Info.tsx:193-203`; options 360p/480p/720p (`screens/settings/Preference.tsx:361`) | Not implemented | `lib/watch/stream_rules.dart:31-57` (also matches `720p` written with the p); applied in `stream_loader.dart:48` and the details page (`lib/features/watch/details_page.dart:171`); setting card on the Providers page (`lib/features/watch/provider_manager_page.dart:280`), stored as `octo.watch.excludedQualities` |
| Stream cache | `useStream.ts:524-534` 5 min fresh, 30 min kept, refetched on every mount | None | Not adopted. vega-app refetches on mount anyway, and provider links expire, so Octo always fetches fresh. |

## Playing

| Behaviour | vega-app@9ccc0c8 | Octo before | Octo now |
|---|---|---|---|
| Server fallback | `screens/home/Player.tsx:1366-1406` on a player error go to the next stream (`useStream.ts:367-375,601-614`), toast "Video could not be played, Trying next server"; at the end toast and go back | `lib/playback/video_failover.dart:123-137` retry the same server once, then the next, wrapping; "No working server" with the list (`video_session.dart:297` before) | Kept Octo's stronger rule (Requirement 24.4). Added the visible note "Couldn't play A. Trying B" with a Servers button for 5 s: `video_session.dart:95-100,313`, `video_player_page.dart:262,720`. "Find servers again" refetches after every server failed: `video_player_page.dart:173,841`. |
| Manual server pick | Server tab, `Player.tsx:3274-3320` | Server pill and panel (`video_player_page.dart:252` before) | No change; also reachable from the note. |
| Request headers | `Player.tsx:2322` `source.headers = selectedStream.headers` | `lib/playback/video_session.dart:57-61` `httpHeaders: stream.headers`; jar `Cookie` added in `watch_repository.dart:814` | No change; now covered by a test (`test/playback/video_session_test.dart`). |
| Subtitles | `useStream.ts:551-590` tracks of every server, URI trimmed, http(s)/file/content, one per URI; start off unless `lastTextTrack` matches (`Player.tsx:2054-2082`); choice stored (`Player.tsx:3262-3265`, off stores '') | Parsed in the model but never shown | `stream_rules.dart:66-156` (http(s) only, Octo has no downloads); fetch and parse `lib/playback/video_subtitles.dart:34-124` (stream headers, Cookie only to the stream's own host; TTML listed but not playable); Subtitles pill, panel and caption line in `video_player_page.dart:383-432,689,1478`; stored as `octo.watch.subtitleLanguage` |
| Audio and quality tracks | `useStream.ts:679-741` dedupe audio by title+language, video by bitrate+height sorted high first; `lastAudioTrack` reapplied (`Player.tsx:2036-2052`) | Not implemented | `lib/playback/video_tracks.dart:15-74`; Audio and Quality pills when there is more than one choice, `video_player_page.dart:434-510,1436`; stored as `octo.watch.audioLanguage`. Uses video_player 2.14 track APIs. |
| Resume | `Player.tsx:150-162` resume when over 5 s and not past 85% | Over 5 s and under 95% (`lib/playback/video_progress_store.dart:37` before), while the details page marks 85% as watched | 85%: `video_progress_store.dart:39`; `watchedFraction` now uses the same constant (`details_page.dart:26`). Server switches keep the position (Octo; vega-app seeks back to the saved point). |
| Progress saving | `lib/hooks/usePlayerSettings.ts:40-66` every 5 s of change and on leave, keyed by episode link | Every 5 s and on dispose, keyed by the stream-level link | No change. |
| Error screens | `Player.tsx:2457-2485` "Failed to load stream. Please try again." and Go Back | "Couldn't load the servers", message, Retry and Back | Headline now names the kind of failure (`describeWatchError`), message kept, Retry refetches: `video_player_page.dart:774` |
| External player | `components/SeasonList.tsx:654-750` VIEW intent with headers | Not implemented | Not done (needs an Android intent channel; Requirement 24.12 is still open). |
| Torrents, local files, cast | `Player.tsx:1136-1251`, `useStream.ts:31-363` | Not supported | Out of scope. |

## Details and episodes

| Behaviour | vega-app@9ccc0c8 | Octo before | Octo now |
|---|---|---|---|
| Meta retries | `lib/hooks/useContentInfo.ts:35` 1 more try after 1 s | None (`details_page.dart:125-137` before) | `WatchRetryPolicy.meta`, `details_page.dart:151` |
| Meta validation | `useContentInfo.ts:26-28` fails without title, synopsis and image | Fails without title, type or linkList (`validation.dart:139`, Requirement 20.3) | No change; Octo's rule is stricter. |
| Meta cache | `useContentInfo.ts:16-56` disk cache, 5 min fresh | 5 min in memory (`details_page.dart:56`) | No change (no disk cache). |
| Episode retries | `lib/hooks/useEpisodes.ts:49-56` 2 more tries after 1 s and 2 s | None (`details_page.dart:177-187` before) | `WatchRetryPolicy.episodes`, `details_page.dart:210` |
| Episode cache | `useEpisodes.ts:57-84` disk cache shown at once, refetched on mount | 12 h in memory, no refetch (`details_page.dart:57`) | No change. |
| Error UI | `Info.tsx:282-317` "Failed to load content", message, Try again, Go back; episodes toast (`ProviderManager.ts:345`) | Inline error with Retry | Error rows now show a headline and the message (`lib/features/watch/watch_widgets.dart:390`). |

## Home rows

| Behaviour | vega-app@9ccc0c8 | Octo before | Octo now |
|---|---|---|---|
| Parallel rows, isolated failures | `lib/getHomepagedata.ts:23-87` every row at once, a failed row keeps its error | Pool of 2 (Requirement 21.3), per-row error and Retry (`lib/features/watch/watch_home.dart:112-133` before) | No change. |
| Whole-home failure | `getHomepagedata.ts:93-96` no row with posts throws "Failed to load any content categories"; `lib/hooks/useHomePageData.ts:32-38` 3 more tries after 1, 2, 4 s | Each row showed its own error | Rows tried again 3 times (`watch_home.dart:60-80,143-153`), then a provider error card replaces them on the provider's own page (see "Provider health and error cards" below; the "Couldn't load any rows" text is gone) |
| Catalog retries | Same home query retries | None | `watch_home.dart:126` |
| Dedup | `lib/providers/deduplicatePosts.ts:4-13` first copy per (provider, link) | `uniquePosts` (`lib/features/watch/watch_common.dart:151`) | No change. |
| Cache | `useHomePageData.ts:20-61` disk cache shown at once, refetched on mount | 5 min in memory (`watch_home.dart:35`), catalog exports 5 min (`watch_repository.dart:111`) | Not done: no disk cache, so a cold start shows bones. |

## Search

| Behaviour | vega-app@9ccc0c8 | Octo before | Octo now |
|---|---|---|---|
| Per-provider isolation | `screens/SearchResults.tsx:105-158` all providers at once, errors kept per provider; failed providers are not drawn | Pool of 2, 25 s deadline (Requirement 22), error row with Retry (`lib/features/watch/watch_search.dart:29-76`) | No change; Octo shows failed providers with Retry. |
| No results | `SearchResults.tsx:283-291` one "No results found" line | "No results" per provider | Adds one "No results for "q"" line when every provider finished empty: `watch_search.dart:46,178` |
| Dedup | Not applied to search | By (provider, link) (Requirement 22.4) | No change. |

## Errors, timeouts, headers

| Behaviour | vega-app@9ccc0c8 | Octo before | Octo now |
|---|---|---|---|
| Default retry rule | `lib/client.ts:8-25` no retry on abort, a 4xx status in the message or "WAF"; else 3 | n/a | Octo applies the per-query counts above and skips its permanent failure codes (`watch_retry.dart:65-78`). |
| Messages | Provider's own message (`ProviderManager.ts:11-24`), fallbacks such as "Failed to get stream from provider: X" | `WatchFailure` messages (`watch_common.dart:36-40` before) | Same messages plus a headline per kind (network, timeout, rate limit, browser check, bad data, HTTP 401/403/404/429/5xx in provider messages, no streams, engine busy): `watch_common.dart:43-102` |
| Timeouts | Sandbox invoke 120 s (`lib/sandbox/protocol.ts:78`), provider fetch 30 s (`lib/sandbox/providerFetch.ts:14`) | 120 s invoke (`sandbox_host.dart:64`), 30 s fetch (`lib/watch/host/provider_fetch.dart:111`) | No change. |
| Common headers | `lib/providers/headers.ts:5-15`, passed to every call (`ProviderManager.ts:93-95`) | `lib/watch/host/common_headers.dart:8`, `watch_repository.dart:664` | No change. |
| Cloudflare cookie reset | `lib/providers/providerContext.ts:10-29` deletes `cf_clearance` on a Cloudflare 403/503 | Not implemented | Not adopted: the file is not imported anywhere at 9ccc0c8, and Octo cannot solve browser checks, so it never holds a `cf_clearance` from one. |
| WAF dialog | `lib/services/wafResolver.ts:37-100` WebView dialog, one per host at a time | `openWebView` fails with `waf_not_supported` (`lib/watch/host/host_rpc.dart:146`) | No change (Requirement 16.4 still open). |
| Diagnostics | `lib/services/providerDiagnostics.ts:145-207` catalog to streams test with the failing stage | Provider log only | Not done. |

## Top gaps closed in this pass

1. Stream fetch: 45 s deadline, 2 retries with backoff, empty list treated as a failure.
2. Hidden qualities with the never-empty fallback, for servers and movie link groups.
3. A visible note and a Servers button when playback moves to the next server; a fresh fetch after every server failed.
4. Retries for details (1), episodes (2), catalog and a home where no row loaded (3).
5. Subtitles from every server, audio and quality track pickers, remembered choices.
6. Resume stops at 85%, matching vega-app and Octo's own watched mark.
7. Error headlines by kind.

Still open: external player, home/episode disk caches, WAF dialog, provider diagnostics.

## Movies home, provider health and site moves (2026-11-16 pass)

This pass replaced the single-provider Watch page with a movies home built from every
provider, and added Octo's own error handling for providers that break. Paths are under `lib/`.

### Movies home

| Behaviour | vega-app@9ccc0c8 | Octo now |
|---|---|---|
| Home layout | `screens/home/Home.tsx` shows one provider at a time (`contentStore.provider`), switched in `components/ProviderDrawer` | `features/watch/movies_home.dart:143` `buildMoviesHome` mixes every installed provider: a hero from several providers (two posts from each general provider's trending or latest row, then anime; live channels only when nothing else has posts, `:222`), then Continue watching, Your providers (chips), Trending, Latest, Live TV and Sports, one row per provider, Anime, Genres (deduplicated by name), the watchlist and "Not working right now" (`:649`). Each provider's full home is `features/watch/watch_page.dart:160` `ProviderHomePage`. |
| Isolation | Per row (`getHomepagedata.ts:23-87`) | Per row and per provider: each provider has its own `WatchHomeController`, the movies home loads only its first 2 rows, and a provider that fails only takes itself off the page. With nothing to show the hero is a quiet card (`movies_home.dart:756`), never a blank page. |
| Music home in Everything mode | n/a (no music) | `features/home/home_page.dart:180-189`: Continue watching and "Movies and shows" after the first two music rows, Live TV and Sports two rows later (`HomeMoviesSection`, `movies_home.dart:809`). Music mode shows none of them and loads no provider. |
| Header | `screens/home/Home.tsx` shows `components/ui/StatusBarScrim` once the page scrolls past 12 px | The music home's header (logo, mode island, profile) over a band that darkens with the scroll (`features/watch/watch_widgets.dart:573` `HeaderScrim`), so hero text never shows through it. |

### Provider health and error cards

| Behaviour | vega-app@9ccc0c8 | Octo now |
|---|---|---|
| Who is working | Not tracked | `features/watch/provider_health.dart:38` `ProviderHealth`, fed only by `WatchHomeController` results (`features/watch/watch_home.dart:186,197,220-231,262`, wired at `:302`): working once a row brings posts, empty when every row is empty, failing when the catalog or every row failed after the retries. Kept for the session only, so a site that comes back is tried again on the next start. |
| Red dots | None | Failing providers get a red dot on their chip (`core/design/widgets.dart` `OctoChips.flagged`, `provider_health.dart:58`) on the movies home and on each provider page, and are listed under "Not working right now" with the reason in a few words. |
| Error text | The thrown message, "Failed to load any content categories" for a home (`getHomepagedata.ts:93-96`) | `features/watch/watch_common.dart:154` `describeProviderFailure`: "World4uFree isn't working right now. Its site answered 404, so it may have moved. Try another provider." The raw text (with the URL the provider error names) is behind "Details" (`watch_widgets.dart:468-562`). |
| Actions | Try again, Go back | Retry, "Try <next working provider>" (the next one in the list that is not failing, preferring the same kind: `provider_health.dart:65`, `watch_page.dart:368-377`), and "Change site address" when the site answered 404 or 410 or its name no longer resolves. |

### Site address override (Octo only)

vega-app relies on the source updating its `urls.json`; when it is late, the provider stays
broken. Real case: World4uFree's address `https://world4ufree.vu` became a portal whose "View
Full Site" button links to `https://new3.world4ufree.watch/`, so every row got HTTP 404.

| Behaviour | Octo now |
|---|---|
| Scope | One override per installed provider (author and value), `watch/host/site_override.dart:129` `SiteOverrides`. Only requests of that provider for the old host move; other providers using the same site, other hosts and other authors are untouched. Scheme, host and port change; path, query and fragment stay; `www.` is ignored. |
| Where it applies | The host side of `fetch`, `openWebView` and `getCookies` (`watch/host/host_rpc.dart:77-86,118`), so provider code needs no change. |
| Safety | Both addresses go through `validateProviderUrl` (`site_override.dart:43`), the moved URL is checked again on every use (`:207`), and a tampered `sites.json` entry pointing at a private address is ignored. |
| Saved | `sites.json` in the Watch store (`site_override.dart:201`), read back on the next start; removed on uninstall (`watch/watch_repository.dart:587`). |
| Logged | Set, cleared and first use per session appear in the provider log as `siteAddress` entries (`watch_repository.dart:131`). |
| Suggestion | `site_override.dart:277,313` read the old site's home page (one request to its origin, redirects checked with the URL guard) for a link to another host with the same name. The dialog (`features/watch/site_address_dialog.dart:19`) shows "world4ufree.vu links to new3.world4ufree.watch" with a "Use it" button; nothing is filled in or saved without a tap. Reachable from the error card and from the Providers page (`features/watch/provider_manager_page.dart:94-100`, which reloads that provider's home after a change). |

### Live TV and sports

Checked against vega-providers `main` on 2026-11-16: `durbinLive` 1.4 and `liveTgTv` 1.6, both
`type: global` with `moduleVersionHeader: true` (stamped modules, which Octo already verifies).

| Behaviour | vega-providers | Octo now |
|---|---|---|
| Which providers | `providers/durbinLive` (sports events and channels scraped from durbinlive.live; rows Sports Events, Live TV, Football Events, Cricket TV, Football TV) and `providers/liveTgTv` (a public channel API with an M3U fallback; one row per channel group, 40 channels a page; links are `livetgtv://channel/<id>`) | Recognised by value in `watch/provider_kinds.dart:10`. Their posts form the Live TV and Sports shelf, mixing all loaded rows of each (DurbinLive's sports events and its channels together). |
| Details | `getMeta` returns `type: movie` with one "Live TV" group holding one "Watch Live" link | The details page says "Watch live" (`features/watch/details_page.dart:401`). |
| Playing | Streams are live HLS or DASH (`m3u8` first), with per-source headers; some carry inline ClearKey DRM (`Stream.drm`) | The player never resumes, saves no progress (so nothing is marked watched) and shows LIVE instead of the seek bar (`features/watch/video_player_page.dart:114,243,270,1207`). DRM streams are still reported as not supported by the player (`playback/video_session.dart`), so ClearKey channels do not play yet. |
| Onboarding | n/a | Live providers are preselected wherever the manifest lists them and grouped under "Live TV and Sports" (`features/onboarding/providers_step.dart:23,30`). |

### Continue watching

| Behaviour | vega-app@9ccc0c8 | Octo now |
|---|---|---|
| Store | `lib/zustand/continueWatchingStore.ts` | `features/watch/watch_history.dart:101` `WatchHistoryStore`: 30 entries, newest first, one per show (details link), position read from the progress store; only items past 5 s and short of 85% show (`:156`). Live channels are never recorded (`:133`). Shown on the movies home and, in Everything mode, on the music home; a card plays the item again from where it stopped. |
