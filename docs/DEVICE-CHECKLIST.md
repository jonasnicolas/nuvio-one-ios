# Homeyo device checklist

Checks waiting for the household iPad. Install the **newest build** in
TestFlight (each build includes everything before it), then go down the
list. Send a photo for anything that looks wrong. Ticked items are
device-verified.

## Verified

- [x] Build 19: Home fills with titled rows (Recommended, Live Now, ...)
- [x] Build 19: videos play (live and regular) via Play (HLS)
- [x] Build 19: Homeyo logo in the sidebar
- [x] Build 20: tapping a thumbnail plays

## Pending

### Build 21: playback basics
- [ ] One tap on a thumbnail starts the video (no second tap needed)
- [ ] With the silent switch ON, the video still has sound
- [ ] Closing the player (X, top right) returns to the feed

### Build 21: rename
- [ ] Home-screen icon is the Homeyo cloud and house
- [ ] Settings > About shows "Based on Nuvio One (GPL-3.0)"

### Build 22: player features
- [ ] Captions: on an English video, captions show at the bottom (white with a black outline)
- [ ] CC button (top right) turns captions off and lists the other languages
- [ ] Gear button (top right) lists Auto, 2160p, 1440p, 1080p, 720p, 480p, 360p
- [ ] Up Next: near the end of a short video, an "Up next in N" card shows bottom right
- [ ] Up Next: the next video starts by itself when the first one ends
- [ ] SponsorBlock: on a creator video with a sponsor read, it jumps past it and shows "Skipped: Sponsor"

### Build 24: OneTube settings (build 23 failed on Apple's certificate limit; fixed in CI)
- [ ] Settings > OneTube opens, with Playback and SponsorBlock sections
- [ ] Turning off "Autoplay next video" stops the Up Next card
- [ ] Changing "Default quality" is reflected in the player's gear menu

### Build 25: Movies & Shows (slice A)
- [ ] Home now shows movie and show rows ("Popular - Movie", "Popular - Series", "Featured - Movie", ...) with posters
- [ ] The hero at the top shows a backdrop, the title's logo, year, IMDb rating and a description
- [ ] Scrolling a row to the end loads more posters
- [ ] Tapping a poster opens its details page (backdrop, Play button, description, cast)
- [ ] A show's details page has Season tabs and an episode list
- [ ] Search (sidebar magnifier) finds movies and shows after typing 2+ letters
- [ ] Settings > Addons lists Cinemeta and OpenSubtitles v3, with switches
- [ ] Settings > Addons: pasting your Torrentio (TorBox) manifest URL and tapping "Add addon" installs it
- [ ] With Torrentio added, Play on a movie lists streams grouped by addon
- [ ] Tapping a stream with a direct link plays it, or shows a clear "format isn't supported" message (MKV needs the VLC engine, next)
- [ ] Tapping a torrent stream explains that TorBox support is coming

### Build 27: VLC player for Movies & Shows (slice B). SKIP build 26: it crashes at launch (VLC framework not bundled)
- [ ] A direct-link stream (for example from Torrentio set up with TorBox) plays, including MKV files
- [ ] Surround-audio files (AC3 / DTS) have sound
- [ ] Tapping the video shows / hides the controls; they hide by themselves after a few seconds
- [ ] Play/pause, -10 s / +10 s and dragging the scrubber all work; times show under the bar
- [ ] Speaker menu lists the file's audio tracks and switches between them
- [ ] Captions menu lists the file's embedded subtitles and "From addons" (OpenSubtitles) entries; picking one shows it
- [ ] With the silent switch on, there is still sound

### Build 27: TorBox (slice C)
- [ ] Settings > TorBox > "Link with a code" shows a code and a QR; approving on torbox.app links it by itself
- [ ] (Alternative) pasting a TorBox API key and tapping "Save key" links it
- [ ] With TorBox linked, a plain Torrentio (no key in the URL) stream list shows "Cached" / "Not cached" badges, cached first
- [ ] Tapping a Cached torrent stream shows "Getting the link from TorBox…" then plays in the VLC player
- [ ] For a show episode from a season pack, the right episode plays
- [ ] Tapping a Not cached stream explains it isn't cached

### Build 28: YouTube sign-in (youtube.com/activate)
- [ ] Settings > OneTube > Account > "Sign in" shows a code and a youtube.com/activate link
- [ ] Entering the code at youtube.com/activate (phone or computer) signs in by itself; it then shows "Signed in" with your account name
- [ ] OneTube now has Subscriptions and History tabs after Home, filled with your videos
- [ ] OneTube Home and the OneTube rows show your personal recommendations
- [ ] "Sign out" removes the account and the Subscriptions / History tabs

### Build 29: watch progress + Continue Watching
- [ ] Play a movie (VLC player) for a minute or two, close it: Home now starts with a "Continue Watching" row showing it with a progress bar
- [ ] Tapping it opens the stream list with "Resume from mm:ss"; playing a stream resumes near that spot
- [ ] For a show, the card shows "S1 E3" and resumes that episode
- [ ] Watching past 90% removes it from Continue Watching
- [ ] Long-press a Continue Watching card > "Remove from Continue Watching" removes it

