# R37A report: only what Aurral lists, only playlists that exist, swipe to delete

Branch `r37-a` from `v0.0.1-custom` (bf429ecc, build 37; still the tip at the final run, nothing to merge).
Decisions D570–D577 (D578–D579 spare). FLOWS §3h (Round 37 A paragraph, the R27 "quiet failed read" sentence amended)
and §3n ("Only what Aurral lists").

## Root causes

1. **Deleted Aurral items stayed in Discover (phone)** — `App/AppModel+DiscoverHome.swift` `keptDiscoverPlaylists`, the
   D75 orphan loop: `let had = previous[playlist.id].flatMap { old in flows.first { $0.id == old.id } ?? old }`. A known
   Discover playlist no item was named as stayed Discover's while Navidrome listed it, **with its old flow even when
   Aurral no longer listed that flow** (`?? old`), and `guard !flows.isEmpty … else { kept unchanged }`. Aurral 3 leaves
   its imported `_playlists` copy in Navidrome, so a deleted flow stayed a row in Library › Discover, Home's Your flows,
   the car, opened, and offered Refresh Flow. A status listing nothing changed nothing
   (`App/AppModel+DiscoverIdentity.swift` `guard !items.isEmpty else { noteDiscoverItemRows(nil); … }`), so deleting
   everything changed nothing and the saved claims stayed.
2. **The TV's same path** — `TVCore/Discover/TVDiscoverSplit.swift` kept-tile loop (fix round 1 M3): a playlist an
   earlier read left out became a `kept:` tile for as long as the server listed it, and re-saved itself in
   `aurralPlaylistIds` each read; `TV/Aurral/TVDiscoverModel.swift` `guard listsItems else { … return }` ignored an
   empty status even for a known user (and `anEmptyFirstReadShowsWhatItLeavesOut` pinned deleted flows as tiles).
3. **Home showed deleted playlists** — `App/Screens/Home/QuickAccess.swift` (`QuickAccessStore`) and `FlowPlaysStore`
   were never checked against the server; `App/AppModel+Playlists.swift` `playlistsChanged` bumped only Library's
   revision, so Home's Playlists shelf/Quick access kept a playlist deleted here until a fresh read; and a page's
   Navidrome "not found" (Subsonic error 70) showed `BrowseErrorCopy`'s "Something went wrong" (`PlaylistView.load`,
   `DiscoverPageModel.load`, `QuickAccessGrid.start`; the TV's `TVLoaded` said "Can't reach your music").

## What was built

- `AurralStatus.userKnown` (set by `scoped(to:)` with a user): the status is Aurral's whole answer for that user.
- Phone (`App/AppModel+StaleItems.swift`): `goneDiscoverPlaylists` — with `userKnown`, a kept playlist whose item Aurral
  doesn't list is gone: flow cleared, added to D273's hidden set (saved, so saved rows never bring it back), still out of
  Playlists; its saved page pruned (old copies' pages kept, D363). Empty status for a known user: no rows, claims `[:]`.
  `forgetGonePlays` after each Discover read and each Home read of the playlists (Playlists shelf; Quick access's own
  check); `notePlaylistGone` (once per id per session) on a page's error 70; `playlistsChangedOnHome` from
  `playlistsChanged`; `deletePlaylist` forgets its Quick access tile.
- Gone copy: phone "Not there any more" / "This playlist isn’t there any more. It may have been deleted."
  (`questionmark.folder`, no Try again, `LoadableView`); TV "This isn’t there any more" / "It may have been deleted. It’s
  gone from your lists too." (`TVLoaded` gone state; `TVLibraryModel.playlist(id:)` drops it from Home and Playlists; a
  TV Discover page reads Discover again). `NavidromeError.isGone` = error 70 only.
- TV: kept tile only while a saved claim ties it to a listed item; empty status for a known user is read normally and
  clears the claims.
