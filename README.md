<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-dark.svg">
    <img src="docs/images/logo-light.svg" alt="Magpie" width="400">
  </picture>
</h1>

<p align="center"><b>Your own music server, with the feel of a streaming service.</b></p>

Magpie is an iPhone and CarPlay app that tries to give you what a streaming app does (a Home screen that knows what
you like, fresh playlists every week, charts, search that finds any song, and a way to get the songs you don't have
yet) while every file stays on your own server. It plays your library from [Navidrome](https://www.navidrome.org),
finds new music through [Aurral](https://github.com/lklynet/aurral) and [ListenBrainz](https://listenbrainz.org), and
brings songs in with [Lidarr](https://lidarr.audio), [Tubifarry](https://github.com/TypNull/Tubifarry) and
[slskd](https://github.com/slskd/slskd).

Search for a song you don't have, tap **Try**, and a few minutes later it's playing. It lands in a separate *Finds*
folder, so you can **Keep** it or let it go, much like adding a song to a streaming library.

It is a personal project in early development: version 0.0.1, used day to day by its author against one home setup,
distributed only through TestFlight. It is not on the App Store. Expect rough edges.

<p align="center">
  <img src="docs/images/home.png" width="200" alt="Home screen: a greeting, a grid of recent albums and a row to jump back in">
  <img src="docs/images/album.png" width="200" alt="Album screen: cover, title, artist, Play, Shuffle and Download buttons, and the track list">
  <img src="docs/images/artist.png" width="200" alt="Artist screen in the dark theme: artist picture, Play and Shuffle, and the artist's albums">
  <img src="docs/images/settings.png" width="200" alt="Settings: Navidrome, Lidarr, Aurral and ListenBrainz connections, then playback, downloads, layout, CarPlay and appearance">
</p>
<p align="center"><sub>Screens rendered by the test suite from a made-up library, with generated covers. No real server or album art.</sub></p>

## The streaming experience, self-hosted

| What you'd expect from a streaming app | How Magpie does it |
|---|---|
| Playlists made for you, refreshed every week | Aurral's **flows**, plus ListenBrainz's weekly playlists |
| Charts, trending and "recommended for you" | Aurral's Discover: recommendations, trending by genre, editorial playlists and charts |
| Hear a song before you add it | 30-second previews, played through your Aurral server |
| Search that finds anything, not just what you own | Your library first, then a "Not in your library" band with a **Try** button |
| Add a song and it's just there | Lidarr fetches it (through Tubifarry and slskd), Navidrome picks it up, and Magpie tells you when it's ready |
| An artist page with their top songs | From Aurral, ListenBrainz and your library: the ones you have for artists you collect, with previews for the rest, and **Play top songs** to play up to fifteen in order |
| A mix that keeps going from any song | **Automix**: songs like this one, or like this artist, from your own library, 20 to 100 of them, as close or as adventurous as you like |
| Lyrics for whatever's playing | Your server's lyrics (its lyrics plugin is asked for every song you play), and optionally lyrics looked up online |
| Offline listening, in the car too | Downloads that open just as they did online, an Offline mode switch or offline by itself when your server is out of reach, a size-limited cache, and a full CarPlay app |

Every part beyond Navidrome is optional. Each feature works, is hidden, or explains why not, depending on which
services you connect. Navidrome alone is enough to use Magpie as a player, and with Aurral 3 you can play your whole
library from Aurral instead.

## What it does

**Discovery, through Aurral**

Aurral is the heart of Magpie's discovery. It's a self-hosted discovery service that sits beside Lidarr and Navidrome
and keeps playlists up to date for each person on your server. Magpie turns it into a streaming-style Discover tab:
- **Recommended, Trending and editorial playlists**, with pictures and 30-second previews. All of it comes through
  your own Aurral server: the phone never contacts Deezer or Apple itself.
- **Flows**: playlists Aurral builds and keeps fresh on a schedule. Make your own from a mix you choose (discovery,
  your library, trending, a focus, new releases), with how many songs each kind brings (up to 100 each, as in Aurral's
  own editor), years, tags and related artists. You can edit them, refresh them, or delete them.
- **Chart flows**: turn a chart (the whole of it to start, up to 100 songs, or its top 10, 20, 25 or 50) into a
  playlist of your own that keeps up with the chart once a day. Open that chart on Trending and the songs your flow
  holds play in full, with **Play** for all of them; one still downloading says "On its way".
- **Add** an editorial playlist as a flow, and say **Not for me** to a recommendation to teach Aurral your taste.
- New flows start fetching their songs by themselves. **Songs still coming** shows what Aurral is still fetching,
  with **Approve**, **Try another source** and **Search now** for your own songs, and **Search again** finds the ones
  that went missing.
- **Yours, or everyone's.** Each person signs in to Aurral as themselves, so Discover shows your own flows and
  playlists. With **Show everyone's flows and playlists** on, you see the rest of the household's too. They're matched
  to the person who made them, not by name, so two people's "Chill" stay apart, even before their songs have reached
  your library (they show as "Downloading" or "Not ready yet" until then). Another person's name is shown only when
  Aurral tells Magpie whose it is, which it does for Aurral admins. On Aurral 3 each flow and playlist shows once,
  under whoever owns it; copies an older Aurral left on your Navidrome server are hidden (Settings counts them, and
  Magpie never deletes them).
- **Where Aurral's playlists live.** Settings › Aurral › Aurral playlists keeps them in Discover (the default), moves
  your own to Library › Playlists, Home's Playlists shelf and the car, or shows them in both. Flows always stay in
  Discover, and Aurral's playlists can't be changed from Playlists.
- **Discover opens at once.** Your flows and Aurral playlists are saved on the phone and refreshed in the background,
  changing in place when something is new. A flow's page shows its songs straight away and fills in your library's
  copies as it goes, so even a big flow opens quickly. Tap an artist in a playlist's artist list to open their page,
  whether you have them or not, and **Add** the ones you don't.
- Discover is in the car too.
- **Your whole library from Aurral.** With Aurral 3, Settings › Aurral › Play your library from can choose **Aurral
  only**: browsing, playing and searching go through Aurral, Navidrome isn't needed (if it stays connected, only your
  favourites are copied to it), and new albums and songs are asked of Aurral with **Get this album** and **Get this
  song**. Switching asks first, and removes the old library's downloads from the phone.

**Your library, through Navidrome**
- Browse playlists, artists, albums, songs and genres; search as you type; star favourites. Every song and album in
  Search names its artist ("Song · artist", "Album · artist"). Artists, Albums and Songs each have their own search
  field, and long lists have a header for each letter beside the A–Z bar.
- Playlists can show only yours or everyone's shared ones; under everyone's, each playlist says who made it.
- An artist's page shows their top songs (from Aurral, ListenBrainz or your library, with 30-second previews for the
  ones you don't have). An artist Lidarr looks after shows up to five of their top songs that you already have — found
  even when you have the album rather than the single. The list is ready the moment you open the page, and is quietly
  refreshed in the background while you look. **Play top songs** plays up to fifteen of an artist's top songs that
  you have, in order, ready to shuffle.
- **Automix** from Now Playing or an artist page: songs like this one from your library, 20, 50 or 100 of them, Close,
  Balanced or Adventurous. The first song plays straight away while the rest of the queue is built behind it; nothing
  is saved as a playlist.
- A queue with shuffle and repeat, the lock screen and Control Centre, and synced lyrics. Magpie asks your server for
  every song's lyrics as it starts, so a lyrics plugin such as nd-lyrics can fetch them; **Find lyrics online** (off
  by default) looks up the rest on LRCLIB, sending only the song's title, artist, album and length. Playback is
  gapless when the files carry gapless information.
- **Seeks land**, whether the song streams, plays from a download or from the cache, on the phone, the lock screen and
  in the car.
- Songs converted for mobile data no longer skip: a dropped connection picks up where it left off on the same
  quality, seeks land where you drag (on servers that support it), and an error under Now Playing goes when the next
  song starts.
- Download albums, playlists, songs and flows, with a size-limited cache for what you stream. Every download keeps
  its cover and lyrics, and a downloaded flow keeps in step with the flow while you're online. Only the number of
  downloads you set runs at a time, in the background too. On Wi-Fi a song cached at a lower quality streams at your
  Wi-Fi quality and the cache is replaced, and **Download** fetches a song at your download quality. Downloads › Albums
  can show **only complete albums**.
- **Nothing lost when Magpie updates**: downloads, cached songs and artwork stay, and pages with songs on the phone open
  at once while Magpie is still checking your server.
- **Offline mode.** A switch at the top of Settings plays only what's on the phone and sends nothing at all. Magpie
  also goes offline by itself when your server hasn't answered for 30 seconds (at once with no connection), keeps
  checking, and comes back by itself. Offline, Library and Home keep their rows, albums, artists, playlists and flows
  open with just their downloaded songs ("2 of 12 songs on this phone"), Search looks through your downloads, and the
  queue marks songs that aren't on the phone.
- Several server addresses (home and away). Magpie uses the first that answers and switches when one stops
  responding.
- Album covers large or small (three across) in every album grid.
- **Your flows on Home** by last played, A to Z or in a random order, with other people's names on their flows when
  you show everyone's.
- **Genre groups you make**: name a group and pick the genres in it; each genre stays in its usual group too.
- **Quick access** on Home fills with albums and playlists you actually listened to (a song played long enough to
  count), not ones you skipped through.
- Three looks (Classic, Signature, Immersive), light and dark, and a Home screen and CarPlay layout you can rearrange.

**Getting new music: Try, Finds and Keep (Lidarr, optional)**
- Tap **Try** on a song or album you don't have (from search, an artist's page, a playlist or recommendations). Magpie
  works out which release holds it using MusicBrainz, then asks Lidarr to monitor and search for that release.
  Lidarr's own indexers and download clients do the downloading; Magpie never downloads music itself.
- With Tubifarry and slskd behind Lidarr, a Try usually takes a few minutes, with a live progress screen. Without
  Tubifarry, the button says **Ask for it**: the song shows up in Requests when Lidarr gets it.
- New artists go into a separate Finds folder. **Keep** moves a find into your main library and lets Lidarr upgrade it
  to lossless. **Not for me** deletes it again.
- After a Keep you can bring in more of the artist; if the find was a single, you choose to keep it or remove it once
  the album holding the song has arrived (only the single's files go, never the artist). Adding an artist always asks
  which of their albums, EPs and singles come.
- If the song is only on an album, Lidarr still downloads the whole album (Lidarr and its plugins only fetch whole
  releases). Magpie then removes the album's other songs from your Finds folder. A title track (a song named like its
  album) is fetched through its album first, because that is what searches for its name find.
- While a request is searching, it shows which release it is looking for. Stopping a request waits for a search still
  running in Lidarr to finish, cancels any download it started, and removes the album from your Finds folder if it
  arrived anyway. Nothing in your main library is deleted.
- **Safe by default.** Nothing is changed in Lidarr until you switch on **Allow Magpie to change Lidarr**. Every change
  goes through one write gate that only allows a short list of requests. It only touches artists and albums Magpie
  itself added or monitored, and logs each change on the phone before sending it. Your own artists, profiles and
  settings are left alone, with one opt-in exception below.
- **Missing albums.** Ask Lidarr to search for every missing album of the artists it watches, now or automatically
  every day or week when you open Magpie. **Clear all downloads and search again** clears stuck and pending downloads
  (another app's too, never one that's importing or finished) and, once they're all gone, asks Lidarr to look for
  those albums again.
- **Change what's monitored (opt-in).** With **Let Magpie change what Lidarr monitors for my artists** switched on, an
  artist's menu lets you choose Albums, EPs and Singles. When fewer are monitored, Magpie asks whether to delete the
  songs that fall out or keep them (Keep is the default); kept songs can be removed later with **Clean up unmatched
  songs**, and **Put back how it was** restores the artist's previous profile. Favourites, songs in playlists and songs
  downloaded to the phone are never deleted, and every change is saved on the phone and checked against Lidarr before
  it is sent.
- **Clean up Requests and Finds** stops what's on its way, lets go of the finds you haven't kept (through the same
  checks as Not for me) and clears the lists, after one confirmation. Kept music and your own artists stay.

**Soulseek (slskd, optional)**
- Its own settings page. **Keep Soulseek connected** checks that slskd is connected, asks it to reconnect when it
  isn't, and lets you know if it still can't after about ten minutes.
- Removing an artist Magpie added also clears slskd's finished downloads of it (see the limits below).

**ListenBrainz (optional)**
- With a ListenBrainz token: your weekly playlists and recommendations. Plays are scrobbled through Navidrome; songs in
  Finds are never scrobbled.

**CarPlay**
- Home, Library, Finds and Search tabs, Now Playing with shuffle, the star and repeat (left to right). It starts from the car even if the phone
  is locked, once the phone has been unlocked after a restart.
- Every list reaches its end, however small the car's screen: long lists open on letter groups or go on with "More…"
  pages, within the limits the car sets.
- Your flows on the car's Home follow the order you chose on the phone (last played, A to Z or random), and an option mixes your flows and Aurral
  playlists into the car's Playlists list, A to Z, with other people's names on theirs.
- Offline, the car goes back to its first lists and shows only what's on the iPhone, and Search names the artist on
  every song and album there too.

## Setting up your server

Magpie is only the app. The full experience needs these services running on your own server (a home server, a NAS or
a small Linux box; Docker is the usual way to run them). Start with Navidrome and add the rest as you want them.

```mermaid
flowchart LR
    phone["Magpie<br/>(iPhone and CarPlay)"]
    nav["Navidrome<br/>plays your library"]
    aur["Aurral<br/>discovery and flows"]
    lid["Lidarr + Tubifarry<br/>gets new music"]
    slsk["slskd<br/>Soulseek client"]
    lb["ListenBrainz<br/>(online)"]
    music[("Your music folder")]

    phone --> nav
    phone --> aur
    phone --> lid
    phone -.-> slsk
    phone -.-> lb
    aur --> lid
    aur --> nav
    aur --> slsk
    lid --> slsk
    lid --> music
    nav --> music
```

| Service | What it does for Magpie | Needed for |
|---|---|---|
| [Navidrome](https://www.navidrome.org) 0.63.2 or newer | Your library: browsing, streaming, playlists, favourites, lyrics | Everything (required, unless your library plays from Aurral 3 only) |
| [Lidarr](https://lidarr.audio) 3.x | Monitors and downloads the songs and albums you Try | Try, Finds and Keep |
| [Tubifarry](https://github.com/TypNull/Tubifarry) (a Lidarr plugin) | Lets Lidarr search and download from Soulseek through slskd | Fast Try ("a few minutes") |
| [slskd](https://github.com/slskd/slskd) | The Soulseek client that Tubifarry (and Aurral) download through | Tubifarry; Keep Soulseek connected; clean-up |
| [Aurral](https://github.com/lklynet/aurral) 2.13 or 3.x | Recommendations, trending, charts, previews and flows; with Aurral 3, your whole library if you choose | Discover; Aurral only |
| [ListenBrainz](https://listenbrainz.org) account | Weekly playlists, recommendations, scrobbling | Optional extras |

**1. Navidrome (required).** Point it at your music folder. Sign in to Magpie with an admin account if you can: a
normal account is fine for listening, but only an admin can ask Navidrome to scan, which Magpie does when new music
arrives. If you use a lyrics plugin such as nd-lyrics, add it to Navidrome's `LyricsPriority` (for example
`embedded,.lrc,nd-lyrics`) so it runs when Magpie asks for a song's lyrics.

**2. Lidarr.** Give Lidarr the **same music folder** as Navidrome as its root folder (Magpie checks that Navidrome
lists a song before calling it ready). Set a recycle bin (Settings › Media Management): **Not for me** deletes files,
and without one they're gone for good. For Finds, add a second root folder (for example `/music/finds`) that is not
inside your main one, and add the same folder to Navidrome as a library.

**3. slskd and Tubifarry.** Run slskd with your Soulseek account. Install Tubifarry in Lidarr, following Tubifarry's
own instructions, and connect it to slskd so Lidarr can search and download from Soulseek. Magpie notices Tubifarry
by itself. If you want Magpie to tidy slskd's downloads when it removes an artist, turn on slskd's remote file
management.

**4. Aurral.** Connect Aurral to your Lidarr and Navidrome and give it at least one download source (Soulseek through
slskd works well). Create an Aurral user for each person who will use Magpie: Magpie signs in to Aurral as that
person, so everyone gets their own flows.

**5. In Magpie.**
1. Sign in to Navidrome with its address, username and password.
2. Settings › Lidarr: enter Lidarr's address and API key (Lidarr › Settings › General). Magpie shows what it found and
   changes nothing yet. When you're ready, switch on **Allow Magpie to change Lidarr** and tap **Set up Magpie in
   Lidarr** (it adds its own profiles and tags, and edits nothing you have). Then choose your Finds folder.
3. Settings › Aurral: its address, and your Aurral username and password.
4. Optional: Settings › Soulseek (slskd) (slskd's address and API key) and Settings › ListenBrainz (your token).

Passwords and keys are kept in the iPhone's Keychain and never logged. Use HTTPS for any address that leaves your
home; [`docs/RUNBOOK.md`](docs/RUNBOOK.md) has the full checklist and what Magpie sends to Lidarr, exactly.

## What it doesn't do, and known limits

- **iOS 26 or newer, built with Xcode 27.1 or newer.** It is built for iPhone on iOS 26.0 and later, and its tests run
  on an iOS 27 simulator and an iOS 26.2 one. It installs on iPad, but the layout hasn't been designed for it.
- **AirPlay and Bluetooth go through the system.** Now Playing has the system's output picker ("Play on…"), and the
  lock screen, Control Centre, car and AirPlay receivers get the song and its controls. The simulator checks the picker,
  the audio session and the pause when an output goes away; real speakers, headphones and cars can only be tried on
  a phone.
- **Navidrome or Aurral 3 is required.** Magpie uses Navidrome's own API alongside the Subsonic one, so other
  Subsonic servers won't work; Aurral 3 can serve the whole library instead (Aurral only). There's no Plex, Jellyfin or streaming-service support, and none is planned.
- **Getting music depends on your Lidarr setup.** Whether a Try succeeds depends on your indexers and download
  clients. It has been tested with Soulseek through Tubifarry. The song also needs to be in MusicBrainz and in Lidarr's
  metadata. A very new single sometimes isn't there yet; Magpie tries the song's other releases, and otherwise tells
  you it couldn't find it.
- **Finds don't expire on their own.** "Days left" is a reminder only. Keeping a find whose release was trimmed brings
  the whole release back in lossless.
- **Plain `http://` is allowed** so home servers work without certificates. Magpie asks before sending your password
  over plain http to a public address, but on an untrusted network your credentials can still be intercepted. Use
  HTTPS for anything that leaves your home network.
- **Background work is limited by iOS.** Requests are followed while the app runs and whenever iOS grants background
  time, so a download that finishes while the app is closed may only show up the next time you open it. Likewise,
  when Magpie has gone offline by itself it checks for your server only while it plays, the car is connected or it is
  open.
- **Not built yet:**
  - in CarPlay: Not for me, Automix and lyrics;
  - Siri;
  - Live Activities.
- **Removing an artist Magpie added clears what it left behind** (Lidarr's blocklist entries for it, and, with the
  optional Soulseek (slskd) connection and its switch on, slskd's finished downloads of it). The slskd part needs
  slskd's remote file management turned on, and leaves alone any folder it can't tie to the artist for certain.
- **One developer, one test setup.** Most testing is automated against fakes. The full request path (search, grab,
  download, import, stop) is also tested against a real Lidarr in Docker, with a stand-in indexer and download client
  that serve generated audio. Real Soulseek and Aurral behaviour is only seen on the author's own server.

## Roadmap

There are no dates. These are the things most likely to come next, roughly in order:

1. Run CI on every pull request on GitHub (the workflows are in place; the hosted macOS runners need Xcode 27).
2. Try a whole artist, not just a song or an album.
3. Optional automatic expiry for finds you haven't kept.
4. iPad layouts.

Requests and ideas are welcome as issues. Larger changes start as a short plan
([how work is planned](docs/ways-of-working/process.md)).

## Building it yourself

You need a Mac with Xcode 27.1 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/bleak-rooster/Magpie-Player.git
cd Magpie-Player
scripts/build.sh                       # generates Magpie.xcodeproj from project.yml and builds for the simulator
open Magpie.xcodeproj
```

To run it on your own iPhone, sign it with your own Apple developer team in Xcode. CarPlay needs Apple's CarPlay audio
entitlement on that team; without it, build the variant without CarPlay (`scripts/archive.sh --no-carplay`, or
`MAGPIE_CARPLAY=NO`). [`docs/TESTFLIGHT.md`](docs/TESTFLIGHT.md) walks through a TestFlight build.

## Development

```sh
cd Packages/MagpieKit && swift test     # package tests (macOS, about a minute)
scripts/test-app.sh                     # app and UI tests on a dedicated simulator (about 10 minutes)
scripts/check-writes.sh                 # checks every Lidarr write goes through the write gate
scripts/test-all.sh                     # everything a release needs
dev/bootstrap.sh                        # a local Navidrome and Lidarr in Docker, for integration tests
dev/fake-indexer/setup.sh               # gives that Lidarr a stand-in indexer and download client, so it downloads
```

Most of the logic lives in the Swift package `Packages/MagpieKit`: one module per service (`NavidromeKit`,
`LidarrKit`, `AurralKit`, `ListenBrainzKit`), plus `Requests` (Try and Finds), `Playback`, `Search`, `CarPlayUI` and
`DesignSystem`. The app target in `App/` is the SwiftUI layer. Tests never contact a real server.

Further reading:
- [`docs/decisions.md`](docs/decisions.md) — every product and engineering decision, numbered, with its reason.
- [`docs/FLOWS.md`](docs/FLOWS.md) — how each flow behaves.
- [`docs/RUNBOOK.md`](docs/RUNBOOK.md) — running and testing against your own servers.
- [`docs/ways-of-working/`](docs/ways-of-working/README.md) — the process, rules, templates and GitHub conventions.

## Contributing

Contributions are welcome. Please read [`CONTRIBUTING.md`](CONTRIBUTING.md) first. The short version:
- never commit a real server address, username or key;
- every Lidarr write goes through the write gate;
- write the failing test first.

If you use an AI coding assistant, point it at [`AGENTS.md`](AGENTS.md). Claude Code also picks up
[`CLAUDE.md`](CLAUDE.md) and the role definitions in [`.claude/agents/`](.claude/agents/).

Please report security or privacy problems privately, through GitHub's
[security advisories](https://github.com/bleak-rooster/Magpie-Player/security/advisories/new), not in a public issue.

## Licence

[MIT](LICENSE). You can use, change and redistribute Magpie, including in your own apps, as long as the copyright
notice stays with it.

Magpie is not affiliated with Navidrome, Lidarr, Tubifarry, slskd, Aurral, ListenBrainz or MusicBrainz. It relies on
their work, and on the people who keep MusicBrainz's data accurate.
