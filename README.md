# Homeyo for iOS

[![build](https://github.com/jonasnicolas/nuvio-one-ios/actions/workflows/build.yml/badge.svg)](https://github.com/jonasnicolas/nuvio-one-ios/actions/workflows/build.yml)

Homeyo (iOS-only branding) is a full native iOS port of [Nuvio One](https://github.com/zoga2o3-ops/Nuvio-One),
the open-source Android TV app by zoga2o3-ops. The Kotlin source is the
specification; this repo is the Swift/SwiftUI implementation.

**License: GPL-3.0**, same as upstream. Attribution: Nuvio One by
zoga2o3-ops; the YouTube engine behavior follows the liskovsoft
`youtubeapi` module vendored in the upstream source.

## Scope

Everything the Android app does, in phases:

- **P0** — scaffold: project, CI, app shell, Supabase account sign-in, settings
- **P1** — OneTube (InnerTube engine, nsig solver, PO token, playback)
- **P2** — movies & shows: addon engine, catalogs, streams, library, debrid, Trakt
- **P3** — Live TV: M3U / Xtream / Stalker playlists, EPG guide
- **P4** — Music
- **P5** — Sports hub
- **P6** — WireGuard VPN, downloads, parity pass against upstream's
  `release_test_cases.csv`

## Building

The Xcode project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen)
and is not committed:

```sh
brew install xcodegen
xcodegen generate
open NuvioOne.xcodeproj
```

CI (GitHub Actions, macOS runner) generates the project and runs an
unsigned compile check on every push.

### Backend configuration

Account sign-in talks to the same Supabase backend as the Android app.
Upstream injects `SUPABASE_URL` / `SUPABASE_ANON_KEY` from a local,
uncommitted properties file; this port does the same. Copy the pattern:

```sh
# Config.local.xcconfig (gitignored, never commit real values)
SUPABASE_URL = https://your-project.supabase.co
SUPABASE_ANON_KEY = your-anon-key
SUPABASE_FALLBACK_URL =
```

Without it the app still builds and runs; sign-in reports that the build
is not configured.

## Distribution

No App Store (a YouTube client plus addon streamer does not pass review).
Builds are sideloaded: TestFlight from the owner's Apple Developer
account, or the AltStore source in `apps.json` at this repo's root,
fed by GitHub Releases.
