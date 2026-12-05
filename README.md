# Octo

Music and watch in one Android app, built with Flutter.

Octo plays music from YouTube Music with background playback, synced lyrics and
recommendations that learn from what you play and skip. Its Watch half browses and
plays movies and shows through third-party provider scripts that run inside a sandbox.

[![CI](https://github.com/mithun50/octo/actions/workflows/ci.yml/badge.svg)](https://github.com/mithun50/octo/actions/workflows/ci.yml)
[![Release](https://github.com/mithun50/octo/actions/workflows/release.yml/badge.svg)](https://github.com/mithun50/octo/actions/workflows/release.yml)

## Features

**Music**
- Home feed with Quick picks, "Because you like" rows and mood chips
- Search with suggestions, filters and history
- Album, artist and playlist pages
- Background playback with lock screen controls, queue, shuffle, repeat and endless radio
- Line and word synced lyrics
- Library: liked songs, history, followed artists
- Import: playlists and albums from Spotify, Apple Music, Deezer and YouTube Music by share link, or from a TuneMyMusic or Exportify CSV file. Tracks are matched to YouTube Music songs and saved as a playlist in the library

**Watch**
- Providers from the Zenda-Cross source are downloaded on first start; other sources can be added
- Provider home rows, search, details, seasons and episodes
- Video player with server failover, subtitles, audio and quality pickers, and resume

**App**
- Dark, glass-styled interface following Mochy Music's design
- Music, Movies or Everything mode
- Onboarding with profile card, favourite artists and provider choice

## Architecture

```mermaid
flowchart TB
    UI["Shell and features<br/>tabs, nav pill, mini player, player sheet"]

    subgraph Music
        Repo[MusicRepository]
        IT[InnerTube client]
        Res[StreamResolver]
        Lyr[LyricsService]
        Reco[Reco engine]
        AH["OctoAudioHandler<br/>audio_service + just_audio"]
    end

    subgraph Watch
        WR[WatchRepository]
        SB["SandboxHost<br/>hidden WebView, one worker per call"]
        RPC["Host RPC<br/>fetch, cookies, key-value"]
        VS["VideoSession<br/>video_player"]
    end

    Lib[("LibraryStore<br/>library.json")]

    UI --> Repo --> IT
    UI --> AH --> Res --> IT
    UI --> Lyr
    UI --> Reco --> Repo
    Reco --> Lib
    AH --> Lib
    UI --> WR --> SB
    SB <--> RPC
    WR --> VS
```

More detail, including the playback and sandbox sequences, is in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

| Path | What lives there |
|---|---|
| `lib/app` | App widget, router, shell (nav pill, mini player, mode switch) |
| `lib/core` | Design tokens, glass, motion, brand intro, settings |
| `lib/music` | InnerTube client, parsers, stream resolver, lyrics |
| `lib/playback` | Audio handler, queue, video session and failover |
| `lib/watch` | Provider sources, sandbox host, host RPC, validation |
| `lib/features` | Screens: home, search, library, player, onboarding, watch, settings |
| `lib/library` | Local library store |
| `tool/sandbox` | Build of the sandbox runtime shipped in `assets/sandbox` |

## Build

Requirements: Flutter 3.44.8 (Dart 3.12.2), Android SDK, JDK 17.

```bash
flutter pub get
flutter run                      # debug on a connected device
flutter build apk --release      # release APK
```

Without signing configuration a release build is signed with the debug key. To sign with
your own key, create `android/key.properties` (it is ignored by git):

```properties
storeFile=/absolute/path/to/keystore.jks
storePassword=...
keyAlias=...
keyPassword=...
```

## macOS (experimental)

The `macos` branch adds a Mac app. Every push to it runs the `macOS` workflow, which builds
`Octo.app` on a Mac runner and uploads a `.dmg` and a `.zip` as the `octo-macos` artifact.

The build is signed ad hoc, not notarized, so macOS blocks it on first launch. After copying
Octo to Applications, run this once:

```sh
xattr -cr /Applications/Octo.app
```

To build it yourself on a Mac with Flutter and Xcode: `flutter build macos --release`.

## Windows and Linux (experimental)

The `desktop` branch adds Windows and Linux apps on top of the Mac one. Every push to it runs
the `Desktop` workflow, which uploads `octo-windows` (a zip; unpack it and run `octo.exe`) and
`octo-linux` (a tar.gz; unpack it and run `./octo`). Linux needs libmpv installed, for example
`sudo apt install libmpv2` (or `libmpv1` on older releases).

Music plays through media_kit (libmpv) on these two platforms. Movies and shows do not work
there yet: the provider sandbox runs in a web view, and webview_flutter has no Windows or
Linux implementation. Lock screen and media key controls are also Android and macOS only.

## Test

```bash
flutter analyze
flutter test --exclude-tags "network || record"   # offline suite, what CI runs
flutter test                                      # also runs the live network tests
```

## Releases

Versions are date based (`year.month.day`). Pushing a tag such as `v2026.12.5` builds signed APKs for every ABI and publishes a GitHub
release with them attached. See [docs/RELEASING.md](docs/RELEASING.md).

## Disclaimer

Octo hosts no media. Music comes from YouTube Music. Watch content comes from third-party
provider scripts that Octo downloads and runs in a sandbox; Octo does not write, review or
control them. You are responsible for how you use the app and for following the laws and
terms of service that apply to you.

## Credits and license

Octo is free software under the [GNU General Public License v3.0](LICENSE) or later.

- Interface design follows [Mochy Music](https://github.com/realidkroo/Mochy-Music) (GPL-3.0).
- The provider sandbox is derived from
  [vega-app](https://github.com/vega-org/vega-app) at commit `9ccc0c8` (Apache-2.0).
- Providers come from [vega-providers](https://github.com/Zenda-Cross/vega-providers).

Full attributions are in [NOTICE](NOTICE).
