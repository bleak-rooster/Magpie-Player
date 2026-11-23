# R29X2 report: crash hunt on round 29 E1 (the library switch, its journal, Aurral only, offline, busy)

**Status:** DONE_WITH_CONCERNS (see "Suspects" and "Not done").

Branch `worktree-agent-a1533ca2c9162748d`. It started from `main`, then merged `v0.0.1-custom` at ae1a01c (E1 merged).
Simulator "Magpie X1". Every fix is inside E1's files (`App/AppModel+LibrarySwitch.swift`,
`App/AppModel+LibrarySource.swift`, E1's block in `App/AppModel.swift`, E1's UI test). No other workstream's file was
touched.

## Sweep

| Area | Cases run | Crashes / real issues |
|---|---|---|
| Kills at every journal step (`afterStep`, the account-switch step, relaunch) | 60 seeded cases (2 seeds × 30): 5 operations × random first kill (7–8 points, or none) × random second kill during the resumed run × launch before first unlock × double tap, one invariant | 2 (hunts 1, 6) |
| Launch before first unlock (`.notReady` journal, locked Aurral Keychain) | 2 targeted cases plus the fuzz's locked launches | 2 (hunts 1, 6) |
| Try Again racing a launch resume / an unlock | 1 targeted case | 1 (hunt 2) |
| Account changes: sign-out during an account switch, a double-confirmed account switch, a wrong password (E1's existing test) | 2 targeted cases plus the fuzz's double taps | 2 (hunts 3, 5) |
| Busy wake (no hang, no missed wake, no loop) | 2 seeded runs × 2,000 steps on an injected clock (hostile seconds, clock moving both ways, early and late wakes) plus 1 targeted case | 1 (hunt 4) |
| Journal file decoding | 1,500 JSONFuzzer mutations of a full journal | 0 |
| Switch while downloading (a fetch that ignores cancellation), while playing, busy, in Offline mode, with the car | 2 targeted cases | 0 |
| Deletion safety (erase only `fromScope`, only after the journal's save) | Code read, plus sentinels outside the old scope in each of the 60 fuzz cases | 0 |
| Swift 6 strictness on E1's new types and Tasks | Build log | 1 diagnostic (UI test helper; no runtime race) |

## Real issues

### Hunt 1: an account switch resumed after a launch before first unlock deleted nothing and opened the wrong library

- **Root cause:** `App/AppModel+LibrarySwitch.swift:180` (fix round 2's m1 check) compares `discover.connection` with
  the journal's account. `DiscoverModel` loads that connection once, at init (`AurralConnectionStore.swift:185`). At a
  launch before first unlock the Keychain reads nil, so the connection is still nil when the journal finishes at
  unlock. The check then takes a switch that landed for one that never signed in. Nothing was deleted, the journal was
  removed, and with Navidrome beside, the library opened in **Navidrome (with Aurral)**: the new account has no saved
  choice yet, because its choice is saved at step (e). The old library's pictures, Home shelf and match-index snapshot
  were left behind.
- **Fix:** `(discover.connection ?? discover.store.load())`. The Keychain is asked again; it is unlocked by then.
- **Test:** `LibrarySwitchCrashHuntAppTests.hunt1_accountSwitchResumedAfterLockedLaunchFinishes`.
- **RED:**
  ```
  ✘ … :103:9: Expectation failed: next.isAurralOnly && next.session?.username == "sam"
  ✘ … :104:9: Expectation failed: !fm.fileExists(atPath: folder.path) && !fm.fileExists(atPath: oldHome.path)
  ```

### Hunt 2: an unlock during Try Again (or an in-app switch) started a second run of the same journal

- **Root cause:** `App/AppModel.swift` `protectedDataBecameAvailable` resumed when `finishingSwitch && resuming == nil`.
  That condition is also true while Try Again runs, and while an in-app switch runs. After a launch that waited for
  unlock, the unlock observer is still installed, and every later unlock posts the notification. So a lock and unlock
  during Try Again started a second run beside it: two teardowns, two erases, two opens, the notice and the VoiceOver
  line twice, and Discover's lists wiped after the new library had opened.
- **Fix:**
  - The unlock resumes only a journal waiting for unlock, or one whose run failed (`waitingForUnlock || switchFailed`,
    still with `resuming == nil`).
  - `retryLibrarySwitch` also returns while a resumed run is under way.
  - E1's `switch_beforeUnlockWaits` keeps passing. Protected data reads as available in that test, so its journal is
    in the failure state.
- **Test:** `hunt2_unlockDuringTryAgainRunsTheSwitchOnce`.
- **RED:** `✘ … :135:9: Expectation failed: cleared == 1`.

### Hunt 3: signing out during an account switch's sign-in signed the new account back in

- **Root cause:** `App/AppModel+LibrarySource.swift` `switchAurralAccount`. During `connectAurral`'s awaits, Settings
  stays live: only the source rows are disabled. A sign-out of everything there is followed by `connectAurral` saving
  the new account, and then the switch's finish opens that account's Aurral-only library, now and at every launch.
- **Fix:** after the sign-in, if `navidromeScope != fromScope` (signed out, or the library changed meanwhile), the new
  account is signed out again (`disconnectAurral`), the journal is removed, and the outcome is `.notAllowed`.
- **Test:** `hunt3_signOutDuringAccountSwitchStaysSignedOut`.
- **RED:**
  ```
  ✘ … :148:9: Expectation failed: outcome != .switched
  ✘ … :149:9: Expectation failed: model.session == nil
  ✘ … :150:9: Expectation failed: model.discover.connection == nil && f.aurralStore.load() == nil
  ✘ … :153:9: Expectation failed: next.session == nil
  ```

### Hunt 4: a busy library stayed busy for as long as the clock was set back

- **Root cause:** `App/AppModel+LibrarySource.swift` `isLibraryBusy` checked `now < busyUntil` against wall-clock time.
  A clock set back an hour after a 30 s 429 had these effects for the whole hour:
  - every library request was refused unsent, with `.busy(retryAfter: 3630)`, past D372's 900 s cap;
  - downloads and covers were held;
  - the wake re-armed every 900 s.
- **Fix:** more than 900 s left reads as a clock that moved: not busy.
- **Test:** `hunt4_busyAfterTheClockIsSetBackEnds`.
- **RED:**
  ```
  ✘ … :170:9: Expectation failed: !model.isLibraryBusy
  ✘ … :172:9: Expectation failed: model.librarySource.busyUntil == nil
  ✘ … :161:6: Caught error: .busy(retryAfter: 3630)
  ```

### Hunt 5: an account switch confirmed twice ran twice, and the second signed the new account out

- **Root cause:**
  - Settings › Aurral's Sign In isn't disabled while an account switch signs in, so the warning can be confirmed again.
  - `switchAurralAccount`'s guard (`!finishingSwitch`) is set only once the finish starts, so the second call passed
    it.
  - With hunt 3's check, the second call then found the scope changed and signed the new account out. Before hunt 3,
    it ran a second finish beside the first.
- **Fix:**
  - `LibrarySourceState.accountSwitchSigningIn` is held from the guard to the end of `switchAurralAccount`.
  - `switchAurralAccount` and `switchLibrary` both refuse while it is set.
- **Test:** `hunt5_accountSwitchConfirmedTwiceRunsOnce`.
- **RED:**
  ```
  ✘ … :174:9: Expectation failed: model.isAurralOnly && model.session?.username == "sam" && model.discover.connection?.username == "sam"
  ```

### Hunt 6: a journal that waited for unlock and then read as damaged left a switch "finishing" for ever (found by the fuzz)

- **Root cause:** `App/AppModel+LibrarySwitch.swift` `resumeLibrarySwitchIfNeeded`.
  - The `.notReady` branch sets `finishingSwitch` and `waitingForUnlock`.
  - At unlock the journal decodes as damaged, for example a later build's version 2. `load()` then removes it and
    returns `.none`, as D379 says.
  - The `.none` branch only returned `false`. The library opened, but both flags stayed set.
- **Effects until a relaunch:**
  - the car said **locked** for good;
  - both switches returned `.notAllowed`;
  - `forgetStaleAurralOnlyChoice` never ran;
  - with no library to open, the phone would show "Finishing the switch…" for ever.
- **Fix:** `.none` clears both flags.
- **Test:** `hunt6_damagedJournalAfterUnlockLeavesNoSwitchFinishing`.
- **RED:** run against the final test with the fix reverted.
  ```
  ✘ … :196:9: Expectation failed: !next.librarySource.finishingSwitch && !next.librarySource.waitingForUnlock
  ✘ … :197:9: Expectation failed: CarPlaySceneDelegate.availability(next) != .locked && … != .switching
  ✘ … :199:9: Expectation failed: await next.switchLibrary(to: .aurralOnly) == .switched
  ```
- **How it was found:** `fuzz_killsAndOperations` first failed on cases such as
  `toNavidrome kill1=journalCleared kill2=audioDeleted locked=true`. Its test double then read "not ready" with no file
  there, which the real file never does. The double is fixed: "not ready" only while a file exists. The real path is
  the damaged journal above.

### Swift 6 strictness

`Tests/MagpieUITests/AurralOnlyFirstRunUITests.swift:8`: `launch()` isn't main-actor-isolated but is called from
`@MainActor` tests. That gives three isolation warnings, the only ones from E1's files. It is now `@MainActor`, like
the other UI tests' launch helpers. No runtime race: it was only ever called on the main actor.

## Seeded fuzz (new: `Tests/MagpieTests/LibrarySwitchJournalFuzzAppTests.swift`)

- **`fuzz_killsAndOperations(seed:)`** (seeds `0x29290001`, `0x29290002`; 30 cases each; about 2 s for both):
  - **Operations:**
    - Navidrome → Aurral only;
    - Aurral only → Navidrome;
    - sign out of Aurral as a switch;
    - account switch, alone;
    - account switch, beside Navidrome.
  - **Variations per case:** a random first kill, or none; a random second kill during the resumed run; a launch
    before first unlock (locked Aurral Keychain, `.notReady` journal); a double tap when nothing is killed.
  - **Invariant:**
    - no journal is left;
    - nothing is finishing or failed;
    - exactly one library is open, with the expected source and user;
    - the scope changed exactly when the switch landed;
    - the old library's downloads and Home shelf went exactly when it landed;
    - sentinels outside the old scope (another Home shelf, another match-index snapshot, a file in `Magpie/`) are
      never deleted.
- **`fuzz_busyWakeLiveness(seed:)`** (2 seeds × 2,000 steps, injected clock, no sleeps; the wake is turned off and
  called by hand):
  - never busy more than 900 s ahead;
  - a wake is always 1…900 s, and so is a refusal's `Retry-After`;
  - one wake past every wait ends it.
- **`fuzz_journalFileNeverTrapsAndNamesOnlyAScope`:** 1,500 JSONFuzzer mutations.
  - A read never traps.
  - A damaged journal reads as none and is removed.
  - A journal that reads is version 1, with a scope that matches the scope-name pattern.

## Suspects not reproduced (not fixed)

1. **A journal unreadable while the phone is unlocked** (`Data(contentsOf:)` fails on a file that exists: EIO, or a
   directory at the path) shows "Couldn't finish changing your library." with Try Again for ever. Try Again reads
   `.notReady` again and returns. Nothing in the app makes such a path, so it is not reproduced in real conditions. A
   narrow fix would read a path that exists but isn't a regular file as damaged.
2. **An account-switch journal readable while the Aurral Keychain is still locked:** hunt 1's Keychain read returns
   nil, and the switch is abandoned (deletes nothing; the library opens as saved). The journal
   (`completeUntilFirstUserAuthentication`) and the Keychain item become readable together at first unlock, so it is
   not reproduced.
3. **`switchAurralAccount` checks the new Aurral's version from `/api/health` only.** It doesn't re-check the
   bootstrap's contract after the sign-in, so an Aurral reporting 3 with contract 1 would get Aurral only. Not a
   crash; not reproduced against the stubs.
4. **`navidromeScope` and the match-index snapshot name use `endpoint.bases[0]`.** That would trap on a session with
   no addresses. Every E1 path builds one address or more; a saved Navidrome session decoded with none would trap.
   This predates E1 and is outside its files.
5. **A double tap of Sign out of Aurral as a switch:** the second call runs mid-switch and sees no session, so its kind
   is `.aurralOnly` and it signs out of Aurral before step (e). The end state is the same (the fuzz's double taps
   pass). Listed, not changed.
6. **Settings › Aurral's Sign In** (C's `AurralSettingsView.swift`) could also be disabled while an account switch
   runs. Hunt 5 fixes the model, which is enough. The UI change is for its owner.

## Decision lines (behaviour changes, for the controller)

- **D378, add:** "Signing out while an account switch's new sign-in runs stays signed out: the new account is signed
  out again and the journal goes (crash hunt R29X2, hunt 3). While an account switch signs in, neither switch can start
  again (hunt 5)."
- **D379, add:**
  - "An account switch's journal is checked against the Aurral account in the Keychain when none was read at launch
    (a launch before first unlock) (hunt 1)."
  - "An unlock resumes only a journal waiting for unlock or one whose run failed; Try Again does nothing beside a
    resumed run (hunt 2)."
  - "A journal that waited for unlock and then reads as damaged leaves no switch finishing (hunt 6)."
- **D382, add:** "More than 900 s left on a busy wait reads as a clock that was set back: the library is not busy
  (hunt 4)."

## Tests

- **Hosted, on Magpie X1:** **396 tests in 28 suites passed, 0 failed** (45.9 s; result bundle
  `scratchpad/x2/final1.xcresult`). The run covered:
  - the two new suites;
  - E1's eight: `LibrarySourceAppTests`, `LibrarySourceFixRound1AppTests`, `LibrarySourceFixRound2AppTests`,
    `AurralOnlyMatrixAppTests`, `LibrarySwitchDeletionAppTests`, `AurralOnlyFirstRunAppTests`,
    `LibrarySourceOfflineAppTests` and `LibrarySwitchJournalTests`;
  - the neighbours: `OfflineAppTests`, `OfflineEgressAppTests`, `OfflineSwitchAppTests`, `OfflineRecordsAppTests`,
    `OfflineMatrixAppTests`, `Aurral3AppTests`, `AurralPlaylistPlacementAppTests`, `OneRowPerFlowAppTests`,
    `DownloadsAppTests`, `AppModelTests`, `DiscoverAppTests`, `ConsentGateTests`, `CarPlaySignOutTabTests`,
    `EdgeCaseAppTests`, `AudioStoreAppTests`, `DownloadManagerTests`, `ResumableDownloadsTests`,
    `CarPlayControllerTests` and `CarPlayModelTests`.
- **`swift test`:** **2271 tests in 290 suites (12 runs), 0 failures, exit 0.**
- **`scripts/check-writes.sh`:** green after each fix.

## Not done

- The full hosted suite, `test-all.sh` and the check-writes selftest (controller gates).
- UI tests: only `AurralOnlyFirstRunUITests.testFirstRunAsksWhereYourMusicIs` was run after the helper's change
  (passed, 1 test). The dev-stack UI tests were not run.
- No push, merge or tag.
