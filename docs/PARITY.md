# Parity audit: release_test_cases.csv vs the iOS port (Homeyo)

Audited 2026-12-05 against the Swift sources in `NuvioOne/` (77 files) by
reading and grepping the code, not the docs. "Done" means the code path
exists; most of it is not yet device-verified (see docs/DEVICE-CHECKLIST.md).

Source paths in the tables are relative to
`~/workspace/nuvio-one/app/src/main/java/com/nuvio/tv/` unless they start
with `app/` or `res/`. Sizes estimate the Swift to write: S < 150 lines,
M < 500, L more.

Status key:
- **Done**: implemented in Swift.
- **Partial**: some of it exists; the Notes say what is missing.
- **Missing**: not implemented, and nothing outside the codebase is needed.
- **Blocked**: needs something only the owner can provide (API app
  credentials, a private endpoint, Apple account changes).
- **N/A**: the case targets a platform the port does not ship on (Android
  TV D-pad, Android Mobile, APK self-update, Mac Catalyst).

## Summary

| Status | Count |
|---|---|
| Done | 75 |
| Partial | 0 |
| Missing | 3 |
| Blocked | 11 |
| N/A | 8 |
| **Total** | **97** |

Main gaps that are not blocked: community addons (27, 28) and app
language (78).

The addon player is `Features/Streams/VLCPlayer.swift` (`StreamPlayerView`,
`VLCPlayerController`). OneTube uses a separate AVKit player
(`Features/OneTube/PlaybackScreen.swift`); the player cases below are judged
on the addon player, since the CSV preconditions are addon content.

## Player - Core Playback

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 1. Play video content | Done | Details > Play > StreamsView > StreamPlayerView on libVLC; TorBox links resolved in the player (VLCPlayer.swift, StreamsView.swift). | | |
| 2. Pause and resume playback | Done | Center play/pause button, `togglePlay()` (VLCPlayer.swift). | | |
| 3. Seek forward 10 seconds | Done | `goforward.10` button, `jump(seconds: 10)`. | | |
| 4. Seek backward 10 seconds | Done | `gobackward.10` button, `jump(seconds: -10)`. | | |
| 5. Adjust playback speed | Done | Build 48: speed menu, aspect cycle, gesture layer (double-tap seek, brightness / volume swipes, swipe to seek), Up Next card, auto-select first stream, Settings > Player (VLCPlayer.swift, PlayerSettingsView.swift). | ui/screens/player/PlayerScreen.kt (speed dialog), PlaybackSpeedAwareAudioRenderer.kt, data/local/PlayerSettingsDataStore.kt | S |
| 6. Select audio track | Done | Speaker menu from `audioTrackNames`, `selectAudio`. | | |
| 7. Enable subtitles | Done | Captions menu lists embedded tracks, `selectSubtitle`. | | |
| 8. Disable subtitles | Done | Captions menu "Off". | | |
| 9. Select external subtitle track | Done | "From addons" section: `SubtitleFetcher` queries every addon with a `subtitles` resource, added as a libVLC slave. | | |
| 10. Adjust brightness (Mobile) | Done | Build 48: speed menu, aspect cycle, gesture layer (double-tap seek, brightness / volume swipes, swipe to seek), Up Next card, auto-select first stream, Settings > Player (VLCPlayer.swift, PlayerSettingsView.swift). | none in source (TV app); ui/screens/player/PlayerOverlayScaffold.kt is the tap layer | S |
| 11. Adjust volume (Mobile) | Done | Build 48: speed menu, aspect cycle, gesture layer (double-tap seek, brightness / volume swipes, swipe to seek), Up Next card, auto-select first stream, Settings > Player (VLCPlayer.swift, PlayerSettingsView.swift). | none in source (TV app) | S |
| 12. Buffer indicator display | Done | Loading view with stage text until first frame, spinner on `isBuffering` after. | | |
| 13. Resume playback from last position | Done | `pendingResumeMs` applied once length is known; StreamsView shows "Resume from mm:ss". | | |
| 14. Toggle aspect ratio | Done | Build 48: speed menu, aspect cycle, gesture layer (double-tap seek, brightness / volume swipes, swipe to seek), Up Next card, auto-select first stream, Settings > Player (VLCPlayer.swift, PlayerSettingsView.swift). | ui/screens/player/PlayerAspectScaleUtils.kt, PlayerLetterboxMask.kt | S |
| 15. Controls auto-hide timeout | Done | `scheduleHide()` hides after 4 s while playing (CSV says 5 s). | | |

