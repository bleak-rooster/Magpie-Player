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
