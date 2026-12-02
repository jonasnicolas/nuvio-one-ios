# Nuvio One for iOS — Design Spec (mirrored from the Android source)

Extracted 2026-12-01 from `~/workspace/nuvio-one` (Kotlin/Jetpack Compose, package `com.nuvio.tv`).
Every value is copied from the cited source file. Where a value is computed at runtime, the
formula is given. Units: dp = density-independent pixels (map 1:1 to iOS points), sp = scalable
pixels for text (map to points at default font scale).

**Defaults resolution (what a fresh install actually shows):**

| Decision | Default | Source |
|---|---|---|
| App theme | **White** | `MainActivity.kt` (`theme = themeAndAccess.first.theme ?: AppTheme.WHITE`), `domain/model/ThemeAccess.kt:32`, `ui/theme/Theme.kt` (`NuvioTheme(appTheme: AppTheme = AppTheme.WHITE)`). `data/local/ThemeDataStore.kt`: `themeSelection.theme` is `null` until the user picks one. |
| Font | **Inter** (variable font) | `data/local/ThemeDataStore.kt` (`selectedFont` falls back to `AppFont.INTER`), `ui/theme/Theme.kt` (`appFont: AppFont = AppFont.INTER`) |
| AMOLED mode / AMOLED surfaces | off / off | `data/local/ThemeDataStore.kt` (`?: false` for both keys) |
| Home layout | **Modern** | `data/local/LayoutPreferenceDataStore.kt:165` (`prefs[layoutKey] ?: HomeLayout.MODERN.name`) |
| Sidebar style | **Legacy** scaffold (Modern sidebar is opt-in) | `data/local/LayoutPreferenceDataStore.kt:239` (`modernSidebarEnabled ?: false`); `MainActivity.kt:1393/1421` picks `ModernSidebarScaffold` only when enabled, else `LegacySidebarScaffold` |
| Sidebar collapsed by default | no (rail visible at 72 dp) | `data/local/LayoutPreferenceDataStore.kt:235` (`sidebarCollapsedKey ?: false`) |
| Modern landscape posters on Home | off (portrait posters) | `data/local/LayoutPreferenceDataStore.kt:247` (`?: false`) |
| Poster card base size | 126 × 189 dp, corner radius 12 dp | `data/local/LayoutPreferenceDataStore.kt:58-60` (`DEFAULT_POSTER_CARD_WIDTH_DP = 126`, `DEFAULT_POSTER_CARD_HEIGHT_DP = 189`, `DEFAULT_POSTER_CARD_CORNER_RADIUS_DP = 12`) |
| Continue Watching card style | CARD | `data/local/LayoutPreferenceDataStore.kt:178` |
| Card depth (3D edge/sheen) effect | disabled | `domain/model/CardDepthStyle.kt` (`enabled: Boolean = false`), `data/local/LayoutPreferenceDataStore.kt:333` |
| Discover page location | inside Search (NOT a sidebar item by default) | `data/local/LayoutPreferenceDataStore.kt:259` (`?: DiscoverLocation.IN_SEARCH.name`) |

---

## 1. Color — primitives

Source: `ui/theme/PrimitiveTokens.kt` (`object NuvioPrimitives`). All colors are `0xAARRGGBB`; alpha is `FF` unless shown.

| Token | Hex | Token | Hex |
|---|---|---|---|
| black | #000000 | neutral200 | #E0E0E0 |
| white | #FFFFFF | neutral100 | #F5F5F5 |
| neutral950 | #0D0D0D | red500 | #E53935 |
| neutral925 | #111111 | red600 | #C62828 |
| neutral900 | #1A1A1A | red300 | #FF5252 |
| neutral875 | #1E1E1E | blue500 | #1E88E5 |
| neutral850 | #222222 | blue700 | #1565C0 |
| neutral825 | #242424 | blue300 | #42A5F5 |
| neutral800 | #2D2D2D | violet500 | #8E24AA |
| neutral750 | #333333 | violet700 | #6A1B9A |
| neutral700 | #4D4D4D | violet300 | #AB47BC |
| neutral650 | #6F6F6F | green500 | #43A047 |
| neutral600 | #808080 | green700 | #2E7D32 |
| neutral500 | #9E9E9E | green300 | #66BB6A |
| neutral400 | #B3B3B3 | amber500 | #FB8C00 |
| rating | #FFD700 | amber700 | #EF6C00 |
| error | #CF6679 | amber300 | #FFA726 |
| warning | #FFB74D | rose500 | #D81B60 |
| success | #4CAF50 | rose700 | #C2185B |
| info | #29B6F6 | rose300 | #EC407A |
| torrent | #7E57C2 | trakt | #ED1C24 |
| premium | #FFD54F | tmdb | #01B4E4 |
| imdb | #F5C518 | mdblist | #7DD3FC |

## 2. Color — default theme palette (White) resolved

Palette definition: `ui/theme/ThemeColors.kt` (`ThemeColors.White` + the defaults in
`data class ThemeColorPalette`). Scheme derivation: `ui/theme/Color.kt` (`class NuvioColorScheme`,
with `amoledMode = false`, `amoledSurfacesMode = false`).

### 2a. Palette-level values

