# Magpie: what it does and how

A short technical summary for the owner, written from the code on branch `v1-finds`. Service names are used freely here. In the app itself the words follow the design language (§5): "Not in your library yet", "Finds", "Keep", "Count plays".

## 1. What Magpie is

Magpie is an iPhone and CarPlay player for **your own Navidrome**. It can optionally ask **your Lidarr** to fetch a song you don't have ("Try"), and read **ListenBrainz** for search and "Made for you" playlists. There is no Magpie backend: the phone talks straight to your servers and to a few public metadata services.

| In v1 | Not in v1 |
|---|---|
| Sign-in with several addresses and automatic failover; downloads, and an offline mode (a Settings switch, or by itself when the library doesn't answer) that plays and browses what's on the phone (§3k) | Reconnect checks while iOS has Magpie suspended: they run only while it plays, the car is connected or it is open |
| Browse, search, play (AVQueuePlayer), queue, shuffle and repeat, lock screen and CarPlay Now Playing, lyrics (if the server has them), stars | App-side transcoding, or a quality/bitrate setting (the app never asks Navidrome for one) |
| Scrobbling through Navidrome ("Count plays"); finds are never scrobbled | Quick fetch (slskd/Soulseek; Magpie only clears a removed artist's leftovers there, D192). The `quickFetch` tier exists in the code but nothing ever selects it |
| Merged search: library, then ListenBrainz labs and Lidarr | Push notifications, Live Activity. The "ready" notice is a local notification, posted only while the app runs |
| Try: Lidarr adds or monitors one release and searches; the song is Ready once Navidrome lists it | Automatic expiry of finds ("days left" is display only) |
| Finds mode: a separate Finds folder, Keep (move into the library), Not for me (delete), Bring in more, Follow | Up Next and Downloaded in CarPlay; Not for me or Bring in more from the car |
| Made for you (ListenBrainz created-for playlists), "Not in your library" albums on the Artist page | Background fetch. Requests are only polled while the app process runs |

## 2. Architecture

```mermaid
flowchart LR
  subgraph Phone["iPhone app (SwiftUI + CarPlay scene)"]
    App["App/ (AppModel, screens, stores)"]
    CarPlayUI --> Playback & DesignSystem
    App --> Search & Requests & Playback & DesignSystem & CarPlayUI
    App --> NavidromeKit & LidarrKit & ListenBrainzKit & MatchIndex
    Search --> MatchIndex & ListenBrainzKit & LidarrKit
    Requests --> LidarrKit & ListenBrainzKit & NavidromeKit & MatchIndex
    MatchIndex --> NavidromeKit
    NavidromeKit & LidarrKit & ListenBrainzKit & Playback --> MagpieCore
  end
  NavidromeKit -- "Subsonic /rest/* + native /api/* (+ stream, cover art)" --> ND[(Navidrome)]
  LidarrKit -- "/api/v1/* GETs; writes only via WriteGate" --> LD[(Lidarr)]
  ListenBrainzKit -- "labs.api.listenbrainz.org (no token)" --> LBL[(ListenBrainz labs)]
  ListenBrainzKit -- "api.listenbrainz.org (token)" --> LB[(ListenBrainz API)]
  ListenBrainzKit -- "musicbrainz.org, 1 req/s, Try and Bring in more" --> MB[(MusicBrainz)]
  ND -. "scrobbles forwarded by Navidrome" .-> LB
```

Simplified: every module also depends on MagpieCore. MusicBrainz is asked only on a tap: Try (to resolve the song) and Bring in more (its offer and "This album only", to find the album the song is on).

MagpieCore holds the models, the HTTP transport (ephemeral, no URL cache, same-origin redirects only), the Keychain wrapper, atomic file writes and log redaction.

## 3. Flows

### a. Sign-in and session
- **Address parsing.** Text without a scheme becomes `http://` for loopback, private or home-network hosts (10/8, 172.16/12, 192.168/16, 169.254/16, 100.64/10, `.local`, single-word names, IPv6 ULA and link-local) and `https://` otherwise. An address with `user:pass@` is refused.
- **What ATS lets through.** Every build (Debug and Release) has only `NSAllowsArbitraryLoads` (D32): iOS ignores it when `NSAllowsLocalNetworking` or the web-content/media keys are also present, so those are never added. Plain `http://` therefore works to any address — a single-word name (`http://homeserver:4533`), a LAN or Tailscale IP, a `.local` or `*.ts.net` name. Credentials are never sent over plain http to a public address without the consent gate.
- **Local Network permission** (T3, D38; separate from ATS). iOS only lets Magpie reach home-network addresses (private and link-local IPv4, IPv6 unique-local and link-local, `.local`, single-word names) when Settings › Privacy & Security › Local Network › Magpie is on. Loopback, Tailscale (100.64/10, `*.ts.net`) and public addresses don't need it.
  - **Asked at first launch.** Once per install, whatever the first screen is, Magpie advertises its own Bonjour service (`_magpie._tcp`, taking no connections) and browses for it (both in `NSBonjourServices`; nothing is sent). Finding it means Allow. That shows iOS's prompt ("Magpie connects to your music server on your home network.") and lists Magpie under Settings › Privacy & Security › Local Network from then on. Before this, a phone whose server name resolved only through Tailscale never made a LAN connection, so Magpie never appeared there.
  - **Before signing in** to a home address, Magpie asks if it hasn't been answered. While it is known to be off, it only runs a quick check (a connection that waits with `localNetworkDenied`, within 2 s), so turning it on in Settings is noticed at once. A request that works to a home IP address or `.local` name marks it on (not a single-word name, which may go over Tailscale). The last answer is kept in the app's settings (`magpie.localNetwork.state`); `magpie.localNetwork.askedAtLaunch` records the first-launch ask.
  - **Asking again.** Connect, and Settings › Account & Server, show "Allow local network access" until it is known to be on. iOS shows its prompt only once; after that the button reads the setting.
  - **Diagnostics.** When no address answers, Connect explains the first failed step it can name, in address order (after certificate and https-answer trouble): `localhost` on a phone ("localhost means this iPhone itself…"), the name not found ("This iPhone can't find homeserver; check the name, or use the server's address instead."), Local Network off, no answer in time, or couldn't reach. Local Network is blamed only when it is the cause: a home address whose connection was seen held back, or a `.local` name that couldn't be looked up. A single-word name that doesn't resolve (Tailscale off, on the owner's setup) says the name wasn't found.
  - **Open Settings.** With the Local Network message ("Magpie needs local network access to reach your server. Turn it on in Settings › Privacy & Security › Local Network.", symbol `network.slash`), Connect offers "Open Settings" (Magpie's page in the Settings app); Settings › Account & Server shows the same message and button while it is off.
  - **CarPlay.** An out-of-reach list says "Local network access is off for Magpie" (`network.slash`) when it is off, or "Open Magpie on your iPhone once to allow local network access" (`iphone`, D33) when it was never answered and the server's address needs it.
- **Plain-http consent.** Before any password or API key goes over `http://` to a public host, the owner must agree. Consent is remembered per origin in UserDefaults (`magpie.plainHTTPConsent`).
- **Probe.** Each address is tried in order with `GET /rest/ping?v=1.16.1&c=Magpie&f=json` (no credentials, 6 s timeout; the client then pings the chosen address once more before logging in). It counts only if the answer is 2xx and a real `subsonic-response`: `ok`, or `failed` with a version and an auth error code (10, 40–44). A router page or captive portal gets no password.
- **Login.** `POST /auth/login {username, password}` returns a JWT plus a server-issued Subsonic token and salt. Subsonic calls send `u, t, s, v=1.16.1, c=Magpie, f=json`. If the server gave no token/salt, the app uses `md5(password+salt)` with a random salt. The password itself is never put in a URL. Native `/api/*` calls send the JWT in `X-ND-Authorization` and adopt a refreshed one when the server sends it.
- **Re-login.** A 401, or Subsonic error 40/44, triggers one shared re-login and one retry.
- **Resumed launch.** The saved session is used at once and reconnected in the background: the addresses are probed in order, then there is one login per launch. Calls made meanwhile (the match index, the first screens) wait for that reconnect and use its client.
- **Failover.** On a connection error (timeout, host not found, connection lost…; since round 28 also a proxy's 502/503/504, a captive portal's page or a refused redirect, D325), the app re-probes the addresses in order and retries once on the first one that answers (the client is rebuilt only if that is a different address). A playback error triggers the same check. If the address changed, the player rebuilds every stream URL and seeks back to where it was. Playback that was running carries on; playback stopped by a failed song stays paused until you press play.
- **Stored.** Addresses and credentials are kept in the Keychain (service `com.bleak-rooster.magpie.session`, `AfterFirstUnlockThisDeviceOnly`, set on every add and update). A launch before first unlock waits for unlock and does not sign out.
- **Sign-out** stops playback and clears:
  - the Keychain session and the Lidarr connection;
  - the Lidarr write switch, setup and Finds setup;
  - the account's Finds keys, the match-index snapshot and the requests file of **every** Lidarr (not only the connected one);
  - recent searches (shared by the phone and the car);
  - the ledger entries of every Lidarr whose entries are all finished (closed);
  - the in-memory artwork cache.

  It never deletes the Lidarr change log (the owner's undo map). It keeps the ledger of any Lidarr with an open entry (the owner may reconnect it; it says what Magpie may undo), the ListenBrainz token, the plain-http consent, Count plays and the look.

- **Settings** (T21b) is one short list of pages that fits one screen at the default text size, each row with a one-line summary: Account & Server, Playback, Downloads & Storage, Scrobbling, Home & Library, Appearance, Requests (Lidarr, Finds, the change log) and About. Home's "Finish setting up" and Try's "Open Settings" open Requests (or Finds, when only that step is left).

Code: `App/ServerAddress.swift`, `App/AppModel.swift`, `App/SessionStore.swift`, `Packages/MagpieKit/Sources/NavidromeKit/{NavidromeClient,SubsonicAuth,SubsonicPing}.swift`, `MagpieCore/{Keychain,HTTPTransport,RedirectPolicy}.swift`

### b. Browsing and the match index
- **Browsing** uses Subsonic calls: `getAlbumList2` (Home: recent, newest and frequent, 12 each; Library: alphabetical, pages of 60, and newest 24 for its Recently added row), `getAlbum`, `getArtists`, `getArtist`, `getPlaylists`/`getPlaylist`, `getTopSongs` (the Artist "Popular" list; always asked, shown only when the server's Last.fm agent returns songs), and `getCoverArt` at 120/300/600/1000 px.
- **Library › Playlists** (round 22, D179–D180) lists every playlist but Discover's, A–Z, read once with `getPlaylists`. **All** / **Yours** at the top picks what is shown, on the phone, with no new read: Yours is the playlists the server says the signed-in user owns (case-insensitive, not read-only; Save to playlist's rule, D101). An empty Yours says "You haven’t made any playlists yet." The choice starts at All and is remembered per account (`magpie.playlistShow.<account hash>` in UserDefaults; sign-out forgets it). The car's Playlists list follows it.
- **Discover vs Playlists** (round 22 R22A, D181–D185). With Aurral connected, every Navidrome playlist that is one of Aurral's lives in Discover only: Library › Playlists (All and Yours), Home's Playlists shelf, Add to playlist / Save to playlist and the car's Playlists (online, and offline from downloads) leave it out; Home's Discover, Library › Discover and the car's Discover list it. Aurral's are found on each read of `/api/playlists/status`: the user's flows and **all** their shared playlists (Add flow's, chart flows, imports, hand-made), plus, for an admin, other users' (shown without Refresh Flow). A playlist is Aurral's when its name is one Aurral gives (the name, "<owner> - <name>", Aurral's older "[A]"/"Aurral"/"[AS]"/"Aurral Shared" names, the playlist file's name with `<>:"/\|?*` as "_", or any of these with " (2)"…), unless that read proves it the owner's own (songs read, Aurral's song list read, no run under way, and not one of its songs Aurral's). A read that can't tell (an empty playlist, Aurral's song list unread, a run under way) keeps what was known; one never told apart is Aurral's. Before Aurral answers, the ids saved for the account keep them out. Aurral disconnected: they are ordinary playlists again. Discover lists flows and Aurral's playlists together in one list (D187). **Settings › Aurral › Aurral playlists** (round 29, D365–D368; replaces D188's switch) chooses where they show: **In Discover** (the default: as above); **In Playlists** (flows stay in Discover; your own Aurral playlists leave Discover and appear in Library › Playlists, All and Yours, Home's Playlists shelf and the car's Playlists); or **In Discover and Playlists** (both: your own Aurral playlists in Discover and everywhere In Playlists puts them; flows in Discover and also in Library › Playlists All and the car's Playlists). Wherever they show they are read-only and never in the add sheets. Other people's never enter Playlists. Offline and the car follow the choice (from the saved Discover rows); switching re-lists at once, sends nothing and works offline. The car follows a switch in place (Home reloads, Playlists reads again when next chosen). An account that had the old switch on starts on In Discover and Playlists.
- **New flows' songs start by themselves** (round 22 R22A, D186). Each read of Aurral records the user's flows and playlists per account; the first read only records. A new flow Aurral won't download by itself (auto-download off) gets Download songs once, in the background, while Aurral is connected, the user may, the server can download and no run is under way; "handled" is saved before sending, so never twice. A new Aurral playlist needs nothing (Aurral queues its songs). No downloader (409) or not allowed (403): a quiet note on the flow's page. **Settings › Aurral › "Get songs for new flows automatically"**, on by default.
- **Discover shows your flows, or everyone's** (round 23 R23F, D189–D190). Discover (Home, Library › Discover, the car) lists only the signed-in user's own flows and Aurral playlists. Another user's (Aurral shows an admin everyone's) is still recognised as Aurral's and kept out of Playlists, just not listed; which ones are another user's is saved per account, so they stay out before Aurral answers too. **Settings › Aurral › "Show everyone’s flows and playlists"** (off by default, per account; "yours" is whoever is signed in to Aurral; "Off: Discover shows only what you made. On: flows and playlists anyone on your server made appear too.") lists them under Discover as well, read-only: no Refresh Flow, Edit flow, Search again or auto-download. Either way another user's never appears in Playlists, whatever Settings › Aurral › Aurral playlists says.
- **Search again for missing songs** (round 23 R23F, D199–D200). On one of the user's own flows' or Aurral playlists' Discover page, when at least one of its songs is missing (Aurral's job `failed`, including a stalled transfer Aurral gave up on after 30 minutes without progress, or `saved`, never downloaded) and no run is under way: "Search again for N missing songs" → "Asks your server to look for these songs again." → **Search again**. Status is read fresh (refused while a run is under way, D61); the songs are read fresh and each missing one is sent once, one after another, at most 25 per tap, through the allow-listed Retry route (`POST /api/playlists/shared-playlists/:id/tracks/:jobId/research`, which Aurral 2.13 serves for flows too). The page then says "Looking again for N songs" (read every 5 s) and, once none is pending or downloading, "3 found, 1 still missing". Hidden without Aurral 2.13's flows, without the user's accessFlow, on another user's flow, offline, or when nothing is missing; a 403 is a quiet note ("Your account can’t ask for songs again.").
- **Cover art** is cached **in memory only** (NSCache, 400 items, keyed by server, account, id and size) and cleared on sign-in and sign-out. Nothing about cover art is written to disk.
- **Match index.** After sign-in the app loads the last snapshot, then rebuilds the index in the background from `GET /api/song?_start&_end&_sort=id&_order=ASC`. It reads pages of 1,000, skips songs marked `missing`, and stops at 2,000 pages or when a server ignores paging. The index keeps only what the match ladder and the album check need:
  1. MBID
  2. ISRC
  3. artist MBID + title + duration ±3 s
  4. artist name + title + duration ±3 s
  5. artist name + title, a duration unknown

  A match must score at least 0.8. A name-only match counts in search only when it is unambiguous.
- **Stored.** The snapshot is saved to `Application Support/Magpie/MatchIndex/<first 32 hex of sha256(first address|user)>.json` with an atomic write (`completeFileProtectionUntilFirstUserAuthentication`) and is excluded from backup. A failed refresh keeps the previous index.

Code: `MatchIndex/{MatchIndexStore,MatchIndex,Normalize}.swift`, `App/Screens/Shared/Artwork.swift`, `App/Screens/Home/HomeView.swift`, `App/Screens/Library/*`

Round 27, Home and Library (D296–D299): album covers are **Large** (two columns on a phone) or **Small** (three or
more, title and subtitle on a line each). One setting covers every album grid: Library › Albums and Recently added,
artist pages, Favourites, the genre browser and Downloads. Change it in Settings › Home & Library › Album covers, or
with the button at the top of Library › Albums ("Smaller covers" / "Larger covers"). At the largest text sizes the
grid stays large and the button is hidden. Home's **Your flows** lists the flows you played most recently first, then
the rest A to Z; Settings › Home & Library › Your flows on Home › **Order** switches to A to Z. A play moves its flow up
the next time Home shows (nothing moves while you look). The same section has **Show everyone’s flows and playlists**:
one switch, also in Settings › Aurral, for Home, Library › Discover and the car. Another person's flow on Home shows
their name under it ("made by sam" for VoiceOver). Library › Discover keeps the server's order. Without Aurral the
section isn't shown.

Round 30, Your flows order (D414): Settings › Home & Library › Your flows on Home › **Order** is **Last played** (the
default), **A to Z** or **Random**, each with a footer that says the car's Home uses the same order. Random is one order
per launch, dealt again when you pull down on Home (online or in Offline mode) or choose Random; plays don't move it,
and a flow added or gone leaves the others where they were. The car's Home Discover shelf, online and offline, uses the
same order and the same deal (before, always last played, D297). Nothing moves under your eyes: changing the Order
reads the shelf again. Library › Discover keeps the server's order.

Round 30, genre groups you make (D415): Library › Genres (Grouped) › **New group** (`plus`): name the group ("Late
nights") and pick any genres, A–Z with album counts and a search field; Create needs a name and one genre. A genre you
pick stays in its usual group too. The group's page ⋯ has **Edit group…** (name and genres, Save) and **Delete
group…** ("Delete “<name>”?" / "The genres in it stay where they are."), only for groups made this way; deleting
leaves every genre where it was otherwise. Up to 16 groups (shared with Move to group's new groups; Create stays off at
the limit and says so), 64 genres a group, 256 across them. The car, Home's Genres shelf and Downloads › Genres list
made groups; making and editing them is phone only. A made group none of whose genres the server has now is left out
of those lists, but shows in Library › Genres as a row with 0 counts: its page says "No albums in this group." with
Shuffle off and still offers Delete group…, and Genres › Edit lists it with Delete. Move to group… is unchanged.

### c. Playback and streaming
- **Stream URL.** `GET /rest/stream?id=<song>&estimateContentLength=true` plus the Subsonic auth parameters. The app sends **no `format` and no `maxBitRate`**: the stream-URL builder supports them, but they are always nil. **Magpie never transcodes.** Whatever transcoding happens is Navidrome's own server-side choice. With no format requested, Navidrome sends the original file unless a transcoding is configured for the Magpie player on the server.
- **What gets stored on the server** is decided by the Magpie quality profiles in Lidarr:
  - *Fast Start* (MP3-320 / MP3 V0, no upgrade) for Try;
  - *Lossless* (FLAC, upgrades allowed) after Keep.
- **Engine.** One `Player` owns the queue and drives an `AVQueuePlayer`. The AVQueuePlayer holds the current song plus at most one more. The next song is appended when 20 s or less are left, or straight away while the length is unknown (which includes the moment a song is loaded, so the next one is usually queued at once). Repeat one queues nothing after the current song. That makes playback gapless when the files carry gapless info.
- **Audio session.** `.playback` / `.longFormAudio`, activated on the first play (so CarPlay doesn't cut the car's radio early). This is Apple's set-up for long-form audio over AirPlay 2 (buffered, several speakers at once) and Bluetooth (A2DP): no `.mixWithOthers`, `.defaultToSpeaker` or record category anywhere, and previews share the same session (D168). AVQueuePlayer keeps its defaults (external playback allowed, waits to minimise stalling).
- **Pauses and recovery.** Playback pauses when the output in use goes away (`.oldDeviceUnavailable`: headphones unplugged, Bluetooth or the car disconnecting, an AirPlay speaker dropping) and doesn't resume on its own; a new output (Bluetooth connecting, an AirPlay speaker picked) keeps it playing (D168). It resumes after an interruption when the system recommends it (iOS 27's inactive / resumption-recommendation notifications, iOS 26's interruption notification, D166), and the player is rebuilt if media services reset.
- **Output picker** (R21, D167). Now Playing's bottom row is Lyrics | Sleep timer | Play on… | Queue in every look: the system's route picker (audio outputs first), in the theme's ink and in its accent while the sound plays elsewhere. Under the scrubber, "Playing on <output>" with a symbol says where (nothing on the phone itself). VoiceOver: "Play on…", value "This iPhone" or the output's name. CarPlay has its own Now Playing, so no picker there.
- **Failures.** A failed current song stops playback rather than skipping through the queue. It stays paused, with the error, until you press play, even if the failover check finds another address; play then retries the song on the new address from where it stopped. Repeat (off/all/one) and shuffle are kept in memory only.
- **Background audio** works through `UIBackgroundModes: audio`.
- **Now Playing** (lock screen, Control Center, CarPlay, AirPlay receivers, Bluetooth car displays) gets the title, artist, album, duration, elapsed time, playback rate, queue index and artwork, republished on every song change, play/pause and seek (D169). The artwork is a 600 px cover fetched with an ephemeral session that has no cache.
- **Remote commands:** play, pause, toggle, next, previous, seek, shuffle, repeat and like (which toggles the star: it stars the song, or unstars one that is already starred). The like button's state follows the app's star state at once, including a like made a moment ago.
- **Lyrics** use `getLyricsBySongId`. The button shows only when `getOpenSubsonicExtensions` lists `songLyrics`. It swaps the art for the lyrics in the same slot (they scroll there, the screen doesn't) and stays on across songs (D43).
- **Audio on the phone.** Streams use AVPlayer's normal network loading. Downloads (albums, playlists, songs, favourites kept, flows) and a size-limited cache of upcoming songs live in the account's own folder; a song on the phone plays from its file. Offline only downloads are listed (§3k).

Code: `Playback/{Player,AVQueueEngine,PlaybackEngine,Queue,NowPlayingBridge}.swift`, `App/Playback/NavidromeAdapters.swift`, `NavidromeClient.streamURL`, `LidarrKit/Provisioner.swift` (profiles), `project.yml` (background mode)

Round 24 (D234–D235): next and previous (the car's and the phone's) play the song they land on when the player had
stopped by itself (a song couldn't play, or the queue ended); after a pause they leave it paused. Previous past 3 s
restarts the song: a seek on a file or an Original/MP3 stream, a fresh load on a converted (AAC/Opus) stream, which
can't seek reliably.

Round 27, converted streams (D276–D282, D322): Now Playing's hint and error belong to the song they were raised for
and go, without animation, when the next song starts. A song converted for streaming that loses its connection picks
up from where it was, on the same quality, twice at most (after 1 s, then 3 s), saying "Connection dropped. Picking up
where it left off…" until the sound comes back; then it stops with the error. Only a song the server couldn't convert
(a server error, or a failure in its first second) still switches to the original, once. A pause during the wait holds;
Play picks up at once. Where the server supports `transcodeOffset`, a pick-up, a seek and Previous's restart start the
conversion at that point (`timeOffset`), so seeks on a converted song are exact; without it seeks are approximate and a
pick-up reloads and seeks. The next song's stream opens in the current song's last 20 s, using the song's length from
the server when the stream has none. On mobile data (or Low Data Mode), while a converted song plays, pre-downloads
wait for its first 15 s and then go one at a time. Converted MP3 streams now go out without a length estimate, like
AAC and Opus (a VBR file's MP3 was cut short with it), so MP3 seeks count as a converted stream's; only the original
keeps the estimate. The song playing is never reloaded by a pre-download landing, a cache swap, a quality change or a
finished download. Stalls are logged by stream kind only.

Round 27, Automix (D305–D308): **Now Playing ⋯ › Automix…** (from the song) or **Automix** on a library artist page
(from the artist), online only and never for a find. Choose **Length** (20, 50 or 100 songs) and **Variety** (Close,
Balanced or Adventurous); both are remembered. From a song it plays on, and what's coming up stays until the first ten
songs are found, then is replaced by them (Play next songs stay); a song that ends meanwhile moves on as usual and the
mix follows it, while a skip into the old queue stops the mix ("What’s coming up hasn’t changed."). From an artist, one
of their top songs plays at once. Songs come from your library only: Navidrome's similar songs, then the artist's and
the genre's songs, keeping any one artist from bunching up (Close: at most 2 in 5, Balanced 1 in 4, Adventurous 1 in
6), never the seed, a repeat, a Discover copy or a find. They are added ten at a time while the queue is still the mix
(spread through it if shuffled). Notices: "Adding songs to your Automix…", "Automix added <n> songs.", "Automix found <n>
songs like this in your library." when it found fewer, or "Couldn’t find songs like this in your library. What’s coming
up hasn’t changed." Nothing is saved as a playlist and nothing is written. Not in the car.

Round 27, lyrics (D310–D314): when a song starts playing (or Magpie comes online or signs in with it playing), Magpie
quietly asks your server for its lyrics with `getLyricsBySongId`, once per song per session, at most three at a time,
each running to its 20 s limit even after a skip. That's what makes the nd-lyrics plugin fetch them (when Navidrome's
`LyricsPriority` names it). These background reads never fail over or count towards going offline. The answer is kept
in memory, so opening Lyrics shows it at once. With **Settings › Playback › Lyrics › Find lyrics online** on (off by
default), a song your library has no lyrics for, or one your server takes more than 6 s to answer, is looked up on
LRCLIB from the pane (§4); the footer says "Lyrics found online" instead of "Lyrics from your library", and the next
time you open it your library's lyrics win if they've arrived. Synced lyrics are preferred, then plain, then "No
lyrics: it’s an instrumental." Offline, lyrics fetched this session or kept on the phone for a downloaded song
(round 28, D336, D344) show, else "You’re offline". The
Lyrics button shows when the server supports lyrics or Find lyrics online is on.

Round 30, seeks (D396–D398): dragging the scrubber, the car's or lock screen's position, or VoiceOver's adjust moves
the song there whether it streams, plays from a download or from the cache. The time shown stays where you put it while
the song gets there (a stream can take a few seconds); if it hasn't got there after 4 s of playing the seek is sent once
more, and after that the time follows the song. A seek made while paused keeps its place however long the pause. The
engine holds a seek until the song is ready to play, then applies it (a file exactly). A seek while nothing is playing
(the song stopped, the queue ended) is where the song starts when you press Play. Previous still starts the song again
from the top.

Round 31, one drag seeks (D428): the phone's scrubber seeks when the finger lets go, or once it rests 0.35 s without
moving, whichever comes first, so a drag never needs a second tap (iOS doesn't always report the end of a drag in the
Now Playing sheet). Moving again after a rest seeks again.

Round 30, the queue's Edit (D400): Edit shows the delete and reorder controls on Up Next and the rest of the queue, and
the tick takes them all away. The edit state reaches every row and section, so a song moving from Up Next mid-edit, or
Up Next emptying, leaves the rest of the queue in Edit; Up Next's placeholder row holds still while editing.

Round 30, Quick access (D401): an album or playlist you start from its page joins Home's quick grid once one of its
songs has played long enough to count as a play (half the song or 4 minutes, the same rule as scrobbling), even with
Count plays off, and only once. Skipping through adds nothing, finds never join, and if you start something else first
it doesn't join. The server's recently played albums fill the rest.

Round 30, downloads at the set number (D402, D403): only the number set in Settings › Downloads runs at the same time,
whether Magpie is open or in the background (iOS then wakes Magpie between batches, so a long batch with Magpie closed
goes slower). Coming back to Magpie (or on a network change or a changed setting), anything above that number that
hasn't started receiving goes back to the queue, latest first, with nothing lost and no attempt counted; songs already
coming in, ones holding bytes from earlier and ones whose download iOS kept across a relaunch finish, so the count is
back at the setting within that many songs. Downloads iOS kept from an earlier launch hold their places and are picked
up first. A download that hasn't received anything 10 seconds after it started shows "Waiting to start".

Round 30, the cache and the download quality (D404, D405): on Wi-Fi (not Low Data Mode), a song kept in the cache at a
lower quality than the Wi-Fi quality streams at the Wi-Fi quality, and the cached copy is replaced in the background
straight away. If that stream fails, the cached copy plays from where it was. Downloads always play from the phone. On
mobile data, in Low Data Mode, while the library is being checked and offline, the cached copy plays as before.
Downloading a song that's only in the cache at a different quality keeps that copy as the download at once (so it's
safe offline), then fetches the download quality in Settings when downloads may use the network and swaps it in; the
old file goes once it isn't playing. That waiting swap survives a relaunch and goes if you Remove the download. A song
already downloaded keeps its quality (Re-download in this format changes it).

### d. Scrobbling ("Count plays")
- **When.** Whenever a song is loaded to play (including a retry after an error, a repeat-one replay or playing again after the queue ended), the app sends `scrobble?submission=false` ("now playing"). At 50 % of the song or 240 s, whichever comes first, it sends `submission=true` with the start time.
- **Who forwards it.** Navidrome passes the play on to ListenBrainz or Last.fm if *you* have linked them in Navidrome. The app itself never posts listens to ListenBrainz.
- **The switch.** Count plays is on by default and stored in UserDefaults (`magpie.countPlays`). It is read on every scrobble.
- **D29: finds are never scrobbled.** Neither "now playing" nor the submission is sent for a find. A song counts as a find as follows. If it carries a library id and a Finds library is set, that id alone decides. Otherwise it is a find when any of these is true (unless it was confirmed in the main library after Keep):
  - its library id is the Finds library;
  - it is among the Finds library's songs as last read (saved in UserDefaults);
  - it belongs to a ready Finds-mode request (marked the moment the request is ready, before it lands).
- **Fail-closed.** While a Finds library is set but its songs aren't known yet, every song without a library id counts as a find. A song confirmed in the main library after Keep stops being a find.

Code: `Playback/Player.swift` (`scrobble`, `maybeSubmitScrobble`), `App/Playback/NavidromeAdapters.swift` (`FindsIdentity`, `NavidromeScrobbler`), `App/AppModel+Finds.swift`

### e. Search
- **Sources run in parallel.** Library `search3` has a 3 s deadline on the phone. ListenBrainz labs `recording-search` (songs only, no token) and, when Lidarr is connected, Lidarr `GET /search` (artists and albums only) each have 5 s. In the car the outside sources get 1.5 s.
- **Library rows come first** and show as soon as the library answers.
- **The "Not in your library" band** shows outside songs, albums and artists. An outside hit is dropped when the match index, or the library rows on screen, already have it. It is limited to 10 songs, 8 albums and 5 artists, with one song row per artist and title (albums and artists once each).
- **Failures.** A source that fails or runs out of time adds nothing. A search fails only when the library fails *and* nothing came from outside.
- **What can be tried.** Only songs have Try. Album and artist rows are information only.
- **All / Songs / Artists / Albums** (round 23, D201). A segmented choice ("Search in") pinned at the top of the results whenever there's a query: while typing, after the Search key, after scrolling, after a page and back, after a recent search, online and offline. It hides with an empty query (Recent searches). The choice is kept until you change it. It's the app's own picker, not the system scope bar, which showed only while the search field was active.

Code: `Search/{MergedSearch,SearchSections}.swift`, `ListenBrainzKit/ListenBrainzClient.swift`, `App/AppModel.swift` (`mergedSearch`), `App/Screens/Search/*` (`SearchScopePicker.swift`: the choices)

Round 28, the artist on every row (D338–D339): each song row in Search (Top result, Songs, offline Downloads, "Also in
your library", "Not in your library", and the library song a ready request becomes) says "Song · <artist>" under its
title, and each album row "Album · <artist>" ("Album · Various Artists" for a compilation; an album from outside your
library its kind, such as "EP · <artist>"). When a source gives no artist, just the kind shows ("Song", "Album", "EP"),
never a blank line or a dangling dot. VoiceOver reads "<title>, song by <artist>" and "<name>, album by <artist>" (a
kind in lower case, except EP and LP). At accessibility sizes the lines wrap instead of cutting off, and an album's
Downloaded mark moves below the artist line. Artist rows are unchanged ("Artist · N albums"), and Library › Songs keeps
its plain artist line. The car's search rows read the same. Offline, Search (phone and car) looks only through your
downloads: "Recently played on this phone" is gone, and a song only fetched ahead isn't listed (one already in the
queue still plays). With nothing found: "Nothing on this phone for “<query>”".

Round 24: a recent search's whole row is the button, and the Recent list refreshes when Search goes back to idle
(D226). Library › Artists, Albums and Songs each have their own search field that searches only that kind with
`search3` (no new route; offline, the offline catalogue's filter); while it holds a query the A–Z bar goes, and
clearing returns to the same place (D224). Long A–Z lists (over 25, bar shown) have a header per letter run, and a
letter jump lands on its header (D225). **Round 44 (D696–D701, replaced by round 47 below): a letter on the A–Z bar no longer scrolls; it filters.** Library ›
Artists, Albums (both cover sizes), Songs, Playlists and Genres › All genres, Downloads › Albums, Artists, Playlists and
Songs (also offline), and the Apple TV rail show only the items filed under the chosen letter ("#": numbers and symbols,
both runs), with the filing rule the headers already use; the bar marks the letter (bold, a capsule, selected for
VoiceOver) and a bar above the list reads "Showing B" with **Show all**. Show all, or tapping the chosen letter again,
brings back the whole list at its top; opening an item and coming Back keeps the letter, a fresh visit starts whole, and a
search typed in the list's field ends it. Dragging along the bar changes the letter live (the latest wins); VoiceOver
hears "Showing artists starting with B, 42" once, where the finger settles. Artists, Playlists, Genres and every Downloads
list filter in the same frame with no request. Songs and Albums read only the letter's range of the server's order: the
letters' starts are found in the background after the first page (at most four seeks at once, the pressed letter first,
kept for the session per list, account, library scope and length; **round 45 (D709–D713): the seeks read names eight to a
request and share every answer across the list's letters, so a 100,000-song library's scan is about 170 requests, not 850+,
and never reaches a Magpie server's 1,200 a minute**), so a known letter is one page read, then more as you
scroll, stopping at the letter's end, with "Loading B…" meanwhile, never the previous letter's rows. A letter with nothing
says "No artists starting with Q" with Show all. Letter headers are not drawn inside a filtered list. Grouped genres, the
car (letter groups, D64) and Songs in Aurral only (no bar) are unchanged. Before round 44 a letter jump follows the server's own A–Z order, so albums it files out of ours (a leading "¡" or bracket, a sort tag) never send the jump to "#" or an earlier letter (D425; one case after a past-Z "#" name is open); the filter keeps that order for a letter's range. The bar maps a touch from its fixed slots (D424). The list's scroll indicator runs just left of the bar and can be held and dragged to scroll fast (D427). Playlists › All shows who made someone else's playlist (D223).

Round 47 (owner, 2026-12-29; D718–D731): **a letter on the A–Z bar jumps into the whole list again; nothing is filtered**,
on the phone and the Apple TV. The bar is "#", A–Z and a globe after Z for names in other alphabets (Cyrillic, Chinese,
Japanese, Korean, Greek…), read "Other alphabets"; the bottom run of such names has its own header, the globe and "Other
alphabets" (only the trailing run of past-Z names goes there, D719). In Artists, Playlists, All genres, Downloads and the
offline lists, a letter scrolls its header to the top and checks it landed (at most three tries, D727). In Songs and
Albums a letter opens the list at that letter's first item, with the page before it already there, so the list stays
still once it lands (the letter's page and the page before are asked for together, about one round trip for a known
letter, D728); a small "Loading B…" line shows over the list while a far letter is read, and if it can't be read the list
stays put and the line offers Try again (VoiceOver hears the failure once). Scrolling up reaches "Loading earlier
songs…" (or albums) and the items before arrive above: if you stopped at the top the list keeps your place; if you were
still swiping it shows the start of the page that arrived, one page back (SwiftUI moves the rows when rows arrive above,
and a put-back would cut off your swipe). Scrolling down reads on; a read that fails at either end says so with Try
again. Show all, the "Showing B" bar and tapping a letter again to clear are gone. Opening an item and coming back keeps
the list where it was; a search typed at the top still covers the list. On the Apple TV the rail ends with the same
globe; a letter opens the list at its first item with focus on it, moving focus up reads the earlier pages and down reads
on (D729–D731).
Round 26 (D256–D269): Settings' **In your library only, for artists in Lidarr** is gone (round 25 reverted). For an
artist Lidarr has (monitored or not, or a find you kept; not a find still on trial), both artist pages show **Top
songs**: up to five songs you already have, picked from Aurral's list, then ListenBrainz's, then the library's
(Navidrome's own top songs), each top down; a song you haven't got is skipped and the next moves up, no song twice,
never a Discover copy. A song is yours when the match index finds it with the same title (housekeeping notes such as
Radio Edit or Single Version aside), or, when you have the album rather than the single, when Lidarr has the same title
(radio edits, single and album versions count; live, remix, reprise, "with …" and the like don't) with a file on a
studio, soundtrack or compilation album or EP of about the same length and the library holds that track. The list is
saved per account and artist, so it shows the moment the page opens; once Lidarr confirms the artist, it is refreshed in
the background (at most every two minutes; pull to refresh always) and replaces the shown list in place, without
animation, only when its songs differ and every source it needed answered. Fewer than five shows those found; none
shows the ordinary Top songs with previews. Offline, only the saved songs on the phone show. Rows keep their swipe and
VoiceOver actions. Artists Lidarr doesn't have keep the source chosen in Settings (whose footer now says so) and aren't
saved.
Round 27, Play top songs (D303–D304): under the Top songs or Popular heading of both artist pages, **Play top songs**
plays up to fifteen of the artist's top songs you have, in order from the first, never shuffled (shuffle them from the
queue). For an artist in Lidarr it is their saved list: fifteen are kept, five shown (the saved file keeps at most 200
artists). For anyone else it is the shown songs you have, then the library's own top songs, then the chosen source's
further songs, added behind while the first plays. Never a Discover copy or a find; offline, only songs on the phone;
hidden when none of the list is in your library. "Ask before replacing the queue" applies as to any tap to play.

### f. Requesting a song ("Try")
"Quick" here means Lidarr's normal search-and-download pipeline. **Quick fetch via slskd is not built in v1.**

- **Preconditions** (`tryAvailability`): Lidarr connected, "Allow Magpie to change Lidarr" on, "Set up Magpie in Lidarr" done, and a main root folder chosen.
- **Speed tier.** Standard ("usually a few minutes", live wait screen) when Lidarr's `/system/plugins` mentions Tubifarry. Otherwise Patient ("can take a few hours", no wait screen): the not-yet row's button and the sheet both say "Ask for it". These are estimates shown to you, not guarantees.
- **Limits.** At most 5 places are in use at once: requests plus releases from Bring in more. A second Try of the same song returns the existing request.
- **Resolve.**
  - `GET musicbrainz.org/ws/2/recording/<mbid>?inc=releases+release-groups+isrcs+artist-credits`, at most 1 request per second, and only on a tap: Try, and Bring in more's offer (to find the album the song is on). A song with no recording MBID fails ("no release").
  - Release choice: one release group containing the song, ranked rather than measured: groups with no secondary type come first, then Official, then Single < EP < Album, then the earliest date.
  - *Known behaviour:* only the releases MusicBrainz lists for *this recording* count. When the single is a separate recording in MusicBrainz (or isn't an Official studio single), the album is the smallest choice, so Try monitors and downloads the whole album (seen on a real server: two Tries brought in 11-track albums). Matching a single by title across recordings is not in v1.
  - For a **new artist**, only Official Album/EP/Single studio releases qualify. For an **artist already in Lidarr**, only the release groups Lidarr already lists qualify (except an artist Magpie itself added whose albums Lidarr hasn't listed yet: that one is picked for like a new artist, and the request waits for the album). The artist's profiles are never changed.
- **Lidarr writes** (all through the WriteGate):
  - *Artist already in Lidarr:* `PUT /album/monitor {albumIds:[id], monitored:true}` (only if it isn't monitored yet), then `POST /command {name:"AlbumSearch", albumIds:[id]}`. Nothing about the artist is changed.
  - *New artist:* one `POST /artist` built from `artist/lookup?term=lidarr:<mbid>`. It sets the root folder, the *Fast Start* quality profile, the *Magpie Finds* metadata profile, `monitored:true`, `monitorNewItems:"none"`, tags, `addOptions {albumsToMonitor:[rg], searchForMissingAlbums:false}`. `addOptions.monitor` is deliberately left out. Round 16 (owner, 2026-11-05): Lidarr's own post-add search never reached the owner's downloader, so the runner sends the release's `POST /command {name:"AlbumSearch", albumIds:[id]}` itself, once Lidarr lists the album monitored (its refresh applies `albumsToMonitor`; or the refresh is done, or 10 min passed). Until then the request is searching with no search counted.
  - *Fallback mode* (Finds off or not complete): main root, tag `magpie`.
  - *Finds mode:* the Finds root with tags `magpie` + `magpie-find`, but only if the Finds root still checks out against freshly read root folders. Otherwise the song goes into the main root, and the request's wait and detail screen says so.
  - *Which mode:* only a new artist becomes a find. A song by an artist already in Lidarr goes to the library in Finds mode too, unless that artist is a find right now (Magpie added it, it is tagged `magpie-find`, and its folder is inside a Finds root that still checks out). Then the song is a find as well. Nothing about the artist is written either way.
  - *"Magpie added it"* means a ledger entry says so for the same Lidarr artist id **and** the same artist MBID: Lidarr can give a deleted artist's id to another artist, and that one is never treated as Magpie's.
- **Persist before write.** The request list (`addSent`, ids) is saved before every write. The ledger entry is saved as "unclear" before a monitor PUT and updated after it. If the save fails, nothing is sent.
- **Progress.** The runner polls every 5 s in the foreground and every 30 s otherwise, while the process runs. It reads:
  - `queue/details` for progress and stuck imports;
  - `history/since` for grabbed, imported and failed events;
  - `command/<id>` to tell whether the search has finished.

  Ten minutes after the search started, with nothing queued or grabbed and Lidarr's search command finished, the request waits as "still looking". Retries resend `AlbumSearch` after 1, 5 and 15 min, then hourly (each retry first checks the album is still monitored), and the request gives up after 24 h of waiting without progress.
- **Waiting copy.** A request that can't reach what it needs (Lidarr, or the MusicBrainz lookup, which answers "busy" now and then) waits and retries on its own. The first such wait reads "Still looking…"; only a repeat says "Can't bring songs home right now. We'll try again." The request screen is titled with the song.
- **Ready** means *Navidrome lists the song*, not that Lidarr imported it:
  - After an import, the app starts a quick scan of the whole library (`startScan?fullScan=false`, no target). Scans repeat every 2–10 min.
  - The match index is refreshed every 30 s–5 min, at least 2 min apart while a scan runs.
  - Whenever the index matches the recording, the request becomes Ready.
  - Still not listed 20 min after the import: "Not showing up in your library yet" with **Check again**.

  Targeted scans are used only by Keep.
- **Landing (D6).** If you are still on the song's wait screen with the app in the foreground and nothing is playing, it plays. Otherwise it goes next in the queue (never cutting in) and a **Play now** banner appears (its pause and close buttons are 44 pt; the title truncates, and the record icon goes when there is no room). Patient requests don't land: they just appear in the library or Finds. A local "is ready" notification is posted if allowed.
- **Cancel** (Stop looking) never deletes files. It unmonitors the album only if the ledger says Magpie monitored it, it isn't kept, no other live request needs it, and a fresh GET shows it is still monitored. For a newly added artist it keeps checking until Lidarr's refresh of the add is done (at most 10 min).
- **The stopped find's artist** (round 16, owner 2026-11-05): when a find is stopped (or fails), the artist Magpie added for it leaves Lidarr (`DELETE /artist/{id}?deleteFiles=false&addImportListExclusion=false`) on Not for me's proof: Magpie created it, no other request of the artist is on its way, ready, kept or let go of, a fresh GET shows it tagged `magpie-find` strictly inside the Finds root, Lidarr records no track file and no other monitored album for it, its folder holds no file, and no refresh is running. An artist of the main library, the owner's own artist, a kept one or one with any file stays. Only in Finds mode; tried again on later passes for up to an hour (`stoppedFindArtistLimit`), then it stays.
- **A clean slate** (round 23, D191–D194): right before either removal of an artist Magpie added (Not for me's last step, the stopped find's artist) sends `DELETE /artist`, and only once `mayRemoveArtist` has proved it may go: Lidarr's import history of the artist is read (where it picked each file up), then its blocklist rows go (`DELETE /blocklist/bulk {ids}`, named `blocklistCleanup` at the gate: every id read fresh, all of that one artist, which must pass the artist delete's own rule), then, with **Soulseek (slskd)** connected in Settings › Lidarr and "Allow Magpie to change Soulseek" on, slskd's finished downloads tied to those imports (a group whose own folder has Lidarr's folder name and whose every song Lidarr imported; those files one by one, the folder once empty, then their transfer records; never anything in progress, never anything else; fix round 1). Saved on the request (`cleanSlate`) before the first write and run once; a failure is recorded (and in the change log) and the artist still goes. An artist that stays, or the owner's, is never touched.

Code: `Requests/{RequestRunner,RequestMachine,ReleasePicker,RequestStore}.swift`, `ListenBrainzKit/MusicBrainzClient.swift`, `App/AppModel+Requests.swift`, `App/AppModel+Landing.swift`, `Playback/LandingRule.swift`, `App/ReadyNotifier.swift`, `App/Screens/Try/TrySheet.swift`

Round 27, missing albums (D289–D294): **Settings › Lidarr › Missing albums** (only with Lidarr; disabled offline and
while "Allow Magpie to change your library" is off). **Search for missing albums now** asks, after a confirmation
("Search for every missing album?"), Lidarr's `MissingAlbumSearch`: every monitored album of a monitored artist with no
files, minus what is already downloading. **Search automatically** (Off by default, Every day, Every week, per Lidarr)
asks when Magpie becomes active (launch included), once a day or a week has passed since it last asked or since the
choice was made; never in a background pass. The command goes through the write gate as its own named shape (body
exactly `{"name":"MissingAlbumSearch"}`, no query): with the switch on, never while one is queued or running in Lidarr
(a fresh, strictly read `GET /command`), never twice within ten minutes, and its time saved before it is sent. The
outcome is said in words with a symbol ("Lidarr is looking for your missing albums.", already looking, "Magpie asked
Lidarr a few minutes ago. Try again shortly.", "Couldn’t ask Lidarr just now. Nothing was sent.", "Magpie couldn’t hear
back from Lidarr. It may already be looking."); a refusal puts the previous "Last asked" back.
**Clear all downloads and search again** (here and on Downloads in Lidarr, beside Restart all) reads the whole queue
fresh and, after a confirmation that counts them (and says how many another app started, and how many are past 100),
stops, removes and blocks every download that isn't importing or done, another app's included, at most 100 a run, one
at a time through Restart's own removal. Downloads that finished but couldn't be added are left alone, and the
confirmation says so. Only after every removal has been tried does it ask Lidarr to look again for the albums the
removed downloads named, each album once, none whose removal is more than 570 s old; a download Lidarr can't tie to an
album is cleared without a new search, and the outcome says how many. A Magpie request waiting on the album is held
while its copy goes and then searches itself. The run stops starting removals 300 s after the first one, after two
"can't reach Lidarr" in a row, or when changes are switched off; nothing at all starts after 900 s. What's left shows as
"<n> more downloads are still in the queue"; progress reads "Clearing downloads: <i> of <n>".

### g. Finds
- **Setup** writes nothing to Lidarr. You start by turning on "Use a Finds folder"; the folder, library and mapping choices appear once it is on, and Finds mode only starts when all of them are done. You pick a Finds root from Lidarr's root folders and confirm it ("Use … for Finds?"). It is refused if it equals, holds or sits inside another root or the main root. You then pick the Navidrome library that is the same folder (`/api/library`, which needs an admin login on some versions) and, if Lidarr and Navidrome see different mount paths, a Lidarr→Navidrome path mapping. The setup is stored in UserDefaults per Lidarr instance and Navidrome account (`magpie.finds.<lidarr>.<navidrome>`).
- **When Lidarr hasn't been read on this device** (round 34 L1, D540: `AppModel.lidarrReach`): the address not allowed here (T2), Local Network off for a home address (T3), not answering, the key refused, still reading, or offline. The Finds page shows why at the top, with the fix's button (Allow This Address, Settings › Navidrome, Connect Lidarr Again, Try Again), and its folder list says the folders show once Lidarr is read. The Lidarr page's notice, "New music goes to" and Finds rows, and the Settings row, say the same in short (text and symbol); never "Connected" for a Lidarr this device couldn't read. A Lidarr that was read and has no root folder says to add one in Lidarr.
- **Folders that couldn't be read** (round 35 L2, D556): the audit reads `/rootfolder` on its own and keeps what failed (`LidarrAudit.rootsFailure`: the key refused, an error status, an answer that isn't a list of folders or whose folders all lack an id or path, no answer, or only some of its items read: `.partial`, whose folders are kept and listed but never adopted). A refused key there is "the key refused" (Connect Lidarr Again); the rest is `LidarrReach.foldersUnread`: "Lidarr answered <device>, but its folders couldn't be read (<what failed>). Try again in a moment." (`exclamationmark.triangle`, with Try Again), on the Finds page, under the Lidarr row, on "New music goes to", the Finds row and the Settings row. Only a Lidarr that answered with an empty list has no root folder; nothing is adopted from a list that wasn't read.
- **New music goes to, on a device that chose the Finds folder first** (round 35 L2, D555, D557): the roots it offers are Lidarr's, less this Lidarr's Finds folder confirmed on this device (a Finds set-up of another Lidarr never counts). Nothing is adopted from the Finds choice (fix round 1): with none chosen, one root left is a single "Use <path>" button and two or more are the picker ("Choose…"); once one is chosen, the picker stays while another candidate exists, so it can always be changed. A root Lidarr reports it can't reach is listed as "<path> (Lidarr can't reach it)" and never adopted. The only automatic choice is the old one: Lidarr has exactly one root in all, read whole, reachable, and not the Finds folder. The Finds folder and the main root are never the same folder: on the Finds page, the root new music goes to says "New music goes here now. You can use it for Finds instead, then choose another folder for new music." and choosing it (confirmed, "New music will stop going here…") clears the main root, so the Lidarr page offers the rest. Where it's kept: the main root on this device per Lidarr instance (`LidarrSetup`); the Finds folder on this device per Lidarr instance and Navidrome account (`FindsSetup`). Read, with only the Finds folder: "Only your Finds folder: add another in Lidarr". Read, with none: "None yet: add one in Lidarr". A Finds folder another device (the iPhone) uses is chosen again here by the owner (G2, never guessed); nothing is created or changed in Lidarr (root folders are on the gate's never-call list).
- **Set-up is per device, and found by reads** (D439; round 34 L1, D541–D542; round 36 F1, D561): a Lidarr that arrived by shared sign-ins starts with Allow changes off, and its set-up is this device's to know. **Set-up is found by reads** (round 36 F1, D561): Finds reads "Not finished" until this device knows Magpie's profiles and both tags: found by reads when another device made them (each read of Lidarr looks for them by exact name and settings; nothing is written), or made here by "Set up Magpie in Lidarr" (only what's missing, through the gate). Until then nothing goes into Finds. The Finds page's footer names the steps left ("turn on 'Allow Magpie to change your library', then tap 'Set up Magpie in Lidarr'") and "Go to Settings › Lidarr" goes back to the Lidarr page at that step. Beside the greyed set-up button, "Turn on 'Allow Magpie to change your library' first" scrolls to the switch.
- **Finish setting up** (round 36 F1, D560–D565): Home's card ("Finish setting up", Review) shows while Try can't work on this device or Finds is on and half set up (`showsFinishSettingUp`); Review opens Settings › Finish setting up, a checklist of exactly those steps, in order, each done right there: Allow Lidarr's address (only for a plain-http public address), Allow Magpie to change your library (the switch), Set Up Magpie in Lidarr (through the gate), New music goes to (the Lidarr page's control), and while Finds is on, Finds folder and Finds library (the Finds page, whose button goes back to the checklist). Finds off is an Optional row, never a step. Each step reads Done, To do or Didn't work, in words beside a symbol, with a line of detail; a failed set-up says why (changes off, Lidarr not answering, the key refused, a same-named profile set up differently) and offers Try Again. Lidarr not read here is D540's notice above the steps with its fix. Rows follow the model as each step is done; "All set" is exactly "no card", and offers Done, which closes Settings with the card gone. The Lidarr page shows "Finish setting up · N steps left" while any is left. **Another device's set-up is found by reads** (D561): each read of Lidarr, while this device's set-up isn't complete, looks for every one of Magpie's profiles and both tags by exact name and settings (`Provisioner.found`, which can't write) and keeps their ids, so an iPad on the iPhone's Lidarr never makes them again; anything missing leaves the step for Set Up, which makes only what's missing; a same-named profile set up differently is never taken. On the Finds page, libraries none of which is at the Finds folder's path say so ("None of these is the folder <path>…", with Try Again) (D564).
- **Shelf.** The Finds library's songs come from `/api/song?library_id=` (pages of 500, at most 200 pages; a read that stops at the limit is logged, and until a complete read every unknown song counts as a find, so it is never scrobbled). New finds are finds not played yet. "Days left" is 7 minus whole days since the song was added. Nothing leaves on its own.
- **Keep** is only for an artist the ledger says Magpie created (same artist id and MBID), tagged `magpie-find`, strictly inside the Finds root (fresh reads), with no move or other command queued in Lidarr.
  - **Normal case:** one `PUT /artist/editor {artistIds:[id], rootFolderPath:<main root>, moveFiles:true, qualityProfileId:<Magpie Lossless>, tags:[magpie-find], applyTags:"remove"}`.
  - **Proving the move:** Magpie then waits for Lidarr's `BulkMoveArtist`. It confirms every track file is on disk in the new folder using Lidarr's **filesystem listing** (`GET /filesystem`), because Lidarr 3.2 leaves `trackfile` paths stale after a move. It also checks the old folder is gone.
  - **After the move:** one quick scan targeting the whole Finds library (`<findsLibraryId>:`) and the artist's new folder (`<libraryId>:<path>`, through the mapping); if the new folder can't be placed in exactly one other library, a plain quick scan instead. The song is then looked up again by recording MBID in its new folder. It shows "Lossless soon" until the FLAC arrives.
  - **Name clash:** if the main root already has a folder of either name (ignoring case, accents and width), or Lidarr's folder name is unknown or differs at all from the current one, only the tag comes off ("stays in your Finds folder").
  - **Failed move:** a failure is put back. Anything it can't settle within 30 min or 5 restore writes ends in **Needs attention**, and nothing more is written.
- **Not for me** deletes the whole release, and only for a ready Finds-mode find of an artist Magpie added.
  - **Checks first:** a confirm sheet reads Lidarr's recycle bin and says "deletes permanently" if none is set. Before every delete it re-proves on fresh reads: ledger (same artist id and MBID), nothing of the artist kept, Finds root valid, `magpie-find`, every file of the artist strictly inside the Finds root and the artist folder, and every file to delete on disk where Lidarr records it. The unmonitor step relies on the gate's ledger check. The artist delete re-proves the ledger and the find and checks the folder is empty.
  - **Writes:**
    - `DELETE /trackfile/bulk {trackFileIds}` (or one `DELETE /trackfile/{id}` at a time if the bulk route is missing);
    - `PUT /album/monitor {monitored:false}`;
    - `DELETE /artist/{id}?deleteFiles=false&addImportListExclusion=false`, only when the artist's folder holds no file at all on disk.

    The whole Not for me is bounded (30 min from its start, a write budget, at most 3 unanswered writes). Once a write may have reached Lidarr, failures end in Needs attention. A refusal before anything was sent just cancels it, and a refused artist delete leaves the artist.
- **Only the song** (round 18; round 39, D583): once a song's Try is ready, the release's other songs leave the Finds folder (`DELETE /trackfile/bulk`, then `PUT /album/monitor {monitored:false}` when the release has other songs), proven on fresh reads first. The track list and the track-file list are read apart, so they must agree: every file the kept songs' tracks name must be in the file list, and at least one file must stay. If they don't (an import or upgrade landed between the reads), nothing is sent and a later pass reads both again.
- **Bring in more** (only after a Keep that moved the find): `PUT /album/monitor {monitored:true}` for the releases of the choice you pick (Albums and EPs, This album only or Everything) that aren't monitored yet and that the sheet offered (newest first, at most 20, within the room left in the limit of 5; each counts as a place until it has files), then one `AlbumSearch`.
  Round 22 (D176): the sheet ("Kept. Add more from <artist>?") always shows after a Keep that moved the find, even with Add with my defaults on; the whole artist's releases are chosen with **Albums**, **EPs** and **Singles** switches (at least one, D175), plus Studio, Live and Soundtracks.
- **The kept single** (round 22, D171–D173): when the kept find's own release is a Single (Lidarr's album type) and the choice brings in at least one album or EP, the sheet asks **The single “<title>”: Keep it** (default) / **Remove it once the album is here**; the request's page offers the same choice while the bring-in is under way (a day). Keep it sends nothing. Remove it waits until an album or EP this Bring in more brought in has the song's file (matched by recording, else title) and the library lists that copy; then the owner's own playlists that hold the single's song hold the album's copy instead, in place; the removal is saved in the ledger; `PUT /album/monitor {albumIds:[single], monitored:false}`; `DELETE /trackfile/bulk` with exactly all of the single's files (`ConfinedShape.keptSingleDelete`). The request's song (and the queue) become the album's copy and the library scans. Never `DELETE /artist`, never another album. No release holding the song within the day, the bring-in called off, or the album without the song: the single stays ("The single stays: the album didn't arrive.").
- **Follow new releases:** `PUT /artist/editor {artistIds:[id], monitorNewItems:"new"}`, skipped if the artist already follows.
- **Adding a new artist** (round 22, D176–D177): every add of an artist not in your library yet (an artist page's Add to your library, Whole artist, and a song's or album's Add to library of a new artist) shows the Add sheet, preset with Settings › New music › When you add an artist, to choose Albums / EPs / Singles (at least one), the kinds and following; Add with my defaults no longer skips it for a new artist (it still confirms Add more in one step). The release asked for always comes too (its kind is added to the choice). The choice maps to Magpie's own metadata profile for it (`Magpie <Albums+EPs+Singles…> · <Studio…>`, made once through the gate; a same-named profile set up differently stops the add).

Code: `App/{FindsSetupStore,AppModel+Finds,AppModel+Keep,AppModel+NotForMe,AppModel+BringInMore,AppModel+LidarrReach,AppModel+NewMusicRoot,AppModel+FinishSettingUp}.swift`, `Requests/RequestRunner+{Keep,NotForMe,BringInMore}.swift`, `LidarrKit/{PathGuard,LidarrClient,Audit,Provisioner}.swift`, `App/Screens/Finds/FindsShelf.swift`, `App/Screens/Settings/{FinishSettingUpView,NewMusicRootControl}.swift`

Round 30, **Clean up Requests and Finds** (D420–D422): Library › Requests or Finds › ⋯ (`ellipsis.circle`) › "Clean up
Requests and Finds…" (`sparkles`). Hidden offline, without a Lidarr (Navidrome alone; Navidrome + Aurral), when there's
nothing to clean up, and not in the car; disabled on both screens while a clean-up runs. Tapping it reads first
(nothing is written), then asks once: "This stops the <n> songs still on their way, lets go of the <m> finds you
haven’t kept, and clears the list. Music you’ve kept stays in your library." (a part with nothing in it is left out;
with nothing to stop or let go, "This clears the list."; " Finds you let go can’t be brought back." when Lidarr's
recycle bin is off). Then, one at a time and each from a fresh read: Stop looking on every request on its way; Not for
me on every find you haven't kept, through Not for me's own checked path and the write gate (only what Magpie brought
into the Finds folder; never a kept find, and a permanent delete only if the dialog said so); then the finished
requests, Finds › Recently let go, the New marks of finds that went and the closed ledgers are forgotten. Kept music,
your own artists, Magpie's profiles, the Finds folder setup and the change log stay. The run is tied to the Lidarr, the
library and the Aurral account it was planned for and stops if one changes or the phone goes offline; what it couldn't
do stays listed, and the summary says "All cleaned up." or "Cleaned up. <k> couldn’t be done right now; they’re still
listed." Requests still finishing their own clean-up (undoing Magpie's monitor, draining Lidarr's search) are followed
for up to 30 minutes and leave the list once done; the follow is in memory, so a relaunch leaves them listed for a later
clean-up or their Remove. With changes off (read again when the run starts) it clears only finished requests: "Your
finds stay until changes are allowed in Settings. This clears the requests that are finished." In Aurral only, "Clean
up Requests…" on Aurral's Requests reads Aurral's activity afresh, stops your own requests still going, forgets this
phone's list and hides the rows it cleared (per Aurral account); one it couldn't stop, or one that arrived after the
dialog, stays listed with its Stop. No new write shape.

Round 24, owner's own artists (D237–D244; off by default behind Settings › Lidarr "Let Magpie change what Lidarr
monitors for my artists"): an artist's ⋯ › "Change what’s monitored" (Albums / EPs / Singles) moves it to Magpie's
matching metadata profile; reducing asks Delete or Keep (Keep is the default); kept songs can later be removed with
"Clean up unmatched songs"; "Put back how it was" restores the recorded profile. Every write goes through
`LidarrWriteGate.performOwned` / `performCleanup`, built from an intent saved first and proven against fresh Lidarr
reads (kept set, album unmonitored now and of a left-out type, size, path inside the artist's folder, no Try under
way, at most 50 files). Resuming never deletes without a fresh keep list (favourites, playlists, phone downloads).
The keep list's favourites are read in every library (round 39, D582: `getStarred2` with no `musicFolderId` and no
native filter), not only the libraries the player is scoped to, so a favourite in another library still keeps its
song; if they can't be read, the keep list throws and nothing is deleted.

slskd (D216–D221): its own Settings row and page. "Keep Soulseek connected" (off by default, per slskd) reads
`GET /api/v0/server` every 60 s while Magpie runs (and once in the background refresh pass, at most 10 s), asks
slskd to reconnect with `PUT /api/v0/server` only through `SlskdWriteGate` (at most once a minute, the ask saved
first), and after 3 failed checks spanning at least 10 minutes posts one local notification and a Home banner.

### h. Made for you and "Not in your library"
- **Made for you** appears only with a ListenBrainz token. The token is checked with `GET api.listenbrainz.org/1/validate-token` before it is saved to the Keychain.
- **Reading the shelf:** `1/user/<name>/playlists/createdfor`, then `1/playlist/<mbid>`. Calls are spaced to 2 per second with a 5 s limit, and the shelf shows the newest playlist of each kind, at most 6.
- **Playlist songs** are split by the match ladder into playable library songs and songs you can Try. Failures are quiet: with nothing read yet the section is left out, and a failed refresh keeps what is shown.
- **The token goes only to `api.listenbrainz.org`**, never to labs.
- **Artist page "Not in your library":**
  - With the artist's MBID, Lidarr's `artist/lookup`, then that artist's `album` list if Lidarr has the artist. Otherwise Lidarr's text search, keeping album rows by that artist.
  - Albums the library already has are dropped. It shows at most 30, has a 5 s limit and is read-only.

Code: `Search/{MadeForYou,ArtistNotYet}.swift`, `App/AppModel+MadeForYou.swift`, `App/LidarrConnectionStore.swift` (`ListenBrainzTokenStore`)

Round 24, Aurral: each Aurral item (flow or shared playlist, anyone's) claims at most one of Aurral's Navidrome
playlists, by the owner's name prefix, a saved proven claim, the songs, then a name no other item has; a tie claims
nothing; only proven claims are saved (D202–D204). "Only mine" reads the claiming item's owner; with everyone's on,
another user's rows show their name (D205). The user's own flow or playlist can be deleted from its page (D212).
"Songs still coming" (Settings › Aurral, and a Home banner while a song is held) groups songs by state and offers
Approve, Try another source (Aurral's deny) and Search now on the user's own songs only, each after a fresh
ownership check (D213–D214). Aurral routes: 37, of which 18 are writes (D207–D209); 46 and 24 since round 29 (D354).
Round 25, Aurral: when an item isn't proven yet and its name is shared (another user's item of that name, or two
playlists of that name), or Aurral's general song list disagrees with its playlist, Discover reads that item's own
songs from Aurral (at most ten items per read, yours first, four at a time, nothing written). Aurral's general list
doesn't always hold them: it may be too big to read, and a playlist's songs taken from the Library are filed under the
Library there. Once proven, the claim is saved; if the item's own songs can't be read, a saved claim stays. A playlist
still left over is never guessed to be anyone's, so a non-admin sees another user's copy without a name (D251–D253).
Round 26, Aurral (D271–D274): an Aurral flow or playlist that no Navidrome playlist is known to be (not in Navidrome
yet, or only an empty copy there) is listed in Library › Discover as its own row, by its Aurral id: yours by Aurral's
own record of whose it is, never by name, and with "Show everyone's" on, another user's with their name under it. It
doesn't open yet; it says "Downloading d/t" or "Not ready yet. Check back later." Aurral's empty playlists that no item
claims are never listed (still kept out of Playlists); which ones are hidden is saved per account, so they stay hidden at
launch and with Aurral down, and is forgotten at sign-out.
Round 27, Discover saved and quick (D283–D286): Discover's rows (with whose each is, the captions and the hidden set) and
each playlist's page (songs, library copies, lookups) are saved on the phone per Navidrome account and Aurral user
(`Discover/<hash>-lists.json`: at most 60 playlists, 500 songs a page, 4 MB; excluded from backup; removed with the
Discover feeds file). Library › Discover shows the saved rows at once, before any read; Home's Discover shelf and the
car's Discover list still wait up to 3 s for a fresh read, then use the saved rows. The read behind is the same as
before (candidate playlists four at a time); rows that changed are swapped in place without animation and saved, and a
failed read keeps what is shown. After Library › Discover shows, up to 40 pages are fetched and saved in the
background (two at a time, at most 400 lookups, one pass every 10 minutes at most, unchanged pages skipped without a
read). A flow's page opens from its saved copy; otherwise it shows its songs after one `getPlaylist`, and your
library's copies fill their rows in place as each lookup lands. Songs that are the main library's own file are never
looked up (unless one of the flow's own Aurral jobs names them); a found copy is remembered for a week while the
library still has it, "no copy" for a day, and pull to refresh asks again for every song. Copies found after you
pressed Play replace those songs further down the queue in one go, once every lookup is done; the song playing and
your Play next songs are left alone. The saved rows are only the last read's result: who owns what is decided exactly
as before. A playlist deleted on the server leaves the list at the next read; until then, opening it shows its saved
page and the failed read is quiet (no note); Round 37 A (D573): unless the server answers that it isn't there, when
the page says it's gone and it leaves the lists. Its saved page stays in the file until it ages out (the oldest pages go
first).
Round 27, artists in a playlist (D315): in a Discover playlist's **Artists in this playlist**, tap an artist to open
their page inside the sheet. Magpie looks the name up in your listed libraries only (`search3`, artists only): the
artist with the same MusicBrainz id, or else the only artist with that name, opens their library page; anything else
(not in your library, two of that name, or no answer within 5 s) opens their outside page. While it looks, the row
shows a spinner and VoiceOver says "Opening <artist>"; an answer is reused while the sheet is open, and albums on the
page open too. Offline or signed out the rows don't open and show no chevron. The button beside each artist says
**Add**, on one line (under the name at the largest text sizes), and starts the usual add; the link and Add are
separate VoiceOver elements.
Round 27, the flow editor (D316): each source has a number of songs, 0 to 100 (Include gives it 10, Leave out takes it
to 0; Fewer and More step one at a time and repeat while held; VoiceOver's actions step five). The flow holds their sum,
at least one song and up to 500, as Aurral's own editor allows; "N songs in all" sits under the sources. Magpie sends
the counts as the flow's mix and the sum as its size, and editing a flow turns Aurral's stored mix and size back into
counts the way Aurral's editor does (largest remainder), keeping its real size. Simple and Advanced both show the
counts; there are no share sliders.
Round 27, Trending and its chart flow (D317–D320): when the chart on screen has its own flow (confirmed, with its
playlist in Discover), each row the flow holds plays that song in full: matched by the song Magpie sent for it, or
else by exactly one song in the flow's playlist with the same artist, title and length (within 3 s). A copy in your
main library still comes first and keeps its "in your library" tick; a flow's copy shows no tick and nothing about
where it lives. The No. 1 then shows **Play**, and **Play** beside **Play previews** plays the chart's full songs in
order (Play previews only the rest). A song the flow is still fetching says **On its way**, keeps its preview, and its
menu offers only Save to playlist; every other row is as before. The flow's playlist is read when the list opens, on
pull to refresh, and again when its songs' states change. Once a day, after the chart is read (Trending, Home's
Trending shelf, or a genre chart page), if the chart's top songs differ from the flow's, Magpie updates the flow with the
same removal and append as Refresh now (leaving the page doesn't stop it), marking it sent first; it never does so offline, for
someone else's flow, while the flow or a Refresh now is running, or from a chart read shorter than the flow. The flow
control says "Keeps up with the chart once a day." A new chart flow starts at the whole chart (at most 100); existing
flows keep their size.
Round 29, Aurral 3 (D352–D358): Magpie reads Aurral 2.13 (app contract 1) and Aurral 3 (contract 2), told apart by
the bootstrap (`appVersion` 3.0 or later with `api.version` 2). On Aurral 3 the user's playlists come from the status's
`staticPlaylists` and the flow permission is `accessPlaylists`; Discover playlists, charts, Add flow, Retry, chart flows
and Delete playlist use Aurral 3's routes, each spelt for its own Aurral through one table and sent only once Magpie
knows which Aurral it is talking to (46 routes in all). If one of those routes answers "not found", Magpie reads
Aurral's version and list again before forgetting anything: if Aurral has changed in between (upgraded, say), nothing
is forgotten and the user sees "Aurral has changed since Magpie last looked. Nothing was deleted. Try again." (a chart
flow: "Discover's server has changed since Magpie last looked. Nothing was changed. Try again."). Aurral 2.10–2.12 and
any later contract get none of the round-14 features. On Aurral 3, deleting one of your Aurral playlists (or removing a
chart flow) keeps its songs in your library ("The playlist goes. Songs stay in your library."), and a chart flow's
Edit note says songs that drop out stay in your library; 2.13's words are unchanged. Aurral 3's community playlists,
friends, blends, pairing, sessions, members, plugins, MCP, play queue, radio and requests are not used.
Round 29, one row per flow (D359–D364, D182 amended): on Aurral 3 Magpie also reads each Navidrome playlist's file path
(Navidrome's own playlist list, read only). A playlist imported from Aurral's `_playlists` folder whose file name is a
flow's or playlist's Aurral file name is that item's, so each flow and playlist shows once, under whoever owns it
("sam" under another user's with everyone's on). Where two people's items share a name and Magpie can't be sure which
file Aurral wrote for which, it claims none of them and the older rules decide, never giving one person's copy to
another. A same-named copy is judged against every Aurral item of that name, anyone's, so another person's copy is never
taken for your own playlist. Copies left from Aurral 2.13 (made through Navidrome's API, or at the old
`aurral-weekly-flow` folder) are old copies: hidden everywhere (Discover, Home, the car, Playlists, offline), never read
for songs, and counted in Settings › Aurral › Aurral playlists ("<n> old copies of your flows are still on your
Navidrome server…"; a file-less one you own yourself is hidden but not counted). Magpie never deletes them. Offline, a
flow and its old copy are one row. Aurral 2.13 is unchanged.
Round 37 A, only what Aurral lists (D570–D577): what Magpie shows matches Aurral's latest answer for the signed-in user.
A flow or playlist deleted in Aurral (by you, or by its owner) leaves Library › Discover, Home's Your flows, the car,
Quick access and the offline lists at the next read, even while its Navidrome playlist lingers; that playlist stays out
of Playlists (it was Aurral's), and the saved rows, page and claim go too, so a relaunch never brings it back. A flow
renamed before its playlist keeps it. If Aurral answers with nothing at all for you, Discover is empty. A read that
fails, or one made before Aurral knows who you are, changes nothing, and nothing hidden comes back. Quick access and
the flow plays drop any playlist the music server no longer lists (checked at each Discover read and each Home read of
the playlists; not in Aurral only, whose flows are listed apart, where a page's "not found" drops the tile), and Home reads its Playlists and Your flows again after any playlist change here. Opening a playlist
the server says isn't there (its "not found", never another failure) shows "Not there any more · This playlist isn’t
there any more. It may have been deleted." and it leaves every list at once. In Library › Discover, your own flows and
playlists (and your own items not in Navidrome yet) offer **Delete flow** / **Delete playlist** on a swipe (a full
swipe only asks), a long press and VoiceOver's actions, with the page's confirmation and words and the same single request;
once Aurral takes it, it leaves Discover, Home and Quick access at once, and the list says "Deleted “<name>”." when
Aurral has run it (or "Aurral is still removing it." and lists it again). A refusal says why, with a symbol, and changes
nothing. Another user's never offers it; the TV never does. Home's Your flows tiles offer the same Delete on a long
press. Until Aurral has run a delete, its item is only hidden (Quick access keeps it, unshown).

### i. CarPlay
- **Tabs.** Home, Library, Finds and Search. The Finds tab exists only when the head unit allows 4 tabs, and it shows "not set up" without a Finds library.
- **Keep.** Now Playing shows the system add-to-library (+) button as **Keep** for a find that may be kept. It is the same Keep as on the phone, one tap with no confirmation, and has no Bring in more.
- **Search** in the car gives library songs and albums, then outside songs only (1.5 s source deadline; the library keeps a 60 s limit in the car).
- **Try it next.** A not-yet song offers **Try it next** / Cancel, using the phone's Try. With an empty queue, a **bridge mix** starts at once: library songs by that artist (from `search3`), topped up from 4 random albums when the artist has fewer than 10, with finds excluded. The find then goes next when ready. If no mix can be made, the find plays itself when it lands, as long as nothing else has started by then (a request cancelled or failed meanwhile never starts). Patient tier is "asked for" only.
- **Not for me** is not offered in the car.
- **Builds.** Device builds without the CarPlay entitlement drop the CarPlay scene.

Code: `Packages/MagpieKit/Sources/CarPlayUI/*`, `App/CarPlay/CarPlaySceneDelegate.swift`, `App/AppModel+CarPlay.swift`, `project.yml`

Round 24: a list longer than the head unit's ceiling ends with "More…" ("12 more, F to J"), and each later page
starts with "Previous…"; a page replaces the one before it, so the template depth never grows (D231–D232).
Round 48 (D745, D746): Playlists always open as the whole list in letter sections with CarPlay's letter strip (paged
past the car's maximum); Artists and Albums open that way too while they fit the maximum (Albums start with Newest),
and otherwise on one row per letter ("S", "312 artists"; a letter opens its whole list, paged past the maximum, and
neighbouring small letters merge only when the letters don't fit); letter sections beyond the car's section limit merge
too (D747). Songs keep their five groups (D748). Genres, Favourites, Discover and Downloads page in their own order. With All on, someone else's playlist shows their name in its detail (D233).

Round 27 (D297, D299, D300): the car's Discover shelf on Home lists flows by when you last played them (newest first),
then the rest A to Z. A play counts when a flow starts from its page on the phone, from Home's quick grid (Play or
Shuffle), or from a playlist's page in the car; plays are kept per account (at most 300) and forgotten at sign-out. The
shelf is read alongside Home's other shelves, so a slow Aurral holds nothing else up. Car Home doesn't move while you
look at it: a flow you just played moves up the next time Home is read (when you come back to the tab). With
**Settings › CarPlay › Flows with your playlists** on (off by default; shown only with Aurral; footer "Your flows and
Aurral playlists also appear in the car’s Playlists list, A to Z."), the car's Playlists list (Library › Playlists and
the Playlists tab) mixes in the flows and Aurral playlists Discover shows, each once, A to Z in the whole letter list
and pages, and the Library › Discover row goes; the Discover tab, if you chose it, stays, and car Home is the same either
way. Offline, the flows on the phone join the phone's playlists (round 28, D347). Switching it rebuilds the car's tabs at once. With
everyone's flows shown, another person's flow ends " · sam" in the car's Discover rows and in the mixed Playlists list,
never your own or one with no known owner. The car opens a flow from Discover's saved copy when it is still current
(same change date and song count as the playlist's row), else it reads it (D285).

Round 30 (D399): the car's Now Playing buttons, left to right: shuffle, Favourite (Keep, for a find), repeat. Seeks
from the car's scrubber hold until they land, as on the phone (§3c).

Round 47 (owner, 2026-12-29; D732–D743, D740a), corrected in round 48 (owner, 2026-12-30; D744–D749): **every car list
reaches its end.** A page holds what the car reports (read at run time), and ends with "More…" only when the list is
longer than that; while the car says it limits lists a page holds at most ten rows, the "More…" and "Previous…" rows
counted among them (a middle page is eight songs and two buttons); a list already on screen is laid out again when the
car's limits change, or when that flag turns on or off. Search ends with "More results…" when its results don't fit.
**Jump back in comes first on the car's Home** while switched on (Settings › CarPlay, a row at the top of the list that
scrolls with it), up to 6 items, each shown as it was played: a playlist, a flow or an Aurral playlist played from a
playlist shows as that playlist, not the albums in it; an album played as an album shows as the album. The phone's Jump
back in shelf and the quick grid use the same played lately (one list for phone and car, read from the server's played
albums and the plays made here). Home never drops a shelf: when the others don't each fit a tile within ten rows, Home's
last row is "More…" ("N more shelves") opening the rest as "More on Home".

### j. Safety layers
- **Allow-changes switch.** Off by default and stored per Lidarr instance in UserDefaults (`magpie.lidarr.writesEnabled.<scope>`, where scope is a hash of the address and API key). It is reset on connect, disconnect and sign-out, so a new Lidarr always starts off.
- **WriteGate (G1).** `LidarrClient` can only send GETs. Only `WriteGate.swift` can send a Lidarr POST, PUT or DELETE, and `scripts/check-writes.sh` enforces that (the Navidrome login POST is the one allowlisted exception).
  - **Never-call list:** `config/*`, root folders, indexers, download clients, notifications, import lists, `system`, changing or deleting profiles, `missing` cleanup, `DELETE artist/editor`, and any `deleteFiles` or `addImportListExclusion` that isn't false.
  - **Allow list:**
    - `POST` `tag`, `qualityprofile`, `metadataprofile`, `artist`, and `command` (AlbumSearch, ArtistSearch, RefreshArtist or RefreshAlbum only; round 27 adds MissingAlbumSearch, only as its own named shape with a body of exactly `{"name":"MissingAlbumSearch"}`, D289);
    - `PUT` `artist/editor` (limited keys, one artist) and `album/monitor`;
    - `DELETE` `artist/{id}` (with both flags false) and `trackfile/{id|bulk}`.
  - **Body check:** request bodies are scanned for non-ASCII or duplicate keys.
- **Confinement (FM1).** Deletes and artist edits are re-checked *at the gate* against the ledger (same artist id and MBID) and fresh Lidarr reads, and album monitors against the ledger, one at a time. Anything unreadable is refused.
- **Change log.** Every write (method, path and body with secrets masked, then the HTTP status) is saved *before* it is sent to `Application Support/Magpie/lidarr-change-log.json` (at most 5,000 entries). If it can't be saved, nothing is sent. You can see it in Settings › Requests.
- **Ledger.** `Application Support/Magpie/lidarr-ledger.json` records every album and artist Magpie touched (with the artist's MBID), scoped per Lidarr instance. Deletes and unmonitors need its say-so.
- **Requests file.** `Application Support/Magpie/requests-<scope>.json`. A file that can't be read right now is left alone and nothing is saved over it; a damaged file is moved aside.
- **G7 limits.** 5 places, 20 releases per Bring in more, 1 MusicBrainz request per second, scans at most once per 10 s per target and always quick (`fullScan=false`).
- **Redaction.** Logs mask `u, t, s, p, apikey, token, password` and the auth headers. Most errors are logged by category only (a failed scrobble's message is logged as private).
- **Networking.** The HTTP sessions are ephemeral with no URL cache, and redirects are followed only within the same origin.
- **ATS.** Debug and Release: `NSAllowsArbitraryLoads` only (D32; see §3a for what it lets through). `scripts/check-release.sh` checks that Release has it and has none of `NSAllowsLocalNetworking`, `NSAllowsArbitraryLoadsInWebContent` or `NSAllowsArbitraryLoadsForMedia` (any of them would make iOS ignore arbitrary loads).

Code: `LidarrKit/{WriteGate,WriteConfinement,Ledger,LocalFile}.swift`, `MagpieCore/{Redactor,Log,AtomicFile}.swift`, `scripts/check-writes.sh`

### k. Offline (round 28, D323–D350)

Offline, Magpie plays and shows only what's downloaded to the phone. It gets there in two ways: by hand (**Offline
mode**) or by itself when your library stops answering.

- **The switch** (D323). Settings starts with **Offline mode**, with a line under it saying what's happening: "Only
  music on this phone plays", "Offline for now: your library is out of reach", "Offline for now: no connection", "Goes
  offline by itself if your library is out of reach" or "Stays online". On, Magpie sends nothing at all, not even a
  check, and it stays on after a relaunch. **Go offline automatically** (Settings › Downloads & Storage, on by default)
  replaces the old Automatic / On / Off picker; turn it off and Magpie never goes offline by itself. Existing settings
  read as before (On stays on; Off becomes both switches off). Signing in from Connect turns Offline mode off, and
  Connect says so first ("Offline mode is on. Signing in turns it off.").
- **Offline by itself** (D324–D325, D327). When your library hasn't answered for 30 seconds since the first try that
  got no answer, Magpie goes offline, decided by a timer at the 30-second mark. With no network at all (aeroplane
  mode, no signal) it goes at once, after 2 s. Any answer resets the wait. No answer means a connection error after
  every address was tried, a proxy's 502, 503, 504 (and 407, 511, 520–530) with no body, a web page instead of the
  library's answer (a captive portal, a proxy sign-in page), or a redirect Magpie won't follow. A wrong password, a
  server error with the library's own answer, or a slow answer within the ping's 6 s is an answer: never offline (the
  sign-in error shows instead). Offline by itself is never remembered: each launch starts by trying, with downloads
  playing meanwhile.
- **Checks to come back** (D326). Only while offline by itself or while a request has gone unanswered, never in Offline
  mode. A check is a ping with no password to each address (8 s each at most), then one sign-in on the one that
  answered (16 s at most). They run 5 s after the first miss and every 10 s while waiting; once offline every 30 s for
  5 minutes, every minute to 15 minutes, then every 2 minutes; twice as far apart in Low Power Mode. A check runs at
  once 2 s after the network comes back or changes, when Magpie comes to the front, on pull to refresh and on Try
  again. Coming to the front while online pings once if the library hasn't answered for a minute. A failed song or a
  download that couldn't connect asks for a check at most once every 5 s. Checks need iOS to let Magpie run: while it
  plays, while the car is connected, or while it's open.
- **The notice** (D329). At the top of Home, Library, Search and Downloads (an inset above the list, never animated;
  at accessibility sizes the first row, so it scrolls away). Offline mode: "Offline mode is on" with **Go online**,
  which shows "Trying…" until the library answers. Offline by itself: "Your library is out of reach. Showing music on
  this phone." (or "No connection. Showing music on this phone.") with **Try again**; a failed try says "Still out of
  reach". Nothing shows while Magpie is only waiting. VoiceOver hears "Offline. Showing music on this phone." and
  "Back online." once per switch, not again for a quick flap (no second "Offline" within a minute, no "Back online"
  after an unannounced spell under 20 s), and not for the Settings switch itself. Settings offers Try again too when
  Magpie went offline by itself. Pull to refresh offline tries the library again (Offline mode: reads the phone again
  and says "Offline mode is on").
- **What the phone keeps** (D331–D336). Each album, artist and playlist page read online leaves a small record (what
  its header shows, the server's song order and count) when the page has a downloaded song, only when something
  changed, never while offline, and only into the account that made the read. Download details are refreshed from
  pages read online. Every download keeps its cover (an album's once; a song on its own, a favourite or a playlist's
  songs their own), and the lyrics shown for a downloaded song are kept (those found online only while Find lyrics
  online is on; turning it off deletes them). Records, covers and lyrics go with the last song that needs them, with
  Remove all downloads and at sign-out. Playlists you opened since build 30 that hold a downloaded song are recorded
  too.
- **Library and Home** (D340). Library keeps Playlists, Artists (honouring Album artists only), Albums, Songs, Genres,
  Discover (with Aurral) and Downloads, each listing only what's on the phone with its A–Z bar; Favourites stays when
  favourites are kept downloaded (Settings › Downloads & Storage). Finds, Requests, Trending, Recommended and the
  Recently added grid hide, as does New playlist. An empty list says "Nothing downloaded yet" only when nothing is
  downloaded; otherwise what it lacks ("No playlists on this phone", "No flows on this phone", "No album artists on
  this phone. Turn off Album artists only to see everyone."). Home shows the quick grid's tiles that open on the phone,
  Your flows and Playlists on the phone, and Recently downloaded (when switched on, or when nothing else would show).
- **Pages** (D341). Album, artist, playlist and flow pages open from the phone with only their downloaded songs, saying
  "<n> of <m> songs on this phone" when some are missing ("<n> songs on this phone" when the full count isn't known).
  An album shows its year and genre; an artist page lists the albums they made, then **Also on this phone** for their
  songs on other people's albums (so a compilation sits under its album artist, and an album artist's page opens);
  Play and Shuffle there play only those songs. Playlists and flows show who made them. What needs the server hides:
  Favourite, Add to playlist, Reload artwork, Rename, Delete, Remove from playlist, songs still coming, Automix and
  Download (the download capsule stays to Remove download); song menus offer Play next, Add to queue and Remove
  download. Online, when a page read gets no answer and the phone has the page, the phone's copy shows under
  "Couldn’t reach your library. Showing what’s on this phone." with Try again; a library that answers with an error
  keeps its error, and a page already on screen is never swapped for the phone's copy.
- **The phone first while the library hasn't answered** (round 30, D411). While Magpie is still checking the
  connection (suspect, the first 30 seconds) or the library hasn't answered since launch, an album, artist or playlist
  with songs on the phone (opened from Downloads or anywhere) opens at once with what's on the phone under "Checking
  your library…" with a small progress mark and no Try again. The library's page replaces it in place when it answers,
  unless you've started playing from it (then the copy stays, without a note, and the library's page shows on your
  next visit). If the read gets no answer, the page becomes the phone's copy above, with "Couldn’t reach your library.
  Showing what’s on this phone." and Try again. A page with nothing on the phone waits for the library as before.
- **Flows** (D335, D343). A flow's page has **Download** beside Play and Shuffle (online): every song, using your
  library's copy where it has one. Once started, the capsule shows its progress, with Remove download in its menu.
  While online the phone's copy keeps in step with the flow (new songs download, on Wi-Fi unless mobile data is
  allowed; songs that left the flow leave the phone unless something else keeps them), but only from a page read in
  full: a lookup that failed never drops a song. Aurral's own button now reads **Add these songs to your library**.
  Offline, flows with a song on the phone are listed (Library › Discover, Home's Your flows) from Discover's saved file
  and open as a playlist page from the phone with their owner's name and none of Aurral's actions. Each Aurral item
  is one row: a second saved row of the same item, or a saved old copy of it, folds into the first, with the songs of
  all (round 29, D363). Without Aurral there are no flows; a downloaded Discover playlist is an ordinary playlist.
- **Queue and lyrics** (D342, D344). Offline the queue keeps every song; one not on the phone is dimmed and says "Not on
  this phone" and is skipped (VoiceOver: "Not on this phone, skipped while offline"). Play next and Add to queue on a
  playlist or flow offline queue its songs on the phone. The lyrics pane shows kept lyrics, else "You’re offline".
- **Search and refusals.** Offline, Search looks only through downloads (§3e). Try, Add, Keep, Not for me and Bring in
  more say "You're offline"; the star refuses with the same words (D139, D345).
- **The car** (D347–D348). The car says "this iPhone" where the phone says "this phone". Going offline pops the server
  lists back to each tab's first list, read again from the phone; Downloads and its pages, Up Next, Search and Now
  Playing stay. In Offline mode this happens at once; offline by itself it waits 15 s and only pops lists that were
  open at the switch, and not at all if the library answers first. Coming back online leaves the car where it is.
  Offline the car's Library rows are the phone's (no Requests or Favourites); albums, artists and playlists open from
  the phone, a partial one's Play row reading "<n> of <m> songs on this iPhone"; an artist page has Play and Shuffle
  (only their songs), their albums, then "Songs on this iPhone"; Up Next's songs not on the phone say "Not on this
  iPhone". Car Home starts with "Offline · music on this iPhone", then Downloaded, and Your flows and Playlists if
  switched on. An empty list says "Nothing downloaded yet", "No playlists on this iPhone" or "No genres on this
  iPhone"; Favourites says "You're offline".
- **Playback, and the tunnel** (D330, D349). Offline, nothing that isn't on the phone is started: Next, Previous,
  repeat all, shuffle, Play and a new queue go to the songs on the phone, or the player waits on the song with "You're
  offline" (the lock screen and car read "Not on this iPhone · You're offline", and Play does nothing). Going offline by
  itself lets a playing stream carry on until it runs out; Offline mode stops it. When a stream stalls with no
  connection (a tunnel), it gets 6 s to pick up again; then the next song on the phone plays, or the player waits. A
  song that's on the phone but was streaming carries on from its file, from where it was. Back online, a waiting or
  failed song plays again from where it was if it was playing when it failed (one the listener had paused is made ready
  at the same place and waits for Play, D717; one that failed while playing stays stopped with its message and plays on by itself when the server returns), the song playing from the phone isn't reloaded, scrobbles go, and
  downloads resume.
- **Scrobbles** (D350). Plays heard offline queue with when they were heard and go, in order, when the library answers
  again. A find is never sent from the queue, and a song the library no longer has is dropped.
- **Four setups.** Navidrome alone and + Lidarr: albums, artists, playlists and songs offline, no flows. + Aurral and
  all: flows too. Every control shown works or says why, on the phone and in the car (D345).

Code: `MagpieCore/{ReachabilityMachine,OfflineGate}.swift`, `App/AppModel+Offline.swift`, `App/AppModel+OfflineCatalog.swift`,
`Playback/Storage/{OfflineRecords,OfflineLyrics,OfflineCatalog}.swift`, `App/Screens/Settings/OfflineModeSection.swift`,
`App/Screens/Shared/{OfflineNotice,OfflinePageCopy,PhoneCopyNote}.swift`, `Playback/Player.swift`,
`CarPlayUI/CarPlayController+Customisation.swift`

### l. Your library from Aurral only (round 29, D376–D395)

- **Where your library plays from** (D376–D378). With Aurral 3 signed in, Settings › Aurral › **Play your library
  from** chooses **Navidrome (with Aurral)** or **Aurral only**. Aurral only plays, browses and searches your library
  from Aurral's `/rest`, with a token made from your saved Aurral password (fresh salt per URL; never the password or
  API key in a URL). Navidrome may stay signed in, but nothing is sent to it except the favourite copy below. The first
  screen asks "Where's your music?": Navidrome (the default) or Aurral; Aurral alone needs Aurral 3 or later ("Playing
  your library from Aurral needs Aurral 3 or later. Sign in with Navidrome instead, or update Aurral."). Lidarr is
  optional either way. In Aurral only, Settings › Navidrome says "Not in use. Your library plays from Aurral." or
  offers Connect Navidrome. When Aurral refuses the session, nothing is sent to the library and pages say "You've been
  signed out. Sign in again to play your library." with Sign In Again; downloads keep playing and nothing is deleted.
- **The switch** (D379, R29X2). Switching (either way, or to another Aurral account in Aurral only) deletes this
  phone's downloads of the old library after a warning that names what goes ("<n> songs, including <a> albums, <p>
  playlists and <f> flows, <size>. It can't be undone. Your music on … isn't touched; you can download it again later.
  What's playing stops."). A journal (`Application Support/Magpie/library-switch.json`, no addresses or names) is saved
  first; if the app is stopped midway, the switch finishes at the next launch before anything is shown ("Finishing the
  switch…"), waiting for first unlock if it must; a failed step says "Couldn't finish changing your library." with
  Try Again. A damaged journal deletes nothing. The new library's files are never touched, and nothing is sent to any
  server. "Your library now plays from Aurral." (or Navidrome) once, on Home and to VoiceOver.
- **What it looks like** (D384–D388, R29P). Discover lists Aurral's own flows and playlists, one row each, yours unless
  "Show everyone's" is on. Your hand-made Aurral playlists are your playlists and can be edited in Playlists once
  Discover has read them; imports follow Settings › Aurral › Aurral playlists; nobody else's can be changed. Try, Keep,
  Let go and Finds are hidden. Songs keep Aurral's order with no A–Z index; the car reads up to 2,000 songs and offers
  "Find more songs with Search." past them (a library of exactly 2,000 shows them all, without that line). Genres lose
  their sort and filter; Settings › Aurral says "Aurral keeps one library." The car follows every rule.
- **Busy** (D372, D382). A 429 from Aurral reads as busy (never offline): fetchers wait for its `Retry-After` (at most
  15 minutes); more than 900 s left reads as a clock set back, not busy.
- **Favourites** (D389, D390, R29P). In Aurral only, Favourite and Unfavourite go to Aurral (starring a flow song there
  also keeps it in the library; the first time, Magpie says so). If Navidrome is still signed in, Magpie copies the
  favourite into it: the same song by its MusicBrainz recording id, else exactly one song with the same artist and
  title and a length within 3 s (never by name alone); albums and artists by MusicBrainz id, else exactly one with the
  same names. Magpie saves the pair before it tells Navidrome, and if an answer is lost it reads Navidrome back before
  sending again. If Navidrome doesn't have the item (or doesn't answer), Aurral's favourite stands and Magpie tries
  again when Navidrome next answers and at most once a day, for up to 14 days; Settings › Navidrome counts what waits.
  Unfavouriting is copied the same way. Signing out of Navidrome stops the copy's work at once; signing back in, even to
  the same account, starts fresh, and its first step waits for any favourite already on its way, then checks Navidrome
  before sending anything.
- **Getting new music** (D391–D395). In Aurral only, Magpie asks Aurral for new music: **Get this album** on an album
  page that isn't in your library, **Get this song** in an outside song's ⋯ menu (and on Search's and Made for you's
  rows). Aurral picks where it comes from (its Lidarr plugin for albums when that's set up, else its own sources).
  Library › Requests lists your own requests from Aurral, with Stop and Try again on them. Magpie's own Lidarr and
  Soulseek screens step aside and are sent nothing; they return when your library plays from Navidrome. With no download
  source, or an account that can't add music, the buttons hide and Settings › Aurral › Getting new music says why.
  Magpie never reads Aurral's plugin list; it says "Albums come through Lidarr" once Aurral's activity shows Lidarr
  fetched an album. Signing out of Aurral forgets the requests this phone sent.
- **Offline** (D381). Offline follows the library: the checks go to Aurral's address in Aurral only; records,
  downloads and saved pages are per library scope.

Code: `App/AppModel+LibrarySource*.swift`, `App/AppModel+AurralMode*.swift`, `App/AppModel+FavouriteMirror.swift`,
`App/AppModel+AurralRequests.swift`, `NavidromeKit/LibraryFlavour.swift`, `AurralKit/AurralClient+Requests.swift`

### m. Downloads: kept across updates, complete albums, when they can't start (round 30, D408–D413)

- **Nothing lost across updates** (D408–D410). Music, cached songs and artwork are kept per account under
  Application Support (`Magpie/Audio/<scope>/`, `Magpie/Artwork/<scope>/`), and an update keeps them. Only signing out
  or switching where your library plays from removes an account's folder: Magpie first writes a small "erase" note for
  it (`Magpie/Audio/.erase-<scope>`), so a sign-out cut short is finished at the next start, before that account's
  downloads open. Folders of other accounts are never removed on their own; they come back if that account signs in
  again. Build 31's on-disk formats are pinned by fixtures every later build must read, and `check-release.sh` keeps
  the app the same app for iOS (bundle id, no App Group or keychain access group, the Keychain service, the background
  download session; RUNBOOK §5).
- **Only complete albums** (D412). Downloads › Albums has "Only complete albums" (off by default, this iPhone), shown
  once something is downloaded: it shows only albums with every song downloaded (cached songs don't count; with the
  album's count unknown, an album downloaded as an album with no song only cached). The A–Z bar follows the list; the
  car's Downloads albums follow the switch. With nothing complete: "No complete albums yet" / "Albums show here once
  every song is on this iPhone."
- **While the library hasn't answered** (D411). Downloads and its pages work at once during the 30-second wait (§3k).
- **When downloads can't start** (D413). If Magpie can't finish erasing a signed-out folder for the account signing
  in, downloads stay off rather than open over it: Downloads and Settings › Downloads say "Downloads can’t start right
  now. Close and reopen Magpie to try again.", every Download button, menu item and swipe is hidden (Keep favourites
  downloaded is disabled), and Magpie tries again each time it comes to the front.

Code: `Playback/Storage/AudioScopes.swift`, `App/AppModel+Downloads.swift`, `App/AppModel+DownloadsUnavailable.swift`,
`App/AppModel+DownloadsFilter.swift`, `App/AppModel+PhoneFirst.swift`, `App/Downloads/DownloadIndex.swift`,
`Tests/Fixtures/compat-b31`

### n. The Apple TV's Discover and Playlists (rounds 33–34, D514–D524, Round 34 D1)

The TV signs in to Aurral as the phone does (D514) and only ever reads it (D519). With a Navidrome library and an Aurral
account it tells Aurral's Navidrome playlists apart by the phone's rules (`TVDiscoverSplit`, TVCore):

- **What it reads.** Aurral's `GET /api/playlists/status` (scoped to the signed-in Aurral user), Aurral's
  `GET /api/health/bootstrap` (the contract and the user: Round 34 D1), the music server's playlist list and, on
  Aurral 3 only, the music server's native list for each playlist's file path (`nativePlaylists`, read only). Every
  Aurral call goes through `TVAurralReadOnlyTransport` (five pairs: health, bootstrap, status, login, logout).
  A failed bootstrap or native read is "no evidence", never a failed Discover. One read at a time, again after 30 s.
- **Which playlists are Aurral's, and whose.** Named as any item, anyone's (D181); without proof every one is Aurral's
  (the TV never reads Aurral's copies or jobs). On Aurral 3, step 0 claims each item's own `_playlists/<file>.m3u`
  copy (D361, both orders; exact names only for an admin, and only from a bootstrap read in the same pass; only
  "<username> - <name>" forms for anyone else) and finds the old copies (D362); then D203 with D204's saved claims.
  The bootstrap is read without noting a contract in the session. **Your own plain playlists stay yours:** a playlist
  the music server says you own, that Navidrome's native list read in the same pass shows with no file (an empty
  path), under an item's plain name, named only as other users' items (your "Road Trip" beside sam's "Road Trip" flow)
  is not Aurral's: never claimed, never an old copy, it stays in Playlists. That needs positive evidence (the phone's
  rule): Aurral publishes through one Navidrome account that may be yours, under the bare name whenever names don't
  collide, so the owner and the name alone never prove it; Aurral's own forms ("sam - …", "[A] …", "(2)") are always
  Aurral's. The proven set is saved (`magpie.tv.aurral.ownPlain`) and reused while the paths can't be read. With no path
  known and nothing proven (2.13 always, a failed native read, a first read, a playlist the list left out), a playlist
  is Aurral's: on 2.13 your own hand-made playlist named like another user's flow is an unclaimed tile under All, not in
  Playlists (as on the phone). Claims and old copies are saved in the TV's UserDefaults
  (`magpie.tv.aurral.claims`, `magpie.tv.aurral.leftovers`: item and playlist ids only) beside
  `magpie.tv.aurral.playlistIds`, and forgotten with the Aurral sign-in or the music server's.
- **Discover: one version per name.** Every item, the user's and other users', is a tile with its claimed playlist
  (or "Not ready yet" while it has none); a playlist no item could claim that has songs is a tile with no owner. One
  that carries the name of one of your own items is yours: with no file evidence (2.13, a failed bootstrap or native
  read, a first read) your flow keeps its name and is under Yours, never replaced by another user's copy.
  Tiles are grouped by the item's own name (case and accents folded, no "(2)", no "[A]"/"Aurral" prefix; a playlist by
  the items it is named as) and one is shown: your own with its playlist, your own without, an unclaimed playlist with
  your item's name, another user's with its playlist, any other unclaimed playlist with songs, another user's without;
  then the oldest, then the id. Another user's tile shows their name beside a person under the line (VoiceOver "made
  by sam"; "someone else" when Aurral gave no name). Old copies and empty unclaimed playlists are never tiles. Another
  user's version of a name you also have can't be reached on the TV (one version per name, by the owner's choice).
- **All / Yours.** Discover has Playlists' "Show" picker on the same stored choice (`magpie.tv.playlistShow`, starting
  on the phone's): changing it on either tab changes both. Yours on Discover lists only items Aurral says are the
  signed-in Aurral user's, the unclaimed playlists named as them, and D75's kept playlists the music server says you
  own (still one per name; "Nothing of yours in Discover yet" when there are none); Yours on Playlists lists the
  playlists the music server says the signed-in user owns. The picker shows once Discover has read its list.
- **Playlists (and Home's Playlists shelf)** leave out every playlist named as an Aurral item, the user's or another's,
  claimed or not, old copies included, plus D75's kept ids; before the first read the saved ids, and only while that
  read is still to come (D516 fix round 2: nothing unreachable). Without Aurral, Playlists is unchanged.
- **Only what Aurral lists** (Round 37 A, D570, D573). Once Aurral has answered for the signed-in user, a kept playlist
  is a tile only while a saved claim ties it to an item Aurral still lists (a flow renamed before its playlist); one
  whose item Aurral no longer lists is no tile under All or Yours and stays out of Playlists; an answer listing nothing
  leaves Discover empty and the saved claims emptied. D516's "nothing unreachable" no longer holds for these gone
  playlists: they are out of Playlists and are no Discover tile either. An answer without Aurral's lists (`{}`, an
  error body) or with a list cut at its cap proves nothing. A playlist page the music server says isn't there shows "This
  isn’t there any more · It may have been deleted. It’s gone from your lists too.", and it leaves Home's shelf and
  Playlists (a Discover page's tile goes at Discover's next read, started at once). Nothing is ever deleted from the TV.
- **Every setup.** Navidrome alone: Discover says to connect Aurral, Playlists unchanged. Aurral asking to sign in
  again: what was read stays. An Aurral library on the TV: Discover isn't available. Aurral 2.13: no step 0, the name
  rules only; another user's "<owner> - <name>" copy is claimed by its prefix, and a bare name you share with them is
  your tile (above).
- **Through a Magpie server** (round 44, D706–D708). Aurral is read at `<hub>/hub/aurral` with the placeholder login,
  set up from the server's account answer, exactly as the phone's (`AurralConnection(base: <hub>/hub/aurral, password:
  "magpie-hub", login: nil)`), on the TV's one transport, so every request carries the device's bearer. Before the
  account answer Discover waits; an answer that couldn't be read says Discover isn't answering (Try Again reads it
  again); Aurral not ready for this user there, or its sign-in refused there, says "Set this up on your Magpie server."
  on Discover and on Settings' Aurral row (Settings has no Aurral form in this mode). Yours on Playlists is the music
  library's own user from the account answer, not the Magpie username.

Code: `TVCore/Discover/TVDiscoverSplit.swift`, `TVDiscoverOneVersion.swift`, `TVDiscoverEvidence.swift`,
`TV/Aurral/TVDiscoverModel.swift`, `TV/Aurral/TVAurral.swift`, `TV/Screens/Discover/TVDiscoverScreen.swift`,
`AurralKit/DiscoverRules+OneVersion.swift`, `TV/Hub/TVModel+HubAurral.swift`

### o. Shuffle and Repeat are remembered (round 42, D630–D638)

The last Shuffle and Repeat you press, on the phone, in the car, on the lock screen or on the TV, stay on that device for
everything you play next, over a relaunch too. A **Shuffle button** on a page is for that one play: the next play goes
back to what you had. A Play button with Shuffle on may start anywhere; a song you tap always plays first. Offline, Play on
a paused stream takes the phone's own file when the song is there (D638).

### p. Live trending playlists (round 40, D584–D599, D635, D637)

On a chart in Trending, **Make a live playlist** asks once, then makes one of your Aurral playlists follow that chart every
day. Aurral keeps it where it can ("Follows the chart every day"); otherwise Magpie does, while it is open. Your live
charts sit together in Trending, with Update now and Delete. Songs that leave a chart stay in your library. Chart
playlists made before are offered once, by "Keep your chart playlists up to date?"; Not now is never asked again.

### q. AudioMuse-AI: songs that sound alike (round 41, D600–D620)

Optional. Settings › AudioMuse-AI takes an address and, where yours has one, a username and password (an ordinary account).
Magpie uses two of its routes only: sign in, and "songs like this one". It needs a Navidrome library; with one played
from Aurral the page says so. The Apple TV has none of this yet.

- **Songs that would fit**, at the bottom of a Navidrome playlist: eight songs, asked for when the section scrolls into
  view. Each plays like any other. **+** (your own playlists that can be changed) asks, reads the playlist again, and adds
  once; a song already there is never added twice. **New songs** shows three more sets, then the first again. The sets stay
  for six hours, or until you pull to refresh or change which libraries are listed.
- **Smart playlist**, in a library song's menu and Now Playing ⋯: a list that starts with that song (10 to 100, 25 unless
  you change it in the AudioMuse-AI settings). It never starts by itself: Play, Shuffle, or Save as playlist.
- **Keep playing** (off until switched on), on the phone and in the car: with repeat off, when the songs coming up fall to
  half of "Songs to line up" (5 to 25, 10), songs like the ones you are hearing line up at the end. Songs you add always
  come first; turning repeat on takes the waiting ones out. Never one of the last 200 songs of the past day, nor an artist
  twice within four songs, unless little else fits. If the queue ends while an answer is on its way the music carries on
  within 20 seconds, but never after the sleep timer, "end of song", a pause, a call, a preview, or losing the headphones
  or the car.
- **Never Aurral's.** A playlist gets suggestions only when it is known not to be Aurral's. A queue from an Aurral flow or
  playlist, Trending, a chart or a Discover page is never added to; Made for you (ListenBrainz) is yours. Aurral's copies,
  finds, and any song whose place can't be read are never suggested or lined up. Not knowing always means no.
- **Every setup.** Not connected: none of it shows. Offline: nothing is asked. A failure says so, with Try again or Open
  Settings. Lidarr plays no part.

Code: `AudioMuseKit`, `App/AppModel+Suggestions.swift`, `App/AppModel+NavidromePlaylistProof.swift`,
`App/AppModel+KeepPlaying.swift`, `App/Playback/RecentSongMemory.swift`, `App/Screens/Settings/AudioMuseSettingsView.swift`

## 4. Where data lives and what leaves the phone

| Data | Where | Protection |
|---|---|---|
| Navidrome addresses + credentials, Lidarr address + API key, ListenBrainz token | Keychain, service `com.bleak-rooster.magpie.session` | `AfterFirstUnlockThisDeviceOnly` |
| Write switch, Lidarr setup, Finds setup, Finds library id, Finds song ids and played finds, Count plays, http consent, look, recent searches (last 8 queries, cleared on sign-out) | UserDefaults | none (not secret) |
| Match index snapshot, change log, ledger, requests | `Application Support/Magpie/…` | atomic writes, `completeFileProtectionUntilFirstUserAuthentication`, excluded from backup. On sign-out: snapshot and every requests file erased; ledger entries kept only for a Lidarr with an open entry; change log never deleted |
| Cover art | memory, and on disk for downloads (`Magpie/Audio/<scope>/covers/`, one per album or song, artist pictures at 300 px; round 28, D334) | memory cleared on sign-in/out; covers no download or record names are deleted |
| Audio | downloads and the cache of upcoming songs, `Magpie/Audio/<scope>/` (the scope is the app's own id, never a server string) | excluded from backup; erased at sign-out (round 30: only once an erase note for that scope is on disk; another account's folder is never swept, D408); Remove all downloads clears downloads |
| Round 28: offline page records (album, artist and playlist names, ids, owners' usernames, counts, order and dates only; never URLs, tokens, salts or addresses) and lyrics kept for downloaded songs | `Magpie/Audio/<scope>/records.json` (at most 8 MB) and `lyrics/<sha256(song id)>.json` (at most 20 MB in all) | atomic writes, complete-until-first-unlock, excluded from backup; pruned with the last download that needs them; cleared by Remove all downloads and at sign-out |
| Round 28: Offline mode and Go offline automatically | UserDefaults (the `OfflineMode` preference; `magpie.offline.automaticChoice` while Offline mode is on) | none (not secret); Offline mode survives a relaunch, offline by itself never does |
| Round 27: Discover's saved rows and pages (row fields, ids and owners' usernames only; never URLs, tokens, MBIDs, ISRCs or addresses) | `Application Support/Magpie/Discover/<hash>-lists.json`, per account and Aurral user, at most 4 MB | excluded from backup; removed with the Discover feeds file (Aurral sign-out, sign-out, another Aurral user) |
| Round 29: the Aurral playlists choice (`magpie.aurralPlaylistPlacement.<scope>`) and Aurral 3's old copies (`magpie.discoverLeftovers.<scope>`, `magpie.discoverLeftoversUncounted.<scope>`: playlist ids and the Aurral item each is named as) | UserDefaults, per account | none (not secret); old copies forgotten with the Discover keys, at sign-out and with another Aurral user |
| Round 30: Only complete albums (`magpie.downloads.completeAlbumsOnly`), Aurral rows a clean-up cleared (`magpie.aurralCleared.<account>`, activity ids, at most 2,000), genre groups you make (in the genre preferences: group names and genre names) | UserDefaults and Magpie's preference files | none (not secret); the cleared rows aren't removed at Aurral sign-out (they only hide rows) |
| Round 30: erase notes (`Magpie/Audio/.erase-<scope>`, the scope's hex name only) | Application Support | atomic, flushed, excluded from backup; removed once the scope is erased |
| Round 29: the library switch journal (from-scope, to-source, account hash, times; no addresses or names) | `Application Support/Magpie/library-switch.json` | atomic, after first unlock, excluded from backup; removed when the switch finishes |
| Round 27: flow plays (playlist id and date, at most 300) | `Magpie/Home/<scope>.flowplays.json` | excluded from backup; removed at sign-out with Home's folder |
| Round 41: AudioMuse-AI's address, username and password | Keychain, as the other sign-ins; its session is in memory only | `AfterFirstUnlockThisDeviceOnly` |
| Round 41: songs played lately, for Keep playing (ids and times, at most 200, 24 hours) | Magpie's Home folder, per account | excluded from backup; removed at sign-out |
| Round 27: missing-album search schedule (`missingSearchEvery`, `missingSearchAsked`, `missingSearchFrom`) and the gate's ten-minute record (`magpie.lidarr.missingSearch.<scope>`), per Lidarr; Automix length and variety; Find lyrics online | UserDefaults | none (not secret); the Lidarr keys go on disconnect and sign-out |
| Round 27: lyrics fetched this session (100 songs) and LRCLIB's answers | memory only | forgotten at sign-out; never written to disk |

| Host | What is sent |
|---|---|
| Your Navidrome | login (the password, only ever in a POST body, on every login: sign-in, once per launch, a switch of address, a re-login after 401), token+salt on every Subsonic URL (including stream and cover URLs), JWT header, scrobbles, stars, scans |
| Your Lidarr | API key header on every call; GETs, and writes only through the gate |
| Your AudioMuse-AI (round 41) | its sign-in (the password, only in a POST body), then Navidrome song ids and how many songs to find |
| labs.api.listenbrainz.org | search text only |
| api.listenbrainz.org | token, your ListenBrainz user name in the path (Made for you, token check) |
| musicbrainz.org | recording MBID with a User-Agent (Try, and Bring in more: its offer and "This album only") |
| Lidarr's metadata server (indirectly) | search terms and MBIDs, via Lidarr's `search` and `lookup` |
| lrclib.net (round 27, D311) | Only with Settings › Playback › Lyrics › Find lyrics online on (off by default), only from the Lyrics pane, for a song your library has no lyrics for (or whose server hasn't answered within 6 s). One https `GET /api/get` with the song's title, artist, album and length (whole seconds). The headers are `User-Agent: Magpie/<version>` and `Accept-Language: en`, plus the system's own `Accept`, `Accept-Encoding`, `Host` and `Connection`. No account, key, cookie or server name. Redirects are never followed. At most once per song per session, 15 s in all. A 429 pauses LRCLIB for as long as it asks (at most an hour). |

Round 28, offline (D328): every request Magpie makes goes through one gate (`OfflineGate`). With **Offline mode** on,
nothing leaves the phone at all, not even a check. Offline by itself, only the reconnect check leaves: a bare
`GET rest/ping` with no credentials to each address, and, when one answers, that check's one login. No outside host
(LRCLIB, outside art, previews, Aurral's pictures) is asked while offline. Three things stay outside the gate by
design: the song already playing (AVPlayer's stream, let go when Offline mode is turned on with nothing on the phone to
play), the download session (it makes no task offline) and the Local Network check (a connection to a home address
that sends no request).

Round 29, Aurral only (D380, D381, D389): the library's requests go to Aurral's `/rest` (token per URL from the
saved Aurral password, never the password or key). In automatic offline only Aurral's authenticated `rest/ping` and
`rest/getUser`, while a reconnect runs, go out, and only to Aurral's address. Navidrome, only if it is still signed in,
hears only the favourite copy: its lookups (`getMusicFolders`, `search3`, `/api/song?mbz_recording_id=`,
`getSong`/`getAlbum`/`getArtist`, its sign-in) and `star`/`unstar`. A library switch's deletion sends nothing.

## 5. Known limits
- Requests advance only while the app is running. There is no background fetch, and the ready notice is local only.
- Ready depends on Navidrome scanning the folder Lidarr writes into. If the two see the folder at different paths, a song can stay "Bringing it home". Fallback mode has no path mapping; only Finds setup has one.
- Lidarr 3.2 keeps stale track-file paths after a move. Keep and Not for me therefore never trust the records alone: each file must also be found where expected in Lidarr's filesystem listing.
- Keep playing at the very end of a queue with the phone locked is untested: iOS may stop the app once the sound ends. Songs normally line up well before that.
- The ListenBrainz token survives sign-out (security L1).
- Plain http in TestFlight (Release) builds works only to home-network addresses; a Tailscale IP or `*.ts.net` name needs HTTPS (§3a).
- Try can bring in a whole album for one song when MusicBrainz lists the single as a separate recording (§3f, Release choice).
- Sign-out erases every requests file, so finds from before a sign-out can't be kept or let go of from Magpie any more (Keep and Not for me need their request). Their ledger entries are still kept: a Lidarr's open entries can't be closed afterwards and stay on the phone, keeping that Lidarr's Magpie-added artists recognised as Magpie's after a reconnect.
- AVPlayer follows stream redirects itself, so the same-origin rule doesn't cover streams. Stream URLs carry a replayable token, so use HTTPS away from home.
- CarPlay hasn't been visually verified. Physical-device CarPlay needs Apple's entitlement.
- Round 27: exact seeks and pick-ups on converted streams need Navidrome's `transcodeOffset` extension; without it seeks are approximate and a pick-up restarts the conversion and seeks (§3c).
- Round 27: whose flow it is comes from Aurral's username, whose playlist it is from Navidrome's. Where one person's two usernames differ, their flows and their playlists carry different names in the same list (the car's mixed Playlists list, §3i).
- Round 27: car Home doesn't reorder while shown; a flow just played moves up the next time Home is read (§3i).
- Round 27: Clear all downloads and search again asks Lidarr to search only after every removal has been tried; if Magpie is stopped in between, those searches are lost (Magpie's own requests recover through their usual failed-download path, §3f).
- Round 27: an artist in a playlist's artist list whose lookup in your library takes longer than 5 s opens their outside page, even if you have them (§3h).
- Round 27: a chart flow keeps up with its chart only when Magpie reads that chart (Trending, Home's Trending shelf or the genre's chart page) with the app open; there is no background update. If the phone fails to save when it last sent, a later launch may update the flow again within the day, but only if the chart has changed since.
- Round 27: Trending matches a chart song to its flow's song strictly (the song Magpie sent, or one same artist, title and length); a song Aurral filed under a different title or length stays a preview (§3h).
- Round 27: Automix and Play top songs can't tell a song whose file is missing on the server; they rely on Navidrome leaving missing files out of its similar-songs, genre, album and top-songs reads (§3c).
- Round 28: reconnect checks run only while iOS lets Magpie run (playing, the car connected, or open); otherwise the next check is when Magpie opens (§3k). No background task is added for it.
- Round 28: with the phone connected but the library silent, a launch or a dead tap waits up to 30 s before Magpie switches to the phone's music; downloaded songs play throughout, and pages fall back to the phone's copy meanwhile (§3k).
- Round 28: records, covers and lyrics exist only for pages and songs opened online since build 30; an album downloaded earlier gets its record (and a single song its cover) the next time its page opens online, and playlists you didn't download show offline only once opened online since then.
- Round 28: in the car, server lists pop back to each tab's first list when Magpie goes offline rather than turning into their phone pages (§3k).
- Round 28: a downloaded flow kept in step by Discover's background pass stops following once that pass has spent its 400 lookups; opening the flow on the phone follows it.
- Round 28: the offline gate's `check-writes.sh` pin catches honest mistakes, not deliberately disguised code (D328; RUNBOOK §5).
- Round 29: one row per flow on Aurral 3 needs Navidrome to return each playlist's `path`; a Navidrome that doesn't falls back to the old matching, and the two copies of a flow can tie again (§3h).
- Round 29: household members who aren't Navidrome admins see none of Aurral 3's private copies through Navidrome; their own flows show as "Not ready yet" (the hint to play from Aurral only arrives with build 32).
- Round 29: where your item and another person's share a name and were made at the same moment, Magpie can't know Aurral's order between them and claims neither by file; the older matching decides. Another person's flow songs without MusicBrainz recording ids can't tell their same-named copy from your own playlist.
- Round 29: an old copy, once saved, isn't read again; if Magpie couldn't tell your own same-named, file-less playlist from Aurral's on that read, it stays hidden while Aurral 3 keeps finding file copies (it is not counted if you own it).
- Round 29: in Aurral only the favourite copy can't favourite in Navidrome what Navidrome doesn't have; it waits up to 14 days. Albums whose MusicBrainz ids aren't carried over Subsonic match only by album artist and name (§3l).
- Round 30: another account's downloads stay on the phone until that account signs in and out again; there is no Settings row to remove them yet (§3m).
- Round 30: the first sign-in after a sign-out cut short erases that account's old folder on the main thread; a very large folder can make that one sign-in pause briefly (§3m).
- Round 30: a clean-up's follow-up of requests still finishing is in memory; a relaunch within its 30 minutes leaves them listed until a later clean-up or their Remove (§3g).
- Round 30: a converted stream over a lower cached copy that fails falls back to the original stream (the player's own fallback runs first), not the cached copy; nothing is skipped (§3c).
- Round 30: when a stream over the cache falls back to the cached copy, the error can show for a moment before the copy plays.
- Round 30: if a cache swap and a download's swap both leave an old file for the same song before playback lets go, one old file stays until the next launch removes unreferenced audio; nothing is lost.
- Round 30: if the download that asked for a better-quality swap is removed while another reason keeps the song, the swap goes with it and the song stays at the cached quality (Re-download in this format changes it).
- Round 30: the queue's Edit flicker wasn't reproduced in the simulator; Edit→Done keeping minus buttons was reproduced and fixed. The flicker fix is unconfirmed until tried on the phone (§3c).
- Round 30, deferred (plan §7): X1 seeking converted streams on a server without `transcodeOffset` beyond the one re-send; X2 the background session's per-host limit following the download setting; X3 a Settings row to remove music from an earlier sign-in; X4 fixtures for the Lidarr ledgers, change log, Discover snapshot and Aurral stores; X5 car album and playlist plays feeding Quick access; X6 making genre groups in the car.
- More: [RUNBOOK §5](RUNBOOK.md#5-known-limits-risks-and-troubleshooting) and the residual risks in [security-v1-finds.md](reviews/security-v1-finds.md#residual-risks-accepted-or-out-of-client-reach).
