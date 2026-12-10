# R34D1 report: TV Discover holds every Aurral flow and playlist, one version each; All / Yours applies to both tabs

**Status:** DONE_WITH_CONCERNS (concerns below; nothing blocking)
Branch `r34-d1` (worktree), base v0.0.1-custom @ 4919befc, latest integration branch (4f25acb6) merged in before the final run.

## Commits
| SHA | Subject |
|---|---|
| fd79b9a2 | R34D1: the owner's bug as a failing test (one tile today: a flow sharing its name with another user's never reaches Discover) |
| 367df60f | R34D1: the TV tells Aurral's playlists apart as the phone does (step 0 file claims, saved claims, old copies) and lists every Aurral name once in Discover, All or Yours; Playlists leaves out everything named as Aurral's |
| 08f37a90 | R34D1: the TV reads Aurral's bootstrap and the music server's playlist paths (reads only, pinned), saves claims and old copies, and Discover has Playlists' All / Yours picker on the same stored choice |
| 2b7167ea | R34D1: Discover's Show picker in the UI tests (Yours hides another user's tile; Playlists shows Yours too); FLOWS.md describes the TV's Discover and Playlists |
| 4274a163 | Merge branch 'v0.0.1-custom' into r34-d1 (clean, no conflicts; default message kept because the hook refused `--amend`) |
| (this report) | R34D1: report |

## Root cause (confirmed by RED)
`TVDiscoverSplit` claimed a playlist only by D203 step 1 (owner prefix) or step 4 (a name no other item carries). On the owner's admin
account, Aurral 3 publishes the first owner's copy under the bare name ("Weekly Flow") and other users' as "sam - Weekly Flow".
The bare name is carried by both users' items, so nothing claims it; D272 then withheld jordan's tile because an unclaimed playlist with
songs carried its name, and R-M4 left that playlist in Playlists. Only a flow whose name nobody else used ("the last flow I created")
reached Discover. The phone avoids this with D361 step 0 (file paths), D204 saved claims and D362 old copies; the TV mirrored none.

