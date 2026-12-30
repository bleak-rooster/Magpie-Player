# Magpie on your iPhone with TestFlight

The build installs on iOS 26.0 and newer (R21, D166). You need: a paid Apple Developer Program membership, Xcode 27.1 or newer at `/Applications/Xcode.app`, XcodeGen (`brew install xcodegen`), and the TestFlight app on the iPhone. Everything below is done by you: Magpie's scripts never sign in to Apple or store credentials.

Two build variants:
- **testflight-carplay** (default since build 19): with CarPlay. Apple has granted CarPlay audio to the team (both provisioning profiles for `com.bleak-rooster.magpie` carry it, 2026-11-05). Signing while archiving needs one registered device (step 3).
- **testflight** (`--no-carplay`): no CarPlay. The app works as usual; it just doesn't appear in the car. Builds up to 18 were this variant, which is why Magpie didn't show in the car.

## Steps

1. **Sign in to Xcode.** Xcode › Settings › Accounts › `+` › Apple ID. Pick your paid team (not "Personal Team").
2. **Find your team id.** Same screen, or developer.apple.com › Account › Membership details. It is 10 capital letters and digits, e.g. `AB12CD34EF`.
3. **Register the bundle id and create the app record.** (No device needs registering for the default build: it is archived unsigned and signed once, for App Store Connect, when exported. Only `--carplay` builds sign while archiving and need one registered device: connect the iPhone, copy its Identifier (UDID) from Xcode › Window › Devices and Simulators, then developer.apple.com › Certificates, Identifiers & Profiles › Devices › `+`.) The App Store Connect form only lists bundle ids your team has registered, so a new one has to exist first. Either register it at developer.apple.com › Certificates, Identifiers & Profiles › Identifiers › `+` › App IDs (`com.bleak-rooster.magpie`), or let automatic signing register it by archiving once **without** `--upload` (`scripts/archive.sh --team AB12CD34EF`: it signs and exports an .ipa, and registers the App ID on the way). Then appstoreconnect.apple.com › Apps › `+` › New App:
   - Platform iOS. Bundle ID `com.bleak-rooster.magpie` (your own reverse-domain namespace; set in `project.yml` as `PRODUCT_BUNDLE_IDENTIFIER`). Create the record under your personal developer account (organisation: bleak-rooster).
   - Name: "Magpie" is probably taken on the App Store, and the store name must be unique even for a TestFlight-only app. Try **Magpie Player**, **Magpie for Navidrome**, or **Magpie Music**. The name on the home screen stays "Magpie" (it comes from the app, not the record).
   - SKU: anything you like, e.g. `magpie-ios-1`. Primary language English. User access: full.
4. **Archive and upload** (only after the app record exists, step 3).
   ```sh
   cd /Users/dev/Dev/navidrome_player
   scripts/archive.sh --team AB12CD34EF --build 1 --upload
   ```
   Every upload needs a higher `--build` (2, 3, …), and `--upload` refuses to run without one; `git rev-list --count HEAD` is a handy number that only goes up. The version is 0.0.1 (set in project.yml). Build numbers keep rising: build 2 is the interim network build and build 3 the 0.0.1 release. Without `--upload` the script exports `build/testflight/export/Magpie.ipa`, which you can send with the **Transporter** app. Or upload from Xcode: Product › Archive, then Organizer › Distribute App › TestFlight & App Store. The first run may ask for your Mac login password to let `codesign` use the new signing key: choose Always Allow.
   Before you upload, you can check what the build is signed with: `codesign -d --entitlements - build/testflight/Magpie.xcarchive/Products/Applications/Magpie.app`. The default build must show `com.apple.developer.carplay-audio`; a `--no-carplay` build must not.