## Player - Skip Features

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 16. Skip intro with AniSkip | Done | Build 49. `Features/Streams/SkipIntro.swift`: AniSkip v2 skip-times (op, ed, recap, mixed-op, mixed-ed), merged by category in priority order behind a `SkipSegmentProvider` protocol; Skip Intro / Skip Recap / Skip Ending button bottom left in the VLC player, 10 s auto-hide, back with the controls. MAL ids: the source uses Simkl (needs a Simkl client id), so the port uses the public ARM mapping API (arm.haglund.dev): mal: and kitsu: ids for any episode, IMDb / TMDB ids for season 1 only (no TVDB episode map for later seasons). A title ARM doesn't know is not anime and gets nothing. Not device-verified. | data/repository/SkipIntroRepository.kt, data/repository/SimklIdResolver.kt, data/remote/api/SkipIntroApi.kt, ui/screens/player/SkipIntroButton.kt, SkipIntroVisibilityRules.kt | |
| 17. Skip intro with IntroDB | Done (build 56, not device-verified) | Implemented. IntroDB is asked for every title with an IMDb id (episodes and movies) before AniSkip and merged by priority like SkipIntroRepository.kt; because the read API is unverified, it tries api.introdb.app/segments, api.introdb.app/intro and introdb.app/segments in order and shows the outcome in Developer options > "Last IntroDB lookup" for on-device confirmation. | data/remote/api/SkipIntroApi.kt (IntroDbApi), SkipIntroRepository.kt, core/di/NetworkModule.kt | S once unblocked |
| 18. Toggle skip intro setting | Done | Build 49. Settings > Player: Skip Intro (default on) and Automatic Skipping for Intro / Opening, Recap, Outro / Ending (default off), the source's strings. End Credits is left out (IntroDB only). | | |
| 19. Submit intro timestamp to IntroDB | Done (build 56, not device-verified) | Implemented as a helper since there is no documented submit API (Android never had one): the player's "Mark intro" menu captures start/end, copies a text block and opens introdb.app in Safari for the user to paste into the site's form. | none in source | M |

## Player - Gestures

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 20. Double tap to skip forward | Done | Build 48: speed menu, aspect cycle, gesture layer (double-tap seek, brightness / volume swipes, swipe to seek), Up Next card, auto-select first stream, Settings > Player (VLCPlayer.swift, PlayerSettingsView.swift). | none in source (TV app) | S |
| 21. Double tap to skip backward | Done | Build 48: speed menu, aspect cycle, gesture layer (double-tap seek, brightness / volume swipes, swipe to seek), Up Next card, auto-select first stream, Settings > Player (VLCPlayer.swift, PlayerSettingsView.swift). | none in source (TV app) | S |
| 22. Slide to seek | Done | Scrubber Slider shows the target time while dragging and seeks on release. No thumbnail preview (source: ui/screens/player/PlayerSeekThumbs.kt). | | |
| 23. Show controls on tap | Done | Clear tap layer above the libVLC drawable toggles controls. | | |

## Addon Management

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 24. Install addon from URL | Done | Settings > Addons, `AddonStore.add(urlString:)`, stremio:// accepted. | | |
| 25. Remove installed addon | Done | Swipe to delete (`onDelete`). | | |
| 26. Reorder addons | Done | Edit button + `onMove`; order drives Home rows and stream groups. | | |
| 27. Browse community addons | Done (build 56, not device-verified) | Implemented with a curated bundled list (Resources/community-addons.json, 8 public addons, optional remote override via Info.plist COMMUNITY_ADDONS_URL) in a searchable Settings > Addons > Browse community addons screen. | none in source; closest is ui/screens/addon/EssentialAddonSetupScreen.kt | M |
| 28. Install community addon | Done (build 56, not device-verified) | Implemented: each row's Install button goes through AddonStore.add(urlString:) (same validation and error text as pasting a URL) and installed addons show "Installed". | none in source | S |
| 29. Enable and disable addon | Done | Per-addon Toggle; `enabledAddons` feeds Home, search, streams, subtitles. | | |
| 30. Install duplicate addon with same ID | Done | Refused with "That addon is already installed." (AddonError.duplicate). | | |
| 31. Refresh addon list | Done | Build 49. Settings > Addons "Refresh Addons" row and pull to refresh: `AddonStore.refresh()` refetches every manifest regardless of the 6 h TTL, keeps the cached copy for addons that fail and reports how many failed. | | |