### Build 30: Live TV (slice A: sources, channels, live player)
- [ ] Settings > Live TV > "Add Xtream Codes Login": enter name, server (host:port), username, password; tap Add. The source shows with "Active until …" (or a clear error)
- [ ] (If you have one) "Add M3U Playlist" with a playlist URL also loads channels
- [ ] Live TV (sidebar TV icon) lists groups (All channels + provider categories, with counts) and channels with numbers and logos
- [ ] Tapping a channel plays it full screen with a LIVE badge and a banner (number, name, group) that hides after 5 s
- [ ] Swiping up / down (or the chevrons) changes channel within the group, wrapping around
- [ ] Long-press a channel > Add to Favorites: a Favorites group appears; Recently watched fills as you watch
- [ ] Search channels filters by name

### Build 31: Live TV (slice B: TV guide)
- [ ] After adding a provider, channel rows show "start–end · programme title" with a progress bar (give the guide a minute to download the first time)
- [ ] Long-press a channel > "Show schedule" lists the coming programmes with times, LIVE on the current one
- [ ] The player banner shows "Now" (with progress) and "Next"
- [ ] The refresh button (top right of Live TV) reloads channels and the guide

### Build 32: Music (slice A: YouTube Music, player, background audio)
- [ ] Music (sidebar note icon) opens a dark purple "Aurora" page with Home / Search / Library
- [ ] Home shows rows (Trending, New music videos, Top artists, ...) of square cards
- [ ] Tapping a song plays it; a mini player appears at the bottom (play/pause, next)
- [ ] Tapping the mini player opens Now Playing: big artwork, title, artist, seek bar, previous / play / next, Up next list
- [ ] Shuffle, Repeat (all / one), Like and Radio chips work; Radio fills Up next with similar songs
- [ ] Lock the iPad or leave the app: music keeps playing, and the lock screen shows the song with working controls
- [ ] Search finds songs, artists, playlists; an artist / playlist opens its page with Play and Shuffle
- [ ] When the queue ends, radio continues with similar songs
- [ ] Library shows Liked songs and Recently played

### Build 33: Sports (slice A: scores, schedule, watch on your channels)
- [ ] Sports (sidebar trophy) shows today's games: NFL, NBA, NHL, college, soccer, ... with team logos, records and times
- [ ] Day tabs: Yesterday shows FINAL scores (winner bright, loser dimmed); Tomorrow shows the schedule
- [ ] During a game, it appears under "● LIVE NOW" with the clock (e.g. "3rd · 4:12") and the score updates within ~30 s
- [ ] League chips (NFL, NBA, ...) filter the list; "All Events · N live" counts live games
- [ ] Tapping a game opens it with the network ("On ESPN, ...") and "WATCH ON YOUR CHANNELS" listing your Live TV channels that carry it (best match marked)
- [ ] Tapping a listed channel plays it in the Live TV player

### Build 34: Sports teams and standings
- [ ] Sports > "Follow Teams & Leagues" (top right) opens Pick Your Teams: league chips, team tiles in team colours
- [ ] Tapping a team adds a ★ and it shows under "FOLLOWING · N"; tapping its pill there stops following
- [ ] "Follow all of NFL" (etc.) follows a whole league
- [ ] "★ My Sports" shows only your teams' / leagues' games; your teams show ★ on the cards and come first in LIVE NOW
- [ ] With nothing followed, My Sports says "You're not following any teams yet." with buttons to follow or See Everything
- [ ] "🏆 Tables" shows standings: NFL / NBA / NHL / MLB by division (with conference), soccer tables with P W D L GD PTS, F1 with points behind

### Build 35: Live TV guide grid
- [ ] Live TV opens on the Guide (switch at the top left: Guide / List)
- [ ] Each channel row shows its programmes on a time line with times every 30 minutes and a red "now" line
- [ ] Swiping sideways moves through the next day; swiping up/down scrolls channels with the programmes in step
- [ ] Tapping a programme shows it at the top (title, channel, times, description) with a Watch button
- [ ] Tapping a channel's name (or Watch) plays it full screen
- [ ] Channels without a guide show "No information"

### Build 35 (also): Music lyrics
- [ ] Now Playing has "Lyrics" and "Up next" chips under the controls
- [ ] For a well-known song, Lyrics shows the words; synced lyrics (credited "LRCLIB") highlight the current line and scroll along; tapping a line jumps there
- [ ] Songs with only plain lyrics show them as text (credited "Music catalogue"); songs without any say "No lyrics for this song."

### Build 35 (also): Music > Navidrome
- [ ] Music has a "Navidrome" tab with a Connect form (server URL, username, password)
- [ ] Connecting to your Navidrome server shows "Newest albums" and "Playlists" (with cover art)
- [ ] Opening an album / playlist lists its tracks; Play and Shuffle play them, also in the background and on the lock screen
- [ ] Liking a Navidrome track stars it on the server; plays show up as scrobbles in Navidrome
- [ ] "Disconnect" removes the server from the app

