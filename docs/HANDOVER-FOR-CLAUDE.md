# Nuvio One for iOS — Build Handover

Written 2026-12-02 for the Claude instance taking over this build. Read this
whole document before touching code; the traps section will save you days.

## 1. Mission

Port **Nuvio One** (an Android TV streaming app, Kotlin + Jetpack Compose)
to **native iOS (Swift / SwiftUI)** as a feature-complete clone whose UI
mirrors the Android app **byte for byte**: same layout, colors, type scale,
spacing, and behavior, driven from the Android source, not from memory or
screenshots. Full scope, in the owner's priority order:

1. **OneTube** — the built-in YouTube client (InnerTube API, no Google sign-in)
2. **Movies / Shows** — Stremio-style addon streaming (Torrentio, MediaFusion, etc.)
3. **Live TV** — addon channels + Xtream Codes providers
4. **Music**, 5. **Sports**, 6. **WireGuard VPN**, downloads, settings parity

Distribution is **TestFlight / sideloading only**. App Store review is not
viable (ad-free YouTube client + addon streamer) and is not a goal.
License is GPL-3.0 (upstream is GPL); the port stays public, attribution kept.

The owner, Jonas, directs AI tools and ships; he does not hand-write code.
His part of every cycle: paste workflow changes when asked, tap "Run
workflow", approve push cards, install TestFlight builds on the household
iPad, and send photos of the device. **His screenshots are ground truth** —
the GitHub mobile app shows stale run states; do not trust its badges.

## 2. Sources

- **iOS port repo (the work):** https://github.com/jonasnicolas/nuvio-one-ios
  (public; local copy `~/workspace/nuvio-one-ios`)
- **Android source (the spec):** https://github.com/zoga2o3-ops/Nuvio-One
  (GPL v3; local clone `~/workspace/nuvio-one`, 470 MB, 3,702 files)
  Key areas: `:app` (UI + features), `:mediaservicecore` (InnerTube/YouTube
  engine, 412 files of liskovsoft-derived code + a modern `innertube/`
  package), `:vpn-core` / `:vpn-android` (WireGuard), `app/nsigsolver/`,
  `app/potoken/` + `app/potokennp2/`, `release_test_cases.csv` (the parity
  checklist for the final phase).