## Trakt Integration

All Trakt cases need a Trakt API application (client id and secret; the
source injects `TRAKT_CLIENT_ID` / `TRAKT_CLIENT_SECRET` from
local.properties). No Trakt code exists in Swift (only a brand color).
Shared sources: data/repository/TraktAuthService.kt, data/remote/api/TraktApi.kt,
data/local/TraktAuthDataStore.kt, data/local/TraktSettingsDataStore.kt,
ui/screens/settings/TraktViewModel.kt, TrackingSettingsScreen.kt. Whole
integration is L.

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 32. Authenticate with Trakt | Done (build 56, not device-verified) | Done (PKCE). Settings > Trakt connects with Authorization Code + PKCE (S256) via ASWebAuthenticationSession and homeyo://trakt-callback (no client secret; the source's device code + secret is not ported) and shows the username from GET /users/settings. | data/repository/TraktAuthService.kt, dto/trakt/TraktAuthDtos.kt, ui/screens/settings/TraktViewModel.kt | M |
| 33. Disconnect from Trakt | Done (build 56, not device-verified) | Done. Revokes the token (POST /oauth/revoke with client_id only), clears the "trakt-tokens" Keychain item, sync status and the cached watchlist/collection; local watched marks are kept. | TraktAuthService.kt, TrackingSettingsScreen.kt | S |
| 34. Sync watch history to Trakt | Done (build 56, not device-verified) | Done. "Sync now" / "Send watch history" pushes local WatchedStore marks Trakt doesn't already have via POST /sync/history (movies by imdb/tmdb ids, episodes under shows[].seasons[].episodes[]); new marks are pushed automatically while connected (toggle). | data/repository/TraktTrackingHistoryWriter.kt, TraktTrackingProvider.kt | M |
| 35. Import watch history from Trakt | Done (build 56, not device-verified) | Done. GET /sync/watched/movies and /sync/watched/shows are merged into WatchedStore as a union (never deletes or re-dates local marks); imports also follow the Homeyo account via CloudSync. | data/repository/TraktProgressService.kt, TraktTrackingProgressProvider.kt, ui/screens/home/HomeViewModelContinueWatching.kt | M |
| 36. Scrobble during playback | Done (build 56, not device-verified) | Done. VLCPlayer calls a TraktScrobbler: start on play, pause on pause, stop with progress % on close/end (Trakt adds it to history at >=80%); only IMDb ("tt") or "tmdb:" ids scrobble, and the 90% auto-mark doesn't double-post while scrobbling. | data/repository/TraktScrobbleService.kt, TraktTrackingScrobbler.kt, ui/screens/player/PlayerRuntimeControllerScrobble.kt, PlayerScrobblePolicy.kt | M |
| 37. Mark episode as watched | Done (build 56, not device-verified) | Done. Every WatchedStore mark/unmark (episode row, previous episodes, season, Home menu) also POSTs /sync/history or /sync/history/remove while connected. | ui/screens/detail/EpisodeOptionsOverlay.kt, EpisodeWatchedProjection.kt, data/repository/TraktEpisodeMapping.kt | M |
| 38. Mark movie as watched | Done (build 56, not device-verified) | Done. Same WatchedStore hook for the movie details button. | ui/screens/home/HomeViewModelLibraryActions.kt, TraktTrackingHistoryWriter.kt | S |
| 39. View Trakt watchlist | Done (build 56, not device-verified) | Done. Library toolbar "Trakt" (and Settings > Trakt > Lists) shows GET /sync/watchlist/movies,shows as a poster grid opening MetaDetailsView (ids.imdb -> "tt..." id, else "tmdb:N"; type movie/series). | data/repository/TraktLibraryService.kt, ui/screens/library/LibraryViewModel.kt, LibraryProviderOrder.kt | M |
| 40. View Trakt collection | Done (build 56, not device-verified) | Done. Same screen's Collection segment reads GET /sync/collection/movies,shows. | data/repository/TraktLibraryService.kt, ui/screens/library/LibraryScreen.kt | S |

