# R37B report: lost-add adoption proof (D580)

**Status:** DONE_WITH_CONCERNS (see Concerns)
**Branch:** `r37-b` (from `v0.0.1-custom` bf429ecc; merged latest `v0.0.1-custom` before the final run: already up to date)

## Root cause
`Packages/MagpieKit/Sources/Requests/RequestRunner.swift:793` (before the fix): in `addOrMonitor`, when an artist with the
plan's MBID existed and `r.addSent` was true, the runner called `adoptCreatedArtist` unconditionally, recording
`createdArtist: true` for whatever artist it found. After a lost `POST /artist` that made nothing, an artist the
owner added in Lidarr meanwhile was ledgered as Magpie's; `discoverAlbum` (l.1175, `if r.addSent`) then ledgered its
album as Magpie's monitor (`wasMonitoredBefore: false`, applied), so Stop looking unmonitored the owner's album (G6).

Same pattern in album discovery: `discoverAlbum` ledgers `createdArtist: true` for any request with `addSent`,
using `r.lidarrArtistId`. A request with a lost add that later *joins* another request (G7 branch of
`addOrMonitor`) took the leader's artist id while keeping `addSent`, so it claimed the leader's (possibly owner's)
artist. Reproduced RED (`followerWithLostAddNeverClaimsTheLeadersArtist`).

`addSent` decoding: synthesized Codable, non-optional Bool. A missing or damaged value threw, so the whole requests
file was set aside (never decoded as true, but never as false either). Now it decodes as false.

## What was built
- `Sources/Requests/RequestRunner+LostAdd.swift` (new): `provesOwnAdd(artist, request, setup)`: all of
  (a) every tag the add carried is on the artist (`setup.tagIds` = `magpie`; plus `finds.tagIds` = `magpie-find` for a
  Finds-mode add; Finds switched off since = no proof; empty tag set = no proof), (b) `rootFolderPath` equals the
  request's saved `root` (both `PathGuard.standardize`d, byte comparison; either missing = no proof), (c)
  `qualityProfileId` equals the profile the add set: Fast Start (`setup.qualityProfileId`) for a Try,
  `libraryQualityProfileId` for Add to library (nil = no proof). `forgetUnprovenAdd`: clears and saves `addSent`,
  `addedAt`, `addCommandBaseline`, `addRefreshDone`.
- `RequestRunner.swift` hook lines: the lost-add branch reads the set-up (none: `WriteGateError.disabled`, wait),
  adopts only on proof, else `ensure(.adding)`, `forgetUnprovenAdd`, then the existing `monitorExisting` (owner's
  artist: one album monitored, `wasMonitoredBefore` true if already monitored, never undone). The G7 join branch
  clears `addSent`/`addedAt`.
- `Sources/Requests/RequestStore+FalseUnlessRead.swift` (new): `@FalseUnlessRead` property wrapper + a
  `KeyedDecodingContainer.decode` overload: missing, null or non-Bool reads as false; encodes a plain Bool (file
  format unchanged). `MagpieRequest.addSent` uses it.
- `docs/decisions.md`: new "Round 37" heading with D580 only.

## Decisions
- D580 (row added). Interpretation recorded there: "Fast Start" in the brief means the profile the add was sent with;
  for Add to library that is "Magpie Lossless Preferred" (D136), since `libraryDestination` sends that, not Fast Start.
  Requiring Fast Start there would never adopt a genuine lost library add (safe, but a regression). Flag if the
  controller wants Fast Start strictly.

## Tests
New `Tests/RequestsTests/LostAddProofTests.swift` (5 tests, 12 cases):
- `ownerAddAfterLostPostIsNeverMagpies`: the scenario; `addSent` cleared, artist not created, album entry
  `!createdArtist && wasMonitoredBefore`; after `cancel` + 2 ticks no `PUT album/monitor {monitored:false}`, no
  artist POST/PUT/DELETE, album still monitored.
- `anyMismatchIsTheOwners` ×4: no tags; another root; another profile; Finds-mode add missing `magpie-find`.
- `provenLostFindsAddIsAdopted`: tags [1,2], Finds root, profile 4: adopted, `createdArtist`, mode finds, no 2nd POST.
- `followerWithLostAddNeverClaimsTheLeadersArtist`: the discovery-path variant.
- `corruptAddSentDecodesAsFalse` ×5: `"yes"`, null, 1, {}, missing; also checks a true round-trips as a plain Bool.
Existing genuine-lost-add coverage still green: `RunnerFixRoundTests.unclearAddAdoptsTheArtist` (POST lands, 504).
Updated: `RequestRunnerTests.interruptedAddIsStillMagpies` (its fake artist now carries tag `magpie`, as Magpie's add
would; it failed under the fix with no tags, as intended).

RED: `cd Packages/MagpieKit && swift test --filter LostAddProofTests` before the fix: 4 of 5 tests failed with 24
issues (all decode cases threw `typeMismatch`/`keyNotFound`; every mismatch case and the scenario recorded
`createdArtist` and `addSent == true`; the scenario showed `PUT album/monitor {monitored:false}` after Stop looking
and the owner's album unmonitored; the follower case ledgered artist 7 as created). `provenLostFindsAddIsAdopted`
passed (expected: it pins behaviour that must not regress).

GREEN: `swift test --filter LostAddProofTests`: 5/5. Full `swift test`: every suite passed (89, 43, 232, 589, 299,
191, 47, 23, 43, 254, 24, 69, 2, 314) except one run of `OutsideArtHardeningTests.theRealTransportStopsReadingPastTwoMegabytes`
(283-test suite, 1 issue: `sentBytes < 3 MB`), unrelated to this change (outside art transport); it passed in the
first full run and 3/3 isolated re-runs: a load-timing flake.

`scripts/check-writes.sh`: exit 0 ("G1 check: no write verbs outside LidarrWriteGate ...").

App tests: not run. No App/ file changed; `addSent` keeps its public `Bool` API (the wrapper is transparent).

## Files changed
- Packages/MagpieKit/Sources/Requests/RequestRunner.swift (hook lines only)
- Packages/MagpieKit/Sources/Requests/RequestRunner+LostAdd.swift (new)
- Packages/MagpieKit/Sources/Requests/RequestStore.swift (one attribute)
- Packages/MagpieKit/Sources/Requests/RequestStore+FalseUnlessRead.swift (new)
- Packages/MagpieKit/Tests/RequestsTests/LostAddProofTests.swift (new)
- Packages/MagpieKit/Tests/RequestsTests/RequestRunnerTests.swift (one fixture)
- docs/decisions.md (Round 37 heading + D580)

## Self-review
- No new write shape; no gate change; check-writes*.sh untouched.
- Proof failure leads to `monitorExisting`, which may send one `PUT album/monitor` (an existing shape) for an
  unmonitored album of the owner's artist: the brief's "existing monitor-one-album path".
- `forgetUnprovenAdd` saves through `mutate` before `monitorExisting` writes (its `sendMonitor` persists again, M6).
- A failed save leaves `addSent` false in memory: the safe direction.

## Concerns
1. A genuine lost add that landed but whose artist the owner changed before the next pass (tag removed, profile or
   root changed) is now treated as the owner's: Magpie's artist stays in Lidarr untracked (no clean-up). Safe
   ("when in doubt, don't write"), but an orphan is possible.
2. A request that joins another after its own lost add forgets that add; if that add had landed, the artist is
   treated as the leader found it (by the leader's own proof), never as this request's.
3. Add to library uses its own profile as proof (see Decisions); confirm.
4. A damaged `addSent` no longer sets the whole requests file aside: only that flag reads false.
5. `docs/decisions.md`: R37A will add its own Round 37 heading/rows; expect a trivial merge conflict on the heading.
6. One unrelated flaky test seen (above).

## Not done
App test suite not run (no App/ change). No FLOWS.md edit (not in the brief).

---

# Fix round 1 (security review: I1, M1–M4, L1, L2)

Order: plumbing first (new optional request fields, `LidarrArtist.added`, harness `added` stamping and a
`currentSetup` hook), then the tests (RED), then the logic (GREEN).

RED: `swift test --filter "LostAddProofTests|RequestRunnerTests|RunnerFixRoundTests"`: 58 tests, 31 issues, failing
`notThisRequestsAddIsTheOwners` (all 5 cases adopted the artist, and Stop looking sent `PUT album/monitor
{monitored:false}` and left album 31 unmonitored), `theSentProfileCountsNotTodaysSetup`, `ownLedgerEntryProvesIt`,
`addSavesWhatItSends`. Already passing before the logic change (no RED, stated plainly): `addToLibraryLostAdd`
(round 0 already used the library profile), `noSetupWaits` (round 0 already waited), `ArtistAddedTests` (written after
the DTO plumbing).
GREEN: same filter 58/58; `ArtistAddedTests` 2 tests (9 cases) pass.

## I1: this request's add, not just a Magpie add
`LidarrArtist.added` is decoded with the existing lenient `c.date` (string only, .NET fractions; anything else nil).
`addArtist` saves, with `addSent` and before the POST: `addSentAtServer = serverNow()` and `addArtistBaseline`, the
highest id in the `GET /artist` read that `addOrMonitor` just made (0 if none). `provesOwnAdd` requires `artist.id >
baseline` and `added ∈ [sent − 120 s, sent + 15 s + 120 s]` (`lostAddClockSkew`, `lostAddLanding` = the transport's
15 s timeout). Tests: `notThisRequestsAddIsTheOwners` ×5 (added −3 d, +1 d, −10 min; id 9 ≤ baseline 10; no `added`):
not adopted, `addSent` cleared, album entry `!createdArtist && wasMonitoredBefore`, and after Stop looking: no unmonitor
PUT, no artist write, album 31 monitored, state `.cancelled`.

## M1: compare with what was sent
New optional `MagpieRequest.addTagIds`, `addQualityProfileId` (with `root`, already saved). `provesOwnAdd` no longer
takes the set-up. Test `theSentProfileCountsNotTodaysSetup` (set-up now profile 8, tags [5]; artist has the sent 4/[1]):
adopted. `addSavesWhatItSends` checks a real add saves all of it (baseline 30, tags [1], profile 4, root).

## M2: Add to library
`addToLibraryLostAdd` ×2: sent profile 9 (library), artist 9 adopted; artist 4 (Fast Start) the owner's.

## M3: no set-up
`noSetupWaits`: no writes at all, `addSent` still true, ledger empty.

## M4: the request's own ledger entry
`ledgerProvesOwnAdd`: an entry with `requestId == id` and `created(artist)` (same id and MBID) proves it, checked first.
A failed ledger read throws (the request waits). Test `ownLedgerEntryProvesIt` (artist untagged, profile 7, no
`added`): adopted, album ledgered as created.

## L1
`stopLookingLeavesTheOwnersAlbum` asserts `.cancelled`; used by the owner scenario and all I1 cases.

## L2
D580 says ledgers poisoned before this fix aren't revisited.

## Other changes
- `forgetAdd` clears `addSent` and everything recorded with it; used by `forgetUnprovenAdd` and the G7 join.
- `interruptedAddIsStillMagpies` now saves what was sent and gives the artist `added`.
- New `Tests/LidarrKitTests/ArtistAddedTests.swift`.

## Concerns (fix round 1)
- Requests saved by an earlier build in the middle of a lost add have no sent record, so their artist is the owner's
  (unless their own ledger entry exists). That's safe, but it can leave an untracked Magpie artist.
- The landing window is the client timeout plus skew. If Lidarr finishes a slow add after the 15 s client timeout
  (a slow metadata lookup), more than 135 s after sending, the artist counts as the owner's (safe, possible orphan).
- An Add-to-library artist whose profile changes before the next pass (Lossless watch, D136) is not adopted.

## Files changed (fix round 1)
Sources/LidarrKit/DTOs.swift, Sources/Requests/RequestStore.swift, Sources/Requests/RequestRunner.swift (hook lines),
Sources/Requests/RequestRunner+LostAdd.swift, Tests/RequestsTests/LostAddProofTests.swift,
Tests/RequestsTests/RunnerHarness.swift, Tests/RequestsTests/RequestRunnerTests.swift,
Tests/LidarrKitTests/ArtistAddedTests.swift, docs/decisions.md (D580 rewritten).

## Gates (fix round 1)
Merged the latest `v0.0.1-custom` first (already up to date). Full `swift test`: exit 0, every suite passed (89, 43,
232, 595, 299, 191, 47, 23, 283, 43, 256, 24, 69, 2, 314). `scripts/check-writes.sh`: exit 0. App tests not run
(nothing in App/ changed).
