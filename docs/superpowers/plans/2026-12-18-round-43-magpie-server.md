# Round 43 plan: the Magpie server (owner answered everything on 2026-12-18; not started)

Bases: iOS/tvOS `v0.0.1-custom` at 8194ef6d (next free decision **D640**, this round **D640–D699**); web `dev` at 6afd3fd
(next free **W660**, this round **W660–W729**). Two repos, one plan: the web half is §5.W, the iOS/tvOS half §5.I, and
the contract both build against is §4. The web repo carries a pointer, `docs/plans/round-43-magpie-server.md`.
Still **plan only**: no code, no rows in either `decisions.md` (the controller writes them at merge), nothing briefed
until the controller briefs it (the owner answered §3.2 on 2026-12-18).

**Round name.** The web repo already has a heading "Round 43 (owner, 2026-12-17): which libraries, Library's tabs…"
(W645–W654). Recommended: headings say **"Round 43 (owner, 2026-12-18): the Magpie server"** in both repos so the two
web "round 43"s are told apart by their dates and titles; file names stay as briefed.

## 1. Owner's words (binding, verbatim)

"I want you to perform a major update to the web-app and the ios/tvos version of the app. I want to now add a feature
where the web-app can act as a controlling server for all interactions. ie. When you first log into the webapp, you
have the choice of logging in normally (as it currently can) or you can create user. The first user you create will be
admin (and you can make other admin from there). The admin can set where the other servers for each of the services
sit. For instance, they can set the host/port for aurral, navidrome, audiomuse-ai. Each user then sets their username
and password that can be used for each of these. The admin can then also set the api key for lidarr. Each user can also
set their listenbrainz token. These are saved securely on a small database within the webapp (this should be contained
within the container and not be made separate). When a user changes their password on the webapp for each of these
services, it should not actually change it on that service, but rather change the login credentials. So, a user can
then login to the webapp or iOS app by the current method, or they can log into the Magpie webapp where all their
credentials will be stored, and they don't have to individually set each of the host/port of the services. In this
way, all data should pass through Magpie rather than go direct to the iOS app. An example of using this is that I don't
want to open audiomuse-ai to the internet with a subdomain, but would still want users to be able to access it via
Magpie. Therefore, all data is routed through the Magpie webapp without exposing anything. Make these changes and
appropriate pushes to github and release to test flight."

**Owner answers already given (2026-12-18), binding:**
1. Once an admin exists, sign-up closes; **admins create users or make one-time invite links**; admins can make other
   users admin.
2. Lidarr: **the admin grants it per user** (off for new users). Each app still keeps its own Lidarr write gate (off by
   default, ledger confinement) exactly as today.
3. slskd: **the admin sets its address and key centrally**, routed through Magpie, with the same per-user permission
   as Lidarr (one permission or two is ours to decide: §3.1 D-P9).
4. Encryption at rest: **a random key file generated on first start in the data folder; `MAGPIE_SECRET` overrides it**.
5. (Plan Q1) First account: **no code** — whoever opens a new Magpie server first creates the admin, from any address.
   Sign-up stays closed once an admin exists; the first-account check is race-free; a plain note tells admins to set a
   new Magpie server up before it is reachable from the internet.
6. (Plan Q2) Public pictures: **through Magpie too** — in Magpie server mode, Cover Art Archive covers and artist
   pictures from music databases go through the Magpie server (`/hub/ext/art`, D-P22).
7. **New requirement (owner, 2026-12-18, binding, verbatim):** "I should be able to transition from a traditional login
   to a Magpie webapp login without losing my settings and my downloaded content." Built as §4.9 (D-P23–D-P28).

**Reading.** "Controlling server" = an optional mode of the web player's own container, called **the Magpie server**
in all copy, that keeps accounts and every service sign-in and is the only address the apps talk to in that mode.
"Logging in normally (as it currently can)" = today's per-browser and per-device sign-ins stay, unchanged, beside it.
"Change the login credentials" = editing a service password on the Magpie server changes only what Magpie stores, and
Magpie never calls a password-change endpoint of any service. "All data should pass through Magpie" = in this mode the
apps send every request to the Magpie server, outside pictures included (answer 6), and the Magpie server signs in to
each service on the user's behalf.

## 2. Research

Sources are file paths at the bases above, decisions by id, and service behaviour as the existing clients already rely
on it (each client was researched in its own round; the row ids say where). **UNCONFIRMED** marks what only a device,
the dev stack or the service's source at a pinned tag can settle; each names who settles it.

### 2.1 The web server today

- `apps/server/src/server.ts`: Fastify 5, one process. Serves the SPA, `/healthz`, the typed proxy `/px/<kind>/<base64url
  base>/<path>` (`proxy.ts`), the fixed outside services `/ext/<svc>/…` (`ext.ts`: ListenBrainz api and labs,
  MusicBrainz with one request a second server-wide and at most 30 waiting, LRCLIB), the optional access password
  (`auth.ts`, an HMAC cookie under a boot key, W10/W408) and the in-memory artwork cache (`/art`, W380). It stores
  nothing on disk (W9, W51: no `VOLUME`, runs `--read-only --tmpfs /tmp`).