## Watch Progress

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 41. Save playback position automatically | Done | Every 90 s while playing and on stop (`saveProgress`), synced via CloudSync when signed in. | | |
| 42. Display continue watching section | Done | First Home rail, `WatchProgressStore.continueWatching` (HomeView.swift). | | |
| 43. Resume from continue watching card | Done | Card opens the stream list for the saved episode; the player resumes at `resumeMs`. | | |
| 44. Up next episode suggestion | Done | Build 48: speed menu, aspect cycle, gesture layer (double-tap seek, brightness / volume swipes, swipe to seek), Up Next card, auto-select first stream, Settings > Player (VLCPlayer.swift, PlayerSettingsView.swift). | ui/screens/player/NextEpisodeEndPromptOverlay.kt, PlayerNextEpisodeRules.kt, PostPlayOverlay.kt, PlayerAutoplaySessionRules.kt | M |
| 45. Clear watch progress for item | Done | Long press > "Remove from Continue Watching". | | |
| 46. Progress percentage display | Done | Accent progress bar at `entry.fraction` on each card. | | |
| 47. Continue watching limit (30 items) | Done | Build 49. Home shows at most 30 cards (`.prefix(30)`). The Kotlin source caps recent progress at 300 items; the CSV asks for 30. | | |

## Home Screen

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 48. Display catalog rows from addons | Done | One rail per `showsOnHome` catalog, loaded three at a time (HomeView.swift). | | |
| 49. Load featured content | Done | Modern hero with backdrop, clearlogo, meta chips (`heroItem`). | | |
| 50. Navigate to content details | Done | Poster NavigationLink to MetaDetailsView. | | |
| 51. Pull to refresh | Done | Build 49. `.refreshable` on Home: forced addon manifest refresh, then the rows reload in place (old rows stay until new ones arrive). | | |
| 52. Display This Week section | Done | Build 50. "This Week" rail under Continue Watching (Features/Home/ThisWeek.swift): episodes of followed series (Library, watch progress, shows with watched episodes; up to 40) from each show's addon meta `videos[].released`, aired in the last 7 days (newest first) then airing in the next 7 ("Upcoming" badge). Aired cards open the sources, upcoming ones the details; watched ones carry a check. The TV source has no such row, so this follows the CSV. Not device-verified. | ui/screens/home/ContinueWatchingNextUpReconciliation.kt, ContinueWatchingAiringRules.kt, ContinueWatchingReleaseRefresh.kt | |
| 53. Toggle This Week section | Done | Build 50. Settings > Home > This Week switch (default on), synced with the Home catalog settings. | ui/screens/settings/LayoutHomeSettings.kt | |
| 54. Manage catalog visibility | Done | Build 50. Settings > Home lists every Home-eligible catalog of the enabled addons in Home order with a switch ("Disabled on Home") and Edit to drag; Reset puts back addon order with all on. Home follows it at once (`HomeLayoutSettings`, `HomeViewModel.relayout`). Saved on the device and synced to home_catalog_settings (migration 20261206000000). Not ported: "Follow addons order" and collections. | ui/screens/addon/CatalogOrderScreen.kt, CatalogOrderViewModel.kt (toggleCatalogEnabled, disabledHomeCatalogKeys), core/sync/HomeCatalogSettingsSyncService.kt | |
| 55. Load more content in catalog | Done | `loadMore` on the last card's `onAppear`, skip paging. | | |

## Search

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 56. Search for content by title | Done | Every searchable catalog of enabled addons, `search=` extra (SearchView.swift). | | |
| 57. Display search results grid | Done | One poster rail per catalog. | | |
| 58. Navigate to result details | Done | NavigationLink to MetaDetailsView. | | |
| 59. Clear search query | Done | Build 49. Clear (x) button in the search field while it has text; empties query and results, keeps focus. | | |
| 60. Handle no results | Done | "No results." for queries of 2+ characters. | | |

