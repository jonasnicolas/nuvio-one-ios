# Nuvio One for iOS — Full Port Plan

Set 2026-11-29. Jonas picked full scope (OneTube-only was offered and declined).
Source: `zoga2o3-ops/Nuvio-One`, GPL-3.0, cloned at `~/workspace/nuvio-one` (surveyed 2026-11-29).

## What the source is

- Kotlin + Jetpack Compose, Android TV only. **No Kotlin Multiplatform, no iOS target anywhere** — the port is a native Swift rewrite that treats the Kotlin code as the specification.
- ~1,393 Kotlin files in the app module, plus a 412-file YouTube engine module.

### Module map (verified from the clone)

| Source piece | Size | What it does | iOS counterpart |
|---|---|---|---|
| `app/.../ui` | 541 kt | All screens: home, details, search, settings, player UI | SwiftUI views, rewritten |
| `app/.../data` | 246 kt | Addon engine, repositories, profile sync, downloads | Swift services, URLSession |
| `app/.../core` | 214 kt | Player glue, networking, utilities | AVFoundation + Foundation |
| `app/.../livetv` | 196 kt | Guide, EPG, Xtream/M3U/Stalker, recordings | Swift, XMLTV parser |
| `app/.../domain` | 64 kt | Business logic | Swift, near 1:1 translation |
| `app/.../music` | 60 kt | Music (see repo's MUSIC-PORTING.md) | Swift |
| `app/.../youtube` | 26 kt | OneTube screens | SwiftUI views |
| `mediaservicecore/youtubeapi` | 412 files | **liskovsoft YouTube engine**: InnerTube API client, OAuth sign-in, `nsigsolver` (JS), `potokennp2` PO-token generator (WebView-based) | Swift engine; JS solver in JavaScriptCore, PO token in WKWebView |
| `libmpv-android` + `ffmpeg-decoder-downmix` | native | Playback core (mpv) | AVPlayer first; MPVKit for formats AVPlayer can't play (MKV etc.) |
| `vpn-core` + `vpn-android` | — | WireGuard VPN | WireGuardKit + NetworkExtension (needs paid dev account) |
| `release_test_cases.csv` | — | The project's own release checklist | Reused as the parity checklist for the port |

## Target design

- **Native Swift + SwiftUI**, iOS 17+ (covers every household iPhone).
- Engines are re-implemented in Swift from the Kotlin behavior, module by module, in the same separation as the source: a `YouTubeEngine` (InnerTube + solvers), an `AddonEngine` (Stremio-format manifest/catalog/stream over HTTP JSON), a `LiveTVEngine` (M3U/Xtream/Stalker + XMLTV EPG), each behind protocols mirroring `mediaserviceinterfaces`.
- Nuvio account sign-in and profile sync behave as in the source, so the same account and "Adults" profile work across Android and iOS.
- Local data in SQLite/SwiftData; settings keys mirror the source so behavior matches screen for screen.

## Phases (each ends in a sideloadable build)

- **P0 — Scaffold.** Public GitHub repo (GPL), Xcode project, GitHub Actions macOS build + sign, AltStore source on GitHub Releases, app shell with navigation, account sign-in, settings store.
- **P1 — OneTube.** Engine port (InnerTube client, nsig solver, PO token, OAuth), browse/search/channel/subscriptions, playback, SponsorBlock/DeArrow behavior as in the source. This phase proves the hardest pipeline end to end.
- **P2 — Movies & shows.** Addon engine, catalogs and rows, details, stream selection, library and Continue Watching, subtitles, debrid (TorBox), Trakt sync. MPVKit player upgrade if AVPlayer hits format limits.
- **P3 — Live TV.** Playlist setup (M3U, Xtream Codes, Stalker), EPG guide, favorites/recents/hidden channels, preview playback. Recordings are limited by iOS background rules; scope them after the guide works.
- **P4 — Music.** Per the source's MUSIC-PORTING.md: YouTube Music sign-in and sections, media servers, local folder.
- **P5 — Sports.** Sports hub and calendar from the source's data feeds.
- **P6 — VPN, downloads, parity.** WireGuard tunnel, download manager, then a full parity pass against `release_test_cases.csv`.

## Build and distribution

- **No Mac on Jonas's desk needed.** GitHub Actions macOS runners compile and sign; the repo is public (GPL), so Actions minutes are free. Jonas directs, AI builds, CI ships — his usual workflow.
- **Apple Developer Program: already covered.** Jonas has a developer account (confirmed 2026-11-29), so TestFlight, year-long installs, and the NetworkExtension entitlement the VPN phase needs are available from P0. No new cost.
- **No App Store.** A YouTube client that strips ads plus an addon streamer will not pass review. Distribution is an AltStore/SideStore source fed by GitHub Releases; household iPhones install and auto-refresh from there.
- **GPL-3.0 duties:** port stays public, license and attribution (zoga2o3-ops, liskovsoft) preserved.

## Standing risks

- **YouTube churn.** YouTube rotates its nsig and PO-token checks; the Android project updates its solvers as they break. The iOS engine inherits that maintenance treadmill — budget for solver updates as a recurring chore, not a one-time port.
- **iOS background limits** constrain recordings and large downloads; both are designed around them, not against them.
- **Effort honesty.** This is a multi-phase program, not a weekend build. Phasing exists so a working app lands at P1 and grows; the full-parity line is P6.
