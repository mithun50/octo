# Architecture

Octo is one Flutter app with two content halves, Music and Watch, that share a shell,
a design system and a local library. State is plain Riverpod providers; there is no code
generation step.

## Playing a song

Only the current and the next song are loaded in the player. Stream URLs are resolved
when a song enters that window and again if the URL expires.

```mermaid
sequenceDiagram
    participant UI as Song row
    participant AH as OctoAudioHandler
    participant Q as QueueController
    participant R as StreamResolver
    participant YT as InnerTube
    participant P as just_audio

    UI->>AH: playSongs / playRadio
    AH->>Q: set queue and index
    AH->>R: resolve(videoId)
    R->>YT: player (VISIONOS, then IPADOS, then ANDROID_VR)
    YT-->>R: formats
    R->>R: rank formats, probe last byte
    R-->>AH: stream URL and headers
    AH->>P: setAudioSources [current, next]
    P-->>AH: playback events
    AH-->>UI: NowPlaying, media session, notification
    Note over AH,R: on a source error the URL is resolved once more,<br/>then the song is skipped
```

The resolver does not decipher signatures or produce PoTokens. Playback depends on the
listed clients returning plain URLs.

## Recommendations

The engine in `lib/features/music/reco` is pure Dart and follows Mochy's `HomeRecommender`.

```mermaid
flowchart LR
    H[History] --> A[Affinity]
    L[Likes] --> A
    F[Followed artists] --> A
    S[Early skips] --> A
    A --> Seeds["Seeds<br/>one song per artist, sampled"]
    Seeds --> Pool["Candidate pool<br/>song radios, artist pages,<br/>artist radios, home feed"]
    Pool --> Score["Score<br/>source weight x seed weight<br/>+ artist affinity<br/>- recent play penalty"]
    Score --> Div[Diversify by artist]
    Div --> Rows["Quick picks, Because you like,<br/>Mixed for you, hero"]
```

- A listen loses half its weight every 14 days and adds nothing after 90 days.
- A song dropped in its first seconds stays out for 14 days. An artist skipped three
  times in that period sits out too. Likes and follows win over skips.
- At most a quarter of a row is songs heard in the last 90 days.

## Watch: providers and the sandbox

Providers are JavaScript modules from a source's manifest. They never run in the Dart
isolate. Each call runs in a fresh Web Worker inside a hidden WebView that has no network
access of its own; every request goes through the Dart host.

```mermaid
sequenceDiagram
    participant W as WatchRepository
    participant S as SandboxHost (Dart)
    participant D as Sandbox document (WebView)
    participant K as Worker (provider code)
    participant F as ProviderFetch
    participant Net as Internet

    W->>S: call(provider, "getPosts", args)
    S->>D: frame with module code and args
    D->>K: start a worker for this call
    K->>D: rpc fetch(url)
    D->>S: octoSandbox channel
    S->>F: fetch(url)
    F->>F: URL guard, DNS check, rate limit, cookies
    F->>Net: request (redirects re-checked per hop)
    Net-->>F: response
    F-->>S: body
    S-->>K: rpc result
    K-->>S: result JSON
    S-->>W: validated into models
```

Guards on the host side:

- Only `http` and `https`. Loopback, private, link-local and similar addresses are refused,
  both as literals and after DNS resolution, on every redirect hop.
- 30 seconds and 32 MiB per request, a per-host rate limiter, a 120 second limit per call.
- Cookies and key-value storage are scoped per source author.
- Provider results are validated before they reach the UI. Stream and image links must be
  `http` or `https`.

Known limits: provider modules are not hash-pinned, and DNS rebinding between the check
and the request is not covered.

## Storage

| Data | Where |
|---|---|
| Liked songs, history, skips, followed artists, watchlist, searches | `library.json` in app support storage |
| Sources, installed providers, manifest cache | `state.json`, module files under `providers/` |
| Provider cookies and key-value data | `cookies.json`, `kv.json` |
| Settings, onboarding profile, video progress | SharedPreferences |

Everything is stored on the device in plain text. Lyrics lookups send the song title,
artist and video id to the lyrics services.