### Build 35 (also): Music downloads
- [ ] Long-press a song > "Download": a clock, then a spinner, then a teal arrow appears on the row
- [ ] An album / playlist page has "Download all"
- [ ] Library > "Downloaded tracks" lists them ("Downloaded · plays offline"); with Wi-Fi off they still play
- [ ] The Wi-Fi switch there: on = "Downloads wait for an unmetered network."; off = "Downloads can use mobile data."
- [ ] Long-press a downloaded song > "Remove download" deletes it

### Build 36: Homeyo account (Supabase) + NFL fix
- [ ] Settings > About shows "Backend configured: Yes"
- [ ] Sign-in screen (or Settings > "Sign in or create account") > "Create account": enter an email + password, tap Create Account
- [ ] Either you're signed in right away, or it says "Check your email to confirm your account, then sign in." (confirm from the email, then Sign In)
- [ ] Settings shows "Signed in as <your email>"; Sign Out works and you can sign back in
- [ ] Signed in: play a movie a minute, then on another device / after reinstalling and signing in, Continue Watching comes back
- [ ] Sports > All Events: the league row always shows NFL, NBA, ... (with "· N" when they have games that day)
- [ ] Tapping NFL on a day without NFL games says "No NFL games on …" with "Next: <day>"; tapping it jumps to that day's NFL games
- [ ] Sports > Tables > NFL shows the divisions (AFC East, …) with W L PCT and more

### Build 37: TorBox resolution, OneTube account state and titles
- [ ] Tapping a Cached Torrentio stream with TorBox linked plays it. If it can't, the message now starts "TorBox said: …" with TorBox's own reason: send a photo of that text
- [ ] Playing the same torrent again starts faster (it reuses the one already in your TorBox list)
- [ ] OneTube header shows your account initial and "Podcast Shenaniganz" instead of "Sign in"; tapping it opens Settings
- [ ] Settings > OneTube no longer shows "Sign in to see your subscriptions…" while signed in
- [ ] OneTube Home's NFL / sports tiles show real titles (no "Untitled")

### Build 38: Plugins (Nuvio JS providers)
- [ ] Settings > Plugins: paste a plugin repo URL (Yoru's / Michat88's / All-in-One) > Add: "Added <name> with N providers"
- [ ] The providers list shows each with a switch; VidEasy-type providers start off and ask before enabling
- [ ] "Test" on a provider says "Found N streams" (The Matrix) or "No results found"
- [ ] On a movie / episode, Play lists plugin providers' streams after the addon groups (one chip per provider, or per repo with "Group by repository")
- [ ] Tapping a plugin stream plays it
- [ ] Pasting a plugin repo into Settings > Addons explains it belongs in Settings > Plugins
- [ ] A CloudStream repo (.cs3) is refused with an explanation (Android-only code)

### Build 39: Player loading, controls and exit
- [ ] Tapping a stream opens the player at once with the title, the source name, a spinner and what it's doing ("Getting the link from TorBox…", "Opening stream…", "Buffering…")
- [ ] While it loads, X (top left) and "Sources" (top right) work
- [ ] Once the video starts, the controls show, then hide after about 4 seconds
- [ ] A single tap anywhere on the video brings them back; another tap hides them. Repeat 10 times: they always come back
- [ ] "Sources" returns to the stream list for the same title; pick another stream and it plays
- [ ] Swiping down on the video closes the player
- [ ] A stream that fails shows the reason with "Choose another source"
- [ ] Live TV: tapping the video shows the channel banner every time

### Build 40: Plugin repositories follow the account
(Needs supabase/migrations/20261205000000_homeyo_plugins.sql applied in the homeyo SQL Editor.)
- [ ] Signed in, add a plugin repo in Settings > Plugins and switch one provider off
- [ ] On a second device (or after deleting and reinstalling Homeyo), sign in with the same account: Settings > Plugins lists the same repo, with that provider still off
- [ ] Removing the repo on one device and signing in fresh elsewhere: it no longer comes back

### Build 41: Library
(Account sync needs supabase/migrations/20261205010000_homeyo_library.sql applied in the homeyo SQL Editor.)
- [ ] The sidebar has "Library" under Search
- [ ] A movie's details screen has "Add to library" next to Play; tapping it says "Added to library" and the button turns into "Remove from library"
- [ ] Library shows the poster; "All (N)", "Movie (N)", "Series (N)" filter it
- [ ] "Sort" offers Added ↓ / Added ↑ / Title A-Z / Title Z-A ("The Matrix" sorts under M) and is remembered
- [ ] "Genre" narrows the grid to one genre
- [ ] Tapping a poster opens its details; long-press > "Remove from library" removes it
- [ ] Signed in, a title saved on one device shows in Library on another after signing in there