## Content Details

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 61. Display movie metadata | Done | Title / logo, year, runtime, IMDb, genres, description (MetaDetailsView.swift). | | |
| 62. Display series metadata | Done | Same hero; seasons shown as chips (no explicit "N seasons" text). | | |
| 63. Select season | Done | Season chips update the episode list. | | |
| 64. Display episode list | Done | Episode rows with thumbnail, number, title, overview, date. | | |
| 65. View cast information | Done | Build 51. With TMDB enrichment on (Credits field): "Creator and Cast" rail of round photos with name and character; Director (movies) or Creator (series) first, else Writer, and a "Director: / Creator:" line. Without TMDB the addon's names line stays ("Cast: a, b, c"). No person detail screen (source: ui/screens/cast/CastDetailScreen.kt). Not device-verified. | ui/screens/detail/CastSection.kt, core/tmdb/TmdbMetadataService.kt | |
| 66. View IMDB rating | Done | "IMDb x.x" chip from `imdbRating`. | | |
| 67. Play content from details | Done | Play / Play SxEy opens StreamsView. | | |
| 68. Add to library | Done | Library toggle with confirmation (LibraryStore, synced). | | |
| 69. Remove from library | Done | Same toggle, or long press in Library. | | |
| 70. TMDB enrichment | Done | Build 51. `Addons/TMDB.swift` (TmdbService / TmdbMetadataService / MetaPreviewEnricher): one details request per title with append_to_response (credits, images, videos, ratings, recommendations, external ids), cached in memory and on disk (Caches/tmdb, 24 h; id lookups 30 days). Details: logo and backdrop, localized title, description, genres, TMDB rating chip, runtime, age rating, status / country / language, cast with photos, production companies and networks with logos, YouTube trailers (open in YouTube), the movie's collection, "More like this" (Powered by TMDB; cards open via their IMDb id, TMDB data if no addon knows them), episode titles / overviews / stills. Home hero with "Enable on Modern Home". Addon data shows first; no key, no network or a TMDB error leaves it untouched. Uses the user's own key (no key is built in). Not ported: CJK English-name fallback, alternative titles, per-item localized backdrops for recommendations, Continue Watching enrichment, season posters, person and company browse screens. Not device-verified. | core/tmdb/TmdbMetadataService.kt, MetaPreviewEnricher.kt, TmdbService.kt, data/remote/api/TmdbApi.kt | |

## Stream Selection

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 71. Display available streams | Done | Grouped per addon, title / description, size, Cached / Torrent badges (StreamsView.swift). | | |
| 72. Auto-select first stream | Done | Build 48: speed menu, aspect cycle, gesture layer (double-tap seek, brightness / volume swipes, swipe to seek), Up Next card, auto-select first stream, Settings > Player (VLCPlayer.swift, PlayerSettingsView.swift). | core/player/StreamAutoPlaySelector.kt, StreamAutoPlayPolicy.kt, ui/screens/stream/DirectAutoPlayWatchdogPolicy.kt, ui/screens/settings/PlaybackAutoPlaySettings.kt | M |
| 73. Filter streams by provider | Done | "All" + one chip per addon / plugin group. | | |
| 74. Select specific stream | Done | Tap opens the player (direct URL, TorBox, or external URL). | | |
| 75. Handle no streams available | Done | "No streams found. Install a stream addon ..." message. | | |

