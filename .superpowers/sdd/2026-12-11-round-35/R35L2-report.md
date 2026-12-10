# R35L2 report: "no root folder in Lidarr for where New music goes" on the iPad

Branch `r35-l2` from `v0.0.1-custom` (07b76381). Decisions D555–D558 (D559 unused).

## Root cause (reproduced from code and fakes)

The owner's line is the Lidarr page's "New music goes to: None yet: add one in Lidarr" (`LidarrPageCopy.noRoot`), and the
Finds page's library step then refuses with "Choose where new music goes first (Settings › Lidarr)". Sequence:

1. The iPad gets the iPhone's settings (C1) and shared sign-ins (K1). Neither carries the Lidarr or Finds set-up
   (D431, D439), so on the iPad `lidarrSetup.rootFolderPath` is nil and `findsSetup.findsRoot` is nil.
2. Lidarr has two roots (the main one and the phone's Finds folder). `adoptOnlyRoot` adopts only when Lidarr has
   exactly one root **in all** (base `App/AppModel+Requests.swift:280`), so nothing is adopted.
3. The owner opens Finds set-up and, as the page asks, confirms the Finds folder first (`confirmFindsRoot` allows it:
   no main root is set, so nothing conflicts).
4. "New music goes to" (base `App/Screens/Settings/RequestsSettingsView.swift:211-229`) now filters the Finds folder out
   (`roots` = 1), shows a picker only for `roots.count > 1`, has no chosen root, Lidarr *was* read, so it falls through
   to "None yet: add one in Lidarr". There is no way to choose the one remaining root.
5. The library step needs the main root (base `App/AppModel+Finds.swift:73`, `.mainRootFirst`): set-up can't finish.

R34L1 didn't see it because its tests always chose "New music goes to" before the Finds folder
(base `Tests/MagpieTests/Accounts/FindsSetupSharedIPadTests.swift:30`). The iPhone never met it because it chose its main
root first (or had one root when it connected).

A second, independent path to the same words: the audit read the folders with `try?`
(base `Packages/MagpieKit/Sources/LidarrKit/Audit.swift:42`), so a `/rootfolder` that answered 5xx/404, a non-list
(e.g. a proxy's HTML), items none of which decode, a timeout, or a 401/403 on that read alone, became `roots = []` with
`reachable = true`: `lidarrReach == .read`, "no root folder". Fixed too (D556).

### Every path to "no root folder" and what the device needs (req. 1)

- **URL**: `LidarrConnection.base` from the Keychain (shared via iCloud Keychain under K1, or typed). `status` and
  `rootfolder` use the same `endpoint.url(base, "api/v1/…")`, so trailing slash / base path / http vs https can't make
  one succeed and the other fail (pinned: `everyAddressFormReadsTheFolders`, 4 forms).
- **API key**: same Keychain item (shared under K1; per device otherwise). A missing key means no `lidarr` at all
  (Settings says Not connected). A wrong key: `/system/status` 401/403 → `.keyRejected` ("Connect Lidarr Again" opens
  the connect sheet). Now also when only `/rootfolder` refuses it.
- **Consent / network gates**: `plainHTTPConsent` per device (`.needsAllow`, nothing sent), Local Network denied for a
  home address (`.localNetworkOff`), ATS (`connectLidarr` refuses before sending). None reach "read".
- **Reach**: `.read` needs `lidarrStatus.reachable` **and now** `rootsFailure == nil`.
- **`rootfolder` read and decoding**: `LossyArray<RootFolder>`; `id` required, `path` optional (""); extra fields
  ignored. Checked against the dev stack's Lidarr 3.2.0.5144 (127.0.0.1, one read-only GET): same shape as the
  fixture (`name, path, defaultMetadataProfileId, defaultQualityProfileId, defaultMonitorOption,
  defaultNewItemMonitorOption, defaultTags, accessible, freeSpace, totalSpace, id`). Decodes with `unmappedFolders`,
  `isCalibreLibrary`, missing `accessible`/`freeSpace`, `freeSpace: 1e300`, 600 roots.
- **Caching / snapshot**: none for roots; `lidarrStatus` is in memory, refreshed by each audit. The settings snapshot
  never carries Lidarr/Finds set-up (only the Navidrome Finds/main *library* ids).
- **Which instance**: `lidarrClient` from the one connected `LidarrConnection`; `lidarrAudit` adopts only into the
  Lidarr it read (A-M4).
- **Errors as an empty list**: before this round, every `/rootfolder` failure was an empty list (path 2 above). Now
  each says what failed.

## What was built

- **D555** `adoptOnlyRoot` counts roots besides this device's confirmed Finds folder (`AppModel.newMusicRoots`), only
  from folders that were read, and runs again when the Finds folder is confirmed. Two or more left: never guessed.
  `AppModel.newMusicRootRow` (new `App/AppModel+NewMusicRoot.swift`) decides the row; the picker shows whenever there is
  something to choose (2+, or 1 with nothing chosen). The view only draws it.
- **D556** `LidarrAudit.rootsFailure: LidarrReadFailure?` (`keyRejected`, `http(status:)`, `unreadable`,
  `notAnswering`) from `LidarrClient.checkedRootFolders()` (an answer with items none of which are folders is
  unreadable). `LidarrReach.foldersUnread(_)`: "Lidarr answered <this iPhone/iPad>, but its folders couldn't be read
  (it answered with error N | its answer wasn't a list of folders | it stopped answering). Try again in a moment.",
  short "Folders couldn't be read", `exclamationmark.triangle`, Try Again (once at a time, as M5). Shown on the Finds
  page, under the Lidarr row, on "New music goes to", the Finds row and the Settings row (never "Connected"). A 401/403
  on the folders is `.keyRejected`. The confinement reads (`rootFolders()`) are unchanged.
- **D557** read with only the Finds folder: "Only your Finds folder: add another in Lidarr".
- **D558** the phone's Finds folder is confirmed again by the owner on the iPad (G2: never inferred); nothing is
  created or written (root folders are on the gate's never-call list; Finds set-up is local).
- No diagnostic row was built (req. 4 applies only if not reproduced); the failure line itself now names what failed.

## Tests

RED (hosted, own simulator "Magpie R35L2", `-only-testing:MagpieTests/NewMusicRootTests`, before any fix):
```
findsFolderChosenFirstOnTheIPadCompletesSetUp() [Failed]
  Expectation failed: model.lidarrSetup?.rootFolderPath == "/music/library"  → nil
  Caught error: .mainRootFirst
aFolderReadErrorIsNotNoRootFolder(status:) 404/500/502 [Failed]  model.lidarrReach → .read
aFolderAnswerThatCantBeReadIsNotNoRootFolder() [Failed]           model.lidarrReach → .read
aFolderReadThatTimesOutIsNotNoRootFolder() [Failed]               model.lidarrReach → .read
aFolderReadRefusedIsTheKey() [Failed]  model.lidarrReach == .keyRejected  → .read
```
RED (package, `swift test --filter RootFolderReadTests`): compile failure only, `value of type 'LidarrAudit' has no
member 'rootsFailure'` (20 errors). That RED is a missing API, not behaviour; the behaviour RED is the hosted one above.

GREEN:
- `swift test` (Packages/MagpieKit): **2493 tests, all passed** (15 runs). New: `RootFolderReadTests`, 10 tests
  (13 cases).
- Hosted, own simulator: `NewMusicRootTests` + `LidarrReachTests` + `FindsSetupSharedIPadTests` + `TryAndSettingsTests`
  + `Round14ActionsTests` + `LidarrAndMergedSearchTests` + `Round12HomePagesTests`: **103/103 passed**.
  New: `NewMusicRootTests`, 10 tests (12 cases).
- Hosted, whole `MagpieTests` target (own simulator): 2290 tests, 2281 passed, 7 skipped, **1 failed**:
  `FindsSetupTests.libraryMustBeTheSameFolder` expected `.mainRootFirst` after the Finds folder was confirmed first
  with two roots, which is the behaviour D555 deliberately changes. Amended: it now expects the other root to be
  adopted, then clears it and still expects `.mainRootFirst`. Re-run `FindsSetupTests` + `NewMusicRootTests`: 22/22
  passed. The whole target was not re-run after that one-test change.
- `scripts/check-writes.sh`: exit 0 (two runs). Not touched. UI tests not run.
- Amended test file: `Tests/MagpieTests/FindsSetupTests.swift`.

## Files changed

App: `AppModel+NewMusicRoot.swift` (new), `AppModel+LidarrReach.swift`, `AppModel+Requests.swift` (adoptOnlyRoot),
`AppModel+Finds.swift` (one hook line), `Screens/Settings/RequestsSettingsView.swift` (rootPicker draws the row),
`Screens/Settings/SettingsSummaries.swift`, `Screens/Setup/LidarrReachNotice.swift`.
Package: `LidarrKit/Audit.swift`, `LidarrKit/LidarrClient.swift` (`checkedRootFolders`), `LidarrKit/DTOs.swift`
(`LossyArray.count`). Tests: `Tests/MagpieTests/Accounts/NewMusicRootTests.swift`,
`Packages/MagpieKit/Tests/LidarrKitTests/RootFolderReadTests.swift`. Docs: `docs/decisions.md` (Round 35 section,
D555–D558), `docs/FLOWS.md` §g.

## Self-review

- Req. 1 traced above; req. 2 the owner's sequence with phone → K1 → C1 → iPad, URL forms, extra/missing fields, a
  large list, 3 roots, only-Finds, empty, each failure kind; req. 3 root cause fixed, no error shown as none, key case
  goes to Connect Lidarr Again, the phone's Finds folder is offered and completes with no Lidarr write (asserted: no
  non-GET `/api/v1/` request on the iPad); req. 5 no writes, check-writes untouched; req. 6 own simulator; req. 7 rows
  and FLOWS.
- Copy: text plus symbol, plain words, "Lidarr" only on Settings pages; British spelling; device named by DeviceCopy.
- A cancelled audit read now reads "it stopped answering" (Try Again) rather than "none"; judged the safer side.

## Concerns / not done

- The fix rests on reproducing the exact words by code and fakes; I could not see the owner's iPad. If the owner sees
  anything other than the picker or the chosen main root after this build, the new line says which read failed.
- D555 adopts the one remaining root automatically once the Finds folder is confirmed (as `adoptOnlyRoot` always did for
  a single root). If the controller prefers an explicit pick, drop the `confirmFindsRoot` hook line: the picker
  still offers the one root (D555's row rule), and the test's adoption expectation becomes a `chooseRoot` step.
- The iPad cannot tell which root the phone uses for Finds (D558); the owner picks it again. Not built: any marker.
- No diagnostic "Copy Lidarr check" row (req. 4 not triggered). UI tests not run (no UI changed beyond a row's content).

---

# Fix round 1 (controller rulings, verdict "Needs fixes")

Supersedes the D555 behaviour above: **nothing is adopted from the Finds choice**. The "D555 adopts automatically"
concern above no longer applies.

## Per finding

- **I2 + I1: no silent adoption.**
  - Removed the `confirmFindsRoot` hook.
  - `adoptOnlyRoot` is back to "exactly one root in all, not the Finds folder". It now also needs the list read whole
    (`rootsFailure == nil`) and the root not `accessible: false`.
  - `newMusicRootRow`, with nothing chosen: one root left is `.use(path)`, a single "Use <path>" button
    (`folder.badge.plus`, `settings-root-use`), so the owner's dead end is now one deliberate tap. Two or more left is
    the picker.
  - With a root chosen and another candidate left, the row stays the picker, which is its Change action. The chosen root
    is always among the picker's options.
  - Swap: `findsRootCanReplaceMainRoot` and `confirmFindsRoot(_:replacingMainRoot:)`. On the Finds page, the root new
    music goes to stays tappable, with "New music goes here now. You can use it for Finds instead, then choose another
    folder for new music." Its confirmation adds "New music will stop going here. Choose another folder for it in
    Settings › Lidarr." Confirming clears the main root, and the row then offers what's left. The two are never the
    same folder.
  - I1: `isFindsRoot` counts a Finds set-up only when `findsSetup.lidarrScope == lidarrScope`.
- **M1:** `checkedRootFolders()` returns `(roots, listed)`. When some items are left out, the audit keeps the folders it
  read and sets `.partial(read:listed:)`, worded "only N of M could be read". Nothing is adopted from such a list. What
  was read can still be chosen explicitly.
- **M2:** an `accessible: false` root is never adopted. It is listed as "<path> (Lidarr can't reach it)".
- **M3:** the `.keyRejected` wording in `LidarrReachCopy.what` is kept, with a comment: it is unreachable because
  `lidarrReach` maps a refused key to `.keyRejected`, and keeping it lets the switch stay exhaustive without a `default`.
- **M4:** D555 and FLOWS §g now say where each choice is kept. The main root is kept on this device, per Lidarr instance
  (`LidarrSetup`). The Finds folder is kept on this device, per Lidarr instance and Navidrome account (`FindsSetup`).
- **M5:** two new tests.
  - `afterARelaunchTheOfferShowsAndNothingIsAdopted`: after a relaunch, the offer shows and nothing is adopted.
  - `aRootAddedSinceTheLastReadJoinsTheChoices`: nothing is adopted, the new root joins the picker, and the choice can
    be changed.

## Tests

- **RED:** compile failure only. The new API didn't exist yet (`.use`, `NewMusicRootCopy`, `replacingMainRoot`,
  `findsRootCanReplaceMainRoot`, `newMusicRootLabel`, `.partial`). There was no behavioural RED in this round.
  - Package: "type 'LidarrReadFailure?' has no member 'partial'".
  - The hosted file didn't compile.
- **New and changed hosted tests in `NewMusicRootTests`.**
  - Changed: the owner's test now expects `.use` and one `chooseRoot` tap.
  - New:
    - `aWrongFindsFolderCanBeSwappedWithTheMainRoot`
    - `anotherLidarrsFindsFolderShapesNothing`
    - `afterARelaunchTheOfferShowsAndNothingIsAdopted`
    - `aRootAddedSinceTheLastReadJoinsTheChoices`
    - `aPartlyReadListAdoptsNothing`
    - `anUnreachableRootIsMarkedNotAdopted`
    - `oneReadableRootInAllIsStillAdopted`
  - `FindsSetupTests.libraryMustBeTheSameFolder` is back to expecting no adoption, and now asserts the `.use` offer.
- **New package test:** `RootFolderReadTests.aPartlyReadListIsPartial`.
- **GREEN:**
  - `NewMusicRootTests` + `FindsSetupTests`: 29/29.
  - The **whole `MagpieTests` hosted target** on my own simulator, which I have since deleted: 2297 tests, 2289 passed,
    0 failed, 7 skipped, 1 expected failure (a known-issue test that was already there).
  - `swift test`: 2495 tests. One failed during the run: `GenreGroupsTests.twoThousandGenresAreFast`, a wall-clock
    limit of 250 ms, which measured 718 ms while the hosted target was running alongside. It has nothing to do with this
    change. Re-run on its own, `GenreGroupsTests` passed 16/16.
  - `scripts/check-writes.sh`: exit 0. Not touched.

## Commits (fix round 1)

- 2899d2cc tests (RED)
- 6b051846 code
- 47b09c5f docs (D555 rewritten, D556 partial, FLOWS §g)

## Concerns

- No behavioural RED for I1. The test may have passed before the fix if `findsSetup` was reloaded during
  `connectLidarr`; it guards the rule either way.
- The swap clears the main root but leaves the Navidrome main library alone. `reconcileMainLibrary` already drops a main
  library that has become the Finds library.
- UI tests were not run. The existing UI tests tap `settings-root` only when two roots are offered and nothing is chosen,
  and that is still the picker.

---

# Review minors (after the re-review approved fix round 1)

- **N2:** `findsRootProblem` now returns `.foldersNotRead` whenever `lidarrStatus.rootsFailure != nil`, whether the list
  failed outright or was only partly read. That also covers the swap: `findsRootCanReplaceMainRoot` turns false, and
  `confirmFindsRoot(_:replacingMainRoot: true)` throws, keeping the main root.
  - The wording, shown under each root on the Finds page: "Not all of Lidarr's folders could be read, so the Finds folder
    can't be chosen yet. Try again at the top of this page."
  - Try Again stays reachable: the Finds page's notice shows `.foldersUnread`, and its action is Try Again.
  - Tests: `aFindsFolderIsNotConfirmedFromAPartlyReadList` (the normal path) and `theSwapIsNotTakenFromAPartlyReadList`
    (the swap path).
- **N1:** `anotherLidarrsFindsFolderNeverBlocksItsOnlyRoot`. Lidarr B, connected with another key, answers a single
  root at A's Finds path. With B connected, the test puts A's `findsSetup` back in memory (scope A) and clears B's main
  root. It then expects:
  - `isFindsRoot` is false;
  - the row is `.use("/music/samples")`;
  - `adoptOnlyRoot` adopts that root.
  - Its first version passed even with the guard removed, because `connectLidarr` already reloads the Finds set-up. So
    the test now injects A's set-up by hand.
  - **With the `lidarrScope` guard removed**, the run failed on all three expectations:
    "`!model.isFindsRoot("/music/samples")` → false", "`newMusicRootRow` → `.onlyFinds`", and
    "`rootFolderPath` → nil".
  - With the guard restored, it passes. I left `anotherLidarrsFindsFolderShapesNothing` as it was: it pins the path
    through `connectLidarr`.
- **Tests:**
  - `NewMusicRootTests` + `FindsSetupTests` on my own simulator (deleted afterwards): 32/32 passed.
  - `swift test`: 2494 tests in 15 runs, 0 failures. I had counted 2495 last time and didn't change the package in
    this step, so the one-test difference is probably my counting; it isn't from this change.
  - `scripts/check-writes.sh`: exit 0.
- **RED:** the N2 tests failed to compile because `.foldersNotRead` didn't exist yet. N1's RED is the guard-removed run
  above.