### Build 42: Live TV Stalker portals
- [ ] Settings > Live TV has "Add Stalker / Ministra Portal"
- [ ] Entering a portal URL and MAC address (00:1A:79:…) adds the source; its row reads "Stalker portal · <URL>"
- [ ] A bad URL or MAC shows a clear error under the field
- [ ] Live TV lists the portal's channels under its genres
- [ ] Tapping a channel plays it (the link is fetched from the portal at play time); if the portal refuses, its reason shows instead of a black screen
- [ ] The guide shows now / next for the portal's channels

### Build 43: Live TV catch-up
- [ ] Channels with catch-up show a small replay icon in the channel list
- [ ] Guide grid on a source with catch-up opens scrolled to now, with up to 6 h of past shows to the left
- [ ] Past shows in the archive show a replay icon; tapping one plays it from its start, with a "Catch-up" badge and the show's title
- [ ] "Back to live" returns to the live channel (badge "LIVE")
- [ ] Long-press a channel in the grid > "Show schedule": past shows in the archive say "Catch-up" and play when tapped
- [ ] A replay that starts at the wrong show (hours off) is worth a photo: it means the server's time zone was misread

### Build 44: Live TV parental PIN
- [ ] Settings > Live TV > Parental Controls > "Set a PIN": a 4-digit PIN turns them on ("On · 0 locked")
- [ ] With "Lock Adult Content Automatically" on, groups named Adult / XXX / 18+ show a lock and their channels leave All channels, Favorites, Recent and search
- [ ] Tapping a locked group asks for the PIN; the right PIN opens it until Homeyo is closed; a wrong one says "Wrong PIN, try again"
- [ ] Long-press a group > "Lock with PIN" locks it; long-press > "Remove parental lock" asks for the PIN and removes it
- [ ] "Change PIN" needs the current PIN; "Turn Off Parental Controls" needs the PIN and unlocks everything

### Build 45: Live TV Multiview
- [ ] Live TV toolbar has a Multiview button (four squares); it opens Multiview with the channel picker on pane 1
- [ ] Long-press a channel (list or guide) > "Add to Multiview" says it was added; opening Multiview puts it in a pane
- [ ] The layout button offers 1 to 4 panes (side by side, stacked, 2+1, big left, 2x2, wide top); panes keep playing when the layout changes
- [ ] Only one pane has sound ("SOUND" tag); tapping another pane moves the sound there
- [ ] Double-tap a pane: it fills the screen; swipe left / right flips panes; double-tap again returns to the grid
- [ ] Long-press a pane: Change, Full screen, Retry, Clear, Remove pane
- [ ] Locked (parental) channels never appear in the Multiview picker
- [ ] "Open in player" opens the focused channel in the normal player; the player's Multiview button returns to Multiview
- [ ] The close button (top) is always visible and closes Multiview