- Swipe to delete (iOS only; `App/AppModel+AurralRowDelete.swift`, `App/Screens/Discover/AurralRowDelete.swift`):
  Library › Discover playlist rows and item rows offer D212's Delete flow / Delete playlist on swipe, long press and
  VoiceOver actions where `deletableAurralItem` does (own items only, never another user's or ownerless), D212's
  confirmation and words, D212's one send (`deleteFlow` / `deleteSharedPlaylist`; recipe and chart deletes are the same
  two sends). A recipe flow's row keeps round 16's Edit flow / Delete flow. `deleteAurralItem(itemId:)` refactor (one
  private core). While a delete is under way its playlists are hidden everywhere (`hiddenDiscoverPlaylistIds` ∪
  `discover.removing` ∪ recipe `deletingFlowIds`), Quick access and flow plays forget them, Home and Library list again;
  the list follows only its own deletes every 5 s in front ("Deleted “…”.", "Aurral is still removing it."); each
  Discover read settles unfollowed ones (`settleAurralRemovals`). Failures via the app notice with a symbol.
- No new Aurral route or write shape, no Lidarr write, no TV write. `scripts/check-writes.sh` passes unchanged.
- Dev stub (`dev/aurral-stub/server.py`, dev only): `DELETE /api/playlists/flows/<id>` (queued one read), control
  `GET /__stub/restore-flows` (a GET so the UI test needs no allow-list entry). Test support: `StubAurral.removeSharedPlaylist`,
  `DiscoverNavidrome.gone` (Navidrome's error-70 answer).

## Tests

RED (kept):
- Package: `swift test --filter "StatusUserKnownTests|TVDiscoverGoneTests"` → compile RED (`AurralStatus` has no
  `userKnown`), then with the property and before the split change: `aDeletedFlowsPlaylistIsNoTileAnywhere` 3 issues
  (p1 still a tile under All/Yours), `everythingDeletedLeavesNoTileAndNoClaim` 2 issues (tiles left, `provenClaims` nil).
  `GoneTests`: compile RED (`NavidromeError` has no `isGone`).
- TV hosted (own sim "R37A TV"): `TVAurralFixRoundTests.anEmptyStatusForTheSignedInUserLeavesNoTile`,
  `TVAurralFixRound2Tests.anEmptyFirstReadShowsNothingDeleted`, `TVLibraryModelTests.aPlaylistDeletedElsewhereLeavesHomeAndPlaylists`
  failed before the model changes. (`aFlowDeletedInAurralLeavesDiscoverAtTheNextRead` already passed: the split fix had
  landed; its RED is the package one.)
- Phone hosted: the new APIs had to exist for `R37AStaleAurralTests` to compile, so RED was taken against the committed
  implementation with the fix switched off (six temporary `// RED-OFF` lines: `goneDiscoverPlaylists`,
  `forgetGonePlays`, `notePlaylistGone`, the identify empty-status branch, `removalStarted`, the hidden-while-removing
  set), then restored with `git checkout`: 6 failed / 2 passed — every stale path (Discover, rows, Home's Your flows,
  Quick access, flow plays, saved claims, failed read, Home Playlists/Quick access, gone page, swipe-removal). The two
  that passed test the offer/refusal (no fix involved). Stated plainly: this is not a run of the pre-round code.

GREEN (final runs):
- `swift test` (Packages/MagpieKit): 2505 Swift Testing tests, 0 failures.
- `scripts/check-writes.sh`: pass.
- Hosted iOS (own sim "R37A iPhone", all MagpieTests, at 89fede38): 2318 passed, 7 skipped, 1 expected failure, 11
  reported failing: `AurralStubServerTests` ×5 (need the shared stub on 3901, not started by me), `DeviceCopyTests.
  iPadSaysIPadEverywhere` (iPad-only), `LetterJumpAppTests.albumsJumpOverTheServersOrder` and `UpgradeKeepsEverything
  AppTests.writeFixtures` (expected-failure/skip when run alone), `LyricsTriggerAppTests.pane_readFailsOverAfterANetwork
  Change`, `OfflineAppTests.threeSecondBlipNeitherGoesOfflineNorSkips`, `…unreachableLongEnoughGoesOffline` (timing,
  under load). Rerun alone: `LyricsTriggerAppTests` + `OfflineAppTests` + `R37AStaleAurralTests` 58/58 passed.
  `R37AStaleAurralTests` 8/8, `Round13HomeTests`, `R24CAurralManageTests`, `OneRowPerFlowAppTests` all pass.
- TV hosted (own sim "R37A TV", all MagpieTVTests): 89/89 passed.
- UI `R37ASwipeDeleteUITests.testSwipeDeletesAFlowFromDiscoverAndHome`: passed on "R37A iPhone" (iPhone 18 Pro) and
  "R37A iPad" (iPad Pro 11-inch M5), dev stack + my own stub on 127.0.0.1:3937. Screenshots looked at: Home before (Your
  flows shows Discover Weekly), the swipe (Edit flow / Delete flow), the confirmation ("Delete this flow?" — the stub's
  flow is a recipe flow, so round 16's dialog), Discover after (row gone), Home after (no Discover Weekly).
- Tests changed because D570 supersedes them: TVCore `whatWasLeftOutStaysOutWhileItIsThere`,
  `aKeptTileIsYoursOnlyWhenYouOwnIt` (now with saved claims); TV hosted `anEmptyStatusKeepsWhatWasRead` →
  `anEmptyStatusForTheSignedInUserLeavesNoTile`, `anEmptyFirstReadShowsWhatItLeavesOut` → `…ShowsNothingDeleted`;
  hosted `Round13HomeTests.statusWithNoFlowsKeepsDiscover` / `noFlowsDuringARunKeepsDiscover` →
  `…EmptiesDiscover` (known user, no flows).

## Self-review against the brief

- R1 stale paths: saved claims (pruned/emptied), D362 leftovers (pages kept, still hidden), ownPlain (TV, untouched:
  only proves your own playlists), `magpie.tv.aurral.*` (claims emptied, kept ids stay only as "out of Playlists"),
  snapshot rows/pages, Home shelves (re-read; Discover shelf from `discoverPlaylists`), Your flows, FlowPlaysStore,
  Quick access, lingering Navidrome copies, TV Discover. A failed read or unknown user changes nothing. D272, D182, one
  version per name and Playlists leaving out Aurral's untouched (gone ones stay out of Playlists).
- R2: Home Playlists/Your flows/Quick access/Recently played tiles validated; gone page never a raw error. Aurral only:
  Home-read pruning skipped (flows listed apart, D384); the gone page still drops them.
- R3: Library › Discover only (Home's Your flows is a horizontal shelf with no Delete before; not added). TV none.

## Concerns / not done

- The first full hosted run had failures unrelated to this work: `AurralStubServerTests` ×5 (need the shared stub on
  3901, which I didn't start to avoid restarting other agents' stub), `DeviceCopyTests.iPadSaysIPadEverywhere` (iPad-only
  on an iPhone sim), `LetterJumpAppTests.albumsJumpOverTheServersOrder` and `UpgradeKeepsEverythingAppTests.writeFixtures`
  (both report expected-failure/skip when run alone). See Final run.
- `R37AStaleAurralTests.aPlaylistDeletedElsewhereLeavesHomeAndQuickAccess` failed once in the first full run (Playlists
  shelf still held pl-road) and passed in every run after; not root-caused — possibly an ordering flake.
- `check-writes-selftest.sh` not run (no write shape or allow-list changed).
- Not done: a Delete on Home's Your flows tiles; the web version (not in this repo).
- Simulators "R37A iPhone", "R37A iPad", "R37A TV" and my stub on port 3937 are removed after the final run.