## Settings

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 76. Change app theme | Done | Build 52. Settings > Appearance (AppearanceSettingsView.swift, Theme/ThemeStore.swift): the source's non-supporter themes Custom (single color, picker + hex), White, Crimson, Ocean, Violet, Emerald, Amber, Rose with their full palettes (accent, focus, surfaces), plus AMOLED Mode and Pure Black Surfaces; saved locally and applied app-wide (NuvioTheme colors are computed from ThemeStore; RootView redraws). Not ported: supporter themes and gradient custom themes (Nuvio membership), settings style, launcher artwork, ambient mode, font picker (only Inter bundled); the theme is not synced. Not device-verified. | ui/screens/settings/ThemeSettingsScreen.kt, ThemeSettingsViewModel.kt, ui/theme/ThemeColors.kt, domain/model/AppTheme.kt, data/local/ThemeDataStore.kt | |
| 77. Configure TMDB API key | Done | Build 51. Settings > TMDB: one shared key (API key v3 or API Read Access Token v4, sent as Bearer), "Check key", moved over from the old Settings > Plugins key on first launch; Settings > Plugins edits the same key. The source builds its key in and has no field. | ui/screens/settings/TmdbSettingsScreen.kt, TmdbSettingsViewModel.kt, data/local/TmdbSettingsDataStore.kt | |
| 78. Change app language | Done (partial coverage) | Build 53: 37 Localizable.strings generated from the Android translations for the ~390 UI strings whose English text matches exactly (labels, buttons, titles). Settings > Language opens the iOS per-app language page. Build 54: ~430 strings (case and trailing punctuation variants, %@ formats) and 55 shared row / chip / header helpers look labels up via String.localized; titles and other data stay as-is. | app/src/main/res/values-*/strings.xml, ui/util/LanguageUtils.kt, core/util/AppLocaleContext.kt | L |
| 79. Configure player default settings | Done | Build 48: speed menu, aspect cycle, gesture layer (double-tap seek, brightness / volume swipes, swipe to seek), Up Next card, auto-select first stream, Settings > Player (VLCPlayer.swift, PlayerSettingsView.swift). | ui/screens/settings/PlaybackSettingsScreen.kt, PlaybackPlayerSettings.kt, PlaybackSubtitleSettings.kt, PlaybackSettingsViewModel.kt, data/local/PlayerSettingsDataStore.kt | M |
| 80. Toggle TMDB enrichment | Done | Build 51. Settings > TMDB: "Enable TMDB Enrichment" (default off, as in the source), "Enable on Modern Home", Language (the source's list), and the field switches Artwork, Basic Info, Details, Credits, Productions, Networks, Episodes, Trailers, More Like This, Collections; switches apply to an open details screen at once. Not ported: Enrich Continue Watching, Season Posters. | ui/screens/settings/TmdbSettingsScreen.kt (tmdb_enabled) | |
| 81. View legal information | Done | Build 52. Settings > About > Licenses & Attribution (LicensesView.swift): app license (GPL-3.0, zoga2o3-ops / Nuvio One), bundled code with full texts in Resources/Licenses (MobileVLCKit LGPL-2.1, SmartTube / MediaServiceCore MIT (liskovsoft), yt-dlp ejs solver Unlicense, meriyah ISC, astring MIT, crypto-js MIT, Inter OFL-1.1) and data and service credits (TMDB, TorBox, Stremio addons, SponsorBlock, AniSkip / ARM, LRCLIB, sports APIs). Not device-verified. | ui/screens/settings/AboutScreen.kt, LicensesAttributionsScreen.kt | |
| 82. Access developer options | Done | Build 52. Settings > About > Developer options (DeveloperOptionsView.swift, DebugReport.swift), a plain entry (the source shows Debug only in debug builds, no unlock gesture): redacted debug report (the source's DebugReport.kt fields that apply, plus a network log) shown, copied or shared instead of uploaded; Network logging switch (host, status, time of addon and TMDB requests); clear addon manifest cache, TMDB cache, image cache, Live TV channel and guide caches; re-download plugin code; build info. Not ported: member tier, account tab, sync code and Compose highlighter flags, fake library generator, manual sign-in, settings reset (would risk pushing an empty state through cloud sync). Not device-verified. | ui/screens/settings/DebugSettingsScreen.kt, DebugSettingsViewModel.kt, DebugReportDialog.kt, core/diagnostics/DebugReport.kt | |

## Plugin System

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 83. Add plugin repository | Done | Settings > Plugins, URL or short code (PluginsSettingsView.swift, PluginStore.addRepository). | | |
| 84. Install plugin from repository | Done | Adding a repo installs all its providers (as the source does); each has a switch. | | |
| 85. Test plugin functionality | Done | Per-provider "Test" (TMDB 603 movie / 1399 S1E1) via `runSingle`. | | |
| 86. Enable and disable plugin | Done | Provider switches, All on / All off, global switch. | | |
| 87. Remove plugin repository | Done | Delete with confirmation, `PluginStore.remove`. | | |

## Platform: Android TV

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 88. Navigate with D-pad | N/A | Android TV only. | | |
| 89. Focus management on Home | N/A | Android TV only. | | |
| 90. Remote control playback | N/A | Android TV only. iOS analog (lock screen / Control Center / keyboard play-pause via MPRemoteCommandCenter) exists for Music only, not the addon player; folded into the player chunk below. | | |
| 91. Navigate sidebar with D-pad | N/A | Android TV only. | | |

## Platform: Android Mobile

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 92. Touch gesture controls | N/A | Android Mobile only; see 95 for iOS. | | |
| 93. Orientation handling | N/A | Android Mobile only; see 97 for iOS. | | |
| 94. In-app update download | N/A | APK self-updater; iOS updates come through TestFlight. | | |

## Platform: iOS

| Case | Status | Notes | Source files | Size |
|---|---|---|---|---|
| 95. Touch gesture controls | Done | Build 48: speed menu, aspect cycle, gesture layer (double-tap seek, brightness / volume swipes, swipe to seek), Up Next card, auto-select first stream, Settings > Player (VLCPlayer.swift, PlayerSettingsView.swift). | none in source (TV app) | S |
| 96. Handle escape key on macOS | N/A | No Mac Catalyst target in project.yml (iOS only, device family 1,2). If wanted on iPad keyboards: Esc to close the player is S. | | |
| 97. Orientation handling on iPad | Done | All four orientations allowed for iPad in project.yml; the player's controller is a `@StateObject` inside a fullScreenCover, so rotation keeps playback. Not yet device-verified. | | |

## Suggested order

Not-blocked Missing / Partial items, grouped into shippable chunks, highest
user value first.

1. **Addon player controls** (M): playback speed (5), aspect / zoom cycle
   (14), double tap +/-10 s (20, 21), left / right vertical swipes for
   brightness and volume with indicators (10, 11), which closes the iOS
   gesture case (95). Add MPRemoteCommandCenter / Now Playing for the VLC
   player (iOS analog of 90) in the same pass. All in VLCPlayer.swift.
2. **Next episode and autoplay** (M): Up Next prompt at the end of an
   episode (44), auto-select first stream with a setting (72), and a
   Settings > Player page holding default speed, autoplay and subtitle
   language (79).
3. **Skip intro via AniSkip** (M, done in build 49): segment fetch, Skip Intro button, and
   the on/off setting (16, 18). IntroDB (17) plugs into the same code once
   the owner supplies the endpoint.
4. **Home and search polish** (S each, one build; done in build 49): pull to refresh on Home
   with a forced manifest refresh, plus a refresh button in Settings >
   Addons (51, 31); clear button in the search field (59); cap Continue
   Watching at 30 (47).
5. **Catalog visibility** (M, done in build 50): per-catalog show / hide on Home, stored and
   synced like addons (54).
6. **TMDB enrichment** (L, done in build 51): Settings > TMDB page with the key and the
   enable switch (77, 80), metadata enrichment on details and Home (70),
   cast with photos (65).
7. **This Week** (M, done in build 50): recently aired episodes of Library series, with its
   Settings toggle (52, 53). Pairs naturally with local mark-as-watched,
   the non-Trakt half of 37 / 38.
8. **Settings completeness** (M, done in build 52): licenses and attributions screen (81),
   developer options with a debug report (82), theme picker driving
   `NuvioTheme` (76).
9. **Community addons** (M): browse and install from a curated list (27,
   28). Not in the Kotlin source; the owner should decide the list source
   first.
10. **Localization** (L): String Catalog and language picker (78); largest
    and least urgent for a single-household build.

Blocked, waiting on the owner: all of Trakt (32 to 40: Trakt API app
credentials), IntroDB lookup and submit (17, 19: the IntroDB endpoint and
key; submit is not in the source either). VPN is on hold and has no CSV
case.