### Build 46: Music WebDAV and local files
- [ ] Music has tabs Home, Search, Library, Local, WebDAV, Navidrome (the strip scrolls if it doesn't fit)
- [ ] WebDAV: enter a server URL (https), username and password > Connect; it lists the root folder ("N folders · M tracks")
- [ ] Tapping a folder opens it; Back goes up; tapping a track plays the folder from it; "Play folder" and "Shuffle" work
- [ ] OGG / Opus files show greyed out with "… can't play on iPad"
- [ ] Long-press a WebDAV track > Download; it then plays with Wi-Fi off
- [ ] Local: "Choose your music folder" > pick a folder in Files; Scan lists the songs with titles, artists and artwork
- [ ] Artists and Albums views group them; Play all / Shuffle work; after relaunching, the list shows at once
- [ ] A plain http:// WebDAV server that refuses to connect is worth a photo (iOS may block unencrypted servers)

### Build 47: Sports reminders, score delay, game details, highlights
- [ ] An upcoming game card has a bell; tapping it asks once for notification permission, then says "We'll remind you before it starts"
- [ ] The notification arrives 15 minutes before the start; tapping it opens Sports on that game
- [ ] Tapping the bell again says "Reminder cancelled"
- [ ] Settings > Sports: Hide Scores, Score Delay, Remind Me About My Teams, How Early
- [ ] Hide Scores on: no scores anywhere, live games say "Started <time>"
- [ ] Tapping a game opens its page: pre-game form / win chance, then (live or finished) scoring plays, team stats, top performers, table, match info
- [ ] A finished game shows "OFFICIAL & YOUTUBE" highlights; YouTube ones play in OneTube's player, others play directly

### Build 48: Player controls and Up Next
(Addon player: Details > Play > pick a stream. Settings > Player holds the new switches.)
- [ ] Settings has "Player" first under Sections, with Auto-play Next Episode, Auto-play first source, Default speed, Touch gestures, Double tap skips
- [ ] The speedometer button lists 0.5x to 2x; 1.5x plays faster and the button then reads "1.5x"; "Normal" returns to 1x
- [ ] Default speed 1.25x in Settings > Player: the next video starts at 1.25x
- [ ] The aspect button cycles Fit (Original), Fill (Crop), Stretch, 16:9, 4:3, with the name shown briefly; Fill has no black bars
- [ ] Rotate the iPad while on Fill: the picture still fills the screen
- [ ] Double tap the right third: skips forward 10 s with a ripple; tapping again right away adds 10 s more ("20 seconds")
- [ ] Double tap the left third: skips back 10 s with a ripple
- [ ] A single tap in the middle shows / hides the controls at once; a single tap on a side does so after a short pause
- [ ] Swipe up / down on the left half: brightness changes with a sun bar; closing the player restores the old brightness
- [ ] Swipe up / down on the right half: volume changes with a speaker bar and the hardware volume buttons agree afterwards (a photo if the system volume popup also shows)
- [ ] Swipe sideways: a time preview shows ("12:34 / 45:00", "+1:30"); letting go jumps there
- [ ] Swipe down from the very top edge closes the player
- [ ] Settings > Player > Touch gestures off: double tap and swipes do nothing, a tap still toggles the controls, any swipe down closes
- [ ] While any gesture is in use, X and "Sources" still work (loading, playing, and after an error)
- [ ] Lock the iPad while a video plays: the lock screen shows the title, poster, time, play / pause and 10 s skip buttons, and they work
- [ ] Dragging the lock screen time bar seeks the video
- [ ] Control Center shows the same while the player is up; after closing the player it no longer shows the video
- [ ] After closing the player, Music's lock screen controls still work
- [ ] An episode near its end (last 30 s, or seek there) shows a "Next Episode" card bottom right with "S1 E3 - Title"
- [ ] "Play next episode" opens the next episode's sources (title in the bar changes to the next episode); Back returns to the details
- [ ] The card's X hides it; seeking back and returning to the end shows it again
- [ ] Auto-play Next Episode on: the card counts down "Playing in 10 s" to 0, then moves on by itself
- [ ] The last episode of a series, and an episode not yet aired, show no card; movies never show it
- [ ] Auto-play first source on: tapping Play on a title starts the first playable source without picking
- [ ] With it on, the next episode starts on the same addon / quality group as the episode before
- [ ] An auto-picked source that fails (for example a TorBox error) returns to the source list with the reason ("TorBox said: ..." kept as is)
- [ ] After "Sources" from an auto-picked stream, the list stays (no second auto-play)

### Build 49: Skip intro, Home refresh, search clear
(Skip intro test title: Attack on Titan, Season 1 Episode 2, from Cinemeta; its opening runs in the first couple of minutes. Any episode from the Anime Kitsu addon works too.)
- [ ] Settings > Player shows "Skip Segments" (Skip Intro, on) and "Automatic Skipping" (Intro / Opening, Recap, Outro / Ending, all off)
- [ ] Attack on Titan S1 E2: during the opening a "Skip Intro" button shows bottom left; tapping it jumps to the end of the opening
- [ ] Without tapping, the button hides after about 10 s; tapping the screen to show the controls brings it back while still in the opening
- [ ] Near the end of the episode a "Skip Ending" button shows during the ending song (and "Skip Recap" on an episode that opens with a recap)
- [ ] Automatic Skipping > Intro / Opening on: the opening skips by itself with a short "Skipped Intro" note; seeking back into it shows the button instead of skipping again
- [ ] Skip Intro off in Settings > Player: no skip buttons on the same episode
- [ ] A non-anime series episode (for example Breaking Bad S1 E1) and any movie show no skip button
- [ ] Attack on Titan Season 2 from Cinemeta shows no skip button (later seasons need an episode map the port does not have yet; a photo if a button shows at the wrong time)
- [ ] X and "Sources" still work while a skip button is showing
- [ ] Home: pull down from the top shows the spinner, the rows reload in place (no blank skeletons), and Continue Watching stays
- [ ] Settings > Addons has "Refresh Addons"; tapping it shows a spinner, then "Addons refreshed just now"
- [ ] Pull down on Settings > Addons also refreshes
- [ ] With Wi-Fi off, Refresh Addons says how many addons couldn't be reached, and they still show their names and versions
- [ ] Search: typing shows an x in the field; tapping it empties the field and the results, and the keyboard stays up
- [ ] Continue Watching shows at most 30 cards (only checkable with more than 30 started titles)

### Build 50: Home catalogs, This Week, watched
(Account sync for this build needs supabase/migrations/20261206000000_homeyo_watched.sql applied in the homeyo SQL Editor. This Week needs a followed series with an episode out this week or next: add a currently airing show to the Library.)
- [ ] Settings shows a "Home" row; it opens a page with a "This Week" switch and a "Home Catalogs" list in the same order as the Home rows
- [ ] Switch a catalog off: its row says "Disabled on Home"; back on Home that row is gone (no reload of the other rows)
- [ ] Switch it back on: the row returns in its place
- [ ] Tap Edit, drag a catalog to the top, tap Done: Home shows that row first, also after closing and reopening the app
- [ ] Switch every catalog off: Home says "Every Home catalog is switched off. Turn some on in Settings > Home."
- [ ] "Reset order and show all" asks first, then puts every row back in addon order and on
- [ ] Turn an addon off in Settings > Addons: its catalogs leave the Home list; on again, they come back where they were
- [ ] Home shows a "This Week" row under Continue Watching with episodes of followed series, cards reading "S2 E5 · Aired Tue" (newest first) then "Airs Fri" ones with an "Upcoming" badge
- [ ] Tapping an aired This Week card opens its sources; an upcoming one opens the show's details
- [ ] Long press an aired This Week card: "Mark as watched" adds a check to the card; "Mark as unwatched" removes it
- [ ] Settings > Home > This Week off: the row is gone from Home; on again, it comes back
- [ ] A movie's details show "Mark as watched"; tapping it shows "Marked as watched" and the button turns into "Mark as unwatched"
- [ ] A movie in Continue Watching, marked watched on its details: it leaves Continue Watching; playing it again brings it back
- [ ] Long press an episode on a series' details: "Mark as watched" puts a check on its thumbnail and shows "Episode marked as watched"
- [ ] Long press a watched episode: "Mark as unwatched" removes the check
- [ ] Long press episode 5: "Mark previous in this season as watched" checks episodes 1 to 4 ("Previous episodes marked as watched: 4")
- [ ] The "..." button after the season chips: "Mark season as watched" checks every aired episode of the season; then the menu says "Mark season as unwatched" and clears them
- [ ] On Season 3, "..." > "Mark previous seasons as watched" checks every episode of Seasons 1 and 2
- [ ] The episode last played in Continue Watching, marked watched: the card leaves Continue Watching
- [ ] Finish an episode in the player (past 90%): its row on the details page gets a check
- [ ] Signed in: watched checks and Settings > Home choices show up on a second device after signing in there (or after deleting and reinstalling the app)

### Build 51: TMDB enrichment
(Needs your own free TMDB key: sign in at themoviedb.org, open Settings > API, request a key, then copy the "API Key" or the "API Read Access Token". Test titles: The Matrix (movie, in a collection) and Breaking Bad (series), from Cinemeta.)
- [ ] Settings shows a "TMDB" row; it opens "TMDB Enrichment" with a key field, "Check key", "Enable TMDB Enrichment" (off), "Enable on Modern Home", Language and a "Fields" list
- [ ] A key typed earlier in Settings > Plugins already shows in Settings > TMDB (and the other way round: change it in one, the other shows the change)
- [ ] Paste the API Key, tap "Check key": "Key works"; a wrong key says "TMDB didn't accept this key"
- [ ] The API Read Access Token (the long "eyJ..." one) also says "Key works"
- [ ] With enrichment off, the field switches are greyed out and The Matrix details look as before (names-only "Cast:" line)
- [ ] Enrichment on: The Matrix details show the addon data at once, then the TMDB logo / backdrop, an age rating chip, a "TMDB 8.2"-style chip, a "Released · US · EN" line and "Director: Lana Wachowski, Lilly Wachowski"
- [ ] The Matrix shows a "Creator and Cast" row with round photos, names and characters (Keanu Reeves / Neo), scrolling sideways
- [ ] The Matrix shows Trailer cards; tapping one opens the trailer in YouTube
- [ ] The Matrix shows "Production" logos, "The Matrix Collection" in release order and "More like this" with "Powered by TMDB"
- [ ] Tapping a "More like this" card opens its details with Play working (the addon meta loads by its IMDb id)
- [ ] Breaking Bad shows "Creator: Vince Gilligan", a "Network" row with the AMC logo, and episode titles / stills from TMDB
- [ ] Language set to French (or German): reopening a title shows the French title, description and genres, and a French logo where TMDB has one
- [ ] Switch Credits off, go back to the open details: the cast row is gone; on again, it returns without a reload
- [ ] Switch Artwork off: the addon's own backdrop and logo come back
- [ ] "Enable on Modern Home" on: the Home hero shows the TMDB logo, backdrop and description; off: the addon's hero comes back
- [ ] Close and reopen a details page you already opened: TMDB parts show at once (cached), also after relaunching the app
- [ ] Airplane mode (or a wrong key) with enrichment on: details still open with the addon data, no error, nothing hangs
- [ ] Plugins still find streams with the key set only in Settings > TMDB (a plugin that needs a TMDB key)

### Build 52: Themes, licenses, developer options
- [ ] Settings > Sections starts with "Appearance"; it shows a Color Theme row: Custom, White, Crimson, Ocean, Violet, Emerald, Amber, Rose, with a check on White on a fresh install
- [ ] Tap Crimson: the Settings switches turn red at once, the sidebar's selected icon (or the bottom bar's) turns red, and the check moves to Crimson
- [ ] Go to Home: the hero buttons, selection highlights and progress bars use the red accent; Ocean and Violet also tint the background slightly
- [ ] Quit and relaunch the app: the chosen theme is still applied from the first screen
- [ ] Tap Custom: a sheet with a color picker, a hex field and a preview opens; type #3DDC84 then Return: the preview turns green; "Save theme" applies it and Custom is checked
- [ ] Custom with a very light color (#FFF59D): text on accent buttons turns black and stays readable
- [ ] AMOLED Mode on: backgrounds turn pure black; "Pure Black Surfaces" appears and, when on, cards and panels turn black too; off again restores them
- [ ] "Reset to default theme" brings back White with AMOLED off
- [ ] Back to White: the app looks exactly as in build 51
- [ ] Settings > About shows "Licenses & Attribution" and "Developer options" under "Based on"
- [ ] Licenses & Attribution lists App license, Bundled code (MobileVLCKit, SmartTube and MediaServiceCore, yt-dlp ejs solver, meriyah, astring, crypto-js, Inter) and Data and services
- [ ] Each Bundled code entry opens a page with its full license text (GPL-3.0 for the app, LGPL-2.1 for MobileVLCKit, SIL Open Font License for Inter); no entry says "The license text is missing from this build"
- [ ] A license page's link opens the project's website in Safari
- [ ] Developer options > Debug report shows a report with a Report ID, app version, device, addons (hosts only) and no email address, addon URL path or key
- [ ] The share button offers the report to Mail / Notes / Files; "Copy" puts it on the clipboard
- [ ] Network logging on, open Home: "Logged requests" goes up when you come back; the debug report's NETWORK LOG lists hosts with HTTP status and ms; "Clear network log" empties it
- [ ] "Clear addon manifest cache": Home still loads its catalogs afterwards; the footer says "Addon manifests reloaded"
- [ ] "Clear TMDB cache" (with TMDB enrichment on): its size drops to Zero KB; reopening a title loads TMDB data again
- [ ] "Clear image cache": posters reload when Home is opened again
- [ ] "Clear Live TV caches": Live TV reloads channels from the provider on its next refresh, and channels still play
- [ ] With a plugin repository installed, "Re-download plugin code": plugins still find streams afterwards and their on / off switches are unchanged

### Build 53: Languages
- [ ] Settings > Sections shows a "Language" row (second, under Appearance) with the current language name on the right
- [ ] Tap it: the iOS Settings app opens on Homeyo's page, which now has a "Language" option listing German, French, Spanish, Portuguese and the other languages
- [ ] Pick Deutsch, return to Homeyo (it restarts): the sidebar / tab labels and Settings section titles are in German
- [ ] Untranslated texts stay in English and nothing shows a raw key or blank label
- [ ] Switch back to English: everything reads as in build 52

### Build 54: Wider translation coverage
- [ ] With the app in Deutsch: Settings > Player, TMDB, Plugins, Appearance and OneTube row titles are in German where build 53 left them English
- [ ] Streams and Library filter chips and Home row headers that have a German translation show it
- [ ] Movie, show and channel titles are never translated (a show called "Home" still reads "Home")
- [ ] Live TV: long-press a locked group: the PIN prompt reads in German
- [ ] Back in English: everything reads as in build 53


### Build 55: Spotify import
- [ ] Music shows a "Spotify" tab after Navidrome; it opens with "Paste a public playlist link", "Your Spotify account" with a green "Sign in with Spotify" button, and "Your playlists" (empty: "Playlists you import from Spotify show up here.")
- [ ] Without signing in, paste a public playlist link (https://open.spotify.com/playlist/…) and tap Import: a bar reads "Reading the playlist…", then "Matching 1 / N" counting up (at most 100 songs), then "Imported N of M songs"
- [ ] The imported playlist appears under "Your playlists" with its name, song count and "Spotify"; the Library tab now also lists it above "Liked songs"
- [ ] Paste something that isn't a playlist link (e.g. "hello"): the line reads "Paste a Spotify playlist link, for example https://open.spotify.com/playlist/…"
- [ ] Tap "Sign in with Spotify": a Spotify sign-in sheet opens inside Homeyo; sign in and tap Agree: the sheet closes and the card reads "Signed in as <your Spotify name>" with Refresh and Sign out
- [ ] Cancelling the Spotify sheet returns to the card with no error
- [ ] Signed in: a "Liked Songs" row with your liked count, then your playlists (private ones too), each with its song count and owner and an Import button
- [ ] Import a private playlist: its row shows "Matching 12 / 80" while it runs, the other Import buttons are greyed out, and it ends with "Imported N of M songs"
- [ ] Switch to another Music tab during an import and back: the progress is still running; Cancel stops it with "Import cancelled."
- [ ] Import Liked Songs: it ends with "Imported N of M songs" and "Spotify Liked Songs" appears under "Your playlists"
- [ ] Importing the same playlist again replaces it (no duplicate entry)
- [ ] Tap an imported playlist: its page shows the art, "SPOTIFY PLAYLIST", the name, song count and import date, Play / Shuffle / Delete and the songs
- [ ] Play: music starts from the first song and Now Playing says it's playing from the playlist's name; tapping a song plays from that song
- [ ] Long-press a playlist under "Your playlists": Play, Shuffle, Delete playlist; Delete asks to confirm, then the playlist is gone (also after relaunch)
- [ ] Quit and relaunch: still signed in to Spotify, and the imported playlists are still there
- [ ] Sign out: the card goes back to "Sign in with Spotify" and your account's playlists disappear; imported playlists stay
- [ ] Any Spotify failure (e.g. an account playlist Spotify refuses, or a revoked sign-in) shows a red line starting with "Spotify said: …" with Spotify's own reason and an HTTP code

### Build 56: Trakt, IntroDB, community addons

**Trakt** (needs homeyo://trakt-callback in the Trakt app redirect URIs)
- [ ] Settings > Sections shows a "Trakt" row (after TorBox); it opens a Trakt page with a "Connect Trakt" button.
- [ ] Tap Connect Trakt: a trakt.tv sign-in sheet opens over the app; sign in and tap Yes / Allow. The sheet closes by itself and the page shows "Connected as <your Trakt username>".
- [ ] Cancelling the sign-in sheet returns to the page with no error; denying on trakt.tv shows "Trakt said: access denied...".
- [ ] Right after connecting, a sync runs by itself: the Watch history section shows "Imported N from Trakt, sent M to Trakt" and a Last sync time.
- [ ] Import: a movie and an episode that are watched on trakt.tv (but not in Homeyo) show as watched in Homeyo's details screen after "Import watch history from Trakt". Nothing that was already watched in Homeyo disappears.
- [ ] Push: mark a movie watched in Homeyo, then check trakt.tv > History: it is there within a few seconds. "Send watch history to Trakt" sends older Homeyo marks Trakt didn't have, and pressing it twice does not create duplicate plays on trakt.tv.
- [ ] Mark an episode watched (episode row, mark previous, mark season): the episodes appear in trakt.tv History. Mark it unwatched: it disappears from trakt.tv History.
- [ ] Mark a movie watched / unwatched from its details page: trakt.tv History follows.
- [ ] Scrobble: play a movie or episode from Cinemeta (IMDb id) with "Scrobble while watching" on. Within a couple of seconds trakt.tv (your profile) shows "Watching now" with that title. Pause in Homeyo: the Watching now banner goes away / shows paused. Resume: it comes back.
- [ ] Close the player after watching 80% or more (or let it end): the title is added to trakt.tv History once (not twice) and shows watched in Homeyo. Closing before 80% adds nothing to History.
- [ ] Library tab: the toolbar has a "Trakt" button; it opens the Trakt page with a Watchlist / Collection switch.
- [ ] Watchlist shows the posters of the movies and shows on your trakt.tv watchlist (newest first); tapping one opens the normal details screen with streams.
- [ ] Collection shows your trakt.tv collection the same way. Pull down refreshes either list. Settings > Trakt > Lists opens the same screens.
- [ ] Turning off "Send watched marks to Trakt" stops marks/unmarks reaching trakt.tv; turning off "Scrobble while watching" stops Watching now.
- [ ] Disconnect Trakt (confirm dialog): the page goes back to "Connect Trakt"; the Library > Trakt screen says to connect Trakt; trakt.tv > Settings > Connected Apps no longer lists an active Homeyo token. Watched marks already in Homeyo stay.
- [ ] Every Trakt error shown on screen starts with "Trakt said: " and includes Trakt's message and/or HTTP status (e.g. "Trakt said: ... (HTTP 403 Forbidden: invalid API key or unapproved app)."). Take a photo of any error.

**IntroDB and community addons**
- [ ] Settings > Player: Skip Intro is on. Play a popular series episode with an IMDb id (e.g. Game of Thrones S1E1 from Cinemeta), past the intro start. A "Skip Intro" button appears if IntroDB has data.
- [ ] Settings > About > Developer options > "Last IntroDB lookup": photo it. It lists each address tried (api.introdb.app/segments, api.introdb.app/intro, introdb.app/segments) with its HTTP status, and the segment count for the one that answered 200.
- [ ] Play a movie (Cinemeta id), then check "Last IntroDB lookup" again: it shows a movie:tt... lookup.
- [ ] Anime episode (Anime Kitsu): Skip Intro from AniSkip still works when IntroDB has nothing.
- [ ] Player top bar: a flag button opens "Mark intro". Tap "Intro starts here" at one point, seek, tap "Intro ends here": a toast shows each time; the menu shows both times.
- [ ] "Submit to IntroDB" (enabled only when both are set): Safari opens introdb.app, the toast "Times copied. Paste them on introdb.app." shows, and pasting gives title, IMDb id, season/episode and start/end as mm:ss and seconds.
- [ ] "Clear marks" empties both marks.
- [ ] Settings > About > Licenses lists IntroDB.
- [ ] Settings > Addons: "Browse community addons" opens a list of 8 addons with descriptions and type chips.
- [ ] Search "anime" shows Anime Kitsu; search "subtitles" shows OpenSubtitles v3.
- [ ] Cinemeta and OpenSubtitles v3 show "Installed" on a default install.
- [ ] Install WatchHub (or Public Domain Movies): spinner, then "Installed"; back in Addons it is listed at the bottom.
- [ ] Remove it in Addons, return to the community list: Install is offered again.
- [ ] Airplane mode, tap Install: the row shows "Couldn't read the addon's manifest."

### Build 57: Spotify parked
- [ ] Music shows the tabs Home, Search, Library, Local, WebDAV, Navidrome, and no Spotify tab (skip the build 55 Spotify checks)