- `proxy.ts` is the pipeline the hub reuses: per-client rate (`WindowCounter`, 1,200/min), loop and cross-site refusal
  (`requestRules.sameOriginRefusal`: `X-Magpie-Hop`, `Sec-Fetch-Site`, writes need `X-Magpie-Client: 1`), the base
  parsed (`parseBase`) and never a refused media host, `checkProxyRequest` (the shared guard in
  `packages/core/src/guard/`: Navidrome methods, the 54-route `AurralRoute` port with `web: true` on every row, Lidarr
  reads plus named write shapes from `lidarrWrite.ts`, slskd routes and shapes, AudioMuse-AI's two calls), `vetHost`
  (DNS resolved once, every answer checked, connection pinned; loopback refused unless `MAGPIE_ALLOW_LOOPBACK`, which
  can't be set in production; private, CGNAT/Tailscale and public allowed; `MAGPIE_ALLOWED_HOSTS` narrows), then
  `sendUpstream`/`relayAnswer` with header allow-lists both ways (W14), no redirects (W13), stream idle 10 min.
- Writes need a declared shape: Aurral and slskd writes must carry `X-Magpie-Write-Shape` equal to the route's shape;
  Lidarr writes go through `checkLidarrWrite` with the declared shape (`proxyCheck.ts` lines 45–110). **The iOS app
  sends no shape header** (its gates are Swift): §3.1 D-P7.
- The credential each kind carries upstream today comes from the browser (`credentialHeader` in `proxy.ts`):
  Navidrome `X-ND-Authorization` on native routes and `u,t,s` in the query; Aurral `Authorization` on authorised
  routes; Lidarr and slskd `X-Api-Key`; AudioMuse-AI a cookie rebuilt from `X-Magpie-AM-Session`
  (`audiomuseSession.ts`, W621–W622, because a page can't read `Set-Cookie`).
- The browser's one network door is `apps/web/src/net/http.ts`: own origin only, the guard checked first for `/px`,
  and (W407) `http`/`clientFetch` refuse any write to a path that reads as `/px/lidarr` or `/px/slskd`; only the gates'
  `gateFetch` may send one. **It knows nothing of `/hub` paths**: a hub path must be added to both rules (§5.W H3).
- Clients in `packages/core/src/clients/*` build URLs with `proxyUrl(kind, base, path)` (`guard/url.ts`). The Navidrome
  client uses the login's `subsonicToken`/`subsonicSalt` verbatim when given (`navidrome/client.ts` 296–302) and sends
  `X-ND-Authorization: Bearer <jwt>` on native calls, keeping a refreshed one from the answer (411–418).
- Node: `node:sqlite` is **Stability 1.2, release candidate since v24.15.0**, no flag (unflagged in 22.13/23.4);
  `DatabaseSync` with `enableForeignKeyConstraints`, `defensive`, `timeout`, named parameters; transactions are plain
  SQL (`BEGIN`/`COMMIT`). Source: nodejs.org/docs/latest-v24.x/api/sqlite.html. The image is pinned by digest
  (`Dockerfile`, 2026-12-11); **UNCONFIRMED** that that digest is ≥ 24.15 and whether an RC still prints an
  `ExperimentalWarning` (H1 checks both; bump the digest if needed).
- `node:crypto` has AES-256-GCM, ChaCha20-Poly1305 (12-byte nonce), scrypt and HKDF; no XChaCha20 and no Argon2
  without a native dependency.

### 2.2 The iOS/tvOS clients and how each signs in

| Service | Client (MagpieKit) | How it signs in today | Decisions |
|---|---|---|---|
| Navidrome | `NavidromeKit/NavidromeClient.swift` | Bare `GET rest/ping` (no credential until the address proves to be a library, security H2), then `POST auth/login` `{username,password}` → `{id,isAdmin,username,token,subsonicToken,subsonicSalt}`. Subsonic calls carry `u,t,s,v,c,f` using the login's token/salt verbatim when present (`SubsonicAuth.queryItems`), else md5(password+salt). Native `api/*` calls carry `X-ND-Authorization: Bearer <jwt>` and keep a refreshed one from the answer (lines 816–829). A 401 or Subsonic 40/44 logs in again once (single flight). | D369, D370 |
| Aurral library | same client, `LibraryFlavour.aurral(username,password)` | No `auth/login`; every `/rest` URL gets a fresh 12-character salt and `t` = md5(password+salt); never `p`, never `apiKey`; `AurralLibraryMethod` exact allow-list, checked on the query *including* the auth items. | D369–D374 |
| Aurral | `AurralKit/AurralClient.swift`, `AurralSession.swift` | `POST api/auth/login` → `{token, expiresAt, user{id,username,role,permissions}}`; `Authorization: Bearer <token>`; 401 → one renewal, shared; a refused password is never retried; 10 logins per 15 min **per client address** (429 → 15 min backoff). Open routes (image proxy files, preview clips) go through `AurralOpenTransport` with no credential. | D72, D74, D80, D110, D111, D352, D372 |
| AudioMuse-AI | `AudioMuseKit/AudioMuseClient.swift`, `AudioMuseSession.swift` | `POST auth` `{user,password}` with `X-Requested-With` → 200 and `Set-Cookie: audiomuse_jwt=<JWT>` (read by hand; must be three base64url parts, `isToken`); reads send `Cookie: audiomuse_jwt=…`; 8-hour token, no renewal; 401 → one sign-in again; 404 on sign-in = server has no sign-in. | D600, D601 |
| Lidarr | `LidarrKit/WriteGate.swift` (`LidarrConnection`) | `X-Api-Key`. The ledger's instance scope is a digest of base and key (line 28). | G1, M6, D-many |
| slskd | `SlskdKit/SlskdClient.swift` | `X-API-Key`; instance scope a digest of base and key (line 65). | D216 |
| ListenBrainz | `ListenBrainzKit/ListenBrainzClient.swift` | `Authorization: Token <token>` to the fixed `apiBase` `https://api.listenbrainz.org`; `labsBase` for the recording search; both are `static let`. | D29 |
| MusicBrainz, LRCLIB | `MusicBrainzClient.swift` (`base` static), `MagpieCore/LrcLib.swift` (`getURL` static, own `LrcLibTransport`) | no credential | — |
| Outside pictures | `MagpieCore/OutsideArt.swift` (`OutsideArtTransport`) | HTTPS only, never a refused media host. Covers: first request only to `coverartarchive.org` (`front-250` of a release or release group), redirects followed only to `archive.org`/`*.archive.org` or the same host (`allowsRedirect`). Artist pictures and Lidarr-named album covers (`isAllowedLidarrCover`, D122): **any public host Lidarr's answer names** (`isPublicHost`: a dotted name, no IP literal, no local suffix), each address DNS-vetted public (S14 L4). There is **no fixed list of artist-picture hosts in the code**; 2 MB cap, jpeg/png/webp/heic only, 8,000 px. | D119, D122 |

- One app transport: `AppModel.transport` is a `GatedTransport` (offline gate, D328) around the injected transport,
  fixed at `init` (`AppModel.swift` 282, 407–432); the gate admits a bare ping and the login while offline by
  inspecting credentials (`OfflineGate.swift` 120–140). Artwork and AVPlayer load **URLs** (`coverArtURL`,
  `streamURL`; `AVPlayerItem(url:)`, background downloads) with the Subsonic auth in the query, and no headers.
- Sign-ins live in the Keychain, optionally shared through iCloud (`App/Accounts/SignInSharing.swift`, D436–D439);
  plain http to a public address asks once per address and per secret (D74, D460); Release ATS allows local
  networking only (D30).
- The TV (`TV/`, `TVCore`) signs in by typing (D458: Navidrome or the Aurral library), keeps its own Keychain, and
  links **no module that writes to Lidarr, Aurral or slskd, makes requests or scrobbles** (PD10; enforced by
  `scripts/check-release.sh` `tv_forbidden_modules`).
- `scripts/check-writes.sh` pins every non-GET `httpMethod` by file and marker (`// G1 allowlist: …`); a new POST or
  DELETE anywhere in the package needs a pin and a plant in `check-writes-selftest.sh`.
- Navidrome rate-limits logins (about 5 per 20 s, `docs/RUNBOOK.md` 177). **UNCONFIRMED:** Navidrome's JWT lifetime
  (the hub logs in again on a 401, so the value doesn't matter for correctness); AudioMuse-AI's own login rate limit.

### 2.2a What a device keeps per account today (for the move, owner answer 7)

- **Device-wide, untouched by any sign-in:** preferences, appearance, Home layout, Library layout, CarPlay Home, Shuffle
  and Repeat (`PreferencesStore`, one UserDefaults key per area, no account in the key; `PlaybackModeStore`, D630). They
  survive a move with no work.
- **Per library account, keyed by `navidromeScope`** = `FindsSetupStore.navidromeScope(base: first address, username:)`
  (Aurral library: `"aurral-library|" + username`; `AppModel+LibrarySource.libraryScope`, D379), a computed property read
  in 42 app files: downloads (`AppModel+Downloads`, the store's folder), the offline catalogue and Discover snapshots
  (`AppModel+OfflineCatalog`), Home's folder (shelves, flow plays, played lately `RecentSongMemory` D618), the match index,
  Finds keys (`playedFindsKey`, `findsLibraryKey`, `findSongIdsKeyPrefix…`), music folders and main library, playlist
  show, Discover keys, the scrobble queue's owner (`scrobbleQueueBelongs(to:)` **clears the queue when the scope
  differs**), artwork on disk (`ArtworkDiskCache`, by scope) and in memory (`artworkScope` = "first address|username").
- **Per Aurral account:** Discover feeds (`AppModel+AurralFeeds.scope(navidrome:aurralBase:aurralUser:)`) and the saved
  library choice (`aurralAccountKey`).
- **Per Lidarr instance, keyed by `instanceScope`** = SHA-256 of "address|API key" (`LidarrKit/WriteGate.swift` 24–29):
  the ledger (`Ledger(fileURL:instance:)`, `AppModel+Requests` 118), requests, the singles journal, monitoring
  intents, missing-album searches, the "Allow Magpie to change Lidarr" switch (`enabledKey(scope:)`, 624–677), and
  `FindsSetupStore` (Lidarr scope × library scope). **`WriteConfinement` refuses when `ledger.instance !=
  lidarr.instanceScope`** (line 177), so a new key means an empty ledger, by design. slskd is the same (`SlskdClient` 65).
- **Today's Sign out erases all of the per-account data** (`AppModel.signOut`, 929–1010: Finds keys, the scrobble
  queue, artwork, `stopDownloads(erase: true)`, Home shelves, flow plays, match index, requests, finished ledgers). So
  "sign out, then sign in to the Magpie server" (D-P10 as first written) **would lose the downloads**: the move must be
  a switch in place that never runs `signOut()`.
- Web: the account scope is the first 32 hex of SHA-256 of "first address|username" (`apps/web/src/data/scope.ts`,
  W25); the Lidarr and slskd scopes hash "address|key" (`packages/core/src/lidarr/scope.ts`), and the gate builds the
  ledger's scope from the wire (`gate.ts` 221). Sign out keeps a saved server's data (W490). The web keeps no downloaded
  songs; "offline content" there is the artwork cache and IndexedDB records.
- Navidrome exposes no server-wide id; song ids are stable per server and the emulated login already carries the upstream
  user id (§4.5). Lidarr's `system/status` has no stable instance id (name, version, paths only), so identity is proven
  from the ledger's own records (each entry keeps the Lidarr id and its MusicBrainz id, `Ledger.swift` 133).

### 2.3 What this means for the design (the "no-change client" trick)

Every client above can run **unchanged** against the Magpie server if the server (a) answers each client's own sign-in
call itself, with placeholder session values, (b) strips whatever credential the client then sends, and (c) injects the
real one. The one thing a placeholder can't do is authenticate URLs that AVPlayer, the artwork loader and background
downloads load with no headers. Subsonic's own token scheme solves that: the Magpie server gives each device a
**library key**, hands the client `subsonicToken = md5(libraryKey + salt)` in its answer to `auth/login` (Navidrome) or
lets the client use the library key as its password (Aurral library flavour, D370's per-URL salt unchanged), and
accepts that token, alone, only on media reads. So:

- No iOS client sends `p` or `apiKey`; D370 and `AurralLibraryMethod`'s refusals stand **unchanged**.
- The only Swift networking changes are: a `HubTransport` wrapper (strip client credentials, add the device's bearer),
  configurable bases for ListenBrainz, MusicBrainz and LRCLIB, and a hub client for sign-in. Everything else is wiring.
- The web clients run unchanged too, with `proxyUrl` producing `/hub/<kind>/…` for a hub base and the session cookie
  doing the bearer's job.

## 3. Decisions and owner questions

### 3.1 Decisions (ours; each with its reason and cost if wrong). Logged at plan acceptance as D640–D649 / W660–W669.

| # | Decision | Why | Cost if wrong |
|---|---|---|---|
| D-P1 | **The Magpie server is a mode of the same container**, on when its data folder (`MAGPIE_DATA_DIR`, default `/data`) exists and is writable; otherwise everything is exactly as today and the web shows no choice (`/hub/api/info` says `off`). | Owner: "contained within the container"; existing installs (read-only, no volume) keep working untouched. | Low. |
| D-P2 | **SQLite through `node:sqlite`**, WAL, foreign keys on, `defensive`, one process; Node ≥ 24.15 (image digest and `engines` bumped). Not better-sqlite3. | No native build in the Alpine image, no new dependency; RC stability is enough for a small accounts store. | Medium: an API change in a Node minor; the store is one module behind an interface, so a swap is one workstream. |
| D-P3 | **AES-256-GCM** with a random 96-bit nonce per seal and associated data `magpie-hub|v1|<table>|<row key>|<column>` (a sealed value can't be moved to another user, row or field). Master key: 32 random bytes in `<data>/magpie-hub.key` (0600) made on first start; `MAGPIE_SECRET` (or `MAGPIE_SECRET_FILE`), at least 32 characters, overrides it through HKDF-SHA256 (salt `magpie-hub`, info `seal-v1`). A sealed check value in `meta` proves the key at boot; a wrong key leaves the hub `unavailable` with a plain log line and never overwrites anything. | Owner Q4; GCM is in `node:crypto` (no XChaCha20 there); per-seal volume is tiny, far under GCM's nonce limits. | Low. |
| D-P4 | **Magpie passwords: scrypt N=2^17, r=8, p=1** (OWASP's minimum), 16-byte salt, stored `scrypt$1$17$8$1$<salt>$<hash>`, timing-safe compare, at most 2 hashes at once (16 queued, then `busy`). | Built in; Argon2 needs a native module. | Low: ~0.3–1 s per sign-in on a small NAS. |
| D-P5 | **One credential per device, one per browser, and a library key each.** Apps get a device token (`mgpd_` + 43 base64url, 32 random bytes) stored only as its SHA-256; browsers get a session cookie (`mgps_…`, same storage). Each also gets a library key (`mgpl_…`), sealed (it must be recoverable to check Subsonic tokens). Tokens never appear in a URL; the library key only ever as `md5(key + salt)`. | Per-device revocation, listed by name; a leaked stream URL can only read songs and pictures. | Low. |
| D-P6 | **The Magpie server answers each client's own sign-in call** (Navidrome `auth/login`, Aurral `api/auth/login`/`logout`, AudioMuse-AI `auth`) with placeholder sessions, strips every client credential and injects the real one (§4.5). | Lets both apps' clients run unchanged; D370 holds. | Medium: a client update that checks a field the emulation fills differently. The contract fixtures (§4.8) pin every answer. |
| D-P7 | **Writes by an app (bearer) may omit `X-Magpie-Write-Shape`; the server infers the one shape the request matches, and refuses when none or more than one does.** Writes by a browser (cookie) must still name their shape, as today. | iOS gates are Swift and send no header; inference accepts exactly the union of the pinned shapes, no more. | Low. |
| D-P8 | **Admin-set addresses follow `/px`'s address rules unchanged** (`vetHost`: private, Tailscale and public allowed; loopback, link-local, metadata, refused media hosts refused; `MAGPIE_ALLOWED_HOSTS` applies). | Private addresses are already allowed; a Docker service name like `audiomuse` resolves to a private address. Loopback inside the container is Magpie itself. | Low. |
| D-P9 | **Two permissions, both off for new users: "Lidarr" and "slskd".** The first admin starts with both on; any admin can switch either for anyone, themselves included. | slskd's clean-up affects everyone's downloads; an admin may want Try without it. | Low: one more switch. |
| D-P10 | **One mode per device** (amended for owner answer 7). A device uses either its direct sign-ins or a Magpie server, never both at once. It gets to the Magpie server either at first run (nothing to carry) or by **moving** (§4.9), a switch in place that never runs Sign out. Signing out of the Magpie server is a full sign-out, as today's. | No mixed state; the move keeps everything (owner answer 7). | Low. |
| D-P11 | **The Magpie server sign-in is never shared through iCloud**; each device signs in itself and appears in the devices list. Amends D436/D439. | Per-device tokens and revocation. | Low. |
| D-P12 | **Each user's service sign-ins are entered on the web only** this round; the apps show the state and an "Open Magpie server" button. Admins can't read or set another user's service sign-ins. | Owner: "Each user then sets…"; less iOS UI; privacy between users. | Low: a later round adds editing on the phone. |
| D-P13 | **Saving a sign-in or a server checks it first.** A refusal saves nothing; an unreachable server saves with a note. Magpie never calls a password-change endpoint. | Owner: "should not actually change it on that service". | Low. |
| D-P14 | **Upstream sessions are cached per user and kind, in memory and sealed in the database** (Navidrome JWT with id/isAdmin, Aurral token with user, AudioMuse-AI JWT), dropped when that user's sign-in or the service's address or key changes; one sign-in at a time per user and kind; Navidrome logins spaced 4 s apart across the server; Aurral's backoffs ported (15 min after a 429, 30 s after a failure). | Every user shares the hub's address, so Aurral's 10 logins/15 min and Navidrome's 5/20 s are shared. | Medium: with many users the shared Aurral request budget (5,000/15 min, D372) can be reached; the apps already show `busy`. Documented. |
| D-P15 | **Each configured service has an `instance` id** (16 random hex), new whenever the admin changes its address or key. Apps put it in their placeholder Lidarr/slskd key, so a new Lidarr behind the same Magpie server gets a new ledger scope; a new Navidrome or Aurral instance is treated as a different library. | The ledger confines deletes by Lidarr ids; ids from another Lidarr must never match (G3, G4). | High if omitted; this is the guard. |
| D-P16 | **"Sign in as before" can be turned off by an admin** (Settings › Magpie server, default on). Off: the web's first screen offers only the Magpie account, and `/px` is refused (`not_allowed`) and `/ext` needs a Magpie session. Direct iOS sign-ins are unaffected (they don't use this container). | Otherwise "off" would be cosmetic. | Low. |
| D-P17 | **`/hub/*` is exempt from the access password** (it authenticates itself); the access password still guards the pages, `/px` and `/ext` exactly as today. | Apps can't carry the access-password cookie. | Low. |
| D-P18 | **Everything the apps reach goes through the Magpie server**: the five kinds, ListenBrainz (api and labs), MusicBrainz and LRCLIB (`/hub/ext/…`, reusing `/ext`'s fixed hosts, tables and MusicBrainz queue), **and outside pictures** (`/hub/ext/art`, D-P22; owner answer 6). In hub mode no app transport sends anywhere but the Magpie server: the main transport refuses any other URL, and outside art goes to the hub instead of its hosts. | Owner: "all data should pass through Magpie". | Medium: MusicBrainz's one-a-second is shared by every user of the server (queue of 30); Try's searches may wait. |
| D-P23 | **Moving keeps data by adopting the old keys, never by copying or deleting files.** After the proof (D-P24) the device stores the direct account's keys (library scope, artwork scope, Aurral feed scope and account key) in its Magpie server item, and in Magpie server mode those computed keys return them. Downloads, the offline catalogue, Home, played lately, Finds keys, the scrobble queue, artwork and Discover stay where they are, and a return to the same direct sign-in finds them under the same keys. Device-wide settings need nothing. | Nothing moves, so nothing can be lost; 42 readers of `navidromeScope` keep working. | Low. |
| D-P24 | **The "same library" proof** (apps and web): (1) the Magpie server's `me.services.navidrome.username` (or `aurral.username` for the Aurral library) equals the direct username, ignoring case; and (2) up to 20 song ids sampled from downloads, then the offline catalogue, then played lately and the scrobble queue, each read fresh through the Magpie server (`getSong`): every one exists with the same title, album id and duration (downloads: also suffix and size). With no song to sample, (2) is the library list (`getMusicFolders` ids and names) equal to the saved one. All must pass; a read that fails is "couldn't check" (nothing changes, try again); a mismatch is "not the same" (nothing carried). Aurral's keys are carried only when the emulated login's `user.id` equals the saved Aurral user's id. | Song ids are stable per server and match by content; a username alone isn't proof. | Medium: a library moved to a new server (new ids) isn't recognised; it starts fresh and the old data stays. |
| D-P25 | **Lidarr's ledger is carried only on proof of the same Lidarr, and stays bound to it.** Proof: every ledger entry (at most 500; more is unproven) read fresh through the Magpie server: the Lidarr id exists with the recorded MusicBrainz id (and, for track files, inside the recorded Finds root). With an empty ledger: the recorded Finds root folder exists among Lidarr's root folders. Then the Lidarr client in Magpie server mode uses the **old `instanceScope`** (a new optional `instanceScope` override on `LidarrClient`/`LidarrConnection`), recorded with the Lidarr `instance` id it was proven against; when `me` names another instance, the override is dropped (D-P15's guard). No proof: the old ledger, requests and switch stay untouched under the old scope; in Magpie server mode Lidarr starts with an empty ledger and Allow changes off. The move waits while any Lidarr or slskd write is in flight. | G3/G4: ids from another Lidarr must never match; when in doubt, don't write. | High if wrong; this is the guard, pinned by tests and the security review. |
| D-P26 | **slskd's records and switch are not carried**; in Magpie server mode slskd starts with Allow changes off (one line says so); the old records stay for a return. | slskd's records are short-lived transfers; no stable proof. | Low. |
| D-P27 | **Direct sign-ins stay on the device after a move**, untouched (Keychain, and iCloud sharing as the user chose), unused while in Magpie server mode, so **"Sign in directly instead"** can go back without typing, keeping everything (the keys are the same). "Forget earlier sign-ins" removes them. Signing out of the Magpie server is a full sign-out and also clears them, as today's Sign out does. ListenBrainz plays waiting in the queue are sent through the Magpie server only when its `listenbrainz.username` equals the direct token's user; otherwise they wait for the direct account. | Asks nothing of the owner; the way back costs nothing. | Low. |
| D-P28 | **The reverse move is offered only back to the direct account the data came from** (its sign-ins still on the device). A device that started on a Magpie server and later signs in directly starts fresh this round. | Back is free (same keys); a hub-born account going direct would need the proof in direct mode, which must stay unchanged. | Low. |
| D-P22 | **`/hub/ext/art/<base64url of an https URL>`: outside pictures through the Magpie server, on an exact host list.** Hosts: `coverartarchive.org`, `archive.org`, `*.archive.org`, and the artist-picture hosts in the shared table `outsideArtHosts.json` (seeded with `assets.fanart.tv`, `www.theaudiodb.com`, `r2.theaudiodb.com`, `lastfm.freetls.fastly.net`; **UNCONFIRMED**, H3 confirms against the dev stack's Lidarr lookups and adds what really appears). HTTPS on 443 only, no user info, refused media hosts refused; every address public (no private, CGNAT/Tailscale, loopback, link-local, metadata, multicast; stricter than `/px`), connection pinned; at most 5 redirects, each hop re-checked in full (HTTPS, on the list, public, never a refused media host); no request header but `Accept: image/*` and Magpie's `User-Agent`, no cookie or credential; answer `image/jpeg`, `image/png`, `image/webp` or `image/heic` only (declared type and magic bytes), at most 2 MB (iOS `OutsideArtPolicy.maxBytes`), 15 s; back only `Content-Type`, `Content-Length`, `Cache-Control: private, max-age=86400`. Cookie or bearer required; 240 a minute per user. A host off the list shows the placeholder in hub mode (today's phone takes any public host: **narrower on purpose**, fail closed). | Owner answer 6; SSRF rules; W19's spirit (never an open picture proxy). | Medium: an artist picture from a host not yet listed shows the placeholder until the table gains it. |
| D-P19 | **TV signs in by typing** (address, username, password), like D458; no pairing code this round. The TV stays read-only (PD10): no Lidarr, slskd or ListenBrainz through the hub. | Smallest TV change. | Low. |
| D-P20 | **Usernames** 1–64 of `a–z 0–9 . _ -`, stored lower-case, unique; **passwords** 8–256 characters. Limits in §4.7. | Plain rules a family can follow. | Low. |
| D-P21 | **Invite links** `https://<magpie>/join#<code>` (code in the fragment, so proxies don't log it), single use, 7 days, stored hashed, cancellable; they make ordinary users. **Admin-created users** get a temporary password and must choose their own at first sign-in (web); an app sign-in with a temporary password is refused with "Choose a new password on your Magpie server first". | Owner answer 1. | Low. |

### 3.2 Owner questions — decided (owner, 2026-12-18)

1. **Who may create the first account?** Owner: **no code.** Whoever opens a new Magpie server first creates the
   admin, from any address. Built as: `POST /hub/api/setup` only while there are no users, in one `BEGIN IMMEDIATE`
   transaction (count users, insert) so two people creating at once can't both become admin (the second gets 409
   `already_set_up`); sign-in rate limits apply to it; sign-up closed once an admin exists. A plain note on the
   first-account screen (§6), in the web README and in both RUNBOOKs: set a new Magpie server up before it is reachable
   from the internet. Was recommended: a setup code away from home (dropped).
2. **Public pictures in Magpie server mode?** Owner: **through Magpie too.** Built as D-P22 (`/hub/ext/art`, H3
   server side, I2 client side). Was recommended: leave them direct (dropped).

## 4. The contract both sides build against

### 4.1 Paths

| Path | What | Auth |
|---|---|---|
| `GET /hub/api/info` | Is this a Magpie server, and its state | none |
| `POST /hub/api/setup` | Create the first account (web), only while there are no users | none |
| `POST /hub/api/join/check`, `POST /hub/api/join` | Invite link | none (the code) |
| `POST /hub/api/session`, `DELETE /hub/api/session` | Web sign-in / sign-out | none / cookie |
| `POST /hub/api/devices`, `DELETE /hub/api/devices/current` | App sign-in / sign-out | none / bearer |
| `GET /hub/api/me` and `/hub/api/me/**` | The user's state, password, service sign-ins, devices | cookie or bearer |
| `/hub/api/admin/**` | Servers, people, invites, settings | admin |
| `/hub/<kind>/<path>?<query>`, kind ∈ `navidrome aurral audiomuse lidarr slskd` | Credential-injecting proxy | cookie or bearer; library-key token on media reads (§4.4) |
| `/hub/ext/<svc>/<path>?<query>`, svc ∈ `listenbrainz labs musicbrainz lrclib` | Fixed outside services | cookie or bearer |
| `GET /hub/ext/art/<base64url(https URL)>` | Outside pictures on D-P22's host list (no query) | cookie or bearer |

Every `/hub` request passes the existing Host check (421 when the Host isn't Magpie's, W129) and `sameOriginRefusal`
(no `X-Magpie-Hop`, no cross-site `Sec-Fetch-Site`, **every non-GET carries `X-Magpie-Client: 1`**, bearer or not).
Bodies are JSON, at most 16 KiB on `/hub/api`, read with zod (server) and bounded decoders (Swift). The SPA's own
routes never start with `/hub/` (the server reserves it; `/join` is an SPA route).

### 4.2 Credentials on the wire

- **Browser:** cookie `magpie_hub=<mgps_…>`; `HttpOnly; SameSite=Strict; Path=/`; `Secure` exactly when the request
  came over https (directly or by a trusted proxy's `X-Forwarded-Proto`, as W75); 30 days, renewed on use (at most
  once an hour); ends at sign-out, password change (other browsers), user removal, admin "Sign out everywhere".
- **App:** `Authorization: Bearer <mgpd_…>` on every request (added by `HubTransport`). No expiry; ends when the
  device signs out, the user or an admin signs it out ("Sign out everywhere" included), or the user is removed. A
  password reset by an admin keeps devices signed in.
- **Media reads without headers:** `u=<magpie username>`, `t=md5(libraryKey + s)`, `s` (6–64 of `[A-Za-z0-9]`), accepted
  **only** on `GET /hub/navidrome/rest/{stream,download,getCoverArt}` and `GET
  /hub/aurral/rest/{stream,download,getCoverArt,artistImage}` (optional `.view` suffix), and only when no bearer or
  cookie is present; checked timing-safe against every active device and browser session of that user (at most 40
  md5s). With a bearer or cookie present, `u,t,s` are ignored and stripped.
- The server **strips from every proxied request**: query `u t s p apiKey jwt token` (any case), headers
  `Authorization`, `Cookie`, `X-Api-Key` (any case), `X-ND-Authorization`, `X-Magpie-AM-Session`; and **from every answer**
  `Set-Cookie`, `X-ND-Authorization`, `WWW-Authenticate` (plus W14's back allow-list).

### 4.3 JSON shapes (all keys exact; unknown keys ignored by readers, never sent by the server)

```jsonc
// GET /hub/api/info → 200
{ "magpie": "hub", "api": 1, "state": "ready", "directSignIn": true }
// state: "off" (no data folder) | "setup" (no accounts yet) | "ready" | "unavailable" (data folder locked with another key)

// POST /hub/api/setup  { "username": "jordan", "password": "…" }  → 201 Me + cookie   (409 already_set_up)
// POST /hub/api/join/check { "code": "mgpi_…" } → 200 { "ok": true }
// POST /hub/api/join   { "code": "mgpi_…", "username": "sam", "password": "…" } → 201 Me + cookie
// POST /hub/api/session { "username": "jordan", "password": "…" } → 200 Me + cookie
// POST /hub/api/devices { "username": "jordan", "password": "…", "deviceName": "iPhone", "deviceKind": "iphone" }
//   deviceKind: "iphone" | "ipad" | "tv"
//   → 201 { "deviceId": "d_0f3a9c1e7b2d4a60", "deviceToken": "mgpd_…", "libraryKey": "mgpl_…", "me": Me }

// Me (GET /hub/api/me → 200; also inside the answers above)
{
  "user": { "id": "u_5d1c0e9a2b7f4c38", "username": "jordan", "isAdmin": false, "mustChangePassword": false },
  "services": {
    "navidrome":    { "state": "ready",          "instance": "9f2c41d07a6be583", "username": "jordan" },
    "aurral":       { "state": "needs_sign_in",  "instance": "41aa07c3d9e2b816" },
    "audiomuse":    { "state": "not_set_up" },
    "lidarr":       { "state": "ready",          "instance": "c07e2b9a51d4f368" },
    "slskd":        { "state": "not_permitted" },
    "listenbrainz": { "state": "ready", "username": "jordan" }
  },
  "device": { "id": "d_0f3a9c1e7b2d4a60", "name": "iPhone", "kind": "iphone" }
}
// state: "ready" | "needs_sign_in" (address set, this user saved no sign-in) | "sign_in_refused" (the service refused
//   the saved sign-in last time) | "not_set_up" (no address, or for ListenBrainz no token) | "not_permitted" (lidarr, slskd)
// instance: present whenever the admin has set the service, whatever this user's state
// username (navidrome, aurral, audiomuse; owner answer 7, D-P24): the user's saved upstream username, present whenever a
//   sign-in is saved (states ready and sign_in_refused); never a password. listenbrainz.username: the token's user.
// device: the calling device, or for a browser { "id": "d_…", "name": "Firefox on Linux", "kind": "browser" }

// PUT /hub/api/me/password { "current": "…", "new": "…" } → 204
// PUT /hub/api/me/services/{navidrome|aurral|audiomuse} { "username": "jordan", "password": "…" }
//   → 200 { "state": "ready", "check": "working" | "unreachable" }   (422 service_refused: nothing saved)
// PUT /hub/api/me/services/listenbrainz { "token": "…" } → 200 { "state": "ready", "username": "jordan", "check": "working" | "unreachable" }
// DELETE /hub/api/me/services/{kind} → 204
// GET /hub/api/me/devices → 200 { "devices": [ Device ] }   DELETE /hub/api/me/devices/{id} → 204
// Device { "id": "d_…", "name": "iPhone", "kind": "iphone", "createdAt": "2026-12-18T09:30:00Z",
//          "lastSeenAt": "2026-12-18T10:00:00Z", "current": true }

// Admin
// GET /hub/api/admin/servers → 200 { "servers": { "navidrome": Server|null, "aurral": …, "audiomuse": …, "lidarr": …, "slskd": … } }
// Server { "address": "http://nas.local:4533", "instance": "9f2c41d07a6be583", "hasKey": false, "unencrypted": false }
// PUT /hub/api/admin/servers/{kind} { "address": "http://nas.local:4533", "apiKey": "…"?, "allowUnencrypted": false }
//   apiKey required for lidarr and slskd, refused for the others; → 200 { "check": "working" | "unreachable", "server": Server }
// DELETE /hub/api/admin/servers/{kind} → 204
// GET /hub/api/admin/users → 200 { "users": [ AdminUser ] }
// AdminUser { "id": "u_…", "username": "sam", "isAdmin": false, "mustChangePassword": true, "lidarr": false,
//             "slskd": false, "services": { "navidrome": "ready", "aurral": "needs_sign_in", "audiomuse": "not_set_up",
//             "listenbrainz": "not_set_up" }, "devices": 2, "createdAt": "…" }
// POST /hub/api/admin/users { "username": "sam", "temporaryPassword": "…" } → 201 AdminUser
// PATCH /hub/api/admin/users/{id} { "isAdmin"?: bool, "lidarr"?: bool, "slskd"?: bool } → 200 AdminUser
// PUT /hub/api/admin/users/{id}/password { "temporaryPassword": "…" } → 204   (sets mustChangePassword)
// DELETE /hub/api/admin/users/{id}/devices → 204   DELETE /hub/api/admin/users/{id} → 204
// GET /hub/api/admin/invites → 200 { "invites": [ { "id": "i_…", "createdAt": "…", "expiresAt": "…" } ] }
// POST /hub/api/admin/invites → 201 { "id": "i_…", "code": "mgpi_…", "expiresAt": "…" }   (code shown once)
// DELETE /hub/api/admin/invites/{id} → 204
// GET /hub/api/admin/settings → 200 { "directSignIn": true }   PUT same shape → 200
```

### 4.4 Errors

Magpie-server refusals answer `{"magpieHubError":"<code>"}` with `X-Magpie-Hub-Error: <code>` and `X-Magpie-Refusal: 1`.
Upstream transport failures on proxy routes and `/hub/ext/art` keep `/px`'s `{"magpieProxyError": …}` codes (`/hub/ext/art`:
`not_allowed` for a host or redirect off the list, `address_refused` for a non-public address, `redirect_refused` past 5
hops, `not_a_music_server` for a non-image answer, `too_large` past 2 MB) and statuses (`unreachable`,
`timed_out`, `redirect_refused`, `not_a_music_server`, `too_large`, `tls`, `address_refused`, `not_allowed`, `rate_limited`).

| Code | Status | When |
|---|---|---|
| `signed_out` | 401 | no, unknown, expired or revoked credential (apps: back to sign-in) |
| `wrong_sign_in` | 401 | sign-in endpoints and password change: wrong username or password |
| `service_sign_in_needed` | 401 | proxy: this user saved no sign-in for that service |
| `service_sign_in_refused` | 401 | proxy or emulated sign-in: the service refused the saved sign-in (clients' own "refused" paths run; apps tell it apart by the header) |
| `password_change_required` | 403 | app sign-in with a temporary password; any web route but `GET me`, `PUT me/password`, `DELETE session` |
| `not_admin` | 403 | admin routes |
| `not_permitted` | 403 | lidarr or slskd not allowed for this user |
| `not_set_up` | 404 | the admin hasn't set that service |
| `already_set_up`, `username_taken`, `last_admin`, `too_many`, `unencrypted_needs_ok` | 409 | as named |
| `invite_expired` | 410 | used, cancelled or past 7 days |
| `bad_request`, `weak_password` | 400 | shape or bounds; password outside 8–256 |
| `service_refused`, `not_that_server`, `key_refused` | 422 | saving a sign-in, address or key that didn't work (nothing saved) |
| `busy` | 429 | sign-in limits, hash queue; `Retry-After` in seconds |
| `hub_unavailable` | 503 | state `off` or `unavailable` (every `/hub` route but `info`) |

### 4.5 What the server does per kind

| Kind | Client sends (stripped) | Server answers itself | Server injects upstream |
|---|---|---|---|
| navidrome | `u,t,s` / `X-ND-Authorization` | `POST auth/login` → `{ "id": <upstream id>, "isAdmin": <upstream>, "name": <upstream>, "username": <magpie username>, "token": "magpie.hub.session", "subsonicToken": md5(libraryKey+salt), "subsonicSalt": <12 random> }` (the caller's own library key) | `/rest`: `u` = stored username, fresh 12-char salt, `t` = md5(stored password+salt); `api/*`: `X-ND-Authorization: Bearer <cached JWT>`, a refreshed one kept, never relayed; 401 → one upstream login, then `service_sign_in_refused` |
| aurral | `Authorization` / `u,t,s` | `POST api/auth/login` → `{ "token": "magpie.hub.session", "expiresAt": <upstream ms>, "user": <upstream user> }`; `POST api/auth/logout` → 200 `{}` with no upstream call | API: `Authorization: Bearer <cached token>`; `/rest` as Navidrome's `/rest` with the stored Aurral sign-in; open routes (image proxy, preview) sent without credential as today |
| audiomuse | `Cookie` | `POST auth` → 200 `{ "session": "magpie.hub.session" }` **and** `Set-Cookie: audiomuse_jwt=magpie.hub.session; Path=/hub/audiomuse; HttpOnly; SameSite=Strict; Max-Age=28800` (+`Secure` on https); upstream 404 (no sign-in) → 404; refused → 401 `service_sign_in_refused` | `Cookie: audiomuse_jwt=<cached JWT>` and `X-Requested-With` on sign-in; 401 → one sign-in again |
| lidarr | `X-Api-Key` | — | `X-Api-Key: <admin key>`; only with the user's Lidarr permission |
| slskd | `X-API-Key` | — | `X-API-Key: <admin key>`; only with the user's slskd permission |
| ext/listenbrainz | `Authorization` | — | `Authorization: Token <user's token>`; to `api.listenbrainz.org` only |
| ext/labs, musicbrainz, lrclib | — | — | nothing (as `/ext`) |

Allow-lists: the existing guard tables, plus **device-only rows** the iOS app needs that the web doesn't (at least
`GET rest/download`; the full list comes from I1's `ios-calls.json`, §4.8). Shapes per D-P7.

**Placeholders the apps use** (constants in both repos): session `magpie.hub.session`; Lidarr key
`magpie-hub-<lidarr instance>`; slskd key `magpie-hub-<slskd instance>`; ListenBrainz token `magpie-hub`; Navidrome
username = the Magpie username; Aurral username = the Magpie username, Aurral password `magpie-hub`; Aurral library
flavour `.aurral(username: <magpie username>, password: <libraryKey>)`; AudioMuse-AI `{user: <magpie username>,
password: "magpie-hub"}`.

### 4.6 The data folder

`<data>/magpie-hub.sqlite` (+ `-wal`, `-shm`), `<data>/magpie-hub.key` (0600, absent when `MAGPIE_SECRET` is set). Tables (H1 owns the exact DDL):
`meta(key,value)` (schema version, sealed key check); `users(id, username UNIQUE, password_hash, is_admin,
must_change_password, lidarr_allowed, slskd_allowed, created_at, password_changed_at)`; `credentials(id, user_id → users
ON DELETE CASCADE, kind 'browser'|'iphone'|'ipad'|'tv', name, token_hash UNIQUE, library_key_sealed, created_at,
last_seen_at)`; `invites(id, code_hash UNIQUE, created_by, created_at, expires_at, used_at)`; `services(kind PK,
address, key_sealed, instance, unencrypted_ok, updated_at)`; `user_services(user_id, kind, username, secret_sealed,
state 'ready'|'refused', lb_username, updated_at, PK(user_id,kind))`; `upstream_sessions(user_id, kind, instance, sealed,
expires_at, PK(user_id,kind))`; `settings(key,value)`.

### 4.7 Limits (`apps/server/src/hub/limits.ts`)

Users 100; devices per user 20; browser sessions per user 20 (oldest dropped); outstanding invites 50; invite 7 days;
browser session 30 days idle; `last_seen_at` written at most hourly; sign-in tries 5 per minute per client address
(IPv6 by /64, as W408) and 10 wrong per username per 15 minutes, past which that username waits out the 15 minutes
except from a browser holding a valid seen-before cookie (W408's shape); hashes 2 at once, 16 queued; username 64;
password 8–256; device name 64 (printable, trimmed); service username 256; service secret 4,096; ListenBrainz token
36–256; `/hub/api` body 16 KiB; Navidrome upstream logins 4 s apart server-wide; Aurral backoff 15 min after 429, 30 s
after a failure; AudioMuse-AI 30 s after a failure; outside pictures 240 a minute per user, 2 MB, 15 s, 5 redirects.

### 4.8 Shared fixtures

- `packages/core/src/hub/__fixtures__/*.json` (web, H2) and `Packages/MagpieKit/Tests/HubKitTests/Fixtures/*.json`
  (iOS, I1) hold **the same files, byte for byte**: one per answer shape in §4.3 and per error in §4.4, with
  `music.example`, `nas.local`, `jordan`, `sam`. A change changes both. The controller runs `diff -r` on the two folders
  before each merge.
- `ios-calls.json` (made by I1 from MagpieKit's tables, copied by the controller to
  `apps/server/src/hub/proxy/__fixtures__/ios-calls.json` for H3): every method, path pattern and query-name set each
  iOS client may send per kind, writes with the body sample the iOS tests use.
- `outsideArtHosts.json` (D-P22's artist-picture hosts; the archive hosts are fixed in code on both sides):
  `apps/server/src/hub/proxy/__fixtures__/outsideArtHosts.json` (H3, the source) and
  `Packages/MagpieKit/Sources/MagpieCore/Resources/outsideArtHosts.json` (I2's copy), byte for byte; the controller
  diffs them before each merge.

### 4.9 Moving between a direct sign-in and a Magpie server (owner answer 7)

**Where it is offered.** iPhone/iPad: Settings › Accounts & Servers › **Move to a Magpie server** (direct mode), and on
the Connect screen's Magpie server row whenever a direct account's data is still on the device (a refused password, say).
TV: Settings › **Move to a Magpie server**. Web: Settings › This browser › **Move to a Magpie account**. Back:
Settings › Magpie server › **Sign in directly instead** (D-P27, D-P28).

**Steps (apps; the web the same in IndexedDB).**
1. Refuse while a Lidarr or slskd write is in flight (the runner busy) or offline.
2. Sign in to the Magpie server as at first run (`info`, consent, `POST devices`); keep the device credential **in
   memory only** until step 5.
3. Prove (D-P24, and D-P25 for Lidarr) through a `HubTransport` used only for the proof, reads only.
4. Same library: write the Magpie server item **with** `carried` = {libraryScope, artworkScope, aurralFeedScope?,
   aurralAccountKey?, lidarr: {instanceScope, instance}?, provedAt}. Not the same: show the choice "Start fresh with the
   Magpie server" (item written without `carried`; the old data stays untouched under its keys) or "Stay as I am" (the
   device credential is signed out at the server, nothing written). Couldn't check: nothing written; the device
   credential signed out.
5. Switch in place: pause playback (the queue stays), cancel and re-queue running downloads with Magpie server URLs,
   rebuild the clients from `me`, activate `HubTransport`. Never `signOut()`. Direct sign-ins stay (D-P27).
6. Back: "Sign in directly instead" signs the device out at the Magpie server, deletes the Magpie server item, and
   connects with the kept direct sign-ins the normal way; the keys are the direct ones, so everything is there.

**Web extra: copying sign-ins to the Magpie account** (H4). After a move, for each service whose address the admin has
set and for which the Magpie account has no sign-in yet, the browser offers to send its own stored sign-in (from its
vault, unlocked first if locked) with `PUT /hub/api/me/services/<kind>` (checked as always). Every box starts unticked;
nothing is sent without a tick; addresses never travel (the admin's win). The apps don't offer this (D-P12 keeps service
sign-ins on the web).

## 5. Workstreams

**Order.** Web: H1 → (H2 ∥ H3) → H4. iOS: I1 → (I2 ∥ I4) → I3. The two repos run side by side; I1 can start at once
(the contract is here). Merge order within a repo as listed; each later workstream merges the latest integration branch
before its final run. H4 and I2 each start with a short design note (screens, states, no production code) critiqued
by `magpie-design-critic` before building. A security review (§7) runs on the merged web half and on I1+I2 before
release.

### 5.W Web (`/Users/dr_ecs/Dev/magpie-web-player-dev`, branch `dev`, branches `ws/h<n>-<slug>`)

#### H1: the store (W670–W677)

**Owns:** `apps/server/src/hub/store/**` (new: `db.ts`, `migrations.ts`, `seal.ts`, `secretKey.ts`, `passwords.ts`,
`users.ts`, `invites.ts`, `credentials.ts`, `services.ts`, `userServices.ts`, `upstreamSessions.ts`, `settings.ts`,
`index.ts`), `apps/server/src/hub/limits.ts` (new, §4.7 verbatim), `apps/server/src/config.ts`,
`Dockerfile`, `compose.yaml`, `README.md` (the running-it paragraph), root `package.json` (`engines`), `scripts/docker-smoke.sh`,
`scripts/safety-pins/h1.mjs` + `h1.plants.mjs`.

**Behaviour.**
1. `config.ts` reads `MAGPIE_DATA_DIR` (default `/data`), `MAGPIE_SECRET` / `MAGPIE_SECRET_FILE` (≥ 32 characters, else
   boot stops: "MAGPIE_SECRET must be at least 32 characters"). Still no variable required (W10 holds).
2. `openHubStore(config, now)` → `{ state: "off" | "setup" | "ready" | "unavailable", store?: HubStore }`. `off` when the
   folder is missing or not writable; `unavailable` when the key check fails (log line: "Magpie's data folder was
   locked with another key. Set MAGPIE_SECRET to the key it was made with." — no key, path or value in it).
3. The `HubStore` interface H2 and H3 code against (H1 may add, never change, these):

```ts
interface HubStore {
  state(): "setup" | "ready";
  users: { createFirstAdmin(u: NewUser): User | "already_set_up";   // one BEGIN IMMEDIATE transaction (owner answer 5)
           create(u: NewUser): User; byId(id): User | null; byUsername(name): User | null; list(): User[];
           update(id, patch: { isAdmin?; lidarr?; slskd?; mustChangePassword? }): User; setPassword(id, hash, mustChange): void;
           remove(id): void; adminCount(): number };
  passwords: { hash(pw): Promise<string>; verify(pw, stored): Promise<boolean> };          // D-P4, queue + busy
  credentials: { issue(userId, kind, name): { id; token; libraryKey }; byToken(token): Credential | null;
                 forUser(userId): Credential[]; libraryKeys(userId): string[]; touch(id): void; revoke(id): void;
                 revokeAll(userId, except?: id): void };
  invites: { create(byUserId): { id; code; expiresAt }; check(code): boolean; consume(code): boolean; list(); cancel(id) };
  services: { get(kind): Service | null; getKey(kind): string | null; set(kind, address, key | null, unencryptedOk): Service;
              remove(kind): void };                                                         // instance per D-P15
  userServices: { get(userId, kind): { username; secret; state; lbUsername } | null; set(…): void; markRefused(userId, kind): void;
                  remove(userId, kind): void; states(userId): Record<Kind, State> };
  upstreamSessions: { get(userId, kind, instance): string | null; set(userId, kind, instance, value, expiresAt): void;
                      drop(userId, kind?): void };
  settings: { directSignIn(): boolean; setDirectSignIn(on): void };
}
```
   plus `createMemoryHubStore()` for H2/H3 tests (same interface, in memory, real seal with a test key).
4. Every secret column is sealed per D-P3 with its row and column as associated data; token columns are SHA-256;
   nothing in the store logs.
5. Dockerfile: `RUN mkdir -p /data && chown node:node /data`; still no `VOLUME`, still runs read-only (hub then `off`).
   compose.yaml: a named volume `magpie-data:/data` (Docker copies the image folder's owner on first use), the
   commented `MAGPIE_SECRET` line and a comment: "Keep this volume (and MAGPIE_SECRET, if you set one) when you replace
   the container: it holds Magpie's accounts." and "Set up a new Magpie server (open it and create the first account)
   before you make it reachable from the internet: until then, whoever opens it first becomes its admin." The same two
   sentences go in the web `README.md` (H1 owns that paragraph). `docker-smoke.sh` runs the image twice: read-only without a volume (info
   `off`) and with a volume (info `setup`, key file 0600 owned by `node`).

**Review focus (tests to pin):** `seal.test.ts`: `sealsAndOpensWithItsRowAndColumn`, `refusesASealMovedToAnotherRow`,
`refusesTheWrongKey`, `freshNonceEverySeal`; `secretKey.test.ts`: `makesKeyFileOnFirstStart0600`,
`magpieSecretOverridesTheFile`, `shortMagpieSecretStopsBoot`, `wrongKeyLeavesHubUnavailableAndTouchesNothing`,
`readOnlyFolderLeavesHubOff`; `passwords.test.ts`: `scryptAtOwaspMinimum`, `atMostTwoHashesAtOnceThenBusy`,
`verifyIsTimingSafe`; `db.test.ts`: `migratesFromEmpty`, `refusesANewerSchema`, `removingAUserRemovesEverythingOfTheirs`;
`users.test.ts`: `firstAdminOnlyOnceEvenWhenTwoCreateAtOnce` (two `createFirstAdmin` calls racing on one file: exactly
one admin, the other `already_set_up`), `usernamesAreCaseInsensitiveAndUnique`, `lastAdminCantBeRemovedOrDemoted`,
`newUsersHaveNeitherPermission`; `credentials.test.ts`: `tokenStoredOnlyAsItsHash`, `libraryKeySealed`,
`revokedTokenAndKeyStopAtOnce`, `browserSessionsEndAfter30IdleDays`, `lastSeenWrittenAtMostHourly`;
`invites.test.ts`: `worksOnceFor7Days`, `storedOnlyAsAHash`; `services.test.ts`:
`instanceChangesOnlyWithAddressOrKey`, `changingAServiceDropsItsUpstreamSessions`; `userServices.test.ts`:
`changingASignInDropsItsUpstreamSession`; pins `h1`: no unsealed secret column, no store value reaches `log.ts`.

#### H2: accounts, sessions and the hub API (W678–W689)

**Owns:** `apps/server/src/hub/api/**` (new: `principal.ts` (who is asking: cookie, bearer or library-key token),
`info.ts`, `setup.ts`, `join.ts`, `session.ts`, `devices.ts`, `me.ts`, `admin.ts`, `signInLimits.ts`, `errors.ts`,
`register.ts`), `apps/server/src/server.ts` (hook lines: register the hub API and H3's `registerHubProxy`, `/hub/`
reserved, `/hub/*` exempt from the access password, D-P16's `/px` and `/ext` rule), `apps/server/src/__tests__/harness.ts`,
`packages/core/src/hub/contract.ts` (zod schemas of §4.3–4.4) + `packages/core/src/hub/__fixtures__/**`,
`packages/core/src/index.ts` (export lines), `scripts/safety-pins/h2.mjs` + plants.

**Behaviour.** §4.1–4.4 exactly. Specifics:
1. `principal.ts` exports `resolvePrincipal(request, store, { allowLibraryKey: boolean })` → `{ user, credential } |
   refusal`, used by H3 too. Cookie principals on a non-GET also need `X-Magpie-Client: 1` and pass `isForeignWrite`.
2. Setup (owner answer 5): no code, from any address; `users.createFirstAdmin` decides in one transaction, so two
   creators at once can't both become admin (the second: 409 `already_set_up`); `POST setup` counts towards the
   sign-in limits per client address. The first user is admin with both permissions on. Once any user exists, `setup`
   is 409 and `info` says `ready`.
   3. Saving a service sign-in or server (D-P13) calls H3's `checkSignIn(kind, server, signIn)` / `checkServer(kind,
   address, key)` (→ `"working" | "unreachable" | "refused" | "not_that_server"`), injected so H2's tests use a fake.
   A public plain-http address needs `allowUnencrypted: true` (else 409 `unencrypted_needs_ok`).
4. Password change keeps the current browser signed in, signs out the user's other browsers, keeps devices; admin reset
   sets `mustChangePassword` and signs out nothing; removing a user or "Sign out everywhere" revokes all their credentials.
5. `me` carries each saved upstream username (§4.3, owner answer 7) from `userServices` (no store change).
6. Never in any answer: a password, key, token other than the one being issued, library key other than at device
   sign-in, sealed value or upstream session.

**Review focus:** `infoIsOpenAndSaysTheState`, `setupOnlyWhileNoUsers`, `setupNeedsNoCodeFromAnyAddress`,
`twoCreatorsAtOnceMakeOneAdmin` (two concurrent `POST setup`: one 201, one 409), `setupIsRateLimited`,
`firstUserIsAdminWithBothPermissions`, `signUpClosedOnceAnAccountExists`, `webSignInCookieHttpOnlyStrictSecureOnlyOnHttps`,
`deviceSignInGivesTokenAndLibraryKeyOnce`, `temporaryPasswordRefusesAppsAndRestrictsWeb`,
`signInLimitedPerClientAndPerUsername`, `cookieWritesNeedMagpieClientAndSameOrigin`, `meSaysEachServiceState`,
`meCarriesUpstreamUsernamesNeverPasswords`, `adminRoutesRefuseOthers`, `inviteMakesOneAccountOnce`, `passwordChangeSignsOutOtherBrowsersOnly`,
`removingAUserSignsOutTheirDevices`, `savingASignInChecksItFirst`, `noSecretInAnyAnswer` (every answer of the suite
scanned for every secret the test planted), `directSignInOffClosesPx`, `hubRoutesSkipTheAccessPassword`,
`everyHubRouteIs503WhenOff`, `everyFixtureParsesAndMatchesAnAnswer`.

#### H3: the credential-injecting proxy, hub ext, and the browser door (W690–W701)

**Owns:** `apps/server/src/hub/proxy/**` (new: `hubProxy.ts` (`registerHubProxy`), `inject.ts`, `emulatedSignIns.ts`,
`upstreamSessions.ts` (logic; storage is H1's), `subsonicTokens.ts`, `deviceCalls.ts`, `inferShape.ts`, `checks.ts`
(`checkServer`, `checkSignIn`), `hubExt.ts`, `hubArt.ts` (D-P22), `__tests__/hubHarness.ts`, `__fixtures__/ios-calls.json`,
`__fixtures__/outsideArtHosts.json`),
`apps/server/src/proxy.ts`, `apps/server/src/upstream.ts`, `apps/server/src/ext.ts`, `apps/server/src/extCheck.ts`
(hook lines and exports only: reuse `AgentCache`, `sendUpstream`, `relayAnswer`, the ext tables),
`packages/core/src/guard/url.ts`, `packages/core/src/clients/listenbrainz/client.ts`, `apps/web/src/net/http.ts`,
`scripts/safety-pins/h3.mjs` + plants.

**Behaviour.** §4.2 and §4.5 exactly. Specifics:
1. Pipeline per request: rate (shared `WindowCounter`), `sameOriginRefusal`, kind known, `resolvePrincipal` (library key
   only on §4.2's media reads), service set (`not_set_up`), permission (`not_permitted`), user sign-in saved
   (`service_sign_in_needed`), `checkProxyRequest` on the stripped request or a device-only row (`deviceCalls.ts`), the
   shape rule (D-P7), `vetHost` on the admin address (D-P8), send with injection, relay under W13–W16 (Range,
   streaming, 10-minute song idle, `octetStream` for stream and download).
2. Upstream sessions per D-P14; the refreshed Navidrome JWT is stored, never relayed.
3. `url.ts`: `proxyUrl(kind, hubBase(kind), …)` → `/hub/<kind>/…` where `hubBase(kind)` is the marker
   `magpie-hub:<kind>`; `extUrl(svc, path, query, { hub: true })` → `/hub/ext/<svc>/…`. The ListenBrainz client takes
   `{ viaHub: true }` to use it.
4. `http.ts`: the guard check and W407's rule read `/hub/<kind>/…` exactly as `/px/<kind>/<base>/…`
   (`reachesLidarrOrSlskd` true for `/hub/lidarr` and `/hub/slskd` read the widest way); `/hub/api/**` is a plain own-origin call.
5. `checks.ts` for H2: Navidrome `rest/ping` with the given sign-in (Subsonic answer, 40 = refused); Aurral
   `api/health` then `api/auth/login`; AudioMuse-AI sign-in then the probe; Lidarr `system/status` with the key; slskd
   `transfers/downloads` with the key (the apps' own test reads); ListenBrainz `validate-token`.
6. Logs: kind `hub:<kind>`, rule, status, bytes, ms; never user, path, query, header or body (for art: never the URL
   or its host).
7. `hubArt.ts`: D-P22 exactly. Its own address check (public only, its own deny-list on top of `vetHost`'s, the
   connection pinned per hop), its own redirect loop (`maxRedirections: 0` on each send; the hub follows by hand, at most
   5, each `Location` resolved against the hop, re-parsed and re-checked from scratch), image types by header and magic
   bytes, the 2 MB cap while streaming. The host list is `outsideArtHosts.json` plus the fixed archive hosts; the
   refused-media-host check runs before the list. H3 confirms the seed hosts against the dev stack's Lidarr artist and
   album lookups (read-only, 127.0.0.1) and records what it found as a decision.

**Review focus:** `stripsEveryClientCredential`, `navidromeRestSignedWithAFreshSaltEachTime`,
`refreshedJwtKeptAndNeverRelayed`, `emulatedNavidromeSignInGivesTheLibraryKeyToken`,
`libraryKeyTokenOnlyOnMediaReadsAndOnlyWithoutBearerOrCookie`, `revokedDeviceLibraryKeyRefusedAtOnce`,
`aurralLogoutNeverReachesAurral`, `aurralTokenSealedAndReusedAfterRestart`, `aurralBacksOffAfter429`,
`audioMuseSignInAnswersBothWays`, `audioMuseSignsInAgainOnceOn401`, `lidarrAndSlskdOnlyWithPermission`,
`appWritesInferTheirShapeBrowserWritesNameIt`, `everyIosCallIsAccepted` (ios-calls.json), `nothingOffTheTablesIsSent`,
`rangeAndStreamsPassThrough`, `upstreamRefusalIs401ServiceSignInRefused`, `listenBrainzTokenGoesOnlyToListenBrainz`,
`hubMusicBrainzSharesTheServerQueue`, `adminAddressesVettedLikePx`,
`artServesCoverArtArchiveThroughItsArchiveRedirect`, `artRefusesAHostOffTheList`, `artRefusesARedirectOffTheList`,
`artRefusesARedirectToAPrivateAddress`, `artRefusesPrivateAndTailscaleAddressesEvenOnListedNames`,
`artRefusesDeezerAndAppleHostsEvenIfListed`, `artRefusesNonImagesByTypeAndMagicBytes`, `artStopsPast2MB`,
`artStopsPast5Redirects`, `artSendsNoCredentialOrCookie`, `artNeedsAMagpieSession`, `artNeverLogsTheUrl`, `noSecretInLogLines`, `newInstanceDropsSessions`;
web: `httpRefusesHubLidarrAndSlskdWritesOutsideTheGateSender`, `browserGuardChecksHubPaths`,
`proxyUrlBuildsHubPathsForTheMarker`.

#### H4: the web app — choice, accounts, admin, and hub mode (W702–W713)

**Owns:** `apps/web/src/features/hub/**` (new: `ChoicePage`, `HubSignInPage`, `FirstAccountPage`, `JoinPage`,
`NewPasswordPage`, `AccountPage`, `AdminServersPage`, `AdminPeoplePage`, `AdminSettingsPage`, `copy.ts`, `api.ts`),
`apps/web/src/data/hubSession.ts` (new), hook lines in `apps/web/src/data/session.ts`, `apps/web/src/app/{wiring.ts,
boot.tsx, pages.tsx, Nav.tsx, idleLock.ts}`, `apps/web/src/features/connect/{ConnectPage.tsx, copy.ts}`,
`apps/web/src/features/accounts/**`, `apps/web/src/sw/**`, `e2e/hub/**` (new), `scripts/safety-pins/h4.mjs` + plants;
for the move: `apps/web/src/features/hub/move/**` (new), the scope hook in `packages/core/src/lidarr/gate.ts`, and
`apps/web/src/data/{accounts.ts, scope.ts}` hook lines.

**Behaviour.**
1. Boot reads `/hub/api/info`. `off` → today's app exactly. `setup` → Choice offers "Create the first account" (and
   "Sign in as before" when `directSignIn`). `ready` → Choice offers both (or only the Magpie account when
   `directSignIn` is false). A valid `magpie_hub` cookie (`GET /hub/api/me` 200) skips Choice into hub mode.
2. Hub mode builds the same clients as today in `hubSession.ts` with `hubBase(kind)` and §4.5's placeholders, only for
   services whose state is `ready`; everything else follows the four-setup rules (hidden or explained). The vault
   holds nothing; the passphrase lock is hidden with "Your sign-ins are kept on your Magpie server, not in this
   browser." Account scopes: `hub|<origin>|<username>|<navidrome instance>`; Lidarr and slskd scopes include their
   instance (D-P15). The Lidarr gate, ledger and writer lease are unchanged and per browser.
3. Settings › Your Magpie account (everyone) and Settings › Magpie server (admins): §6's words, `AccountPage` lists
   service sign-ins only for services the admin has set. Invite links: on http (no async clipboard) the link shows in a
   read-only field with "Select the link and copy it."
4. **Moving (§4.9).** Settings › This browser › Move to a Magpie account: sign in, prove (D-P24 with samples from the
   queue, played lately and the match snapshot), then hub mode adopts the old account scope (stored on the hub-mode
   account record) so themes, fonts, Home templates, library choice, queue, played lately and the artwork cache stay;
   the Lidarr ledger is carried by D-P25 with an `instanceScope` override on the gate's scope (`packages/core/src/lidarr/
   gate.ts` 221: hook line, owned by H4); slskd per D-P26. Then the sign-in copy offer (§4.9, unticked). Back: "Sign in
   as before" with the saved server keeps everything (W490).
5. A 401 `signed_out` anywhere returns to Choice with "You've been signed out. Sign in again to carry on." The service
   worker never caches `/hub/**`.

**Review focus:** `choiceShowsBothWhenDirectSignInOn`, `onlyTheMagpieAccountWhenOff`, `noChoiceWhenHubOff`,
`firstAccountAsksForTheCodeOnlyWhenNeeded`, `joinWithAnInvite`, `expiredInviteSaysSo`,
`serviceSignInSaysNothingChangesThere`, `adminServerTestAndSaveEveryResult`, `unencryptedAddressNeedsAnOk`,
`peopleLastAdminGuard`, `newPeopleStartWithoutLidarrOrSlskd`, `devicesListAndSignOut`,
`hubModeSendsOnlyToHubAndAppAssets` (Playwright: no `/px` request at all), `hubModeHidesTheVaultLock`,
`signedOutReturnsToChoice`, `swNeverCachesHub`,
`moveKeepsThemesHomeTemplatesQueueAndPlayedLately`, `moveNeedsTheSameLibrary`, `moveCarriesTheLedgerOnlyOnProof`,
`copySignInsSendsOnlyTickedOnesAndNeverAddresses`, `backToSignInAsBeforeKeepsEverything`, plain-http project `hubSignInWorksOnHttpWithTheWarning`, axe on every
new page, the five viewports.

### 5.I iOS / tvOS (`/Users/dr_ecs/Dev/magpie`, branch `v0.0.1-custom`)

#### I1: HubKit, configurable outside bases, fixtures (D650–D657)

**Owns:** `Packages/MagpieKit/Package.swift` (target `HubKit` on `MagpieCore` only; test target `HubKitTests`),
`Packages/MagpieKit/Sources/HubKit/**` (new: `HubContract.swift`, `HubClient.swift`, `HubTransport.swift`,
`HubPlaceholders.swift`, `HubError.swift`), `Packages/MagpieKit/Sources/MagpieTestSupport/StubHub.swift` (new),
`Packages/MagpieKit/Sources/MagpieCore/Redactor.swift`, `Packages/MagpieKit/Sources/MagpieCore/LrcLib.swift`,
`Packages/MagpieKit/Sources/ListenBrainzKit/{ListenBrainzClient.swift, ListenBrainzClient+Submit.swift,
MusicBrainzClient.swift}`, `Packages/MagpieKit/Sources/NavidromeKit/LibraryArtOrigin.swift` (only if item 6 needs it),
`Packages/MagpieKit/Tests/HubKitTests/**` (incl. `Fixtures/` and `HubIT.swift`), the base tests in
`ListenBrainzKitTests`/`MagpieCoreTests` (new files), `project.yml` (HubKit in the app and TV targets' dependencies),
`scripts/check-writes.sh`, `scripts/check-writes-selftest.sh`, `dev/hub/start.sh` (new).

**Behaviour.**
0. **Contract change after I1 started (owner answer 7):** `HubMe`'s navidrome, aurral and audiomuse entries gain an
   optional `username` (≤ 256), read in the bounded decoder; the shared fixtures change with it.
1. `HubClient(base:transport:)`: `info()` (always first; nothing else is sent until it answers `"magpie":"hub"` with
   `api` 1), `signIn(username:password:deviceName:deviceKind:)` → `HubDeviceCredential {deviceId, deviceToken,
   libraryKey}` + `HubMe`, `me()`, `signOut()`. Bounded decoders (64 KiB answers, names ≤ 256, unknown enum values read as
   `notSetUp`), `HubError` per §4.4 (`.signedOut`, `.wrongSignIn`, `.passwordChangeRequired`, `.setupNeeded`,
   `.hubOff`, `.unavailable`, `.notMagpie`, `.newerServer` for `api` > 1, `.busy(retryAfter:)`, `.misdirected` for a 421
   with the refusal header, `.transport(…)`). Non-GETs carry `X-Magpie-Client: 1`; pinned in check-writes as
   `// G1 allowlist: hub sign-in` and `// G1 allowlist: hub sign-out`, with plants.
2. `HubTransport: HTTPTransport` around any transport, holding an optional `HubCredential {base, token}` (lock-guarded,
   settable at runtime because `AppModel.transport` is fixed at init). Inactive: passes everything through untouched.
   Active: a request to the hub's origin (scheme, host, port) loses `Authorization`, `Cookie`, `X-Api-Key`/`X-API-Key`,
   `X-ND-Authorization` and gains `Authorization: Bearer <token>` and, on non-GETs, `X-Magpie-Client: 1`; a request to any
   other origin throws `HubError.offHub` (nothing sent). An answer with `X-Magpie-Hub-Error: signed_out` calls
   `onSignedOut` once per credential.
3. `HubPlaceholders`: §4.5's constants and the per-instance Lidarr/slskd keys.
4. `ListenBrainzClient`, `MusicBrainzClient` and `LrcLib` take an optional base (default today's hosts, so direct mode
   is byte for byte unchanged); with a hub base they use `<hub>/hub/ext/{listenbrainz,labs,musicbrainz,lrclib}/…`.
5. `Redactor` masks `mgp[dsli]_[A-Za-z0-9_-]{43}` in URLs, headers and text.
6. **Aurral library artist pictures** (`rest/artistImage?id&sig`, D374) through the hub need hub auth: find how the app
   loads them; if through `transport`, nothing changes; if by URL, `LibraryArtOrigin` appends the session's `u,t,s` when
   the endpoint is a hub's (I1 decides which, records it as a decision).
7. `StubHub` (MagpieTestSupport): answers §4 in process from the shared fixtures, emulates the three sign-ins, checks
   the bearer and library-key tokens, and forwards `/hub/<kind>/…` to the existing stubs (`MockTransport`,
   `StubAurral`, `StubAudioMuse`, `FakeSlskd`) after stripping, recording what each was sent.
8. `ios-calls.json` per §4.8, and `dev/hub/start.sh`: starts the sibling web repo's server on 127.0.0.1 with
   `NODE_ENV=development`, `MAGPIE_ALLOW_LOOPBACK=1`, a throwaway `MAGPIE_DATA_DIR` under `dev/.hub-data` (git-ignored)
   and the dev stack's Navidrome and Lidarr as its servers; `HubIT` (only with `MAGPIE_IT=1`, refusing anything but
   127.0.0.1) signs in, reads the library, HEADs a stream URL with a Range, reads Lidarr's status, signs the device out
   and sees `signedOut`.

**Review focus:** `HubContractTests.readsUpstreamUsernames`, `HubContractTests.decodesEveryFixture`, `.refusesOversizeAndOddAnswers`, `.everyErrorCodeMaps`;
`HubClientTests.infoBeforeAnyPassword`, `.signInGivesTheDeviceCredential`, `.newerServerSaysSo`,
`.misdirectedHostSaysSo`; `HubTransportTests.stripsClientCredentialsAndAddsBearer`, `.refusesOffHubURLsWhileActive`,
`.passesThroughWhileInactive`, `.signedOutCalledOncePerCredential`, `.writesCarryMagpieClient`;
`HubPlaceholderTests.lidarrScopeChangesWithItsInstance`, `.slskdScopeChangesWithItsInstance`;
`HubCompatibilityTests.navidromeClientUnchangedThroughStubHub` (stream URL carries the library-key token, no password,
no `p`, no `apiKey`), `.aurralClientUnchangedThroughStubHub`, `.audioMuseClientUnchangedThroughStubHub`,
`.aurralLibraryFlavourWithTheLibraryKey` (D370 holds); `OutsideBaseTests.listenBrainzApiLabsAndSubmitUseTheHubBase`,
`.musicBrainzAndLrcLibUseTheHubBase`, `.defaultsUnchanged`; `RedactorTests.masksMagpieTokens`;
`IOSCallsFixtureTests.everyTableEntryIsListed`; check-writes and its self-test green.

#### I2: signing in to a Magpie server on iPhone and iPad, and running through it (D658–D667)

**Owns:** `Packages/MagpieKit/Sources/MagpieCore/OutsideArt.swift` and
`Packages/MagpieKit/Sources/MagpieCore/Resources/outsideArtHosts.json` (new; package resource line in `Package.swift`
added by I1 at I2's request, or by the controller), `Packages/MagpieKit/Tests/MagpieCoreTests/OutsideArtHub*Tests.swift`,
`App/Hub/**` (new: `HubConnectionStore.swift`, `AppModel+Hub.swift`, `AppModel+HubServices.swift`,
`AppModel+HubConsent.swift`, `HubSignInForm.swift`, `HubCopy.swift`, `HubSignedOutNotice.swift`), hook lines in
`App/AppModel.swift`, `App/Screens/Connect/{FirstRunChoice.swift, ConnectView.swift}`, `App/AppModel+Discover.swift`,
`App/AppModel+LibrarySource.swift`, `App/AppModel+AudioMuse.swift`, `App/AppModel+Slskd.swift`,
`App/AppModel+Requests.swift`, `App/AppModel+MadeForYou.swift`, `App/AppModel+PlayTopSongs.swift`,
`App/AppModel+LidarrTopSongs.swift`, `App/AppModel+TopSongs.swift`, `App/AppModel+CombinedSearch.swift`,
`App/AppModel+Lyrics.swift`, `App/Accounts/SignInSharing.swift`, `Tests/MagpieTests/Hub*Tests.swift`,
`Tests/MagpieUITests/HubSignInUITests.swift`; for the move (§4.9, D690–D694): `App/Hub/{AppModel+HubMove.swift,
HubMoveProof.swift, HubCarried.swift}` (new), hook lines in `App/AppModel+Finds.swift` (`navidromeScope`),
`App/AppModel+AurralFeeds.swift`, `App/AppModel+Requests.swift`, `App/AppModel+Scrobbling.swift`, and the
`instanceScope` override in `Packages/MagpieKit/Sources/LidarrKit/{WriteGate.swift, LidarrClient.swift}` (a gate file:
no new write, `check-writes.sh` stays green; security review looks at it), `Tests/MagpieTests/HubMove*Tests.swift`,
`Packages/MagpieKit/Tests/LidarrKitTests/InstanceScopeOverrideTests.swift`.

**Behaviour.**
1. "Where's your music?" gains a third row, **Magpie server** (§6), symbol `person.2.badge.key` (fallback
   `key.horizontal`), identifier `first-run-hub`. Its form: address, username, password, Sign in. Address rules and
   consent exactly as Navidrome's (`ServerAddress.check`, ATS pre-check D30, "This address isn't encrypted." for public
   plain http, consent key per address with the secret name `hubPassword`, D74/D460); the password is sent only after
   `info()` proves the address. Device name `UIDevice.current.name`, kind `iphone`/`ipad`.
2. `HubConnectionStore`: one Keychain item `hub.connection` {base, username, deviceId, deviceToken, libraryKey},
   **this device only** (never in `SignInSharing.signInKeys`, D-P11), bounded decode, cleared by Sign out.
3. `AppModel.transport` becomes `GatedTransport(HubTransport(inner))` (hook line); the probe transport, the Aurral open
   transport and the LRCLIB transport get the same wrapper when built in hub mode. In hub mode the app builds its
   connections from `HubMe`: Navidrome session with endpoint `<hub>/hub/navidrome` and credentials (Magpie username,
   library key); or, with Navidrome `not_set_up` and Aurral set, the Aurral library flavour per §4.5; Aurral, Lidarr,
   slskd, AudioMuse-AI and ListenBrainz connections synthesized from §4.5's placeholders for `ready` services only;
   none of them written to their Keychain stores. One factory `makeListenBrainzClient(token:)` replaces the six
   `ListenBrainzClient(transport:token:…)` call sites. Outside pictures through the hub (owner answer 6, D-P22):
   `OutsideArt` gains a hub route; in hub mode the URL it would have fetched (after today's `isAllowed` /
   `isAllowedLidarrCover` checks, which stay) is sent as `GET <hub>/hub/ext/art/<base64url(url)>` through the
   hub-wrapped transport instead of `OutsideArtTransport`; the phone follows no redirect and resolves no outside host
   itself; a host not on `outsideArtHosts.json` (or the archive hosts) isn't asked for and shows the placeholder;
   decoding keeps its caps (2 MB, types, 8,000 px). Direct mode is unchanged.
4. `me()` at launch, on coming to the front (at most once a minute) and after any `not_set_up`, `not_permitted`,
   `service_sign_in_needed` or `service_sign_in_refused` answer; services appear and disappear by the four-setup rules.
   A new Navidrome or Aurral `instance` is a library switch (the existing journal); a new Lidarr or slskd instance
   changes the placeholder key and so the ledger scope (D-P15). "Allow Magpie to change Lidarr" and slskd's switch start
   off on this device, as today.
5. `signed_out` (from `HubTransport` or `me()`): playback stops, the token and library key are forgotten (address and
   username kept for the form), the sign-in shows with §6's notice. Sign out: `signOut()` best effort, then today's
   sign-out.
6. **The move (§4.9).** `moveToHub(address:username:password:)` → `.moved(carriedLidarr: Bool)`, `.notTheSame`,
   `.couldntCheck`, `.busy`; `startFreshWithHub()`, `signInDirectlyInstead()`, `forgetEarlierSignIns()`,
   `hasEarlierSignIns`. In Magpie server mode `navidromeScope`, `artworkScope`, the Aurral feed scope and account key
   return `carried` values when present; the Lidarr client gets the carried `instanceScope` only while `me`'s Lidarr
   instance equals the recorded one. `scrobbleQueueBelongs(to:)` sees the carried scope, so the queue stays; the
   ListenBrainz rule of D-P27 applies. Downloads in progress are re-queued with Magpie server URLs.
7. Exposed for I3 (I2 produces, I3 consumes):

```swift
struct HubMode: Equatable, Sendable {           // App/Hub/AppModel+Hub.swift
    let address: URL; let username: String; let isAdmin: Bool
    let services: [HubServiceKind: HubServiceState]   // HubKit types
}
extension AppModel {
    var hubMode: HubMode? { get }               // nil when signed in directly
    var hubAccountPage: URL? { get }            // <hub>/settings/magpie-account
    func signOutOfHub() async
    var hasEarlierSignIns: Bool { get }                      // owner answer 7
    func moveToHub(address: URL, username: String, password: String) async -> HubMoveResult
    func startFreshWithHub() async; func signInDirectlyInstead() async; func forgetEarlierSignIns()
}
```

**Review focus:** `HubSignInTests.firstRunOffersMagpieServer`, `.passwordSentOnlyAfterInfo`,
`.plainHttpPublicAsksFirst`, `.wrongSignInSaysSo`, `.setupNeededSaysSo`, `.temporaryPasswordOpensTheServerPage`,
`.misdirectedSaysSo`; `HubConnectionStoreTests.thisDeviceOnly`, `.boundedDecode`, `.clearedBySignOut`;
`HubModeWiringTests.buildsOnlyReadyServices`, `.aurralLibraryWhenNoNavidrome`, `.newInstanceIsANewLibrary`,
`.newLidarrInstanceNewLedgerScope`, `.signedOutReturnsToSignIn`, `.allowChangesStillOffByDefault`,
`.mainTransportRefusesOffHubURLs`;
`OutsideArtHubTests.coversAndArtistPicturesGoThroughTheHub`, `.offListHostShowsThePlaceholderAndSendsNothing`,
`.noOutsideHostContactedInHubMode`, `.directModeUnchanged`, `.hostTableMatchesTheWebCopy`; `HubTransportCoverageTests.everyHubBoundTransportIsWrapped`;
`HubSignInUITests.signsInAgainstStubHub` (the UI-test launch argument wires `StubHub`);
move: `HubMoveTests.keepsDownloadsCatalogueHomeFindsAndQueue` (every per-account key and folder still read after the
move, the scrobble queue not cleared), `.neverRunsSignOut`, `.usernameAloneIsNotProof`, `.sampleMismatchCarriesNothing`,
`.couldntCheckChangesNothing`, `.startFreshLeavesOldDataUntouched`, `.waitsWhileAWriteIsInFlight`,
`.aurralCarriedOnlyForTheSameUserId`, `.signInDirectlyInsteadFindsEverything`, `.directSignInsKeptUntilForgotten`,
`.hubSignOutClearsAsToday`, `.listenBrainzQueueOnlyToTheSameUser`, `.deviceSettingsUntouched`;
`HubMoveLidarrTests.ledgerCarriedOnlyWhenEveryEntryMatches`, `.oneMismatchCarriesNothing`,
`.overrideDroppedWhenTheInstanceChanges`, `.emptyLedgerNeedsTheFindsRoot`, `.notCarriedMeansEmptyLedgerAndSwitchOff`,
`.slskdNeverCarried`; `InstanceScopeOverrideTests.confinementUsesTheOverride`, `.noOverrideIsByteForByteToday`.

#### I3: Settings in Magpie server mode (D668–D674)

**Owns:** edits to `App/Screens/Settings/{SettingsView, SettingsSummaries, AccountSettingsView, AurralSettingsView,
ConnectLidarrView, SlskdSettingsView, AudioMuseSettingsView, ScrobblingSettingsView, LibrarySourceSection,
NavidromeBesideAurralOnly, FinishSettingUpView}.swift`, new `App/Screens/Settings/{MagpieServerSettingsView.swift,
HubServiceStatusRow.swift}`, `App/Accounts/SignInSharingSection.swift`, `Tests/MagpieTests/HubSettings*Tests.swift`,
`Tests/MagpieUITests/HubSettingsUITests.swift`.

**Behaviour.** In hub mode (`model.hubMode != nil`): Accounts & Servers shows **Magpie server** first, then a row for
each service whose state isn't `not_set_up` (the Magpie server page lists the rest: "Not set up on your Magpie server:
…"). Each service page hides its sign-in form and Disconnect, shows the state line (text + symbol, §6) and, for
`needs_sign_in` and `sign_in_refused`, **Open Magpie server** (opens `hubAccountPage` in Safari); per-device settings
stay (Allow changes, Finds set-up, monitoring, Keep playing, smart playlist length, Count plays). Sign-in sharing is
replaced by its one line. "Finish setting up" never asks for a sign-in the hub holds. **Moving (§4.9):** direct mode
gets the **Move to a Magpie server** row at the foot of Accounts & Servers (its sheet reuses I2's form and shows each
outcome in §6's words); the Magpie server page gets **Sign in directly instead** and **Forget earlier sign-ins** while
`hasEarlierSignIns`, and the sign-out confirmation of §6. Amends D73, D216, D607 (seven
rows at most).

**Review focus:** `HubSettingsTests.everyStateHasWordsAndASymbol`, `.formsHiddenInHubMode`,
`.notSetUpRowsHiddenAndListed`, `.magpieServerRowFirst`, `.signInSharingReplacedByItsLine`,
`.finishSettingUpAsksNothingTheHubHolds`; `AccountsAndServersFitTests.sevenRowsFitASmallPhoneInHubMode` (375 × 667,
D216's rule); `HubSettingsUITests.signOutOfMagpieServer`; `HubMoveSettingsTests.moveRowOnlyInDirectMode`,
`.everyOutcomeHasItsWords`, `.backRowsOnlyWithEarlierSignIns`; `HubMoveUITests.moveAndBackKeepADownload` (StubHub).

#### I4: Apple TV (D675–D681)

**Owns:** `TV/Hub/**` (new: `TVHubStore.swift`, `TVHubSignIn.swift`, `TVModel+Hub.swift`), hook lines in
`TV/Setup/{TVSignInView.swift, TVWelcomeView.swift}`, `TV/TVModel.swift`, `TV/TVSessionStore.swift`,
`TV/TVSettingsModel.swift`, `TV/Screens/Settings/**`, `TV/Aurral/TVAurral.swift`,
`Packages/MagpieKit/Sources/TVCore/Session/**`, `Packages/MagpieKit/Tests/TVCoreTests/TVHub*Tests.swift`,
`Tests/MagpieTVTests/TVHub*Tests.swift`, `Tests/MagpieTVUITests/TVHubSignInUITests.swift`, `scripts/check-release.sh`.

**Behaviour.** The TV's source picker gains **Magpie server** (typed sign-in, D-P19; same address rules and consent as
D460; device kind `tv`). The TV's own Keychain item, never shared. In hub mode the TV builds its library (Navidrome or
the Aurral library flavour) and Aurral Discover from `HubMe` through `HubTransport`; nothing else (PD10 holds;
`check-release.sh` keeps `tv_forbidden_modules` and expects `HubKit` allowed). Settings shows "Magpie server" with
"Signed in as jordan" and Sign out; a service the TV needs that isn't ready says "Set this up on your Magpie server."
`signed_out` returns to Welcome with §6's notice. **Moving (§4.9):** TV Settings offers **Move to a Magpie server**
and, after it, **Sign in directly instead**; the TV's per-library keys are adopted the same way after the D-P24 proof
(samples from its recently played), and it has no ledger to carry.

**Review focus:** `TVHubSignInTests.offersMagpieServer`, `.passwordOnlyAfterInfo`, `.plainHttpPublicAsksFirst`;
`TVHubModeTests.libraryThroughTheHub`, `.aurralLibraryWhenNoNavidrome`, `.signedOutReturnsToWelcome`,
`.noWriterLinked` (check-release); `TVHubMoveTests.keepsTheTVsSettingsAndRecentlyPlayed`,
`.notTheSameStartsFresh`, `.backToDirectKeepsEverything`; `TVHubSignInUITests.signsInAgainstStubHub`.

### Decision ranges

| | iOS/tvOS | Web |
|---|---|---|
| Plan (§3.1), logged at acceptance as grouped rows (below) | D640–D649 | W660–W669 |
| I1 / H1 | D650–D657 | W670–W677 |
| I2 / H2 | D658–D667 | W678–W689 |
| I3 / H3 | D668–D674 | W690–W701 |
| I4 / H4 | D675–D681 | W702–W713 |
| Security fix pass (S43) | D682–D689 | W714–W721 |
| Moving (§4.9) overflow for I2 / H4 | D690–D694 | W722–W726 |
| Spare (fix rounds, release) | D695–D699 | W727–W729 |

Plan rows, grouped (same numbers in both repos' order, D/W): 640/660 storage and keys (D-P1–D-P4); 641/661 credentials
(D-P5, D-P11, D-P21); 642/662 emulated sign-ins and shapes (D-P6, D-P7); 643/663 addresses, ext and pictures (D-P8,
D-P18, D-P22); 644/664 permissions (D-P9); 645/665 one mode and moving (D-P10, D-P23, D-P28); 646/666 service sign-ins
(D-P12, D-P13, D-P20); 647/667 upstream sessions, instances and carried ledgers (D-P14, D-P15, D-P25, D-P26); 648/668
direct sign-in switch, access password, kept sign-ins (D-P16, D-P17, D-P27); 649/669 TV and the proof (D-P19, D-P24).

## 6. Copy (final wording)

**Web, first screen.** Heading "Welcome to Magpie". Buttons, each with its line beneath:
- "Sign in with your Magpie account" — "Your music is already set up for you here."
- "Create the first account" (state `setup`) — "The first account looks after this Magpie server: where your music
  lives, and who can use it."
- "Sign in to your music yourself" — "This browser keeps your sign-ins, as before."

**Sign-in (web and apps).** Heading "Sign in to Magpie" (apps: "Sign in to your Magpie server"); fields "Address" (apps
only, placeholder `https://music.example`), "Username", "Password"; button "Sign in". Apps' footer: "Your Magpie server
keeps the sign-ins for your music, so you don't enter them here."
Errors: "That username and password didn't work." · "Too many tries. Wait a minute, then try again." · "That address
isn't a Magpie server. Check it and try again." · "This Magpie doesn't have accounts turned on. Whoever runs it can
turn them on." · "This Magpie server has no accounts yet. Open it in a browser to create the first one." · "Choose a new
password on your Magpie server first, then sign in here." with **Open Magpie server** · "This Magpie server is newer
than this app. Update Magpie, then sign in." · "This Magpie server doesn't answer to that address. Whoever runs it can
add it." · "Magpie's server can't open its accounts right now. Whoever runs it can check its data folder." Unreachable
addresses use today's Connect lines.
Signed out by the server: "Your Magpie server signed this iPhone out. Sign in again to carry on." ("this iPad", "this
Apple TV"; web: "You've been signed out. Sign in again to carry on.")

**First account (web).** "Create the first account"; "Username", "Password", "Password again"; button "Create
account"; lines "This account can change where your music lives and who can use Magpie." and "Set Magpie up before
you make it reachable from the internet: until the first account exists, anyone who opens it can create it." Errors: "Those passwords
don't match." · "Use at least 8 characters." · "That username is taken." · "Use letters, numbers, dots, dashes or
underscores." · "Someone has just created the first account. Sign in instead."

**Invite (web).** "You're invited to Magpie" · "Choose a username and password." · "Create account" · expired: "This
invite has expired or has been used. Ask for a new one."

**New password (web).** "Choose a new password" · "New password", "New password again" · "Save".

**Your Magpie account (web Settings).**
- Section "Your music": one block per service the admin has set (Navidrome, Aurral, AudioMuse-AI: "Username",
  "Password", "Save"; ListenBrainz: "ListenBrainz token", "Save"). Under each: "This only changes what Magpie uses to
  sign in for you. Your password on Navidrome stays as it is." (service named; ListenBrainz: "…Your token on
  ListenBrainz stays as it is."). Results: "Saved and working." · "That didn't work there. Nothing was saved." ·
  "Saved. Magpie couldn't reach it to check just now." · "Forget this sign-in" (confirm "Forget your Navidrome sign-in?
  Magpie stops playing your library until you add it again.").
- Section "Your password": "Current password", "New password", "New password again", "Change password"; "Password
  changed. Other browsers will ask you to sign in again."
- Section "Your devices": each row name, kind as text with its icon, "Signed in 12 December", "Last used today",
  "Sign out" (confirm "Sign out iPhone? It will need to sign in again."); the current browser "This browser".
- "Sign out".

**Magpie server (web Settings, admins).**
- "Your music servers" with the line "Everyone reaches these through Magpie, so they don't need to be open to the
  internet." Rows: Navidrome, Aurral, AudioMuse-AI ("Address"); Lidarr, Soulseek (slskd) ("Address", "API key").
  "Test and save", "Remove". Results: "Saved. It answered." · "That address answered, but not as Navidrome. Nothing was
  saved." · "That API key didn't work. Nothing was saved." · "Saved. Magpie couldn't reach it just now." · "Magpie
  isn't allowed to reach that address." · unencrypted: "This address isn't encrypted. Sign-ins would cross the internet
  unencrypted between Magpie and it." with "Save anyway".
- "People": "Add a person" (Username, Temporary password; "They'll choose their own password when they first sign
  in."), "Make an invite link" ("Anyone with this link can make one account. It works once, for 7 days." / on http:
  "Select the link and copy it."). Per person: badges as text with icons "Admin", "Lidarr", "slskd"; switches "Admin",
  "Can bring in music with Lidarr", "Can manage downloads with slskd"; "Reset password", "Sign out everywhere",
  "Remove" (confirm "Remove sam? Their sign-ins and devices are forgotten. Nothing in your music changes."). Guard:
  "There must be at least one admin."
- "Invites": "Expires 25 December", "Cancel".
- "Settings": switch "Let people sign in to their music themselves" — "When this is off, everyone uses a Magpie
  account."
- Footer: "Magpie keeps its accounts in its data folder. Keep the folder, and its key, when you replace the container."

**Apps, Magpie server mode.** First-run row: "Magpie server" — "Sign in once and your music is ready." Settings row
"Magpie server" — value "Signed in as jordan"; page: "Address", "Signed in as", line "Your Magpie server keeps the
sign-ins for your music. Change them there.", **Open Magpie server**, **Sign out** (confirm "Sign out of your Magpie
server? Magpie forgets this device's sign-in."). Service state lines (text + symbol): ready "Through your Magpie server"
(`checkmark.circle`); needs_sign_in "Add your sign-in on your Magpie server" (`person.crop.circle.badge.exclamationmark`);
sign_in_refused "Your Magpie server couldn't sign in. Update it there." (`exclamationmark.triangle`); not_permitted "Not
turned on for you. Ask whoever runs your Magpie server." (`lock`); not set up (Magpie server page) "Not set up on your
Magpie server: AudioMuse-AI, Soulseek (slskd)." Sign-in sharing's line: "Each device signs in to your Magpie server
itself." TV: "Set this up on your Magpie server."

**Moving (apps; "this iPad", "this Apple TV"; web says "this browser").**
- Row: **Move to a Magpie server** — "Keep your settings and downloads, and sign in once for all your music."
- While checking: "Checking it's the same music…"
- Moved: "Moved. Your settings and downloads came with you."
- Moved without Lidarr: add "Magpie won't change what you brought in before from here, as it couldn't be sure it's the
  same Lidarr. Sign in directly again to keep or let those go."
- slskd: "Download clean-up is switched off here. Switch it on again in Soulseek (slskd) if you want it."
- ListenBrainz: "Plays waiting for ListenBrainz stay with your earlier account."
- Not the same: "This Magpie server's music doesn't look like the music on this iPhone, so nothing was moved." Buttons
  **Start fresh with the Magpie server** ("Your music here stays as it is, for when you sign in directly again.") and
  **Stay as I am**.
- Couldn't check: "Magpie couldn't check your music just now. Nothing has changed. Try again in a moment."
- Busy: "Magpie is bringing in music right now. Try again when it's finished."
- Offline: "You're offline. Move when you're back online."
- Magpie server page: "Your earlier sign-ins are still on this iPhone, so you can go back." **Sign in directly
  instead** ("Magpie uses your earlier sign-ins and keeps your settings and downloads.") and **Forget earlier
  sign-ins** (confirm "Forget your earlier sign-ins? You'd need to type them again to go back.").
- Sign out of the Magpie server, confirm: "Sign out of your Magpie server? Magpie forgets this device's sign-in, your
  earlier sign-ins and the downloads on this iPhone. To keep them, choose Sign in directly instead."
- Web: row **Move to a Magpie account** — "Keep this browser's settings and sign in once for all your music." Copy
  offer: "Keep your sign-ins on your Magpie server too?" with a box per service ("Navidrome (jordan)") and "Magpie
  checks each one first. Where your Magpie server already has a sign-in, it stays as it is." Buttons **Keep them
  there** and **Not now**; locked vault: "Unlock this browser's sign-ins first."

## 7. Global constraints (bind every workstream)

- **Owner data and servers:** tests use fakes, `StubHub`, `createMemoryHubStore` or the local stacks on 127.0.0.1 only;
  `HubIT`/web `it.sh` only with `MAGPIE_IT=1`. Never a real address, username, key or token anywhere: `music.example`,
  `nas.local`, `192.168.1.x`, `jordan`, `sam`, `test-key`.
- **Lidarr writes** still go only through each app's own gate (`LidarrWriteGate`, the web's `gate.ts`), off by default,
  ledger-confined, persisted before sending; the Magpie server adds a permission check and the shape check, never a way
  round a gate. slskd likewise. **When in doubt, don't write**: a shape that can't be inferred is refused.
- **Secrets:** sealed at rest (D-P3), hashed where they needn't be read back, never logged (server log lines carry no
  user, path, query, header or body), never in an answer except the one being issued, never in a URL (only
  `md5(libraryKey + salt)`); apps keep the device credential in the Keychain only, this device only.
- **Privacy:** no direct Deezer or Apple calls from any side (refused media hosts apply to admin addresses); Aurral only
  on its route table; finds never scrobbled (each app's check, unchanged).
- **Plain http and https are both first-class:** the Magpie server works on http (cookie without `Secure`, the
  existing "passwords cross the network unencrypted" warning on the web; the apps' consent for public plain-http
  addresses). The web still never uses `crypto.subtle`, `crypto.randomUUID` or `navigator.locks`.
- **All four setups** (Navidrome alone; + Lidarr; + Aurral; all), and now each of them in Magpie server mode: every
  feature works, is hidden, or says why (§6's state lines). No dead buttons.
- **Copy** is §6 verbatim; plain, warm, about music, British spelling; service names only on settings pages.
- **Accessibility:** state is text plus a symbol; 44 pt / 44 px targets; Dynamic Type; VoiceOver and screen-reader
  labels; the web at 200 % zoom and the five viewports.
- **Direct mode is byte for byte unchanged** on every platform (the configurable bases default to today's hosts; the
  `HubTransport` passes through while inactive).

## 8. Release

1. Web gates on merged `dev`: `npm run check` (incl. `h1`–`h4` pins and plants), `npm test`, `npm run e2e`,
   `scripts/docker-smoke.sh` (both runs), `scripts/test-all.sh`; fast-forward `main`. Controller pushes both web
   branches to the private GitHub repo.
2. iOS gates on merged `v0.0.1-custom`: `scripts/check-writes.sh` + self-test, `swift test`, `scripts/test-app.sh`,
   the TV suite, `scripts/check-release.sh` (both variants and the TV, HubKit allowed), `scripts/test-all.sh`; `HubIT`
   with `MAGPIE_IT=1` against `dev/hub/start.sh`.
3. Docs (controller): both RUNBOOKs carry the "set it up before it is reachable from the internet" note (owner
   answer 5); both `decisions.md` (round heading per the note at the top), iOS `docs/FLOWS.md` (a "Magpie
   server" section), `docs/RUNBOOK.md` (running a hub locally, `dev/hub/start.sh`), `docs/TESTFLIGHT.md` (the next
   "what to try" section gets "Magpie server": run the web container with a volume, create the first account, set
   Navidrome, sign in on the phone and the TV, play, revoke the phone from the web); web `docs/PLAN.md`, `AGENTS.md`
   (its "stores nothing" and "no remote" paragraphs), FLOWS and RUNBOOK.
4. TestFlight: per the last Docs commit the next builds are **iOS 41 and Apple TV 7** (use the next higher numbers if
   either has gone up since): `scripts/archive.sh --team <TEAM> --build 41 --upload` and `scripts/archive.sh --platform
   tvos --team <TEAM> --build 7 --upload`. Controller pushes `Magpie-Player` (branch and tags).

## 9. Security review focus (both halves)

Gate and confinement: no hub path lets a write past a gate's shape rules; `reachesLidarrOrSlskd` covers `/hub`; inferred
shapes are exactly the pinned union; permission checked on every Lidarr/slskd request. Credentials: no client
credential reaches a service; no service credential reaches a client (answer headers, `Set-Cookie`, refreshed JWTs,
error bodies); library-key tokens only on media reads; revocation immediate; session fixation and CSRF on cookie
routes; login CSRF on `POST session`; the first-account window (no code, owner answer 5: the race-free transaction and its rate limit);
`/hub/ext/art` (D-P22: host list, every redirect hop, public addresses only, image-only answers, no credential sent,
no open picture proxy); invite codes single use; timing-safe compares.
Moving: the proof can't be passed by a username alone or by a different library; a carried Lidarr scope is used only
while the proven instance holds and never makes an old ledger match another Lidarr; nothing is carried while a write is
in flight; the `instanceScope` override in `WriteGate.swift` changes no write; the web's copy offer sends only ticked
sign-ins, through the normal checked endpoint. Store: sealed values bound to row and column; key file mode and ownership; wrong-key behaviour; nothing secret in
logs or crash output. SSRF: admin addresses through `vetHost` with pinning; no redirects; ext hosts fixed. Rate limits:
sign-in per client and per username without locking an admin out; hash queue. iOS: password only after `info()`;
consent for public plain http; `HubTransport` never sends the bearer off the hub; Keychain item this-device-only.

## 10. Not this round

Pairing a TV by code; editing hub-held sign-ins from the apps; admins setting another user's service sign-ins;
creating accounts on Navidrome, Aurral or AudioMuse-AI; backup and restore of the data folder from the UI; rotating the
master key; passkeys, two-factor, single sign-on, e-mail password reset; an activity log; a shared Lidarr ledger on the
hub (each app keeps its own); outside pictures in the web player (it keeps W19; `/hub/ext/art` is there for it later);
pictures from artist hosts not on the list (placeholder until added); more than one Magpie server per device; carrying data from a Magpie-server-born account to a direct sign-in, and
carrying slskd's records (D-P26, D-P28); copying sign-ins from the apps to the Magpie account; moving existing
direct sign-ins into a Magpie account automatically; per-user request budgets towards Aurral; several hub processes or
replicas (one process, SQLite).

## 11. Self-review

**Against existing decisions.** D370 / `AurralLibraryMethod`: unchanged (no `p`, no `apiKey`; the library key is the
Aurral-flavour password, salted per URL). D72/D74 (per-secret consent for Aurral): in hub mode the only secret that
crosses is the hub's, so consent is for the hub address (amends D74 for hub mode only). D436/D439: hub item
this-device-only (D-P11 amends). D377 first-run choice and D458 TV sources: a third option (amends). D73, D216, D605,
D607 Accounts & Servers: seven rows in hub mode, still fitting 375 × 667 (I3's test). PD10: kept; HubKit sends only
its own sign-in and sign-out. D328 offline gate: the hub wrapper sits inside the gate, so the gate still sees a bare
ping and the login. W9 (stateless, no database, no disk): **superseded for hub mode only** — without a data folder,
unchanged. W51: still no `VOLUME`, still read-only-capable; compose adds a named volume. W10: still nothing required.
W11/W14: `/hub` is a second typed proxy with admin-set bases; `X-ND-Authorization` is not relayed on `/hub` (amends
W14 for hub routes). W25/W26: in hub mode the browser keeps no secret (amends). W407: extended to `/hub/lidarr` and
`/hub/slskd` (H3). W413's note on query credentials in proxy logs: `/hub` URLs carry only library-key tokens (doc line).

**Between workstreams (producer → consumer).** H1 `HubStore` (§5 H1 item 3) → H2, H3; both test against
`createMemoryHubStore`. H3 `checkServer`/`checkSignIn` and `registerHubProxy` → H2 (H2 owns `server.ts` and calls
both; H2's tests use fakes, so H2 and H3 run in parallel; merge H3 before H2). H2 `resolvePrincipal` → H3 (H3 imports
it; if H3 runs first it codes against the signature given in H2 item 1 and the controller merges H2's file first or
rules). H2 `contract.ts` + fixtures → H4 and (copied) I1. H3 `hubBase`, `extUrl({hub})`, `http.ts` rules → H4. I1
`ios-calls.json` → H3 (I1 runs first). I1 HubKit + `project.yml` lines → I2, I4. I2 `HubMode`/`hubAccountPage`/
`signOutOfHub` → I3. No file is owned twice: `server.ts`, `harness.ts`, `index.ts` (H2); `proxy.ts`, `upstream.ts`,
`ext.ts`, `extCheck.ts`, `url.ts`, `http.ts` (H3); `config.ts`, Docker files (H1); `project.yml`, `check-writes.sh`
(I1); `AppModel.swift` and the LB call sites (I2); Settings views (I3); TV files, `TVCore/Session`, `check-release.sh` (I4).

**Gaps checked.** Placeholders satisfy each client's own validation (`magpie.hub.session` is three base64url parts, as
`AudioMuseSession.isToken` and the web's `isAudioMuseSession` require; Aurral's token check is non-empty ≤ 4,096).
Media URLs work without headers (library-key token). The TV links no writer. A new Lidarr behind the same hub gets a new
ledger scope (D-P15). An app with a temporary password is told what to do. A hub without a data folder changes nothing.
Owner answer 7 (moving): D-P10 amended (the move is a switch, never Sign out, because Sign out erases downloads);
D-P23–D-P28 added; WriteConfinement's instance check (G3/G4) still holds because the carried scope is used only with a
proven, instance-bound ledger. Producer → consumer: H2 `me.username` fields → I1 decoder (contract change after I1
started) → I2's proof; I2 move API → I3 and (pattern) I4; H4 owns the web move and the gate scope hook. H1's store
doesn't change (usernames are already in `user_services`). Owner answers 5 and 6 (2026-12-18) are built in: no setup code (H1's race-free `createFirstAdmin`, H2's endpoint, §6's
note) and `/hub/ext/art` (H3 serves, I2 asks; I4 untouched, as the TV shows no outside pictures — I4 confirms; if it
does, it uses I2's `OutsideArt` hub route unchanged). Producer → consumer added: H3 `outsideArtHosts.json` → I2's copy
(controller copies and diffs). D-P22 amends D119/D122 for hub mode only (direct mode keeps any public host). Open: the
UNCONFIRMED items in §2 (image digest ≥ 24.15, RC warning, how Aurral-library artist pictures are
loaded, which artist-picture hosts Lidarr really names), each owned by a named workstream.