- **PORT-PLAN.md** — phase plan P0–P6 (in this folder).
- **DESIGN-SPEC.md** (~42 KB, in this folder) — the UI source of truth.
  Every value is cited to its Android source file. Headlines: default theme
  "White" is a dark UI (bg #0D0D0D, card #222222, surface #1E1E1E, accent
  #F5F5F5, text #FFFFFF/#B3B3B3/#808080, border #333333); font is Inter
  (variable); Home default layout is "Modern" (hero media 0.72× width, text
  0.42×); shell sidebar is "Legacy" (72 pt closed / 196 pt open). **OneTube
  ignores the app theme**: accent red #FF0033, card bg #1C1C1E, page at
  0.90× density, player LIVE badge #E50914.

## 3. Accounts, signing, and how a build ships

- Apple Developer account: Jonas's, entity **SUPREME HOST LLC**.
  Team ID **VB6ABYSFQ3**. App Store Connect Issuer ID
  **41470835-ef6b-448b-87ab-f58eb2929660**.
- CI uses ASC API key **"Nuvio CI Admin" (key ID VZ584Y52TR, Admin role)**.
  An earlier App-Manager key could not create distribution certs — Admin is
  required. The .p8 private key lives only in the repo secret `ASC_KEY_P8`;
  it never passes through chat. Repo secrets: `ASC_KEY_ID`, `ASC_KEY_P8`,
  `ASC_ISSUER_ID`, `APPLE_TEAM_ID`.
- App record: "Nuvio One", bundle ID `com.jonasnicolas.nuvioone`, SKU
  `nuvioone`, version train 1.0.
- Pipeline: `.github/workflows/build.yml` = unsigned compile check
  (macos-15, XcodeGen, `CODE_SIGNING_ALLOWED=NO`). Green there means
  "compiles", nothing more.
  `.github/workflows/testflight.yml` = signed archive + upload. **The
  assistant's GitHub integration cannot write workflow files (403)**, so the
  editable source is `ci/testflight.yml` in the repo and Jonas pastes it
  over `.github/workflows/testflight.yml` in the web UI whenever it changes.
  Workflow runs are **manual dispatch by Jonas** (the integration cannot
  dispatch either).
- The TestFlight workflow is now self-maintaining on build numbers: the
  archive step passes `CURRENT_PROJECT_VERSION=${{ github.run_number }}`,
  and the upload step **fails the run unless altool prints
  `UPLOAD SUCCEEDED`**. Do not remove either behavior (see §6, trap 1).
- **A build is not "shipped" until it appears in App Store Connect →
  TestFlight → Build Uploads** and Jonas has installed it. Processing after
  upload takes ~30–50 minutes.

## 4. What is built and verified (as of build 1.0 (18), 2026-12-02)

- **P0 scaffold**: XcodeGen project (`project.yml`), Supabase auth REST +
  Keychain (`Auth/`), settings store, AltStore `apps.json`, GPL LICENSE.
- **P1 OneTube engine** (`NuvioOne/YouTube/`):
  - `InnerTubeConstants.swift` — GENERATED from the source's Constants.kt;
    never hand-edit. Only WEB-family clients carry API keys; the iOS client
    (id 5, v21.26.4) has none. Clients: iOS 5, WEB 1, MWEB 2, ANDROID 3,
    ANDROID_VR 28, TVHTML5 7.
  - `InnerTubeClient.swift` — browse/search/player over youtubei v1,
    visitor-data capture/reuse, recursive renderer-walking parser.
  - `StreamResolver.swift` — HLS first, else best progressive format with
    an NSigSolver n-param rewrite; nil for adaptive-only responses.
  - `NSigSolver.swift` — JavaScriptCore harness; solver assets ship as
    base64 parts under `NuvioOne/Resources/` and are joined at runtime.
  - `POTokenProvider.swift` — WKWebView PO-token harness. **It is built
    but never called anywhere** (see defect 2).
- **UI rebuild to the Android look** (builds 3/17): theme tokens
  (`Theme/NuvioTheme.swift`, `NuvioType.swift`), Inter via
  `UIAppFonts` (see trap 3), Legacy sidebar shell in `RootView.swift`,
  Modern Home (`Features/Home/HomeView.swift`), OneTube in its own palette
  (`Features/OneTube/OneTubeView.swift`), Watch/Player with red chrome.
  Recorded deviations: bottom bar instead of sidebar on compact widths;
  Home scrolls as one page; hero has no description/clearlogo (the feed
  carries neither); rail cards crop 16:9 thumbnails into poster boxes
  until P2; no D-pad focus chrome/marquee/shimmer; sidebar icons are SF
  Symbol stand-ins for the Android drawables.
- **Device-verified on the household iPad (build 17)**: app installs and
  launches; new UI renders as spec'd; sign-in screen shows the expected
  "not configured" notice (see defect 3); **OneTube feed works** — the
  Live tab fills with real videos (thumbnails, channels, view/watching
  counts, LIVE badges); Settings renders in theme and (from build 18)
  shows the real bundle version/build.

## 4a. Update, build 1.0 (20), 2026-12-02 (device-verified)

Defects 1 and 2 are FIXED and the Homeyo rename has SHIPPED (builds 19-20,
branch `claude/new-session-r5ei1v`). Verified on the household iPad: Home
fills with titled rows, live and VOD videos play, tapping a thumbnail plays
at once, Homeyo logo shows in the sidebar.

- Playback root cause: the port never used the client the source plays
  with. `VideoInfoService.CLIENT_LIST` puts **VISIONOS** first (client id
  101, v1.02, no PO token). It returns unciphered adaptive URLs (no `n`
  param) plus an `hlsManifestUrl`; AVPlayer plays that HLS. The player
  rotation is now visionOS, iOS, TVHTML5, Android VR, WEB, with the
  source's QueryBuilder body. The stale `signatureTimestamp: 20000` is gone.
  PO tokens, cipher and nsig are not needed for this path. VLCKit is only
  needed if some video comes back without HLS (none reported yet).
- Home root cause: signed out with no history, YouTube returns ONLY a
  `feedNudgeRenderer` ("Try searching to get started") for
  `FEwhat_to_watch` on every client and for the TV `"default"` page the
  source uses. Not a parser bug. Home now tries TV `"default"` (parity),
  then builds rails from TV `FEtopics_live/gaming/news/sports` shelves
  (`shelfRenderer` + `tileRenderer`, now parsed). OneTube tabs browse their
  `FEtopics_*` page, falling back to search (music is empty signed out).
- Tap-to-play mirrors the source (`ItemCard -> activate -> onPlay`).
- Rename: display name Homeyo, owner-supplied logo cut for the dark theme
  (`homeyo_lockup` / `homeyo_mark` part files), cloud mark app icon,
  "HOMEYO ACCOUNT", Settings > About "Based on Nuvio One (GPL-3.0)".
  Bundle ID kept (owner's decision).
- Session tooling notes: this cloud session has real `git push` (binaries
  commit fine; base64 parts kept only for consistency) and can re-run
  failed jobs via `gh api .../rerun-failed-jobs`. Sandbox egress reaches
  youtubei.googleapis.com but NOT www.youtube.com or googlevideo.com, so
  player JSON can be probed here but media cannot. GitHub macOS arm64
  runners were capacity-limited on 2026-12-02 (run 20 needed 3 attempts;
  a re-run keeps the run number, so no duplicate build version).
- The TestFlight workflow is dispatched from the branch dropdown; builds
  19-20 came from `claude/new-session-r5ei1v`, not `main`.

## 4b. Update, builds 21-27, 2026-12-02 (not yet device-verified; see docs/DEVICE-CHECKLIST.md)

- OneTube: one-tap play via PlaybackScreen/PlaybackSession, .playback audio
  session (silent switch), SponsorBlock, Up Next autoplay (TV /next),
  captions (VTT, asr cleanup), quality menu, Settings > OneTube.
- Defect 4 FIXED (owner-approved): the TestFlight workflow revokes only
  DEVELOPMENT certificates named "Created via API" before archiving.
- This session can push `.github/workflows/` directly and dispatch runs
  (`gh api -X POST .../workflows/{id}/dispatches -f ref=<branch>`); Jonas no
  longer pastes workflows or taps Run.
- Movies & Shows: addons (Cinemeta + OpenSubtitles defaults, Settings >
  Addons), catalog Home, details, streams, search (build 25); libVLC player
  for addon streams (MobileVLCKit 3.7.5 from download.videolan.org,
  SHA-256 pinned, CI-fetched into Vendor/, EMBEDDED because it is dynamic,
  device slice thinned to arm64); TorBox device-code / API-key linking,
  cache badges, torrent resolve (build 27). Build 26 crashes at launch
  (framework not embedded): skip it.
- Personal cloud environment "nuvio-one-ios" exists with addon, TorBox,
  SponsorBlock and youtube.com hosts allowed; start new sessions on it to
  test addon APIs from the sandbox.
- Next: P2 slice D (watch progress + Continue Watching), YouTube sign-in
  (youtube.com/activate), then P3 Live TV.

## 4c. Update, builds 28-31, 2026-12-02 (not yet device-verified)

- Build 28: YouTube sign-in via youtube.com/activate (YouTubeAuth actor:
  TV client id/secret scraped from youtube.com/tv base-js, OAuth device
  flow, refresh token in Keychain); TV requests carry Bearer; OneTube
  Subscriptions / History tabs. Untested from the sandbox (www.youtube.com
  blocked here), so the device check is the first real run.
- Build 29: watch progress (local, 90 s cadence, 90% = done) + Continue
  Watching rail on Home + resume in the VLC player. Supabase sync waits
  for defect 3.
- Builds 30-31: Live TV core: Xtream Codes, M3U, addon "tv" catalogs;
  groups / favorites / recents; libVLC live player with zap + banner;
  XMLTV guide (now/next, schedule sheet). Sources live in the Keychain.
  Not ported yet: guide grid, catch-up, recording, multiview, Stalker,
  parental PIN, Xtream get_simple_data_table fallback, Live TV cloud sync.
- GitHub macOS arm64 runners often fail to acquire jobs; re-run with
  rerun-failed-jobs (keeps the build number). Wait ~45 s after a run
  completes before grepping its log for UPLOAD SUCCEEDED.
- Next per PORT-PLAN: P4 Music, P5 Sports, P6 VPN/downloads/parity pass.

## 4d. Update, builds 32-33, 2026-12-02 (not yet device-verified)

- `.claude/skills/ship-build/` (SKILL.md + ship.sh) is the build loop:
  push, dispatch, auto-retry runner outages, require UPLOAD SUCCEEDED.
- Build 32: Music core (WEB_REMIX via youtubei.googleapis.com, Home =
  home + explore + new releases + charts, unfiltered search, album /
  playlist / artist pages, radio; queue player on AVPlayer with itag 140
  AAC, background audio, lock-screen controls; Aurora UI; local library).
- Build 33: Sports core (ESPN scoreboard with the shared GitHub cache as
  fallback, US-order leagues, day tabs, LIVE / COMING UP / FINISHED, game
  cards, SportsMatcher port -> watch on Live TV channels).
- Not ported yet: Music media servers / local / downloads / Party /
  Last.fm / Spotify import / lyrics; Sports follows, standings, reminders,
  alerts, score delay, highlights, multiview.
- Next: P6 (WireGuard VPN needs a Packet Tunnel extension target, its own
  App ID and the Network Extension capability on the Apple account: ask
  Jonas before changing the account), downloads, parity pass against
  release_test_cases.csv.

## 4e. Update, builds 34-35, 2026-12-04 (awaiting device test)

- Owner decisions (2026-12-04): VPN ON HOLD. Make no Apple Developer
  account changes (no App ID, no Network Extension capability, no new
  profile); keep any VPN feature absent/hidden until Jonas raises it.
  Test reporting: Jonas works through docs/DEVICE-CHECKLIST.md and sends
  photos of problems only; silence means it worked.
- Build 34: Sports follows (teams / leagues, My Sports), Pick Your Teams
  (ESPN /teams), Tables (ESPN standings, divisions, the source's columns).
- Build 35: Live TV guide grid (Guide / List switch, 2 h window, 30 min
  slots, now-line, 300-row cap); Music lyrics (LRCLIB synced + YouTube
  Music plain); Navidrome (Subsonic token auth, albums, playlists, stream,
  scrobble, star); Music downloads (Wi-Fi only default, offline first).
- Next after the device pass: fix reported problems first; then remaining
  depth (Sports reminders/alerts/score delay, Live TV catch-up, Music
  WebDAV/local/Last.fm/Spotify import, OneTube DeArrow/feed filters).

## 4f. Update, 2026-12-04: Homeyo Supabase backend + NFL fix (build 36 DELIVERED)

- Backend: dedicated Supabase project "homeyo", ref ublxhppdzyxqdzuwqpke,
  us-east-1, URL https://ublxhppdzyxqdzuwqpke.supabase.co. Not the Android
  Nuvio backend: defect 3 is resolved by this project, not by upstream's
  values. SUPABASE_FALLBACK_URL stays empty (owner's instruction).
- Config.xcconfig carries the URL (escaped https:/$()/…) and the anon key
  (public by design; RLS protects data). The optional Config.local.xcconfig
  include is now LAST (it used to be first and got blanked).
- Schema: supabase/migrations/20261204000000_homeyo_init.sql (profiles +
  sign-up trigger, addons, watch_progress; RLS = own rows only). The
  Supabase connector in this session belongs to another org and can't see
  homeyo, and the sandbox can't reach supabase.co, so Jonas runs the SQL
  in the SQL Editor. Re-runnable.
- App: email sign-up + sign-in + refresh (AuthService), Settings sign-in
  entry, CloudSync for watch_progress + addons. Email confirmation is the
  project's setting: on = "check your email", off = signed in at once.
- NFL "missing" (device test, build 35): the league row only listed leagues
  with games that day (no NFL game on Fri Dec 4). Fixed: all league chips
  always shown, plus "No NFL games on … / Next: <day>".
- Anon key (verified: ref ublxhppdzyxqdzuwqpke, role anon) is in
  Config.xcconfig. Build 1.0 (36) delivered 2026-12-04 with both. The SQL
  is run by Jonas's assistant in the homeyo SQL Editor; sign-up is
  verified on device (checklist "Build 36").
- Order of work now: Jonas's device-checklist photos, in the order sent.

## 4g. Update, builds 37-38, 2026-12-04 (device test of 36 answered)

Jonas's build-36 results: closed = NFL in Sports, Supabase sign-up,
PenguPlay install, MediaFusion (his config). Fixed here:
- 37: TorBox "Link TorBox" on Cached streams was createtorrent 401/403
  mislabelled. Now reuses a torrent already in mylist (by hash), says
  "not linked" only for NO_AUTH / BAD_TOKEN / AUTH_ERROR / 401, and shows
  "TorBox said: <detail>" otherwise. If it still fails on device, the
  photo of that text names the cause (api.torbox.app is blocked here).
- 37: OneTube header chip shows the signed-in account (initial + name);
  Settings footer only when signed out; signed-in Home sports tiles
  (NFL) titled from accessibility label / metadata lines (no "Untitled").
- 38: Plugins (Nuvio JS repos) on JavaScriptCore: Settings > Plugins,
  Resources/Plugins/plugin-runtime.js (fetch / cheerio / URL /
  URLSearchParams / atob / setTimeout / require) + CryptoJS 4.2.0,
  scrapers run after addons on the stream list. Verified offline: all 28
  files of Yoru's Repo (tapframe/nuvio-providers) load and settle in the
  runtime (Node VM harness). CloudStream .cs3 repos refused (Android
  code). TMDB id from Cinemeta moviedb_id, optional TMDB key.
- Follow-ups: plugins table + sync in Supabase (needs a migration run by
  Jonas's assistant), more TorBox detail once the device shows its text.

## 4h. Update, build 39, 2026-12-04 (build 38 playback UX)

Jonas's build-38 report: black screen between source tap and first
frame, player controls stop responding to taps and never return, no way
out but force-quit, no switch-source. Cause of the taps: the SwiftUI tap
gesture sat on the VLC drawable (a UIViewRepresentable) and libVLC's own
subviews swallow touches. Fixed in 39:
- VLCPlayer.swift: the drawable has user interaction off and
  allowsHitTesting(false); a Color.clear tap layer above it toggles the
  controls (auto-hide after 4 s while playing, always back on tap). Swipe
  down closes. Same tap-layer fix in LiveTVView's player.
- Loading state: the player opens immediately with title, source name,
  spinner and stage text ("Getting the link from TorBox…", "Opening
  stream…", "Buffering…") until the first frame (time > 0). TorBox
  resolution moved from StreamsView into the player
  (PlayableStream.resolve); its errors show in the player.
- Close (X, top left) and "Sources" (back to the stream list, same
  title) are visible while loading, on failure ("Choose another
  source"), and in the controls bar.

## 4i. Update, builds 40-41, 2026-12-05 (Jonas away; build on, batch test later)

Owner instruction: keep building in plan order without waiting on device
tests; Jonas batch-tests 39 onward when home (photos of problems only).
Migrations are applied by lil Joos (runs Jonas's Supabase dashboard).
- 40: plugin repos + provider switches sync (CloudSync.syncPlugins, rule
  as addons: a device with no repos adopts, otherwise pushes; 1 s
  debounce). Migration 20261205000000_homeyo_plugins.sql (plugin_repos,
  plugin_providers keyed by repo URL + manifest provider id).
- 41: Library (LOCAL mode of the source's LibraryScreen): details "Add to
  library" toggle, sidebar Library section, type tabs with counts, local
  sort options, genre filter, long-press remove. Sync: migration
  20261205010000_homeyo_library.sql (library_items; union on sign-in,
  per-item push/delete).
- Not ported: Trakt / Simkl / MDBList library sources (need Trakt API app
  credentials from Jonas). Next in plan order: P3 Live TV depth (Stalker
  portals in progress, then catch-up).

## 4j. Update, builds 42-44, 2026-12-05 (P3 Live TV depth)

- 42: Stalker / Ministra portals (LiveTV/StalkerClient.swift actor,
  StalkerWire, StalkerModels; Settings form; create_link at play time;
  now/next from get_epg_info). libVLC can't send the portal's Cookie /
  Authorization to the stream, so portals needing those on the stream
  itself may not play. Portal VOD / series / archive not ported.
- 43: catch-up for Xtream and M3U (LiveTV/CatchupURLBuilder.swift = full
  CatchupUrlBuilder.kt, M3U catchup attributes, Xtream tv_archive, server
  zone from server_info / ZoneFinder rules). Guide grid starts 6 h back
  on catch-up sources; past shows replay with fallbacks; "Back to live".
- 44: parental PIN (ParentalControls.kt): Keychain PIN, adult-name
  auto-lock (default on), manual group locks via long-press, session
  unlocks; locked channels leave All / Favorites / Recent / search.
- Next in plan order: P3 multiview (multiview/*.kt, ~3.8k lines; several
  libVLC players on iPad), recordings are limited by iOS background rules
  (scope later); then P4 Music depth, P5 Sports depth.

## 4k. Update, builds 45-47 + parity audit, 2026-12-05

- 45: Live TV Multiview (multiview/*.kt): 8 layouts, a libVLC player per
  pane, sound on the focused pane, reconnects, picker respecting parental
  locks, add-to-Multiview from list / guide / player.
- 46: Music WebDAV (PROPFIND, Basic auth, Keychain) and Local (folder
  picked in Files, security-scoped bookmark, AVAsset tags). Plain http://
  servers may hit App Transport Security (no exception in project.yml).
- 47: Sports reminders (local notifications, no capability needed), Score
  Delay + Hide Scores, game page from the ESPN summary, highlights (ESPN,
  NHL, MLB, YouTube via OneTube player).
- docs/PARITY.md: audit vs release_test_cases.csv (49 done, 7 partial,
  22 missing, 11 blocked on owner credentials: Trakt, IntroDB address;
  8 N/A). Work proceeds through its "Suggested order", a build per
  chunk; 48 = player controls + Up Next + Settings > Player.

## 4l. Update, builds 48-51, 2026-12-05 (parity chunks 1-7)

- 48: movie/show player: speed, aspect cycle, gesture layer (double-tap
  seek, brightness / volume / seek swipes), Now Playing + remote commands
  (Music yields via NowPlayingOwner), Up Next card, auto-select first
  stream, Settings > Player. Swipe-down-to-close now only from the top 15%
  when gestures are on.
- 49: skip intro via AniSkip (MAL ids from arm.haglund.dev; the source
  uses Simkl, which needs a client id), IntroDB stub disabled; addon
  force refresh, Home pull to refresh, search clear, Continue Watching 30.
- 50: Settings > Home (catalog order / visibility), This Week, mark as
  watched (movies / episodes / seasons). Migration
  20261206000000_homeyo_watched.sql (watched_items,
  home_catalog_settings) for lil Joos to apply.
- 51: TMDB enrichment with the user's own key (Settings > TMDB; shared
  with plugins), cast photos, trailers, collections, More like this.
- PARITY.md after 51: 72 done, 1 partial, 5 missing, 11 blocked, 8 N/A.
  Remaining: settings completeness (52, in progress), community addons
  (owner must name a list source), localization (large).

## 4m. Update, builds 52-53, 2026-12-05 (themes, dev tools, languages)

- Build 52: ThemeStore + Settings > Appearance (8 palettes, custom hex, AMOLED,
  pure black surfaces), Licenses & Attribution (Resources/Licenses), Developer
  options (DebugReport, network log, cache clears).
- Build 53: NuvioOne/Resources/<lang>.lproj/Localizable.strings for 37 locales,
  generated from the Android values-*/strings.xml by exact English match
  (~390 strings). Swift literals in Text/Button/NavigationLink/navigationTitle
  localize automatically; String variables do not. To widen coverage, wrap
  runtime strings in String(localized:) and regenerate. Settings > Language opens
  UIApplication.openSettingsURLString (iOS per-app language).
- After 53, PARITY.md has only owner-blocked items left: Trakt (credentials),
  IntroDB (address), Last.fm / Spotify (keys), community addon list (27, 28,
  source decision), VPN (on hold by Jonas).
- Supabase: plugins, library and watched migrations applied by lil Joos in the
  homeyo dashboard (plugin_repos, plugin_providers, library_items,
  watched_items, home_catalog_settings verified). No migrations outstanding.
- Last.fm: PARKED by Jonas (Last.fm now needs a Pro subscription for API keys).
  Treat like the VPN: do not build it unless he brings it up.
- Spotify: Jonas created a Spotify app (client id in project.yml as
  SPOTIFY_CLIENT_ID). The app uses PKCE only; the client secret is NOT used and
  must never be committed. Redirect URI the app uses: homeyo://spotify-callback
  (must be listed in the Spotify dashboard). The sp_dc / web-player scraping
  path from the Android app is deliberately not ported.
- Spotify import PARKED by Jonas (no Premium, Web API blocked). Build 57 hides
  the Music > Spotify tab via MusicView.Tab.spotifyEnabled = false; code kept.
  Do not revisit unless he brings it up.
- Build 55 (delivered): Spotify import. Music/Spotify.swift (SpotifyAuth PKCE,
  SpotifyAPI, SpotifyImport, SpotifyImporter), Features/Music/SpotifyView.swift,
  MusicLibrary.playlists (UserDefaults music.playlists).
- Build 56: Trakt (Trakt/Trakt.swift, Features/Trakt/*; PKCE only, Trakt
  issues no secret; redirect homeyo://trakt-callback must be on the Trakt app),
  IntroDB lookup (tries api.introdb.app/segments, /intro, introdb.app/segments;
  Developer options shows the last lookup) + Mark intro / Submit helper
  (copies times, opens introdb.app), community addons from
  Resources/community-addons.json (curated list, edit to add).

## 5. Open defects (build 18, device-verified failures)

### Defect 1 — Home tab feed is empty on device (FIXED in build 19, see 4a)
`HomeViewModel` calls `InnerTubeClient.homeFeed()` (browse
`FEwhat_to_watch`, rotating tvhtml5 → mweb → web, first non-empty wins).
On device it returns zero videos ("Couldn't load the feed — No videos came
back") while the OneTube tab, seconds later, loads fine. A cold-start
retry (0.7 s, once) shipped in build 18 and did **not** fix it.
Ranked hypotheses:
1. **Renderer shape**: TVHTML5 browse responses use `tileRenderer`,
   which `extractVideos` does not parse (it handles videoRenderer,
   compactVideoRenderer, gridVideoRenderer, videoWithContextRenderer).
   If mweb/web also return a shape the walker misses for this browseId,
   all three rotations come back empty. Debug by logging the top-level
   renderer keys per client for `FEwhat_to_watch` from a real residential
   connection. Note: sandbox egress to YouTube is unreliable and earlier
   "verified from the sandbox" results did not match device behavior.
2. `FEwhat_to_watch` signed-out may need a params token or a different
   browseId per client (the source's YouTubeServiceManager feeds come
   from the liskovsoft layer, not this browse call — compare against
   `:mediaservicecore` to see what the Android app actually requests).

### Defect 2 — Nothing plays (all feeds) (FIXED in build 19, see 4a)
Tapping any video ends at "No directly playable stream in this response."
`WatchView` → `client.player()` → `StreamResolver.resolve()`. Build 18
made `player()` rotate iOS → TVHTML5 → Android VR → WEB until a response
has `hlsManifestUrl` or a progressive format with a direct `url`. On
device, **no client produced either**. Ranked hypotheses:
1. **PO token is never sent.** `POTokenProvider` exists but is not wired
   into the player path. YouTube increasingly serves playback-grade
   streaming data (direct URLs, HLS manifests) only with a valid PO token.
   The Android source has two provider implementations (`app/potoken/`,
   `app/potokennp2/`) — mirror whichever the source's player path uses,
   and pass the token the way the source does.
2. **Ciphered formats**: responses may carry only `signatureCipher`
   formats (no `url`). The resolver ignores those entirely. The source
   deciphers via its nsig/sig pipeline; `NSigSolver` here only rewrites
   the `n` parameter of already-direct URLs, and its solver entry points
   were never verified against the current player JS (contract check
   still owed).
3. `signatureTimestamp: 20000` in the player body is stale; extractors
   use the sts from the current player response/JS.
4. **DASH strategy**: adaptive-only is YouTube's normal answer for much
   content. Android builds a DASH manifest (`YouTubeMpdServer`) and plays
   it in mpv/ExoPlayer. **AVPlayer cannot play DASH at all**, so a
   complete iOS solution needs either an HLS-or-progressive guarantee
   from the right client+token combo, or a DASH-capable player component
   (VLCKit / libmpv) — decide deliberately; this is the biggest open
   architecture call in P1.

### Defect 3 — Account sign-in cannot work yet
Upstream injects `SUPABASE_URL` / `SUPABASE_ANON_KEY` /
`SUPABASE_FALLBACK_URL` from an uncommitted `local.properties`. The values
are **not in the upstream repo and not in the Br0ck25 launcher APK** —
exhaustively checked. Until Jonas supplies the real values (they belong
in the gitignored `Config.local.xcconfig`), the app shows "This build is
not configured yet" and runs account-free via "Continue without an
account". Do not invent values and do not go hunting for them again.

### Defect 4 — Certificate churn in CI
Automatic signing mints a fresh Development certificate on nearly every
CI run; the account hit Apple's cap once (2026-12-01) and Jonas revoked
9 API-created Development certificates (the Distribution Managed cert
stays). Durable fix still owed: pin CI signing (fixed cert + profile) or
schedule cleanup. It will bite again without one.

## 6. Setbacks and traps — do not repeat these

1. **The silent upload failure (cost ~2 days).** Builds 2, 3, and 16 all
   showed green in GitHub while Apple discarded them. Cause chain:
   XcodeGen's *default generated Info.plist hardcodes `CFBundleVersion`
   "1" and short version "1.0"* — project.yml settings and even
   command-line `CURRENT_PROJECT_VERSION` overrides cannot change a
   literal already in the plist. Every upload after build 1 was therefore
   version "1", Apple rejected it with a 409 duplicate error, and
   **altool exits 0 anyway**, so the step stayed green and App Store
   Connect had no record at all. Tells: upload step durations (real
   delivery ≈ 24–32 s; instant rejection ≈ 4–5 s). Fixes now in place —
   keep all three: (a) `project.yml` info properties pin
   `CFBundleVersion: "$(CURRENT_PROJECT_VERSION)"` and
   `CFBundleShortVersionString: "1.0"`; (b) the workflow passes the run
   number on the archive command line; (c) the upload step greps for
   `UPLOAD SUCCEEDED`. Lesson: **never report a build as delivered from a
   green run; confirm in Build Uploads.**
2. **iOS client cannot feed.** The iOS InnerTube client's browse/search
   responses contain only `elementRenderer` (Litho) payloads — zero
   classic video renderers. Feeds must rotate tvhtml5/mweb/web. The iOS
   client is still the first player client tried.
3. **iOS 26 SDK removed a font API.** `CTFontManagerRegisterFontWithData`
   is not exposed to Swift in the iOS 26 SDK; `FontLoader.registerInter()`
   is a documented no-op and Inter loads via `UIAppFonts` in project.yml
   info properties. The font file itself is assembled from numbered
   base64 parts by the workflow's Decode step (a while loop over part$i —
   glob order scrambles part10 before part2).
4. **Binary files cannot be committed through the assistant's GitHub
   integration** (base64 is stored as literal text), and a single CLI
   argument caps at ~128 KB. Pattern used everywhere: split binaries into
   numbered base64 part files in the repo, join/decode at build or
   runtime (app icon, Inter font, brand wordmark, solver JS).
   `push_files` hangs — commit with `create_or_update_file` per file,
   with the file's full current blob SHA, and verify by reading the tree
   back. Push calls raise approval cards for Jonas; batch pushes into
   one burst while he is at his phone.
5. **Do not conflate the two version numbers.** Marketing version is
   pinned to "1.0" to match the App Store Connect version train; the
   build number is the workflow run number and climbs on its own.
6. **The workflow file itself** (`.github/workflows/testflight.yml`) can
   only be edited by Jonas in the web UI. Keep `ci/testflight.yml` as
   the source, tell him exactly when a re-paste is needed, and verify the
   pasted file at the run's head commit before diagnosing a run.

## 7. Remaining work to full parity

- **P1 finish**: fix defects 1 and 2 (feed shape on Home; playable
  streams incl. PO token wiring, cipher handling, sts, and the DASH
  player decision). Then captions, SponsorBlock, Up Next parity with the
  source. Verify against the source's OneTube behavior on Android.
- **P2 Movies/Shows**: addon manifest fetch + stream resolution
  (Torrentio/MediaFusion class addons), debrid links (TorBox is linked
  per device in Jonas's setup), catalogs, details screens, mpv-grade
  playback requirements (formats the addon ecosystem serves).
- **P3 Live TV**: addon channel lists + EPG, Xtream Codes login flow
  (the Android path is Settings → Live TV → Add Xtream Codes Login),
  guide UI per DESIGN-SPEC.
- **P4 Music**, **P5 Sports**: per PORT-PLAN and the source modules.
- **P6**: WireGuard VPN (`:vpn-core` behavior), downloads, and the final
  parity pass against the source's `release_test_cases.csv`.
- **Cert pinning** (defect 4) and **Supabase values** (defect 3) whenever
  Jonas is ready.

## 8. Rename: "Nuvio One" → "Homeyo" (SHIPPED in build 19, see 4a)

Jonas wants the app renamed from Nuvio to **Homeyo** (his home-hub app
was renamed "Homey" on 2026-11-25; Homeyo is the matching name he chose
for this one). It was requested during the port and never landed — treat
it as a standing requirement, not a nice-to-have. Scope:

- `CFBundleDisplayName` → Homeyo (currently set in project.yml info
  properties as "Nuvio One").
- The wordmark/logo assets: **the artwork already exists — Jonas
  provided the Homeyo logo** (colorful cloud + house mark with a
  blue-to-orange gradient "Homeyo" wordmark; copy saved as
  `homeyo-logo.jpg` in the goal workspace files, and Jonas can attach it
  to the session). The same cloud+house mark is **already the app's
  icon** (wordmark dropped, decoded from `ci/AppIcon1024.b64.txt` by the
  workflow), so reuse that mark in-app. The sign-in screen and sidebar
  currently render the assembled "nuvio one" wordmark from
  `NuvioOne/Resources/Images/` base64 parts; replace with the Homeyo
  mark in the same part-file pattern. One constraint: the provided
  lockup sits on a **white background** while the app UI is dark — use
  the mark with a text treatment on dark, not the white-box lockup.
- In-app strings that say "Nuvio" (sign-in subtitle "The same account as
  the Android and TV apps", Settings labels, export filenames).
- **Decision to surface, not make silently**: the bundle ID
  `com.jonasnicolas.nuvioone`. Changing it means a brand-new App Store
  Connect app record (new TestFlight history, new signing identities);
  keeping it changes nothing user-visible. Recommendation: keep the
  bundle ID, change display name + branding only.
- The upstream Android app stays "Nuvio One" — the rename is iOS-only
  branding; feature parity is unaffected. GPL attribution to the upstream
  project must remain in the license/about text regardless of the name.

## 9. Working rules with Jonas

- Direct, practical, concise. No em dashes. Technical steps as exact,
  one-at-a-time instructions naming the screen/button; multi-item
  checklists confuse — give him one action per message when guiding on
  the phone.
- When he says "identical" or "byte for byte", he means reproduced from
  source (DESIGN-SPEC.md / the Kotlin files), never recreated from
  memory.
- Confirm completion plainly and explicitly ("Build X delivered, check
  Build Uploads for 1.0 (N)"); long silences read as a stall to him.
- Credentials never go through chat: Jonas enters secrets himself
  (GitHub secret fields, Secure Vault cards). Never ask him to paste a
  password or the .p8.
- Anything that changes `.github/workflows/` or needs a Run-workflow tap
  is his step; everything else, do yourself.


## Inputs from Jonas (2026-12-21) — Trakt, IntroDB, community addons

Trakt: app "Homeyo" exists (developer.trakt.tv/apps/283581, Development type). Client ID: _OQXopat8OVpLkfmk96bhhEZp3C4VhZEvpAAhWWXwsw
There is NO client secret. Trakt now issues new apps as PKCE-only ("Not issued. This app signs users in with PKCE"), so implement Trakt sign-in as PKCE with the client ID alone. The Android client-ID-plus-secret / device-activation pattern does not map 1:1. Redirect URI on file: urn:ietf:wg:oauth:2.0:oob. No CORS origins configured.

IntroDB: use https://introdb.app/ as the server address.

Community addons: use a curated JSON list kept in this repo as the source.

Still parked, do not build: Last.fm (needs a paid Pro subscription to issue API keys), Spotify import (built in build 55 but dead without Spotify Premium on Jonas's account), VPN (on hold by Jonas's decision).

Backend unchanged since the Dec 5 note: all four Supabase migrations are applied, nothing outstanding. Account note: Jonas's live account is now jonasnicolas@gmail.com (the Dec 4 info@ account is dormant; its data was copied over on Dec 20). Nothing in the app needs to change for that.

TorBox note: Jonas's TorBox is on the Free Plan, which has NO API key. Do not ask him for one. This is also why a MediaFusion config that needs a TorBox API key cannot be completed unless he upgrades TorBox.

Build order with these inputs: Trakt first (the 9 checklist items), then IntroDB skip/submit, then community addon browse/install from the curated list. Keep shipping builds in chunks as sections land.