## What was built
- **TVCore `TVDiscoverSplit`** (rewritten init) runs the phone's pipeline with what a read-only TV can read:
  D181 naming (`DiscoverRules.flowPlaylists`); D182 without proof (every named playlist is Aurral's);
  D361 step 0 via `DiscoverIdentity.fileEvidence` (exact names for an admin from `bootstrap.user.isAdmin`, both orders from
  `listedOrder`, which mirrors the phone's `AppModel.aurralListedOrder` line for line because that helper lives in App/);
  D362 leftovers mirroring `noteDiscoverLeftovers` (2.13: none and cleared; contract unknown: saved ones ∩ named; Aurral 3: the read's,
  else the saved); `DiscoverIdentity.resolve(fileClaims:, saved:)` with D204 saved claims (else `migrate` of the old saved ids, as the
  phone's first read). No songs or jobs (D203 step 3, D251 left out as briefed).
- **One version per name** (`TVDiscoverOneVersion.swift`): candidates are every item (own and others', claimed playlist or none),
  every unclaimed named playlist with songs (D273: never an empty one), D75 kept playlists; D272 still withholds an unclaimed item whose
  name an unclaimed playlist with songs carries. Group = `DiscoverRules.versionKey(item name)` (a playlist: the min key of the items it
  is named as). Order: own claimed > own without > other's claimed > unclaimed with songs > other's without; then oldest `createdAt`
  (none last), then tile id. All = every group; Yours = own candidates (+ kept), one per name.
- **Playlists** leaves out every playlist named as any item (claimed or not, anyone's, old copies) plus D75 kept ids.
- **`TVDiscoverItem.owner`**: another user's tile shows "sam" beside a `person` symbol; VoiceOver label ends ", made by sam".
- **`TVDiscoverEvidence`** (new): bootstrap, paths, saved claims, saved leftovers.
- **AurralKit (added only, phone untouched)**: `DiscoverRules.versionKey(_:)`, `AurralBootstrap.isAurral3` (so the TV never spells
  `.contract`, an `AurralClient` member name the D519 pin refuses).
- **TV app**: `TVAurral.bootstrap()`; guard pair `GET api/health/bootstrap`; `TVDiscoverModel` reads the bootstrap after the status
  (a failure keeps the last one; reset at session change), reads native paths only when the bootstrap says Aurral 3 and items are listed
  (`filePaths` closure, wired in `TVModel` with `nativePlaylists()`), saves `magpie.tv.aurral.claims` / `magpie.tv.aurral.leftovers`
  (ids only), forgets them with the saved ids at any sign-in/out. `TVDiscoverScreen`: the same "Show" segmented picker as Playlists
  bound to `library.layout.playlistShow` (`magpie.tv.playlistShow`), Yours empty state, owner caption.
- **Copy** (`TVDiscoverCopy`): "Nothing of yours in Discover yet" / "Flows and playlists you made show here. Choose All to see
  everyone’s."; `madeBy` → "made by sam".
- **check-writes.sh**: `a1_reads` gains `bootstrap`; the guard's pinned literal gains `Pair("GET","api/health/bootstrap")`; new pin:
  `nativePlaylists` named only in `TV/TVModel.swift` over everything the TV compiles. **Selftest**: the old "bootstrap is refused" plant
  replaced by `client.noteContract(.v2_3x)` (still off the list); new plants: `nativePlaylists` in TVDiscoverModel and in TVCore, an extra
  pair beside the bootstrap pair.
- **docs/FLOWS.md**: new §3n "The Apple TV's Discover and Playlists" (there was no TV section before).

## Tests
RED (real, kept in my scratchpad and quoted here):
- `swift test --filter TVDiscoverOwnersBugTests` at fd79b9a2:
  `Set(names) → ["fresh finds today"]` (expected the 6 names) and
  `playlistsShown → ["p1","p2","p3","p4","p5","p6","p7","p8","p11","p10"]` (expected `["p10"]`). One tile: the owner's bug.
- After adding API stubs only: 10 TVCore tests failed with 39 issues (versionKeys, theChoiceOrder, aUserWhoIsNotAnAdmin,
  ownerOnlyOnAnotherUsersTile, aurral213TieIsOneTileUnderAll, everyAurralItemReachesDiscoverOncePerName,
  aurral3PathsGiveEachFlowItsOwnCopy, savedClaimsStandInBeforeEvidence, aFailedEvidenceReadIsNoEvidence,
  oldCopiesAreNeverTilesAndNeverInPlaylists).
- Hosted `TVDiscoverOneVersionModelTests` with model stubs only: 6 of 11 failed (guard `Refused(GET api/health/bootstrap)`, admin
  pairs, no native read, no saved claims, sign-in-again, different usernames, saved claims). The sign-in-again failure was my fake's
  (login still accepted); fixed in the test with `refuseLogin`.
- UI test `testDiscoverShowPickerYoursHidesAnotherUsersTile` was written after the product code: no RED run (its first runs failed on
  remote focus navigation only, fixed in the test).

GREEN (final, after merging 4f25acb6):
- `swift test` (Packages/MagpieKit): **2,475 Swift Testing tests passed**, exit 0. TVCoreTests 81/81, AurralKitTests 314/314 (filtered runs).
- MagpieTV scheme on my own simulator ("Magpie TV Tests R34D1", created, deleted afterwards): **MagpieTVTests 83/83**,
  **MagpieTVUITests 15/15**, exit 0 (run three times across the round: green each time).
- `scripts/check-writes.sh`: exit 0 after the merge.
- `scripts/check-writes-selftest.sh`: **not completed.** Runs were stopped (the round's pause, then the controller after ~10 h). Before it
  was stopped it printed one failure: `the weakening didn't apply: s|path: "api/playlists/shared-playlists/" + playlistId)|…`. That
  weakening targets `AurralKit/AurralClient+Manage.swift`, which I did not change; `git grep` at base 4919befc finds that path only in a
  comment there, so the plant can't apply on base either: **pre-existing, not R34D1's.** Whether my new plants are caught was not seen.

New/changed tests: `TVCoreTests/TVDiscoverOneVersionTests.swift` (new: 2 owner's-bug tests + 8), `TVCoreTests/TVDiscoverTests.swift`
(4 tests updated from R-M4 to the new rule), `MagpieTVTests/DiscoverOneVersionTests.swift` (new: 11, one per requirement-5
combination plus guard, shared picker, saved claims, failed evidence), `MagpieTVTests/DiscoverTests.swift` (bootstrap in the sent sets,
R-M4 expectations moved, guard test renamed and refusing POST bootstrap and `api/auth/me`), `MagpieTVUITests/DiscoverUITests.swift`
(sam's flow in the fake, grid focus past the picker, new picker test).

## Files changed (19 + report)
Packages/MagpieKit/Sources/AurralKit/DiscoverRules+OneVersion.swift (new) · TVCore/Discover/TVDiscoverSplit.swift ·
TVDiscoverOneVersion.swift (new) · TVDiscoverEvidence.swift (new) · TVDiscoverCopy.swift · TV/Aurral/TVAurral.swift ·
TVAurralReadOnlyTransport.swift · TVDiscoverModel.swift · TV/Screens/Discover/TVDiscoverScreen.swift ·
TV/Screens/Playlists/TVPlaylistsScreen.swift (comment) · TV/TVModel.swift · the five test files above · scripts/check-writes.sh ·
scripts/check-writes-selftest.sh · docs/FLOWS.md. Nothing under App/.

## Proposed decision rows (round 34, D1)
| D525 | **The TV identifies Aurral's playlists as the phone does** (amends D517). `TVDiscoverSplit` mirrors `performDiscoverRead`'s identification with package functions: D181 names, D182 without proof (every named playlist Aurral's), D361 step 0 (`DiscoverIdentity.fileEvidence`, exact names for an admin, both listed orders), D362 old copies, D203 `resolve` with step 0's and D204's saved claims (else `migrate` of the saved ids). No songs or jobs (D203 step 3, D251). Claims and old copies saved in the TV's UserDefaults (`magpie.tv.aurral.claims`, `magpie.tv.aurral.leftovers`, ids only), forgotten with `magpie.tv.aurral.playlistIds`. Root cause of "only the last flow I created": a name shared with another user's item claimed nothing, D272 withheld the flow, R-M4 kept its playlist in Playlists. | Owner, round 34 (2026-12-08) | Built R34D1 |
| D526 | **Discover lists every Aurral item, one version per name.** All lists the user's and other users' items and unclaimed named playlists with songs; grouped by `DiscoverRules.versionKey` (folded, no copy number, no D181 older prefix, file-name form; a playlist by the items it is named as), one tile each: own claimed > own without a playlist > another's claimed > unclaimed with songs > another's without; then oldest `createdAt`, then id. D272 still withholds an item an unclaimed playlist with songs carries the name of. Old copies (D362) and empty unclaimed playlists (D273) are never tiles. Another user's tile shows their name beside a person (D205's words; VoiceOver "made by sam"), never the user's own or an unclaimed one. | Owner, round 34 | Built R34D1 |
| D527 | **Two more reads on the TV, pinned.** `GET /api/health/bootstrap` (contract and user) joins `TVAurralReadOnlyTransport.allowed` and check-writes' `a1_reads`; the music server's native list (`nativePlaylists`, D360) is read only on Aurral 3 with items listed and named only in `TV/TVModel.swift` (new pin and selftest plants). A failure of either is no evidence, never a failed Discover; the last bootstrap read this session is kept. `AurralBootstrap.isAurral3` added so the TV never names `.contract`. | Brief R34D1 req. 1; D519 | Built R34D1 |
| D528 | **One All / Yours choice for Playlists and Discover.** Discover has Playlists' "Show" segmented picker on the same `TVPlaylistShow` and stored value `magpie.tv.playlistShow`; changing either changes both. Yours on Discover: items whose Aurral owner is the signed-in Aurral user (`AurralStatus.scoped`), still one per name; D75 kept tiles too. Empty: "Nothing of yours in Discover yet" / "Flows and playlists you made show here. Choose All to see everyone’s." Yours on Playlists unchanged (Navidrome owner). | Owner, round 34 | Built R34D1 |
| D529 | **Playlists leaves out everything named as Aurral's** (supersedes R-M4 and D516's "only what Discover shows" for the TV). While Aurral has an account: every playlist named as any item, claimed or not, the user's or another's, old copies included, plus D75 kept ids; before the first read the saved ids only while that read is still to come (D516 fix round 2 kept). Home's Playlists shelf uses the same `playlistsShown`. Unchanged without Aurral. | Owner, round 34 | Built R34D1 |
| D530 | **Every combination of sign-ins pinned** (`DiscoverOneVersionTests`): Navidrome only (Discover explains, Playlists unchanged, nothing to Aurral); + Aurral admin (others' tiles under All); + Aurral non-admin ("jordan - <name>" copy claimed); Aurral asking to sign in again (what was read stays); Aurral library (Discover not available, Aurral not restored); Aurral 2.13 (no step 0, no native read, one tile per name, none in Playlists); differing usernames (Discover Yours by Aurral's user, Playlists Yours by the music server's). | Brief R34D1 req. 5 | Built R34D1 |

(D531–D534 unused.)

## Self-review against the brief
Req 1 done (package functions reused; `listedOrder` is a copy of an App/ helper, see concerns). Req 2 done with D272 kept (see
concerns). Req 3, 4 done. Req 5: each combination has a hosted test. Req 6: doc comments cite "Round 34 D1 (owner, 2026-12-08)" and
proposed D numbers; FLOWS.md §3n added. Ownership respected: no App/ changes; AurralKit only added to.

## Concerns
1. **check-writes-selftest not completed** (see Tests). The one failure printed is pre-existing (a weakening of AurralClient+Manage.swift
   that cannot apply at base either); my plants' results are unseen. The controller said it will run it at the gates.
2. **Yours hides a shared name nobody could claim.** Without file paths (2.13, or the native read failing) a name the user shares with
   another user's item is one owner-less tile under All and nothing under Yours (D202 Q1, D272 kept, as the phone's only-mine). On
   Aurral 3 with paths this doesn't arise for an admin.
3. **Within a name, the other versions are unreachable on the TV** (the owner's "only one version"): e.g. sam's "sam - Weekly Flow" when
   jordan's own wins the group. Intended, but worth the owner knowing.
4. **D75 kept tiles show under Yours too** (their owner isn't known); after an empty status read, another user's old playlist could show
   under Yours. Chosen so nothing left out of Playlists is unreachable whichever choice is on.
5. **`listedOrder` duplicates `AppModel.aurralListedOrder`** (App/ is off limits); if the phone's changes, the TV's must follow.
6. Another user's item kind comes from whether Aurral sent a recipe (as the phone's ordering does); a non-recipe flow of another user
   shows as "Playlist".
7. The bootstrap is read on every Discover read (30 s pace), one extra GET.
8. A selftest temp copy (`/var/folders/…/check-writes-selftest.0wX8C6`) may be left behind by the stopped run; its own trap normally
   removes it.

## Not done
- check-writes-selftest to completion (stopped by the controller).
- No RED run for the UI picker test (written after the code).
- Merge message not reworded to the project's format (the hook refused `--amend`).
- No decision rows written to docs/decisions.md (the controller writes them). No push, merge to the integration branch, upload or
  TestFlight.

---

# Fix round 1 (controller: task review "Needs fixes", security review no Critical)

**Status:** DONE_WITH_CONCERNS. Commits: 3e7b00c4 (TVCore: F1, F2, F5, F6, F7, F11), aa8cd44b (TV side, F2's plain-name limit,
F3, F4, F5, F8, F9, F10, F12), plus this report. Integration branch still 4f25acb6, already merged (4274a163): no new merge.

## Per finding
- **F1 (I2 = sec I1).** New rank `mineUnclaimed` (between `mine` and `othersClaimed`): an unclaimed named playlist with songs whose
  `index.itemIds(named:)` meets the user's own ids is grouped with the own item, `yours: true`, no caption. RED
  (`swift test --filter "TVDiscoverOneVersionTests|TVDiscoverFixRound1Tests"`): `aFailedEvidenceReadIsNoEvidence` failed with 52 issues
  (sam's/alex's prefixed copies won "weekly flow", "daily mix", "chill", "top 40"; jordan's missing under Yours);
  `aurral213TieIsOneTileUnderAll` 1 issue. GREEN. The flipped tests assert per name which playlist wins (p1, p3, p5, p7, p9 jordan's,
  p11 sam's) under All and Yours, in four cases: 2.13, failed bootstrap, failed native read, a first read with nothing saved. Hosted
  `aurral213NameRulesOnly` and `aFailedEvidenceReadNeverFailsDiscover` assert the same through the model (GREEN on the first hosted run,
  because the TVCore change was already in: no separate hosted RED).
- **F2 (I1).** The phone's D182 test (`DiscoverRules.isOwnersOwn`) needs songs and Aurral's jobs, which the TV never reads, so it can't
  decide here. The TV uses the phone's own "may be their own playlist" rule (`readDiscoverFiles`' `ownFileless`, M7): the music server
  names the signed-in user the owner, with no file where a path is known (`""`) or no path known, named as no item of the user's own
  (F1 wins then), **and only under an item's plain name**. Aurral's own forms ("sam - …", "[A] …", " (2)") stay Aurral's because Aurral
  publishes through one Navidrome account that may be the user's. The first full TV run showed exactly that: the existing fakes have
  "jordan" owning every Aurral copy, and "sam - Late Night" fell back into Playlists. RED `aurralsOwnFormsAreNeverTheUsersPlainPlaylist`,
  then GREEN. Such a playlist is removed before step 0: never claimed, never an old copy, never a tile, stays in Playlists (All and
  Yours). TVCore RED: `theUsersOwnPlainPlaylistStaysInPlaylists` 8 issues; hosted RED: `theUsersOwnPlainPlaylistStaysInPlaylists`
  3 issues (p10 left Playlists and was saved as an old copy). `TVDiscoverModel.navidromeUsername` is set by `TVModel` from the session.
- **F3 (I3).** The weakening at ~l.459 now targets the current send,
  `path: AurralSpelling.playlists(contract: contract) + "/" + playlistId)` (round 29 A, D354, replaced the 2.13 literal), with a comment.
  Run alone (scratch copy of the tree, one plant at a time, the selftest's own method; the script can't run a subset): caught,
  `G1: …AurralClient+Manage.swift: an Aurral manage write changed`.
- **F4 (sec M1).** `client.bootstrap(notingContract: false)`. check-writes refuses any `bootstrap(` in TV/Aurral/TVAurral.swift without
  `notingContract: false` (the `func bootstrap()` declaration excepted); selftest plant added. Run alone: caught, `G1: the TV reads
  Aurral's bootstrap without notingContract: false (PD10, D519, R34 D1)`. No test: the session's contract is readable only through
  `AurralClient.contract`, a member the TV pin refuses; the pin and plant are the evidence.
- **F5 (sec M2).** `TVDiscoverEvidence.bootstrapIsFresh`; exact names only when fresh and admin; a kept bootstrap gives only the contract.
  RED: TVCore `aKeptBootstrapNeverGivesExactNames` (claimed the bare p1) and hosted `aKeptBootstrapNeverGivesExactNames` (admin read,
  then a 500 and a status with only jordan's item: saved claim p1). GREEN: p2 ("jordan - Weekly Flow").
- **F6 (sec M3).** Another user's owner blank or missing: "someone else" (`TVDiscoverCopy.someoneElse`); VoiceOver "…, made by someone
  else". RED `anOwnerWithNoNameIsSomeoneElse` (2 issues), GREEN.
- **F7 (sec M4).** A D75 kept tile is under Yours only when `playlist.owner` equals the signed-in music-server username
  (case-insensitive). RED `aKeptTileIsYoursOnlyWhenYouOwnIt`, GREEN. D528 reworded below.
- **F8 (M1).** The Show picker renders only when `discover.phase == .loaded`. No test (view only); the UI picker test still passes.
- **F9 (M2).** FLOWS.md §3n: 2.13 now says another user's prefixed copy is claimed by its prefix and the shared bare name is yours;
  kept tiles under Yours only when owned; F1, F2 (and its limit), F5, F6 and the picker described.
- **F10 (M3).** Renamed `homeAndPlaylistsLeaveOutAurralsButNothingOfYoursIsUnreachable`; asserts the left-out set, the All tiles and
  that jordan's own (p1, p2) are under Yours.
- **F11 (M4).** `listedOrder(_ status:othersFirst:)` from the raw status lists, line for line with the phone's `aurralListedOrder`. No
  dedicated test (no observable difference without duplicate ids); covered by the Aurral 3 tests.
- **F12 (M5).** Hosted `signOutAndAnotherAccountForgetEverySavedKey`: ids, claims and an old copy saved; all three gone after
  `model.signOut()` and after a typed sign-in as another account. GREEN on first run (the behaviour was already right).
- **M6:** no action, noted.

## Plants run alone (scratch harness: a copy of the tree, one plant at a time)
Clean copy passes. Caught: the retargeted manage weakening (G1); bare `client.bootstrap()` (PD10, D519); `client.noteContract`
(PD10, D519); `nativePlaylists` in TVDiscoverModel (PD10, D519); `nativePlaylists` in TVCore (PD10, D519); an `api/auth/me` pair beside
the bootstrap pair (PD10, D519). The full selftest was not run (controller's instruction).

## Tests (final, fix round 1)
- `swift test`: **2,481 passed**, exit 0 (TVCoreTests 87/87).
- MagpieTV scheme on my own simulator (created again, deleted after): **MagpieTVTests 86/86, MagpieTVUITests 15/15**, exit 0.
- `scripts/check-writes.sh`: exit 0.

## Revised decision rows (replace D525–D530 above; D532–D534 unused)
| D525 | **The TV identifies Aurral's playlists as the phone does** (amends D517). `TVDiscoverSplit` mirrors `performDiscoverRead` with package functions: D181 names; D182 without proof (every named playlist Aurral's, except D531's); D361 step 0 (`DiscoverIdentity.fileEvidence`, both listed orders built from the raw status as the phone's `aurralListedOrder`; exact names only for an admin named by a bootstrap read in the same pass); D362 old copies; D203 `resolve` with step 0's and D204's saved claims (else `migrate` of the saved ids). No songs or jobs. Claims and old copies saved in the TV's UserDefaults (`magpie.tv.aurral.claims`, `magpie.tv.aurral.leftovers`, ids only), forgotten with `magpie.tv.aurral.playlistIds` at any Aurral or music-server sign-in or sign-out. Root cause of "only the last flow I created": a shared name claimed nothing, D272 withheld the flow, R-M4 kept its playlist in Playlists. | Owner, round 34 (2026-12-08); fix round 1 F5, F11, F12 | Built R34D1 |
| D526 | **Discover lists every Aurral item, one version per name.** All: the user's and other users' items and unclaimed named playlists with songs, grouped by `DiscoverRules.versionKey` (folded, no copy number, no D181 older prefix, file-name form; a playlist by the items it is named as), one tile each: own claimed > own without a playlist > unclaimed with the user's own item's name (D531) > another's claimed > other unclaimed with songs > another's without; then oldest `createdAt`, then id. D272 still withholds an item whose name an unclaimed playlist with songs carries. Old copies and empty unclaimed playlists are never tiles. Another user's tile shows their name beside a person (VoiceOver "made by sam"; "someone else" when Aurral gave none); never on the user's own or an unclaimed one. Another user's version of a name the user has is not reachable on the TV (accepted). | Owner, round 34; fix round 1 F1, F6 | Built R34D1 |
| D527 | **Two more reads on the TV, pinned.** `GET /api/health/bootstrap` joins `TVAurralReadOnlyTransport.allowed` and `a1_reads`, read with `notingContract: false` (pinned: no other `bootstrap(` in TVAurral.swift); the music server's native list (`nativePlaylists`, D360) only on Aurral 3 with items listed, named only in `TV/TVModel.swift`. Selftest plants for each. A failure of either is no evidence, never a failed Discover; a bootstrap kept from an earlier read gives only the contract. `AurralBootstrap.isAurral3` added so the TV never names `.contract`. | Brief req. 1; D519; fix round 1 F4, F5 | Built R34D1 |
| D528 | **One All / Yours choice for Playlists and Discover.** Discover has Playlists' "Show" segmented picker (shown once Discover has read its list) on the same `TVPlaylistShow` and `magpie.tv.playlistShow`; changing either changes both. Yours on Discover: items whose Aurral owner is the signed-in Aurral user (`AurralStatus.scoped`), unclaimed playlists named as them (D531), and D75 kept playlists whose music-server owner is the signed-in user; still one per name. Empty: "Nothing of yours in Discover yet" / "Flows and playlists you made show here. Choose All to see everyone’s." Yours on Playlists unchanged. | Owner, round 34; fix round 1 F7, F8 | Built R34D1 |
| D529 | **Playlists leaves out everything named as Aurral's** (supersedes R-M4 and D516's "only what Discover shows" for the TV). While Aurral has an account: every playlist named as any item, claimed or not, the user's or another's, old copies included, plus D75 kept ids, except the user's own plain playlists (D531); before the first read the saved ids only while that read is still to come. Home's Playlists shelf uses the same rule. Nothing of the user's own is unreachable. Unchanged without Aurral. | Owner, round 34; fix round 1 F10 | Built R34D1 |
| D530 | **Every combination of sign-ins pinned** (`DiscoverOneVersionTests`): Navidrome only; + Aurral admin; + Aurral non-admin; Aurral asking to sign in again; Aurral as the library; Aurral 2.13 (the user's flows still win their names); differing usernames. | Brief req. 5 | Built R34D1 |
| D531 | **The user's own never loses on the TV** (fix round 1, controller ruling). (1) An unclaimed named playlist carrying the name of one of the user's own items (the one D272 withholds the item for) is the user's tile for that name, above another user's copy, under All and Yours, with no caption: the user's flows keep their names and Yours with no file evidence (2.13, a failed bootstrap or native read, a first read). (2) A playlist the music server says the signed-in user owns, under an Aurral item's plain name only (never "<owner> - …", "[A] …" or " (2)", which Aurral's own account may publish), with no file where a path is known, named as no item of the user's own, is the user's own (the phone's D182, by its M7 "may be their own" rule, since the TV reads no songs or jobs): never claimed, never an old copy, never a tile, stays in Playlists. Known limit: without paths, a bare-named copy Aurral published under the user's own account for another user's item stays in Playlists. | Fix round 1 F1, F2 (task I1, I2; security I1) | Built R34D1 |

## Concerns (fix round 1)
1. F2's limit (D531 (2)): without paths, if Aurral publishes under the signed-in user's own Navidrome account, another user's
   *bare-named* copy stays in Playlists (it errs towards hiding nothing of the user's). With Aurral 3 paths it is exact.
2. F4 has no runtime test (the contract isn't observable from the TV without naming a pinned member); the pin and plant cover it.
3. F8 and F11 have no dedicated test (view only; no observable difference without duplicate ids).
4. F12 and the hosted F1 assertions were GREEN on first run; true RED exists for the TVCore F1 tests and for F2, F5, F6, F7.
5. The full selftest wasn't run (controller's call); the six relevant plants were run alone and all caught.
6. Accepted as is: other users' versions of a name can't be reached on the TV; another user's flow without a recipe says "Playlist".

---

# Fix round 2 (controller: N1 blocker, N2 folded in)

**Status:** DONE. Commits: bde1e33b (TVCore: N1, N2), 83e5fa6f (TV model saves/reuses the set, hosted fixtures, FLOWS.md), plus
this report. Integration branch unchanged (4f25acb6, already merged). scripts/check-writes*.sh not touched.

## N1 / N2 (ruling applied)
`usersOwnPlain` now needs positive evidence, as the phone's M7 rule: the native list read **in this pass** gave the playlist an empty
path (`paths?[id] == ""`), the music server names the signed-in user its owner, it carries an item's plain name, and it is named as no
item of the user's own. A playlist the list left out (N2), or a pass with no paths (2.13, failed native read, no bootstrap), is
unknown: D182 without proof keeps it Aurral's, except the ids an earlier pass proved. That set is saved
(`magpie.tv.aurral.ownPlain`, ids only, `usersOwnPlainToSave` when paths were read) and reused while paths can't be read, as the phone
reuses `discoverLeftoversUncounted`; forgotten with the other keys at any sign-in or sign-out. No Yours tile is added for an unknown one.

RED (before the fix):
- TVCore `withoutAPathAnotherUsersBareCopyStaysAurrals` 8 issues: sam's bare "Late Night" (p11, owned by jordan's account) went back
  into Playlists and sam's tile lost it, in all four cases (2.13, failed native read, first read without bootstrap, native list
  omitting it). `theUsersOwnPlainPlaylistStaysInPlaylists` and `aSavedOwnPlainSetIsReusedWithoutPaths` failed on the saved set.
- Hosted `theSavedOwnPlainSetIsReusedAfterAFailedNativeRead` (jordan's own plain "Late Night" back out of Playlists after a failed
  native read) and `signOutAndAnotherAccountForgetEverySavedKey` (the new key never saved).
GREEN after. Hosted fixtures now give p1, p2 and p11 the signed-in user as owner (the owner's real set-up); `aurral213NameRulesOnly`
and `aFailedEvidenceReadNeverFailsDiscover` then pin, through the model, that p11 stays out of Playlists and is sam's tile.

## Tests (final, fix round 2)
- `swift test`: **2,483 passed**, exit 0 (TVCoreTests 89/89).
- MagpieTV scheme on my own simulator (created, deleted after): **MagpieTVTests 87/87, MagpieTVUITests 15/15**, exit 0.
- `scripts/check-writes.sh`: exit 0.

## D531 reworded (replaces the fix round 1 row)
| D531 | **The user's own never loses on the TV** (fix rounds 1–2, controller rulings). (1) An unclaimed named playlist carrying the name of one of the user's own items (the one D272 withholds the item for) is the user's tile for that name, above another user's copy, under All and Yours, with no caption: the user's flows keep their names and Yours with no file evidence. (2) A playlist is the user's own plain playlist (never claimed, never an old copy, never a tile, stays in Playlists) only on positive evidence, the phone's M7 rule: Navidrome's native list read in the same pass gave it an empty path, the music server names the signed-in user its owner, it carries an Aurral item's plain name (never "<owner> - …", "[A] …" or " (2)"), and it is named as no item of the user's own. The proven set is saved (`magpie.tv.aurral.ownPlain`, ids only) and reused while paths can't be read; forgotten with the other Discover keys. Otherwise, with no path known (2.13, a failed native read, a first read, a playlist the list left out) it is Aurral's (D182 without proof): on 2.13 the user's own hand-made playlist named like another user's flow is an unclaimed tile under All and not in Playlists, as on the phone (accepted). | Fix round 1 F1, F2; fix round 2 N1, N2 | Built R34D1 |

D525 also gains the new key in its list of saved keys forgotten together (`magpie.tv.aurral.ownPlain`).

## Concerns (fix round 2)
- The 2.13 case above (accepted by the ruling).
- Earlier concerns stand except fix round 1's #1, which this round replaces.