| Role | Value | Origin |
|---|---|---|
| secondary (accent) | #F5F5F5 | White.secondary = neutral100 |
| secondaryVariant | #E0E0E0 | White.secondaryVariant = neutral200 |
| onSecondary | #111111 | White.onSecondary = neutral925 |
| onSecondaryVariant | #111111 | White.onSecondaryVariant = neutral925 |
| accentGradient | [#F5F5F5] (single color → solid brush) | ThemeColorPalette default `listOf(secondary)`; brush rule in `ui/theme/FocusRingStyle.kt` (`createThemeBrush`: 1 color = SolidColor, else linearGradient) |
| focusRing | #FFFFFF | White.focusRing = white |
| focusRingGradient | [#FFFFFF] (solid) | ThemeColorPalette default `listOf(focusRing)` |
| focusBackground | #303030 | White.focusBackground |
| background | #0D0D0D | ThemeColorPalette default = neutral950 |
| backgroundElevated | #1A1A1A | default = neutral900 |
| backgroundCard | #222222 | White.backgroundCard = neutral850 |
| surface | #1E1E1E | default = neutral875 |
| surfaceVariant | #2D2D2D | default = neutral800 |
| panel | #1A1A1A | default = neutral900 |
| overlay | #000000 at alpha 0xD9 (85%) | default `Color(0xD9000000)` |
| field | #222222 | default = neutral850 |
| menu | #1E1E1E | default = neutral875 |
| modal | #1A1A1A | default = neutral900 |
| playerOverlay | #000000 at alpha 0xCC (80%) | default `Color(0xCC000000)` |

### 2b. Resolved scheme roles (what screens actually consume)

Source for every row: `ui/theme/Color.kt` (`NuvioColorScheme`).

| Role | Resolved value |
|---|---|
| Background | #0D0D0D |
| BackgroundElevated | #1A1A1A |
| BackgroundCard | #222222 |
| Surface | #1E1E1E |
| SurfaceVariant | #2D2D2D |
| Panel | #1A1A1A |
| Overlay | #000000 @ 85% |
| Field | #222222 |
| Menu | #1E1E1E |
| Modal | #1A1A1A |
| PlayerOverlay | #000000 @ 80% |
| Divider | #333333 (neutral750) |
| Primary | #9E9E9E (neutral500 — theme-independent) |
| PrimaryVariant | #6F6F6F (neutral650) |
| OnPrimary | #FFFFFF |
| Secondary | #F5F5F5 |
| SecondaryVariant | #E0E0E0 |
| OnSecondary | #111111 |
| OnSecondaryVariant | #111111 |
| TextPrimary | #FFFFFF |
| TextSecondary | #B3B3B3 (neutral400) |
| TextTertiary | #808080 (neutral600) |
| TextDisabled | #4D4D4D (neutral700) |
| TextInverse | #111111 (neutral925) |
| text.onAccent | = OnSecondary #111111 |
| text.onOverlay | #FFFFFF |
| text.metadata | = TextSecondary #B3B3B3 |
| FocusRing | #FFFFFF |
| FocusBackground | #303030 |
| FocusContent | #FFFFFF |
| FocusScrim | #000000 @ 32% |
| focus.accent | = Secondary #F5F5F5 |
| selection.background | #F5F5F5 |
| selection.foreground | #111111 |
| selection.border | #E0E0E0 |
| selection.mutedBackground | #303030 (FocusBackground) |
| selection.mutedForeground | #FFFFFF (TextPrimary) |
| Border | #333333 |
| BorderFocused | #FFFFFF (= FocusRing) |
| BorderMuted | #333333 @ 58% |
| Scrim | #000000 @ 62% |
| ImageScrim | #000000 @ 58% |
| VideoControlsScrim | #000000 @ 72% |
| PosterFallback | #222222 (= BackgroundCard) |
| media.heroScrim | #000000 @ 62% (= Scrim) |
| media.glassPanelTop | #4A4F59 @ 0xD6 (84%) — hard-coded in Color.kt |
| media.glassPanelMiddle | #3F454F @ 0xCC (80%) — hard-coded in Color.kt |
| media.glassPanelBottom | #40474F @ 0xC6 (78%) — hard-coded in Color.kt |
| media.glow | #FFFFFF @ 32% (FocusRing @ 0.32) |
| DisabledContainer | #2D2D2D @ 42% (SurfaceVariant @ 0.42) |
| DisabledContent | #4D4D4D |
| DisabledBorder | #333333 @ 48% |
| DisabledOverlay | #000000 @ 42% |
| Rating | #FFD700 |
| Error | #CF6679 |
| Warning | #FFB74D |
| Success / Watched | #4CAF50 |
| Info | #29B6F6 |
| Unwatched | #808080 |
| Cached | #42A5F5 (blue300) |
| Torrent | #7E57C2 |
| Premium | #FFD54F |
| source.trakt / tmdb / imdb / mdblist | #ED1C24 / #01B4E4 / #F5C518 / #7DD3FC |

AMOLED variants (not default): with `amoledMode`, Background becomes pure black #000000;
with `amoledMode && amoledSurfacesMode`, BackgroundElevated / BackgroundCard / Surface /
SurfaceVariant / Panel / Field / Menu / Modal also become #000000 (`ui/theme/Color.kt`).

### 2c. Other palettes (not default, for reference)

`ui/theme/ThemeColors.kt` also defines Crimson (accent red500 #E53935, ring #FF5252, focusBg
#3D1A1A, card #241A1A), Ocean (accent #1E88E5, ring #42A5F5, focusBg #1A2D3D, bg #0D0D0F,
elevated #1A1A1E, card #1A1F24), Violet (#8E24AA / #AB47BC / #2D1A3D), Emerald (#43A047 /
#66BB6A / #1A3D1E), Amber (#FB8C00 / #FFA726 / #3D2D1A), Rose (#D81B60 / #EC407A / #3D1A2D).
Supporter palettes (Gold, Jade, RoseGold, ArcticBlue, Graphite) are in
`ui/theme/SupporterThemeColors.kt`; the Custom theme is computed in
`ui/theme/CustomThemePalette.kt` (accent = 2nd of 3 user colors, default #EC70A9; surfaces are
base grays lerped toward the accent; `domain/model/CustomThemeColors.kt`).

Theme → wordmark asset mapping: `ui/theme/ThemeBranding.kt` — supporter themes use tinted
wordmarks (`app_logo_wordmark_gold` etc.); White and all standard themes use
`R.drawable.app_logo_wordmark` (`res/drawable/app_logo_wordmark.png`).

---

## 3. Typography

Font families: `ui/theme/Type.kt`. Each family is a single variable font file with
Normal/Medium/SemiBold/Bold mapped onto it: Inter = `res/font/inter_variable.ttf` (default),
DM Sans = `res/font/dm_sans_variable.ttf`, Open Sans = `res/font/opensans_variable.ttf`.
Selectable in Settings (`domain/model/AppFont.kt`: INTER, DM_SANS, OPEN_SANS).

Material TV type scale — source `ui/theme/Type.kt` (`buildNuvioTypography`). All styles use the
selected family; letterSpacing in sp.

| Role | Weight | Size | Line height | Letter spacing |
|---|---|---|---|---|
| displayLarge | Bold (700) | 48 sp | 56 sp | −0.5 sp |
| displayMedium | Bold (700) | 36 sp | 44 sp | 0 |
| headlineLarge | SemiBold (600) | 28 sp | 36 sp | 0 |
| headlineMedium | SemiBold (600) | 24 sp | 32 sp | 0 |
| titleLarge | Medium (500) | 20 sp | 28 sp | 0 |
| titleMedium | Medium (500) | 16 sp | 24 sp | 0.15 sp |
| titleSmall | Medium (500) | 14 sp | 20 sp | 0.1 sp |
| bodyLarge | Normal (400) | 16 sp | 24 sp | 0.5 sp |
| bodyMedium | Normal (400) | 14 sp | 20 sp | 0.25 sp |
| bodySmall | Normal (400) | 12 sp | 16 sp | 0.4 sp |
| labelLarge | Medium (500) | 14 sp | 20 sp | 0.1 sp |
| labelMedium | Medium (500) | 12 sp | 16 sp | 0.5 sp |
| labelSmall | Medium (500) | 10 sp | 14 sp | 0.5 sp |

Semantic text tokens — source `ui/theme/Type.kt` (`buildNuvioTextStyles`):

| Token | = Material style | Overrides |
|---|---|---|
| display | displayLarge | — |
| displayCompact | displayMedium | — |
| headline | headlineLarge | — |
| sectionTitle | headlineMedium | — |
| cardTitle | titleMedium | — |
| body | bodyLarge | — |
| bodyCompact | bodyMedium | — |
| metadata | labelMedium | — |
| badge | labelSmall | weight SemiBold, letterSpacing 0.8 sp |
| button | labelLarge | weight SemiBold |
| tab | titleSmall | weight SemiBold |
| nav | titleMedium | — |
| playerControl | titleLarge | weight SemiBold |

---

## 4. Spacing, size, shape, stroke, elevation, effect, motion tokens

### 4a. Spacing — `ui/theme/SpacingTokens.kt` (`NuvioSpacing.tokens`)

Scale: none 0, hairline 1, xxs 2, xs 4, sm 8, md 12, lg 16, xl 24, xxl 32, xxxl 48, huge 56 (dp).

| Group | Values (dp) |
|---|---|
| screen | horizontal 48, vertical 24, compactHorizontal 32, compactVertical 16, overscanHorizontal 56, overscanVertical 36 |
| rail | horizontalPadding 48, verticalPadding 6, rowGap 24, itemGap 12, headerBottom 14, tailPadding 200 |
| card (panel) | outer 12, inner 16, gap 12, compactGap 8 |
| dialog (panel) | outer 32, inner 24, gap 16, compactGap 12 |
| sidePanel (panel) | outer 36, inner 20, gap 16, compactGap 10 |
| player (panel) | outer 52, inner 16, gap 14, compactGap 8 |
| settings (panel) | outer 32, inner 20, gap 16, compactGap 12 |

### 4b. Sizes — `ui/theme/SizeTokens.kt` (`NuvioSizes.tokens`)

| Group | Values (dp) |
|---|---|
| icons | xs 14, sm 18, md 22, lg 28, xl 36 |
| buttons | compactHeight 40, defaultHeight 52, largeHeight 64, minWidth 96 |
| sidebar | hiddenWidth 0, compactWidth 72, closedWidth 184, expandedWidth 262, expandedItemWidth 148, railItemHeight 52, leadingVisual 34 |
| cards | poster 126×189, posterCompact 112×168, backdrop 320×180, episode 320×207 |
| avatars | sm 34, md 48, lg 82, xl 112, profile 126, profileCompact 104 |
| player | control 44, compactControl 40, timelineHeight 4, sidePanelWidth 360, railWidth 280 |
| settings | railWidth 260, railItemHeight 56, workspaceMinWidth 720, rowMinHeight 64 |
| logo | logoWidth 190, logoHeight 44 |
| menuItemHeight | 48 |

Note: `NuvioSizes.sidebar` (closedWidth 184 / expandedWidth 262) and `NuvioComponents.sidebar`
(collapsedWidth 184 / expandedWidth 230, §4e) disagree on expanded width. The two MainActivity
scaffolds use the **ComponentTokens** values (see §6).

### 4c. Radii & shapes — `ui/theme/ShapeTokens.kt`

Radii: none 0, xxs 2, xs 4, sm 8, md 12, lg 14, xl 16, xxl 20, panel 28, full 999 (dp).

| Shape token | Corner radius |
|---|---|
| posterCard | 12 (md) |
| backdropCard | 16 (xl) |
| collectionCard | 16 (xl) |
| button | 12 (md) |
| iconButton | 12 (md) |
| chip | 999 (full) |
| badge | 4 (xs) |
| dialog | 16 (xl) |
| sidePanel | 20 (xxl) |
| sidebar | 30 (hard-coded) |
| navItem | 999 (full — pill) |
| progress | 2 (xxs) |
| slider | 999 (full) |
| field | 12 (md) |
| menu | 14 (lg) |
| circle | CircleShape (50%) |

### 4d. Strokes, elevations, effects — `ui/theme/StrokeElevationEffectTokens.kt`

Strokes (dp): none 0, hairline 1, thin 1.5, medium 2, focus 2, heavy 3, progress 4, divider 1.
Elevations (dp): none 0, card 2, focused 8, menu 8, dialog 12, overlay 16.
Effects: blurSoft 12 dp, blurPanel 26 dp, blurStrong 40 dp; scrimLightAlpha 0.28,
scrimMediumAlpha 0.52, scrimStrongAlpha 0.78; glowSoftAlpha 0.18, glowStrongAlpha 0.38;
imageOverlayAlpha 0.62; disabledAlpha 0.42; shimmerLowAlpha 0.08, shimmerHighAlpha 0.18.

### 4e. Component tokens — `ui/theme/ComponentTokens.kt` (`NuvioComponents.tokens`)

| Component | Geometry |
|---|---|
| posterCard | 126×189 dp, radius 12, contentPadding 8, focusedBorderWidth 2, focusedScale 1.02 |
| backdropCard | 320×180 dp, radius 16, contentPadding 16, focusedBorderWidth 2, focusedScale 1.02 |
| collectionCard | 320×180 dp, radius 16, contentPadding 16, focusedBorderWidth 2, focusedScale 1.02 |
| continueWatchingCard | 260×146 dp, radius 12, contentPadding 12, focusedBorderWidth 2, focusedScale 1.02 |
| episodeCard | 320×207 dp, radius 16, contentPadding 16, focusedBorderWidth 2, focusedScale 1.02 |
| row | horizontalPadding 48, verticalPadding 6, itemSpacing 12, titleBottomSpacing 14 |
| sidebar | legacyCollapsedWidth 72, legacyExpandedWidth 196, collapsedWidth 184, expandedWidth 230, itemHeight 52, itemWidth 148, iconSize 22, leadingVisual 34, panelRadius 30, contentGap 14 |
| dialog | maxWidth 720, contentPadding 24, cornerRadius 16, actionSpacing 12 |
| sidePanel | maxWidth 420, contentPadding 20, cornerRadius 20, actionSpacing 12 |
| settings | containerRadius 28, secondaryCardRadius 18, railItemHeight 56, workspacePadding 20, rowGap 16 |
| player | overlayHorizontalPadding 52, overlayVerticalPadding 36, controlSize 44, sidePanelWidth 360, railWidth 280, progressHeight 4 |
| buttonHeight 52, chipHeight 32, badgeHeight 20, skeletonCornerRadius 10 | |

### 4f. Layout & media — `ui/theme/LayoutMediaTokens.kt`

Layout: tvSafeHorizontal 48, tvSafeVertical 24, compactSafeHorizontal 32, compactSafeVertical 16,
sidebarContentOffset 54, rowAnchor 0.42, detailsHeroWidthFraction 0.62,
detailsHeroHeightFraction 0.72.
Media: posterAspectRatio 2/3 (0.667), backdropAspectRatio 16/9, heroAspectRatio 16/9,
logoAspectRatio 190/44, thumbnailAspectRatio 16/9, posterFallbackIconFraction 0.28,
backdropGradientStops [0, 0.55, 1], playerOverlayGradientStops [0, 0.65, 1].
Poster shapes (`domain/model/PosterShape.kt`): POSTER aspect 0.675 (default), LANDSCAPE 1.78,
SQUARE 1.0.

### 4g. Motion & focus — `ui/theme/MotionFocusTokens.kt`

Durations (ms): instant 0, quick 125, fast 180, medium 350, slow 450, overlay 400,
sidebarLabelIn 125, sidebarLabelOut 145, sidebarPanelIn 345, sidebarPanelOut 385,
sidebarBloomOut 395, sidebarEnter 385, sidebarExit 145, hero 450, shimmer 1200.
Easings: standard = FastOutSlowIn, emphasized = cubic-bezier(0.2, 0, 0, 1),
decelerate = LinearOutSlowIn, accelerate = cubic-bezier(0.4, 0, 1, 1).
Scales: motion.focusScale 1.02, selectedScale 1.01, pressedScale 0.98, reducedMotionScale 1.0.
Focus tokens: scale 1.02, subtleScale 1.01, pressedScale 0.98, disabledScale 1.0,
scrollViewportTarget 0.42, longPressInitialDelay 360 ms, longPressRepeat 72 ms.
Focus tween = 180 ms standard easing; focus spring = Spring.DampingRatioNoBouncy /
Spring.StiffnessMediumLow (alternative spec in the same file).

## 5. Focus / selected state spec (app-wide)

Sources: `ui/theme/FocusRingStyle.kt`, `ui/theme/Color.kt`, `ui/theme/ComponentTokens.kt`,
`ui/theme/MotionFocusTokens.kt`.

- **Focus ring**: a border drawn with the theme's focus-ring brush. For the default White theme
  the brush is a **solid #FFFFFF** (single-color gradient → `SolidColor`; multi-color palettes
  produce a linear gradient). Ring width: 2 dp for cards (`focusRing.border(spacing.xxs)` in
  Modern home; component `focusedBorderWidth = 2`; strokes.focus = 2).
- **Focus background**: focused rows/chips/nav items fill with FocusBackground **#303030**;
  focus content color is #FFFFFF.
- **Focus scale**: cards scale to **1.02** over 180 ms with FastOutSlowIn easing (TV-material
  card components; component token `focusedScale = 1.02`). Selected (not focused) scale 1.01,
  pressed 0.98. Exception: Modern home carousel cards do **not** scale — border + optional
  artwork glow only (§7); the legacy sidebar button scales to **1.1** when focused+expanded (§6).
- **Focus glow**: `media.glow` = focus ring color @ 32% alpha; effect alphas glowSoft 0.18 /
  glowStrong 0.38. On Modern home, a glow is only used for collection-folder cards backed by
  artwork; regular catalog cards get the border only.
- **Focus scrim**: #000000 @ 32% behind focused overlays.
- **Selection**: selected container = Secondary #F5F5F5 with OnSecondary #111111 content and a
  #E0E0E0 border (selection tokens); muted selection = #303030 bg with #FFFFFF fg.
- While fast-scrolling (held D-pad), Modern home suppresses card focus chrome entirely (border
  becomes transparent, glow off) until the key is released
  (`ui/screens/home/ModernHomeRows.kt`, `LocalFastScrollActive`).

---

## 6. Shell layout

Source: `MainActivity.kt` (scaffolds), `ui/navigation/NuvioNavHost.kt` (content host),
`ui/theme/ThemeBranding.kt`, `ui/components/BrandWordmark.kt`,
`livetv/calendar/CalendarModels.kt` (`SideMenuPages`).

### 6a. Structure

- Full-screen content (`NuvioNavHost`) on the app Background (#0D0D0D); a modal navigation
  drawer (the sidebar) slides over it. There is no top bar in the shell itself — each root
  screen draws its own header (OneTube has its own, §8). Root screens: Home, Discover, Search,
  Library, Calendar, Live TV, Recordings, Sports, On Demand, OneTube, Music, Settings.
- The drawer is visible only on root routes; it opens with Back / long-press Back / D-pad Left
  at the content edge, and closes on navigation or D-pad Right.
- **Default scaffold = Legacy** (Modern sidebar opt-in, §6d). Default state = closed rail
  (72 dp) because `sidebarCollapsedByDefault` defaults to false; if the user enables "collapsed
  by default", the closed width is 0 and content inset is 0.

### 6b. Legacy drawer geometry (`MainActivity.kt`, `LegacySidebarScaffold` + `LegacySidebarButton`)

| Element | Value | Source |
|---|---|---|
| Drawer background | colors.Background (#0D0D0D) | MainActivity.kt drawer Box |
| Drawer padding | 12 dp all sides (spacing.card.outer) | MainActivity.kt |
| Closed (rail) width | 72 dp (components.sidebar.legacyCollapsedWidth); 0 dp if collapsed-by-default | ComponentTokens + MainActivity.kt |
| Open width | 196 dp (legacyExpandedWidth) | ComponentTokens |
| Item width, open | 148 dp (components.sidebar.itemWidth) | ComponentTokens |
| Item width, closed | animates to 48 dp (sizes.avatars.md), 180 ms standard tween | MainActivity.kt |
| Content left inset | 54 dp (layout.sidebarContentOffset), animated 350 ms; 0 when collapsed-by-default | LayoutMediaTokens + MainActivity.kt |
| Header top spacer | 30 dp | MainActivity.kt |
| Header (no profile selector) | BrandWordmark image, full width × 42 dp high, ContentScale.Fit; asset = theme wordmark (White → `app_logo_wordmark.png`); token logo size is 190×44 dp | MainActivity.kt; ThemeBranding.kt; SizeTokens |
| Header (profile selector shown) | Row 52 dp high, pill shape (radii.full); leading inset 18 dp (lg 16 + xxs 2); avatar circle 34 dp (sidebar.leadingVisual); label starts at x=60 dp; label SemiBold, TextSecondary, → TextPrimary + FocusBackground fill when focused | MainActivity.kt |
| Item list offset | list column padding top 92 dp, bottom 8 dp; inner vertical padding 4 dp; item vertical gap 4 dp | MainActivity.kt |
| Item x-offset | 12 dp (spacing.md) | MainActivity.kt |
| Section divider | 1 dp high, white @ 14% alpha, width = item width, offset x 12 dp, inner padding h 12 / v 5 | MainActivity.kt |
| Nav item height | **42 dp** (fork override; the token itemHeight 52 is not what the legacy button uses) | MainActivity.kt `LegacySidebarButton` |
| Nav item shape | pill (shapes.navItem, radii.full 999) | ShapeTokens |
| Nav item icon | 22 dp (components.sidebar.iconSize), left offset 13 dp | MainActivity.kt |
| Nav item label | left padding 54 dp, right 14 dp (44 dp when a trailing chevron is present); trailing icon 22 dp, right padding 14 dp | MainActivity.kt |
| Label text size | **computed/dynamic**: all labels share one size = the largest size (≤ ambient style size, 16 sp nominal) at which every label fits its width, rounded down to 0.5 sp steps, minimum 11 sp | `SidebarLabels.kt` (`SidebarLabel`, `SidebarLabelSizes`, `MIN_LABEL_SP = 11f`) |
| Focused item scale | 1.1 when focused AND drawer expanded, 180 ms standard easing | MainActivity.kt |
| Focused item border | 1.5 dp (strokes.thin) **transparent** — focus is shown by background + scale only | MainActivity.kt |
| Recording badge | 9 dp circle, #E53935 (red500), at icon top-right (x = 13 + 22 − 6 = 29 dp, y = −9 dp) | MainActivity.kt |

Legacy item colors (animated color transitions, `LegacySidebarButton` in MainActivity.kt):

| State | Background | Label/icon content | Icon only |
|---|---|---|---|
| focused | FocusBackground #303030 | TextPrimary #FFFFFF | #FFFFFF |
| expanded + selected | Secondary #F5F5F5 | OnSecondary #111111 | #111111 |
| collapsed + selected | transparent | — | accent brush (solid #F5F5F5 for White) |
| collapsed + unselected | transparent | TextSecondary #B3B3B3 | TextTertiary #808080 |
| expanded + unselected | transparent | TextSecondary #B3B3B3 | TextSecondary #B3B3B3 |

### 6c. Menu items (default order)

Source: `livetv/calendar/CalendarModels.kt` (`SideMenuPages.DEFAULT_ORDER`) and the
`drawerItems` builder in `MainActivity.kt`. Settings is always pinned to the bottom.
Visibility of several items is a user setting (Menu & Features toggles); Discover is in Search
by default (§0), so a fresh-install sidebar is: Home, Search, Library, Calendar, Live TV,
Sports, On Demand, Recordings, OneTube, Music, then Settings pinned at the bottom.

| # | Item | Icon | Notes |
|---|---|---|---|
| 1 | Home | Material `Home` | hidden if a different start page is chosen |
| 2 | Discover | Material `Explore` | only when Discover location = sidebar |
| 3 | Search | custom `R.raw.sidebar_search` | |
| 4 | Library | custom `R.raw.sidebar_library` | |
| 5 | Calendar | Material `DateRange` | setting-gated |
| 6 | Live TV | Material `LiveTv` | setting-gated; red recording dot when recording and Recordings item is off |
| 7 | Sports | Material `EmojiEvents` | setting-gated |
| 8 | On Demand | Material `VideoLibrary` | setting-gated |
| 9 | Recordings | Material `RadioButtonChecked` | setting-gated; recording badge |
| 10 | OneTube | Material `PlayCircle` | `sectionStart = true` — divider line above it |
| 11 | Music | Material `LibraryMusic` | |
| — | Settings | custom `R.raw.sidebar_settings` | pinned bottom |

A second divider rule: a section line is also drawn above the first Live-TV-family page
(Live TV / Sports / On Demand / Recordings) when the side-menu-line setting is on
(`MainActivity.kt` drawer builder).

### 6d. Modern sidebar (opt-in alternate, NOT default)

Source: `MainActivity.kt` (`ModernSidebarScaffold`, `CollapsedSidebarPill`) + ComponentTokens.
Floating panel laid out at the open width and animated with graphicsLayer scale/alpha (no
relayout): collapsed width 184 dp, expanded width 230 dp (components.sidebar), item height
52 dp, item width 148 dp, icon 22 dp, leading visual 34 dp, panel radius 30 dp, content gap
14 dp. Collapsed state shows a floating pill. Optional background haze/blur
(`modernSidebarBlurEnabled`, default off; blur token blurPanel = 26 dp).

### 6e. Shared sidebar component (used outside the main shell)

`ui/components/SidebarNavigation.kt`: fixed 262 dp wide (sizes.sidebar.expandedWidth),
full height, BackgroundElevated (#1A1A1A) fill, padding vertical 24 / horizontal 16, item gap
12 dp. Header = app name uppercased, titleLarge Bold, in Primary (#9E9E9E). Items 56 dp high
(sizes.settings.railItemHeight), shape radius 15 dp (sidebar.panelRadius 30 / 2); icon chip
32 dp (icons.xl 36 − xs 4) with radius 10 dp (panelRadius / 3), SurfaceVariant (#2D2D2D) fill,
icon 18 dp (icons.sm) in TextPrimary; label titleMedium, TextSecondary → TextPrimary when
focused/selected; focused/selected fill = FocusBackground (#303030); focused border = 2 dp
FocusRing (#FFFFFF).

---

## 7. Home screen — Modern layout (default)

Sources: `ui/screens/home/ModernHomeContent.kt`, `ModernHomeHero.kt`, `ModernHomeRows.kt`,
`ModernHomeRowsList.kt`, `ModernHomeModels.kt`. Home root background = colors.Background
(#0D0D0D), drawn behind everything (`ModernHomeContent.kt`).

### 7a. Overall structure

- A hero backdrop layer sits behind the top of the screen; below it a vertical LazyColumn of
  horizontal rails (Continue Watching first, then Continue Watching "next up"/upcoming,
  On Demand CW, YouTube CW, then one rail per catalog/collection).
- Rows viewport height (the lower region the rails occupy) is **computed**:
  `rowsViewportHeight = screenHeight × 0.52` with portrait posters, `× 0.49` with landscape
  posters (Modern landscape posters default OFF → 0.52). The rows list's bottom content
  padding equals rowsViewportHeight; vertical gap between rows = 24 dp (spacing.xl)
  (`ModernHomeRowsList.kt`).
- Row focus scroll target: a focused row's header is brought to 40 dp from the top
  (`MODERN_ROW_HEADER_FOCUS_INSET = 40.dp`, ModernHomeModels.kt); horizontal rows use the
  layout rowAnchor 0.42 for bring-into-view.

### 7b. Hero

| Element | Value | Source |
|---|---|---|
| Media placement | top-end aligned; width = 0.72 × screen width (`MODERN_HERO_MEDIA_WIDTH_FRACTION`); x-offset +56 dp (spacing.huge) so it bleeds off the right edge | ModernHomeModels.kt; ModernHomeContent.kt |
| Media height | **computed**: `screenHeight − rowsViewportHeight + rowTitleHeight + 14 dp`, capped at screenHeight; rowTitleHeight = titleMedium line height (24 sp) in dp | ModernHomeContent.kt |
| Full-screen mode | when the focused item requests it, media = full screen width × screen height | ModernHomeContent.kt |
| Backdrop image | ContentScale.Crop, aligned TopEnd; crossfade 400 ms (motion.durations.overlay) when the focused item changes | ModernHomeHero.kt |
| Trailer | plays in the hero after focus settles (focus debounce 450 ms, `MODERN_HERO_FOCUS_DEBOUNCE_MS`); overscan zoom 1.35 (`MODERN_TRAILER_OVERSCAN_ZOOM`); meta text fades out over 480 ms while a trailer plays | ModernHomeModels.kt; ModernHomeHero.kt |
| Horizontal scrim gradient | over the left 45% of width (65% in full-screen): stops 0 → bg @ 100%, 0.22 → 86%, 0.46 → 56%, 0.76 → 16%, 1 → transparent (full-screen: 90% / 80% / 42%); bg = colors.Background | ModernHomeHero.kt (`ModernHeroGradientLayer`) |
| Vertical scrim gradient | bottom strip starting at 82% of height (64% full-screen): transparent → 0.40 → bg @ 25%, 0.75 → 65%, 1 → bg @ 100% (full-screen: 0.30 → 35%, 0.60 → 75%) | ModernHomeHero.kt |
| Text block | bottom-start; width = 0.42 × screen width (`MODERN_HERO_TEXT_WIDTH_FRACTION`); padding start 52 dp, end 48 dp (spacing.xxxl), bottom = rowsViewportHeight + 16 dp (spacing.lg) | ModernHomeModels.kt; ModernHomeContent.kt |
| Title logo (clearlogo) | height 100 dp, width min 100 / max 220 dp, ContentScale.Fit, start-aligned; falls back to text title when no logo | ModernHomeHero.kt (`HeroTitleContent`) |
| Title text fallback | headlineLarge (28 sp / 36 sp, SemiBold), TextPrimary, max 2 lines, ellipsis; × 0.92 scale in portrait mode | ModernHomeHero.kt |
| Description | bodyMedium (14/20), TextPrimary, max 4 lines; × 0.90 scale in portrait mode | ModernHomeHero.kt |
| Meta row | items spaced 8 dp (spacing.sm); meta chips: radius 6 dp, hairline (1 dp) border in content color @ 55% alpha, padding h 8 / v 4; divider dots/bars 1 × 12 dp; IMDb/ratings logos 24 dp (spacing.xl) | ModernHomeHero.kt |
| Vertical rhythm in text block | spacedBy 8 dp × titleScale | ModernHomeHero.kt |

### 7c. Rails and cards

Row header (all rails): title in **titleMedium SemiBold** (16 sp / 24 sp), TextPrimary,
padding start **52 dp**, bottom **14 dp** (`ModernHomeRows.kt`, `ModernHomeRowsList.kt`
passes `rowTitleBottom = 14.dp`). Rail body: LazyRow with horizontal content padding 52 dp
(`rowHorizontalPadding = 52.dp`, ModernHomeContent.kt), item gap **12 dp** (spacing.md).

Card sizes are **computed** from the poster-card setting (base 126 × 189 dp, radius 12 dp;
`ModernHomeContent.kt`):

| Card | Formula | Resolved (default settings) |
|---|---|---|
| Catalog poster (portrait) | width = 126 × 0.84 × 1.08; height = 189 × 0.84 × 1.08 | **114.3 × 171.5 dp** |
| Catalog landscape (only when Modern landscape posters enabled) | width = 126 × 1.24 × 1.34; height = width / 1.77 | 209.4 × 118.3 dp |
| Continue Watching — CARD (default style) | width = 126 × 1.24 × 1.34; height = width / 1.77 | **209.4 × 118.3 dp** |
| Continue Watching — POSTER style | = catalog poster size | 114.3 × 171.5 dp |
| Continue Watching — WIDE style | width = 126 × 2.1; height = width × 0.4 (`WIDE_CARD_HEIGHT_RATIO`) | 264.6 × 105.8 dp |
| Focused-card backdrop expansion | a focused portrait card can expand to width = cardHeight × 16/9 (backdrop) with an animated width transition | ModernHomeRows.kt |

Card anatomy (`ModernHomeRows.kt`, `ModernCarouselCard`):

- Container color = BackgroundCard (#222222); shape = RoundedCornerShape(12 dp) (the
  poster-card radius setting, default 12).
- **No title inside the image for portrait cards.** Below the card: title in titleMedium
  **Medium** (16/24), TextPrimary, 1 line, ellipsis, horizontal padding 4 dp (spacing.xs);
  gap card→title = 8 dp (spacing.sm). Under it (2 dp spacer): subtitle (year/type) in
  labelMedium (12/16), TextSecondary, 1 line.
- Landscape/expanded treatment: clearlogo overlaid bottom-start inside the image, height =
  0.34 × cardHeight, max width 0.62 × card width, padding start/end 10 dp, bottom 8 dp, over
  a bottom gradient (`MODERN_LANDSCAPE_LOGO_GRADIENT`); if no logo, the title text sits
  bottom-start with padding start/end 10 dp, bottom 12 dp.
- Card depth effect: off by default (§0).
- Placeholder cards: horizontal sweeping shimmer (1200 ms cycle; shimmer alphas 0.08/0.18).

Card focus (Modern home): border = **2 dp focus-ring brush** (solid white for the default
theme) in the card shape; **no scale**; glow only for artwork-backed collection folders;
chrome hidden during fast scroll (§5).

### 7d. Alternate home layouts (not default)

- **Classic** (`ClassicHomeContent.kt`): full-bleed hero carousel backdrop
  (`HeroCarouselBackdrop`) + token-sized rails below. Catalog posters = base × 1.35
  (`CLASSIC_CATALOG_POSTER_SCALE`) → 170.1 × 255.2 dp at default base; secondary rows =
  base × 1.2 (`CLASSIC_SECONDARY_ROW_POSTER_SCALE`) → 151.2 × 226.8 dp. Cards are the
  TV-material card components, so focus = 2 dp ring + 1.02 scale (§5).
- **Grid** (`GridHomeContent.kt`): the same rails' content as an adaptive vertical grid,
  `GridCells.Adaptive(minSize = posterCardStyle.width)` (126 dp default; landscape min width
  when landscape posters are on), cards keep their PosterShape aspect (poster 0.675).

---

## 8. OneTube screen

Sources: `youtube/YouTubeScreen.kt`, `youtube/YouTubeLiveBadge.kt`, `youtube/YouTubeSettings.kt`,
`youtube/YouTubeViewModel.kt` (`YtTab`). OneTube does **not** use the app theme tokens for its
chrome — it has its own hard-coded palette (below) — but it does use the app font family.

### 8a. Page frame

- The whole page is laid out at **0.90 × density** (`YouTubeContentScale = 0.90f`): every dp/sp
  below is in the page's scaled units, so on a 1080p TV everything renders ~10% smaller than
  the rest of the app and more cards fit. Font scale is unchanged.
- Page padding: top 16 dp; start = fork page inset (54 dp while the sidebar rail is present,
  §6) + 28 dp (`YouTubeEdgeInset`); end = 28 dp.
- Background: transparent over the shell background (#0D0D0D).
- Local palette (hard-coded in YouTubeScreen.kt): **YtRed #FF0033** (accent: selected tab,
  progress bar, spinner, error text, LIVE badge, account avatar), **CardBg #1C1C1E** (card and
  chip background), focused card background **#2E2E34**, header clock gray **#9A9AA5**,
  channel text **#9A9AA5**, detail text **#7E7E8A**, search hint / pinned label = Material Gray.
- Header + tab strip collapse (hide) when scrolling down into the cards; they return on Back
  or scrolling to top. Collapse animation: expand 220 ms + fadeIn 160 ms; shrink 200 ms +
  fadeOut 120 ms.

### 8b. Header (64 dp high band)

| Element | Spec |
|---|---|
| Clock (far left, on by default) | device time format, 15 sp Medium, #9A9AA5 (`HeaderClock`) |
| Center title block | centered Row, gap 10 dp, max width 320 dp (220 dp while search is open): OneTube mark image `res/drawable/onetube_mark_red.png` at 36×36 dp + title text **26 sp ExtraBold**, white, 1 line ("OneTube", or the channel/playlist name on sub-pages). On narrow screens (< 1100 dp wide) the account chip hides while search is open. |
| Right cluster | gap 12 dp: search IconChip (or the expanded search box), settings IconChip, AccountChip |
| IconChip | 46×46 dp circle, CardBg fill, icon 22 dp white; focused: 2 dp white border |
| Search box (expanded) | 280 dp wide, radius 24 dp, CardBg fill, 2 dp white border when focused/editing; inner padding h 20 / v 10; text 18 sp white; hint "Search" in Gray 18 sp; clear button 24 dp |
| AccountChip | pill radius 24 dp, CardBg (focused #303036 + 2 dp white border), padding start 6 / end 14 / v 6, gap 9 dp; avatar circle 28 dp (YtRed when signed in, #34343A when not) with initial/"?" in 12 sp Bold white; name 14 sp SemiBold white |

### 8c. Tab strip

- Horizontally scrolling Row, centered, padding top 8 / bottom 10, chip gap 6 dp. Scroll
  chevron cues appear at an edge when more tabs exist that way (same 32 dp black-70% circle
  style as row cues, §8e).
- Tabs (enum order, `YtTab`): Home, Subscriptions*, History*, Playlists*, Live, Music, Gaming,
  News, Sports, Shorts, Channels* (* = needs sign-in; Subscriptions/History/Playlists/Shorts/
  Channels render as grids, the rest as rails). Visibility and order are user-editable in
  Settings (YouTube tab order editor); default = all visible in enum order.
- **TabChip**: label 16 sp, white; weight Bold when selected, Normal otherwise; fill =
  **YtRed #FF0033 when selected**, CardBg #1C1C1E otherwise; radius 20 dp; padding h 14 / v 9;
  focused: 2 dp white border.
- Pinned playlists row (only when the user has pinned playlists): label "Pinned" in Gray
  14 sp + TabChips, gap 10 dp, bottom padding 10 dp.
- Error line (when present): YtRed text, bottom padding 8 dp.

### 8d. Content — rails mode (Home / Live / Music / Gaming / News / Sports tabs)

- Vertical LazyColumn, row gap **26 dp**, bottom content padding 36 dp.
- Row title: **22 sp Bold**, white (no left padding — rows start at the page inset).
- Cards row: LazyRow, gap **16 dp**, top padding 10 dp under the title.
- Card width is **computed**: `rowCardWidth = clamp( (screenWidthDp / 0.90 − (startInset + endInset) − 16 × (columns − 1)) / columns, 150, 340 ) dp`, where `columns` = the "Posters per row" setting (default **5**, range 3–5, `YouTubeSettings.posterColumns`). At 5 columns on a 1080p TV this lands at the 340 dp cap, so ≈ 4 cards visible with the next peeking — matching the source comment.

### 8e. Content — grid mode (Subscriptions / History / Playlists / Shorts / Channels tabs, and search/channel results)

- LazyVerticalGrid, `GridCells.Fixed(columns)` with the same posters-per-row setting
  (default 5); horizontal gap 14 dp, vertical gap 16 dp; content padding top 4 / bottom 36 dp.
- Channels tab uses a split view instead: channel list 300 dp wide (rows 6 dp apart, radius
  10 dp, focused 3 dp white border) + the selected channel's grid beside it, gap 16 dp
  (`ChannelsSplit`).

### 8f. Video card anatomy (`ItemCard`)

- Card = vertical Column, radius **14 dp**, clipped; background CardBg #1C1C1E, focused
  **#2E2E34**; **focused border 3 dp white** (radius 14). No scale.
- Thumbnail: full card width, **16:9** aspect, black background; image Crop (Shorts thumbnails
  use Fit, letterboxed into the same 16:9 box).
- Focused + not opened: an inline video preview replaces the thumbnail (when previews are on
  in Settings); with previews off, a centered play cue: 52 dp circle, black @ 70%
  (`0xB3000000`), PlayArrow icon 30 dp white.
- Duration / kind badge: bottom-end of the thumbnail, offset 6 dp; 12 sp white text; padding
  h 6 / v 2; radius 4 dp; background black @ 80% (`0xCC000000`), or **YtRed** when the badge is
  "LIVE". Channel cards show a "Channel" tag and playlists a "Playlist" tag in the same slot.
- Resume badge (watched 5–94%): top-start, offset 8 dp; "Resume" 11 sp SemiBold white on
  black @ 80%, radius 5 dp, padding h 7 / v 3.
- Progress bar: bottom of the thumbnail, full width, 4 dp high; track black @ 60%
  (`0x99000000`); fill = watched fraction in **YtRed** (100% when ≥ 95% watched). Not shown
  for live items.
- Text block: padding h 11 / v 10 dp.
  - Title: **14.5 sp / 19 sp line height, Medium**, white; fixed-height 40 dp box (2 lines);
    2 lines with ellipsis normally; while focused it becomes 1 line and **marquees**
    (basicMarquee scroll).
  - Channel line: 12 sp, #9A9AA5, 1 line (a 16 dp spacer keeps the block height when absent).
  - Detail line (views · age, joined with "  ·  "): 11.5 sp, #7E7E8A, 1 line (16 dp spacer
    when absent).
- Long-press (550 ms hold) opens the item menu dialog (Open channel, Subscribe, Save to
  playlist, Pin, etc.); the menu uses the shared `NuvioDialog` component.

### 8g. States and player-adjacent pieces

- Loading: centered CircularProgressIndicator in YtRed.
- Empty / sign-in / error states (`Message`): centered column, gap 12 dp; title 22 sp
  SemiBold white centered; detail 16 sp Gray centered; action = a selected-state TabChip
  (red pill).
- Player LIVE badge (`YouTubeLiveBadge.kt`, shown over the player while controls are up):
  container padding 20 dp from the corner; fill **#E50914**, radius 4 dp; inner padding
  h 8 / v 3; text "LIVE" 12 sp Bold white. (Note: #E50914 here vs #FF0033 for the in-feed
  LIVE badge — both are in the source, kept as-is.)
- Suggestion list and account panels reuse TabChip / AccountRow styling from the same file.

---

## 9. Ambiguities and conflicts found in the source

1. **Composition-local defaults disagree with the runtime default.** `ui/theme/Theme.kt`:
   `LocalNuvioColors` defaults to `NuvioColorScheme(ThemeColors.Ocean)` and
   `LocalNuvioFocusRingStyle` defaults to Ocean's ring (#42A5F5), while `LocalAppTheme`
   defaults to `AppTheme.WHITE` and `LocalThemePalette` to `ThemeColors.White`. These locals
   only surface in previews/isolated compositions — `MainActivity` always provides the real
   selection, which is **White** when the user has never picked a theme. This spec's resolved
   palette (§2) follows the runtime path.
2. **Sidebar expanded width has two token values**: sizes 262 dp vs components 230 dp
   (§4b note). The MainActivity scaffolds use the component tokens; the 262 dp value is used
   by the standalone `SidebarNavigation` component.
3. **Legacy sidebar item height**: token says 52 dp, the actual legacy button hard-codes
   42 dp (a fork change to fit more pages). The spec lists the shipped 42 dp.
4. **Sidebar label size is dynamic** (fit-to-width, shared across labels, 11 sp floor) — there
   is no single exact sp value to mirror; the algorithm is specified in §6b.
5. **OneTube ignores the app theme**: its red (#FF0033), card (#1C1C1E) and grays are
   hard-coded and do not change with the app theme or the White palette. Its page also runs at
   0.90× density. Both behaviors are intentional in the source and are specified in §8.
6. **Two different LIVE reds**: #FF0033 (feed badge, = YtRed) vs #E50914 (player badge).
7. **Hero and Modern card sizes are formula-driven** (fractions of screen size and of the
   user-adjustable poster base size). Resolved numbers in §7 assume a 1080p-class screen and
   default settings; the formulas are the byte-for-byte truth.
8. **Menu item visibility/order and OneTube tab visibility/order are user settings.** §6c/§8c
   give the factory defaults; a configured device can differ.