5. **Wait for processing.** App Store Connect › your app › TestFlight. Usually 5 to 30 minutes; you get an email.
6. **Export compliance.** The build already says it uses no non-exempt encryption (`ITSAppUsesNonExemptEncryption` = NO: only standard HTTPS through the system), so you shouldn't be asked. If you are: "None of the algorithms mentioned above".
7. **Add yourself as an internal tester.** TestFlight › Internal Testing › `+` group (e.g. "Me") › add yourself (your App Store Connect user) › add the build. Internal testers don't need Apple's beta review.
8. **Install.** On the iPhone, open the TestFlight invitation email (or the TestFlight app) and tap Install. TestFlight builds expire after 90 days; upload a new build to keep going.
9. **First run on the phone.**
   - **Server address.** TestFlight builds allow plain `http://` to any address (since 0.0.1; build 1 allowed home-network names only, which is why no http address worked on the phone: `homeserver` resolves only to its Tailscale address). These all work over plain http: a single-word name (`http://homeserver:4533`), a `.local` name (`http://homeserver.local:4533`), a private LAN IP (`http://192.168.0.77:4533`), a Tailscale IP (`http://100.64.10.20:4533`) and a Tailscale MagicDNS name (`http://homebox.tail1234.ts.net:4533`). Magpie asks before it sends your password (or the Lidarr API key) unencrypted to an address outside home or Tailscale ("This address isn't encrypted."), remembers your answer for that address, and marks it "Not encrypted" in Settings. Home and Tailscale addresses don't ask: loopback, 10/8, 172.16/12, 192.168/16, 169.254/16, 100.64/10, IPv6 unique-local and link-local, single-word names, `.local` and `*.ts.net`. This is judged by how the address is written, not by what it resolves to: a public name that points at your home server still asks once. Add several addresses (single-word name first); the first that answers wins. Tailscale must be on for the Tailscale forms and, on your setup, for `homeserver`.
   - **Local Network permission.** iOS asks "Magpie would like to find and connect to devices on your local network" on Magpie's first launch, before you sign in (since 0.0.1; build 1 only asked on reaching a home address, which never happened with `homeserver`, so Magpie never appeared in the list). Tap Allow. From then on Magpie is listed under Settings › Privacy & Security › Local Network, where you can turn it on or off. If you tapped Don't Allow and sign in to a home address, Connect says "Magpie needs local network access to reach your server…" with **Open Settings** (straight to Magpie's page in Settings). Connect and Settings › Servers also offer **Allow local network access** until it is on; iOS only shows its prompt once, so after that use Settings. Other failures are named step by step: a name this iPhone can't find (on your setup, `homeserver` with Tailscale off), an address that didn't answer in time, or `localhost` (the iPhone itself). In the car, an unreachable library says "Local network access is off for Magpie", or "Open Magpie on your iPhone once to allow local network access" if Magpie was first opened from the car.
     To confirm the sequence (Mac Console app, your iPhone selected, filter subsystem `com.bleak-rooster.magpie`, category `localnetwork`): on first launch you should see `browser: ready`, and `event: browserWaitingPolicyDenied` while the prompt is up (iOS may not report it); after Allow, `browse results: …, own service: true` then `asked: granted`; after Don't Allow, nothing more until `event: timeout` then `asked: denied` (about 30 s). Once `asked:` appears, nothing more is logged for that ask (no late timeout). While access is off, each time Magpie comes to the front it re-checks silently (the same lines, without a prompt); after you turn it on in Settings and switch back to Magpie you should see `own service: true` and `asked: granted`, and the Local Network message goes away. `asked: unknown` means the ask couldn't decide (no Wi-Fi, say); the button and the next sign-in ask again. Signing in to a LAN address with access off logs `connection held back: true`. The log carries states only, never addresses.
   - **Count plays.** On by default: what you play is recorded on your Navidrome (and ListenBrainz if connected). Switch it off in Settings while testing if you don't want test plays recorded.
   - **AirPlay and Bluetooth** (R21, D167–D169; the simulator can't try real outputs, so check these on the phone). In Now Playing tap the output button between the moon and the queue ("Play on…"): pick Bluetooth headphones or an AirPlay speaker, and the line under the scrubber says "Playing on <name>". Turn the headphones off or walk out of range: the song pauses and stays paused. The headphones' and the car's play, pause, next and previous buttons work, and the AirPlay speaker or car display shows the song, its cover and its time. CarPlay works as before.
10. **Updates.** Change code, run step 4 with the next `--build`, and the phone's TestFlight app offers the update.
11. **Problems signing.** "No profiles for com.bleak-rooster.magpie": the script passes `-allowProvisioningUpdates`, so Xcode creates them; make sure you're signed in (step 1) and the team id is right. "Provisioning profile doesn't include the com.apple.developer.carplay-audio entitlement": you used `--carplay` before step 12 was granted; drop it.
12. **CarPlay.** Request the CarPlay audio entitlement at developer.apple.com/contact/carplay (sign in, choose Audio, describe Magpie as a music player for your own server). Approval takes days to weeks. Granted (2026-11-05): `scripts/archive.sh --team AB12CD34EF --build N --upload` now carries it by default, and `MAGPIE_CARPLAY` is `YES` in `project.yml`, so runs from Xcode on your phone have CarPlay too. If CarPlay is ever revoked, archive with `--no-carplay`.
13. **CarPlay without a car.** Download **Additional Tools for Xcode** (developer.apple.com/download/all), open **CarPlay Simulator**, connect the iPhone by cable, and Magpie appears once it carries the entitlement. The Xcode iOS simulator (I/O › External Displays › CarPlay) always works: simulator builds carry the entitlement.

## Apple TV (round 32, D489–D492)

The Apple TV app is the same app as the phone's: the same bundle id (`com.bleak-rooster.magpie`), so it joins the existing App Store Connect record and is one purchase on both (universal purchase). It installs on tvOS 26.0 and newer. Its build numbers are counted separately from the phone's, so the first TV upload can be build 1.

1. **Add the tvOS platform to the app record (once).** appstoreconnect.apple.com › Apps › your Magpie record › in the sidebar, next to iOS App, `+` (Add Platform) › tvOS. No new record and no new bundle id: the TV builds land in the same app.
2. **iCloud key-value storage on the App ID (once).** The TV is signed with `com.apple.developer.ubiquity-kvstore-identifier` (`TV/MagpieTV.entitlements`), for "Use settings from your iPhone". With `-allowProvisioningUpdates` automatic signing adds the capability to the App ID itself; if Xcode says the profile lacks it, turn on developer.apple.com › Identifiers › `com.bleak-rooster.magpie` › iCloud (key-value storage) and run again.
3. **Archive and upload.**
   ```sh
   scripts/archive.sh --platform tvos --team AB12CD34EF --build 1 --upload
   ```
   This archives scheme `MagpieTV` for `generic/platform=tvOS`, signed automatically while archiving so the key-value entitlement is carried, then uploads as the phone's builds do. Before uploading it runs the package suite and the TV suite in Release (`scripts/test-tv.sh --release`); `--skip-release-tests` skips them when they already passed on this commit. Without `--upload` it exports the build to `build/testflight-tvos/export/` for Transporter. `--carplay` and `--no-carplay` don't apply to the TV.
   - **"Your team has no devices"** (or a missing profile): signing while archiving makes a development profile, which may need an Apple TV registered to the team. Register it at developer.apple.com › Devices › `+` (platform tvOS; its identifier is in Xcode › Window › Devices and Simulators once the TV is paired: on the TV, Settings › Remotes and Devices › Remote App and Devices). Or, to get a build up now, add `--sign-at-export`: the archive is made unsigned and the export signs it for App Store Connect, as the phone's `--no-carplay` build. That build carries no key-value entitlement, so the TV can't offer the iPhone's settings until a build signed the normal way; everything else works.
   - Check what it is signed with: `codesign -d --entitlements - build/testflight-tvos/Magpie.xcarchive/Products/Applications/Magpie.app` shows `com.apple.developer.ubiquity-kvstore-identifier` and never `carplay-audio`.
4. **TestFlight.** The TV build appears under TestFlight › tvOS builds after processing. Add it to the same internal group; on the Apple TV, install the **TestFlight** app from the App Store, sign in with the same Apple Account, and install Magpie.
5. **First run on the TV.** Sign in by typing the server address, username and password with the remote (the TV keeps its own sign-in in its own Keychain). Plain `http://` works as on the phone, with the same "This address isn't encrypted." question outside home or Tailscale.

What the TV build carries (`scripts/check-release.sh` archives it unsigned and checks each): the phone's bundle id, tvOS 26.0, the TV device family only, background audio, the Local Network line, ATS with only `NSAllowsArbitraryLoads`, the key-value entitlement and no CarPlay, the layered app icon (400×240 and the App Store's 1280×768: back, middle and front layers) and both top shelf images (1920×720 and 2320×720), rendered by `scripts/render-tv-icons.swift` from the green cover (D44; the render is byte-for-byte reproducible and hash-pinned), and none of the modules that write to Lidarr, Aurral or slskd, make requests, or scrobble (PD10).

Not certain: whether Xcode's automatic signing needs a registered Apple TV for the archive-time profile (it does for the phone's CarPlay build); `--sign-at-export` is the way round it. The TV app has no privacy manifest of its own yet (the phone's is `App/PrivacyInfo.xcprivacy`); if App Store Connect emails about required-reason APIs after the upload, it is that.

## Build 47: what to try

Round 48 (owner, 2026-12-30). CarPlay.
- **Playlists open as the whole list**: open Playlists in the car and you go straight into every playlist, with the letter strip down the side to jump about. No more picking a group of letters first.
- **Artists and Albums**: if your car can show them all, they open as one list with the letter strip. If there are too many, you pick a single letter first (S, with how many are in it), and a letter opens its whole list. Albums still start with Newest.
- **Scroll the full length**: a song list, an album, an artist or a playlist scrolls as far as your car allows. If it is cut off, the last row is More…, and the next page starts with Previous….
- **Cars that cut lists short**: if your car says it limits lists while driving, pages hold ten rows with More… and Previous… counted in the ten. Please tell us how it feels in your car, and how many rows you can see.

## Build 46, and Apple TV build 11: what to try

Round 47 (owner, 2026-12-29). iPhone, iPad, CarPlay and Apple TV.
- **Letters jump and you can scroll on**: tap or drag along the A–Z bar in Artists, Albums, Songs, Playlists, Genres › All genres or Downloads. The list moves to that letter with its header at the top, and you can scroll up into the letters before it and down into the ones after; there's no Show all any more.
- **Other alphabets**: names in Cyrillic, Chinese and other scripts sit after Z under a globe; the globe at the bottom of the bar takes you there.
- **Scrolling up in Songs and Albums**: from a letter, swipe up quickly past "Loading earlier…". The list jumps back by one page as the earlier items arrive (if you stop at the top first, it keeps your place). Please tell us if that bothers you.
- **Apple TV**: the letter rail ends with the same globe; a letter takes you to its first item with focus on it, and you can move up or down from there. Show all is gone.
- **CarPlay lists reach their end**: open a long list in the car (Albums, Artists, a big playlist, Search). Every page shows at most ten rows and ends with More…, even in a car that used to stop scrolling at ten.
- **Jump back in in the car**: play a playlist, a flow or an album (on the phone or in the car), then look at the car's Home. Jump back in comes first with up to 6 items, each as you played it: the playlist itself, not its albums. Settings › CarPlay has the switch at the top. If Home has more shelves than fit, its last row is More….

## Build 45: what to try

Round 46 (owner, 2026-12-28). iPhone and iPad only; the Apple TV stays on build 10.
- **Paused stays paused**: play a streamed song, pause it, lock the phone. Then switch Wi-Fi off and on, or walk out of Wi-Fi onto mobile data, or let the server drop for a moment. The song stays paused; only Play (on the lock screen, in the app, in the car) starts it again (D717). Before, a song that failed and was retried while paused could start playing by itself.
- **A song that fails while playing still plays on**: with music playing, drop the connection briefly. When it comes back, the song carries on (or the next one starts) without a tap, as before.

## Build 44, and Apple TV build 10: what to try

Round 45 (owner, 2026-12-22).
- **Letters on a large library through a Magpie server**: tap or drag along the A–Z bar in Artists, Albums or Songs. Each letter loads (it showed nothing before); a far letter like W may take a moment the first time, then it's quick (D709–D715).
- **Apple TV**: the letter rail loads the same way. This TV build is signed at upload (no Apple TV is registered to the team yet), so it carries no iCloud key-value entitlement: settings don't sync to or from the TV in build 10. Register the Apple TV (see Apple TV above) and a later build gets sync back.
- **Repeat one offline**: turn on repeat one, go offline (Airplane Mode) with a song that isn't downloaded. Magpie stops on it and says it can't play offline, rather than showing it playing with no sound (D716).
- **Discover artists** (a Magpie server fix, already live): open an artist from Discover. Its page loads from MusicBrainz again; the server's connection to MusicBrainz used to give up too soon (W741). MusicBrainz is often busy, so a page can still say it couldn't be reached: try again a few seconds later.

## Build 43, and Apple TV build 9: what to try

Round 44 (owner, 2026-12-21).
- **A letter shows only that letter**: tap or drag along the A–Z bar in Artists, Albums, Songs, Playlists, Genres or Downloads. Only that letter's items stay, under "Showing B" with **Show all**; tap the same letter again to see everything. Dragging switches letters as you go. Opening an item and coming back keeps the letter; another tab clears it.
- **Apple TV**: the letter rail filters the same way, with Show all at its top.
- **Apple TV through a Magpie server**: Discover reaches Aurral (its flows and playlists) again. If Aurral isn't set up there, Discover says "Set this up on your Magpie server."

## Build 42, and Apple TV build 8: what to try

Round 43 (owner, 2026-12-18): the Magpie server.
- **Sign in with a Magpie server** (first run, or Settings › Accounts & Servers › Move to a Magpie server): type its address, your Magpie username and password. Everything then goes through Magpie: no other server needs to be reachable from the phone.
- **Moving keeps everything**: downloads, Home, played lately, Finds and the plays waiting for ListenBrainz stay. Lidarr's records come only when Magpie proves it is the same Lidarr; otherwise Lidarr starts clean with changes off.
- **Sign in directly instead** (Settings › Magpie server) goes back to your earlier sign-ins without typing, keeping everything. "Forget earlier sign-ins" asks first.
- **Apple TV**: the same Magpie server sign-in, the move and the way back.
- **Suggestions under a playlist**: a song you add leaves them and is replaced by one the playlist doesn't hold.

## Build 41, and Apple TV build 7: what to try

Rounds 40 to 42.

**Shuffle and Repeat stay as you leave them** (iPhone, iPad, car and TV). Turn Shuffle on, play an album, then something
else: it stays on, also after closing Magpie. A playlist's Shuffle button is for that one play only.

**AudioMuse-AI** (iPhone, iPad; Keep playing in the car too). Settings › AudioMuse-AI: address, username, password, Test and
connect. An ordinary account is enough.
- Open one of your Navidrome playlists and scroll to the bottom: **Songs that would fit**. Tap + (it asks first), then New
  songs four times: the fourth brings the first set back.
- Hold a song, or use Now Playing ⋯ › **Smart playlist**. Play it, or save it. Its length is in Settings › AudioMuse-AI.
- Switch **Keep playing** on there, turn Repeat off, and play a short album: more songs line up before it ends. Turn Repeat on
  and they go. Then play an Aurral flow or a chart: nothing is added.
- Please try once: let a queue run right to its end with the phone locked. This can't be tested without a phone.

**Live trending playlists.** In Trending, open a chart and choose Make a live playlist: it follows the chart from then on.

The Apple TV has Shuffle and Repeat remembered; AudioMuse-AI comes to it later.

## Build 32: what to try

Round 30, from your list of 13 (and the last fixes to round 29's getting music through Aurral). Playing your library from Aurral only reached your phone with build 31.

**The A–Z bar (item 13).** In Library › Albums (and Artists, Songs, Playlists, Downloads), tap letters across the bar, including G, S and T, straight after opening the list and after a search: each should land on its letter, never "#" unless you pick "#". Then scroll a long list, hold the scroll bar just left of the letters (it thickens) and drag it to scroll fast. Known gap: a letter right after an album whose name starts with a quote or "¡" and that your server files after Z may still miss (round 31).

**What's new**
- **Seeks land.** Dragging the scrubber (on the phone, the lock screen or the car) moves the song there, streamed, downloaded or cached; the time stays where you put it while a stream catches up.
- **The queue's Edit** keeps its controls on every song while you edit, and the tick takes them all away.
- **Quick access** adds an album or playlist only once one of its songs has played long enough to count.
- **The car's buttons** go shuffle, star, repeat.
- **Only the number of downloads you set** runs at a time, in the background too; extra ones go back to the queue with nothing lost, and one that hasn't started says "Waiting to start".
- **Better than the cache on Wi-Fi.** A song cached at a lower quality streams at your Wi-Fi quality and the cache is replaced; **Download** keeps a cached song at once and then fetches it at your download quality.
- **Nothing lost across updates.** Downloads, cached songs and artwork stay when Magpie updates, including the move from TestFlight to an App Store version (as long as it keeps the same bundle id, `com.bleak-rooster.magpie`, and the same Apple team). Signing out still removes that account's music.
- **Downloads during the 30-second wait.** Albums, artists and playlists with songs on the phone open at once with what's on the phone ("Checking your library…") while Magpie waits for your library, and your library's page replaces it when it answers.
- **Only complete albums.** Downloads › Albums has a switch that shows only albums with every song downloaded; the car follows it.
- **Your flows: Last played, A to Z or Random**, on Home and in the car's Home.
- **Genre groups you make.** Library › Genres › New group: a name and any genres you pick.
- **Clean up Requests and Finds** from the ⋯ on Requests or Finds.

**What to test**
1. **Update over build 31.** Before installing build 32, download an album and play a few other songs (so they're cached). Install build 32: Downloads lists the same music, the cached songs play without a wait, the covers are there, and you're still signed in.
2. **Downloads with your library out of reach.** Away from home without Tailscale (or with the server stopped), open Magpie and go straight to Downloads: a downloaded album opens at once with its songs and "Checking your library…". If the library doesn't answer it says "Couldn’t reach your library. Showing what’s on this phone." with Try again; after 30 seconds Magpie goes offline as usual.
3. **Only complete albums.** Download one whole album and one song of another. Downloads › Albums › Only complete albums: only the whole album shows; turn it off and both show. Check the car's Downloads albums with it on.
4. **Your flows order.** Settings › Home & Library › Your flows on Home › Order: choose Random, pull down on Home: the order changes; compare the car's Home Discover shelf (the same order). Try A to Z and Last played; each footer says the car's Home uses the order too.
5. **Make a genre group.** Library › Genres (Grouped) › New group: name it, pick a few genres (search works), Create. It shows in Library › Genres, Home's Genres shelf, Downloads › Genres and the car; its genres stay in their usual groups too. From its page's ⋯, Edit group… (change the name or genres, Save) and Delete group… (the genres stay where they were).
6. **Clean up Requests and Finds.** With a few Tries on their way and a find or two, run Clean up from Requests' ⋯: the dialog says what it will stop and let go; afterwards Requests and Finds are empty and the summary says "All cleaned up." (or what couldn't be done). Kept music is untouched. In Aurral only, try "Clean up Requests…" on Requests.
7. **Seek everywhere.** Seek in a streamed song, a downloaded one and a cached one, by dragging on the phone and with the car's scrubber: each lands where you let go and plays on from there. Pause, seek, wait a minute, press Play: it starts where you sought. After a song fails or the queue ends, drag the scrubber, then press Play: it starts there.
8. **The queue's Edit.** With a song playing and a few Up Next songs (Play next on three songs, Add to queue on a few more), open the queue and tap Edit: no flicker, every song has its minus; delete the Up Next songs one by one: the rest keep theirs. Tap the tick: no minus stays. Do Edit/tick a few times quickly.
9. **Quick access.** Play an album from its page and skip at once: no tile. Play another and let a song pass halfway: its tile appears on Home.
10. **The car's buttons.** In the car's Now Playing: shuffle on the left, the star in the middle, repeat on the right (with Keep between the star and repeat for a find).
11. **Leave and return mid-download.** Settings › Downloads: 2 at a time, Download in the background on. Start 8 or more downloads, leave Magpie for a minute, come back: Downloading now shows at most 2 as Downloading (others "Waiting to start" or queued), and every download finishes.
12. **A cached song on Wi-Fi.** With a song cached at a low quality and the Wi-Fi quality set to Original, play it on Wi-Fi: Now Playing says Streaming; the next time it plays it says From cache · Original.
13. **Download a cached song offline.** Turn on Offline mode, Download a song that's only cached: it shows as downloaded at once. Go online (on Wi-Fi): it's fetched again at your download quality and stays downloaded.
14. **First launch with downloads queued from build 31.** Before updating, queue several downloads in build 31 and close Magpie. Open build 32: the downloads carry on, never more than your setting at once, and none is lost.

**Known gaps**
- Music from another account you signed in with earlier stays on the phone until that account signs in and out again; there's no Settings row to remove it yet.
- The queue's Edit flicker wasn't seen in the simulator; if you still see it, say so (Edit then the tick leaving minus buttons is fixed).
- A song that was cached at a lower quality may briefly show an error before falling back to the cached copy if its better stream fails.
- Requests still finishing their own clean-up leave the list within 30 minutes; if you close Magpie meanwhile they stay listed until you clean up again or Remove them.

## Build 31: what to try

Round 29, first half: Aurral 3, each flow once, and where Aurral's playlists show. (Playing your library from Aurral only shipped in this build too; build 32 adds the last fixes to getting music through Aurral.)

**What's new**
- **Aurral 3 works.** Discover, flows, Recommended, Trending and its chart flows, Add flow, Search again and Delete all work on Aurral 3 as they did on 2.13, and Aurral 2.13 keeps working. On Aurral 3, deleting one of your Aurral playlists or removing a chart flow keeps its songs in your library, and the confirmation says so.
- **Each flow and playlist once, under whoever owns it.** With everyone's flows off you see each of yours once; with it on, everyone's, each once, other people's with their name under them. Library › Playlists holds none of Aurral's copies.
- **Old copies are hidden.** Copies Aurral 2.13 left on your Navidrome server no longer show anywhere; Settings › Aurral › Aurral playlists counts them so you can delete them in Navidrome if you like. Magpie never deletes them.
- **Aurral playlists: where they live.** Settings › Aurral › Aurral playlists: **In Discover** (the default), **In Playlists** (your own Aurral playlists move to Library › Playlists, Home's Playlists shelf and the car's Playlists; flows stay in Discover) or **In Discover and Playlists**. Wherever they show they can't be changed. The old "Show Discover playlists in Playlists" switch became In Discover and Playlists.

**What to test**
1. **Aurral 3.** Signed in to Aurral 3: Discover lists your flows and playlists, Recommended and Trending open, a chart flow can be made, refreshed and removed, and Delete playlist says "The playlist goes. Songs stay in your library."
2. **Discover with everyone's off.** Settings › Aurral › Show everyone's flows and playlists off: each of your flows and playlists appears once in Library › Discover, Home's Your flows and the car's Discover.
3. **Discover with everyone's on.** Each flow and playlist appears once, other people's with their name under them; none of yours twice.
4. **Library › Playlists** (All and Yours) holds none of Aurral's copies under In Discover.
5. **The old-copies line.** If Aurral 2.13 left copies on your server, the Aurral playlists footer says how many; none of them shows in Discover, Home, Playlists, the car or offline.
6. **The three choices.** Settings › Aurral › Aurral playlists: try each of the three; check Library › Discover, Library › Playlists (All and Yours), Home's shelves and the car each time; then go offline and check again (the choice can be changed offline too).
7. **Offline flows.** A downloaded flow shows once offline, with all its songs on the phone.

## Build 30: what to try

Round 28: your two items, music on this phone offline and the artist in Search.

**What's new**
- **Offline mode** is a switch at the top of Settings. On, only music on this phone plays and Magpie sends nothing at all; it stays on until you turn it off (signing in turns it off too).
- **Offline by itself.** When your library hasn't answered for 30 seconds (at once with no connection at all), Magpie switches to the music on this phone, keeps checking in the background while it can, and switches back by itself. **Go offline automatically** in Settings › Downloads & Storage turns this off.
- **Everything downloaded opens offline.** Library and Home keep their rows, each showing only what's on the phone. Albums, artists, playlists and flows open with only their downloaded songs and say "2 of 12 songs on this phone". Covers and lyrics come with every download.
- **Download a flow** from its page; it keeps in step with the flow while you're online.
- **The car** goes back to its first lists when you go offline and shows only what's on this iPhone.
- **Search names the artist** under every song ("Song · artist") and album ("Album · artist").

**What to test**
1. **The switch.** Settings › Offline mode on: the line under it says "Only music on this phone plays", and Home, Library, Search and Downloads say "Offline mode is on". Tap **Go online**: it says "Trying…", then you're back.
2. **No connection.** Turn on aeroplane mode: within a couple of seconds the notice says "No connection. Showing music on this phone." Turn it off: Magpie comes back by itself.
3. **Your library out of reach.** Away from home without Tailscale (or with the server stopped), tap something: after about 30 seconds the notice says "Your library is out of reach…". **Try again** says "Still out of reach" if it still can't.
4. **An album with one song downloaded.** Download one song of an album, open the album once online, then go offline: it shows just that song and "1 of N songs on this phone".
5. **A whole downloaded album, an artist from Library › Artists, a compilation's album artist, a playlist** (yours and someone else's, with their name): each opens offline with only what's downloaded.
6. **Library and Home offline.** Playlists, Artists, Albums, Songs, Genres, Discover and Downloads stay, each with only what's on the phone; Finds, Requests, Trending and Recommended go. With **Keep favourites downloaded** on, Favourites stays too.
7. **Flows.** Open a flow, tap **Download**, then go offline: it's in Library › Discover and Home's Your flows and opens with its songs. Online again after the flow refreshes, the new songs download.
8. **The queue offline.** Queue an album you haven't downloaded behind one you have, then go offline: the missing songs are dimmed, say "Not on this phone" and are skipped.
9. **Lyrics.** Open lyrics for a downloaded song online, then offline: they're still there.
10. **The car.** Open a server album in the car, turn on Offline mode: the car goes back to its first lists and Now Playing stays. Car Home says "Offline · music on this iPhone". A partly downloaded album's Play row says "<n> of <m> songs on this iPhone". Turn Offline mode off: the car stays where it is.
11. **A tunnel.** Play a streamed album on a drive through a tunnel: after a few quiet seconds the next downloaded song plays (or it waits with "You're offline"), and the car's lists stay put for 15 seconds.
12. **Search.** Search a song and an album: the artist shows under each, even at the largest text size. Turn on Offline mode and search again: only downloads are listed.

**Known gaps**
- In a tunnel a stream goes quiet for up to 6 s before the next song on the phone plays; with no signal, the car's server lists stay up to 15 s before going back to the first lists.
- When a song that was streaming switches to its downloaded file offline, there may be a short gap in the sound.
- Search no longer lists recently played songs offline (only downloads), by your answer to question 2.
- Pages you hadn't opened online since this build look as they did before (no "n of m"), until you open them online once.
- Magpie can only check for your library while iOS lets it run: while it plays, while the car is connected or while it's open.

## Build 29: what to try

Round 27. The numbers follow your list of 17.

1. **Play top songs.** Open an artist and tap **Play top songs** under Top songs (or Popular). Up to fifteen of their songs you have play in order; open the queue and shuffle them.
2. **Discover opens at once.** Open Library › Discover, close Magpie, open it again: the flows and playlists are there straight away and change in place, without a jump, if anything is new.
3. **A flow's page opens quickly.** Open a big flow: its songs show at once and your library's copies fill in row by row. Open it again later: it should be instant.
4. **Artist rows open their page.** In a flow's "Artists in this playlist", tap an artist you have: their library page opens inside the list (Done takes you back). Tap one you don't have: their outside page opens. Open an album from there too. Offline, the rows don't open.
5. **Add.** The button in that list says **Add**, on one line, even at the largest text size (where it moves under the name).
6. **Smaller album covers.** Library › Albums: tap the grid button at the top for three across, again for two. Settings › Home & Library › Album covers sets it for every album grid.
7. **Missing albums** (Settings › Lidarr › Missing albums, with "Allow Magpie to change your library" on). Tap **Search for missing albums now** and check Lidarr › System › Tasks (or Activity). Set **Search automatically** to Every day and open Magpie again the next day: "Last asked" should move. **Clear all downloads and search again** on a queue with a stuck download: watch "Clearing downloads: i of n", then the outcome. This searches for real and can bring in a lot of music.
8. **Flows by last played in the car.** Play a flow in the car (or on the phone), go back to the car's Home tab: it comes first in the Discover shelf.
9. **Flows with your playlists in the car.** Settings › CarPlay › Flows with your playlists, then open the car's Playlists: your flows are mixed in A to Z.
10. **The error goes with its song.** If a song fails and shows an error in Now Playing, skip: the next song starts clean.
11. **Converted songs don't skip.** On mobile data with a converted quality, play a long album on a drive. A dropped signal should say "Connection dropped. Picking up where it left off…" and carry on from the same place, not jump to the start or to the original file. Seeking in a converted song should land where you dragged.
12. **Your flows on Home.** Settings › Home & Library › Your flows on Home: Order (Last played or A to Z) and Show everyone's flows and playlists. Play a flow and go back to Home: it comes first. With everyone's on, another person's flow has their name under it.
13. **Song counts in the flow editor.** Create or edit a flow: each kind of song has its own number (tick it for 10, then Fewer and More; hold to keep stepping, up to 100 each), and "N songs in all" adds them up. Edit a flow made in Aurral: its counts should match what Aurral's editor shows.
14. **Lyrics from your server's plugin.** Play a song with no lyrics, then open Lyrics a minute later: if nd-lyrics found them, they're there (it needs `nd-lyrics` in Navidrome's `LyricsPriority`, see the RUNBOOK).
15. **Find lyrics online.** Settings › Playback › Lyrics › Find lyrics online (off by default). Open Lyrics for a song your library lacks: the footer says "Lyrics found online".
16. **Trending plays your chart flow's songs in full.** Open a Trending chart you made a chart flow from: the songs the flow holds play in full, not as previews, and **Play** beside Play previews plays them in order. A song still downloading says "On its way". The flow control says "Keeps up with the chart once a day": open the chart again the next day after it changes, and the flow follows it. A new chart flow starts at the whole chart.
17. **Automix.** In Now Playing's ⋯ menu choose **Automix…**, pick a length and a variety, and Start: the song plays on and the queue fills with songs like it from your library. Try it from an artist page's **Automix** button too, and try each variety.

## Free alternative (no paid membership)

Run straight from Xcode with a free "Personal Team": open `Magpie.xcodeproj`, Magpie target › Signing & Capabilities › Team: your Personal Team, pick your iPhone, Run. The bundle id may need changing (e.g. `com.yourname.magpie`). On the phone: Settings › General › VPN & Device Management › trust your developer certificate. The app stops opening after 7 days; run it from Xcode again. No CarPlay here either (personal teams can't have the entitlement; device builds sign without it by default). Debug builds allow plain http to any address too (every build's ATS dictionary has only `NSAllowsArbitraryLoads`).

## What is set for you

- Version 0.0.1; build number from `--build` (default 1). Team from `--team` or `MAGPIE_TEAM_ID`, never stored in the project. Automatic signing.
- iPhone: portrait only. iPad: all four orientations (App Store Connect rejects an iPad app that multitasks without them).
- Release and Debug builds allow plain http to any address: App Transport Security has `NSAllowsArbitraryLoads` and nothing else (no `NSAllowsLocalNetworking`, which would make iOS ignore it). The control is in the app: Magpie asks before it sends a password or API key unencrypted to an address outside home or Tailscale (step 9).
- App Store review (not TestFlight internal testing) asks why `NSAllowsArbitraryLoads` is set. The justification: "user-supplied self-hosted media server addresses".
- Background audio, the Local Network prompt text, launch screen, app icon (light, dark and tinted, generated by `scripts/render-app-icon.swift`).
- Privacy manifest (`App/PrivacyInfo.xcprivacy`): no tracking, no data collected by the developer, and the two "required reason" APIs Magpie uses (UserDefaults for its own settings; system uptime for the MusicBrainz rate limiter). When App Store Connect asks for App Privacy details (needed before an external or App Store release, not for internal testing), the answer is "Data Not Collected": Magpie only talks to your own servers and, if you connect them, ListenBrainz and MusicBrainz on your behalf.
- `scripts/check-release.sh` archives both variants unsigned and checks all of the above.
- **Same app, same data (round 30, D410).** For an update to keep downloads, cached songs, artwork and the sign-in (TestFlight to the App Store included), the App Store app must have the same bundle id (`com.bleak-rooster.magpie`) and the same Apple team, no App Group and no keychain access group, the Keychain service `com.bleak-rooster.magpie.session` and the background download session `com.bleak-rooster.magpie.downloads`. iOS keeps each app's data apart, so another bundle id or team starts empty. `scripts/check-release.sh` fails if any of these change (D410). On-disk formats are pinned by `Packages/MagpieKit/Tests/Fixtures/compat-b31` (`UpgradeCompatTests`, `UpgradeKeepsEverythingAppTests`): change a format only with a migration and a new fixture folder, never by rewriting this one (D409).

## Not certain

These rest on Apple rules as understood when this was written (October 2026); check them if something behaves differently.
- Plain http on the phone (owner device report, 2026-10-28): build 1 used the "local networking" exception, and no http address worked because `homeserver` resolves only to its Tailscale address (100.64/10), which that exception doesn't cover. With arbitrary loads every form worked in the simulator (ATS spike, 2026-10-28), but a private LAN IP and `.local` haven't yet been tried on the phone. Streaming follows the same rule (AVPlayer goes through App Transport Security too). The Local Network permission is separate from this: if it is off, home addresses fail even though ATS allows them.
- The CarPlay variant may need a manual provisioning profile. Automatic signing should pick up the entitlement once it is on your App ID, but if Xcode keeps making a profile without it, create an App Store profile for `com.bleak-rooster.magpie` with CarPlay audio at developer.apple.com › Profiles, download it, and archive with `CODE_SIGN_STYLE=Manual PROVISIONING_PROFILE_SPECIFIER="<profile name>"`; the export then needs `signingStyle` `manual` and a `provisioningProfiles` map (`com.bleak-rooster.magpie` → the profile name) in its ExportOptions.plist. `scripts/archive.sh` does not do this for you.
- Upload checks change over time; the unsigned archive passes Xcode's local build checks, but App Store Connect's own validation only runs on a real upload.
- Exact Xcode menu names in Xcode 27 may differ slightly from the ones above.
