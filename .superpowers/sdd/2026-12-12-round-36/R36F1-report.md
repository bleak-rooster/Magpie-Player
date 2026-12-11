# R36F1 report: everything Home's "Finish setting up" asks for, finished from Review

**Status:** DONE_WITH_CONCERNS (see Concerns). Branch `r36-f1`, based on `v0.0.1-custom` 64aabb0a, which has not moved since.

## Root cause

The owner's iPad got the iPhone's settings (C1) and its shared sign-ins (K1). The owner chose the Finds folder, then tapped R35L2's "Use /music/library". Home's card stays up while `showsFinishSettingUp` (`App/AppModel+Requests.swift:354`) holds. After those two steps, three conditions still held it, and nothing on screen named them:

1. **Allow changes was off on this device.** It is per device (D439), and a Lidarr that arrives by shared sign-ins starts with it off. `tryAvailability` returns `.changesOff` (`App/AppModel+Requests.swift:346`). This is the most likely blocker on the owner's iPad.
2. **"Set up Magpie in Lidarr" had not run on this device** (`.notSetUp`, l.347; and `findsStatus` `.needsSetUpAgain`, `App/AppModel+Finds.swift:148`). D542 required it to run on each device, even though the iPhone had already made every profile and tag. Run on the iPad, it would only have read them, but the button stays greyed until Allow changes is on.
3. **With Finds on, no Finds library was chosen** (`.notFinished`, `App/AppModel+Finds.swift:145`). The settings snapshot carries the library id, but never the Finds set-up (D431).

Review opened the long Lidarr page (`SettingsPage.finishSettingUp` returned `[.lidarr]`). The owner fixed its first row. The switch and the set-up button sat further down, under other settings, and nothing said they were what kept the card up.

Other conditions I checked:
- **Address consent** (`.addressNotAllowed`): needed only for a plain-http public address.
- **Lidarr unread or key refused**: this does not hold the card by itself. It blocks the steps that need Lidarr.
- **Stale state, all steps done but the card stays**: none found. The card is computed from observed state. A relaunch keeps every step; this is pinned, and `changedElsewhere` marks the link seen on the first read-in.

**A real bug found by the UI test.** Settings was presented by the card itself (`.sheet` on `FinishSettingUpCard`). The moment the last step was done, the card left Home and took Settings with it, mid-step and before any "All set". The RED screenshot is `RED-ipad-settings-pulled-away.png`: the root picked, then straight back to Home. This would also have happened on the old Lidarr page. Fixed: the card's sheets now live on `HomeView`.

## What was built

- **`Provisioner.found(client:)`** (LidarrKit, D561). This is `ensure`'s read step on its own. It takes no gate, so it cannot write. It returns every profile and both tags, matched by exact name and the same settings. It returns nil while anything is missing, so nothing is ever half adopted. It throws `.conflict` for a same-named profile set up differently. `ensure` was refactored to share the `Plan` step with no change in behaviour.
- **`AppModel.adoptFoundSetUp`.** One hook line each in `lidarrAudit()` and `connectLidarr`. While this device's set-up isn't complete and the audit saw all of Magpie's profiles plus `magpie-find`, it keeps the found ids. It does this only for the Lidarr it read (A-M4).
- **`AppModel.setUpChecklist`, `SetUpStep`, `SetUpChecklist`, `SetUpOutcome`, `FinishSettingUpCopy`** (`App/AppModel+FinishSettingUp.swift`).
  - Steps in order: allowAddress (plain-http public only), allowChanges, setUpLidarr, newMusicRoot, then findsFolder and findsLibrary while Finds is on.
  - `blocker` is D540's `lidarrReach` other than `.read` and `.needsAllow`.
  - A step is Done exactly when the card's rule no longer needs it, so `allSet == !showsFinishSettingUp`.
  - `setUpMagpieInLidarr()` wraps `provisionLidarr` and puts what happened into words.
  - `findsLibraryMissing(in:)` detects a missing Finds library.
- **`FinishSettingUpView`** (Settings › Finish setting up, `SettingsPage.setUpChecklist`).
  - An intro ("N steps left on this iPad…"), D540's notice when Lidarr isn't read, then one section per step.
  - Each step shows a symbol with its state in words: Done / To do / Didn't work.
  - Each control works in place: Allow This Address (the same alert), the switch, Set Up Magpie in Lidarr (progress, then Try Again with the reason), and New music goes to (`NewMusicRootControl`, extracted from the Lidarr page).
  - The Finds folder and library open the Finds page; its button there reads "Back to Finish setting up".
  - Finds off shows as an "Optional" row.
  - When nothing is left: "All set" with a Done button that closes Settings. Pull to refresh reads Lidarr again.
- **`SettingsPage.finishSettingUp(_:)`** now always returns `[.setUpChecklist]`.
- **The Lidarr page** shows "Finish setting up · N steps left" at its top while any step is left.
- **The Finds page** says when no library is at the Finds folder's path, with Try Again (D564).
- **`HomeView`** now hosts the card's Connect and Settings sheets (D562).
- **`RequestsSettingsView.provisionError`**'s default case uses `FinishSettingUpCopy.notReached`. Same words, with a curly apostrophe.

No new Lidarr write shape. `scripts/check-writes.sh` and its self-test are untouched (I didn't run the self-test).

## Decisions

D560–D565 are in `docs/decisions.md` under "2026-12-12 — Round 36". D566–D569 are marked spare. D561 amends D542. FLOWS §g has a new "Finish setting up" bullet, and its Code line is updated.

## Tests

**RED evidence** (outputs in the session scratchpad `evidence/`):
- **Package**: `swift test --filter ProvisionerTests` failed to compile with `ProvisionerTests.swift:177:58: error: value of type 'Provisioner' has no member 'found'` (×4 sites).
- **Hosted, compile**: `xcodebuild test -only-testing:MagpieTests/FinishSettingUpTests` failed with `value of type 'AppModel' has no member 'setUpChecklist'`, `'setUpMagpieInLidarr'`, `type 'SettingsPage' has no member 'setUpChecklist'` and others.
- **Hosted, behaviour**: run with the checklist built but before the adoption hook. 5 of 10 tests failed with 18 issues, for example:
  - `theOwnersIPadEndsWithNoCard`: `await eventually { model.lidarrSetup?.isProvisioned == true }` failed, `list.left == [.allowChanges, .findsLibrary]` failed, and `!model.homeShowsFinishSettingUp` failed. The owner's card stayed even after Allow changes and the library.
  - `lidarrNotAnsweringSaysSoAndRecovers`, `aPublicPlainAddressIsAStepDoneInPlace` and `aMissingFindsLibraryOrAWrongMappingSaysWhy` failed in the same way.
- **UI**: `FinishSettingUpUITests` on iPad failed at `XCTAssertTrue failed - new music goes to /music/library`. The screenshot after choosing the root showed Home with Settings gone; that was the sheet bug.

**GREEN**:
- `swift test` (Packages/MagpieKit): 2497 tests passed across 15 test runs.
- Hosted `FinishSettingUpTests`: 10/10.
- Related suites: 157/157 in 11 suites (SettingsTopLevel, FindsShelf, NewMusicRoot, LidarrReach, FindsSetup, VisualPass, AurralModeFeaturesApp, AurralRequestsApp, LibraryFindsApp, SettingsIPad, FinishSettingUp).
- Full hosted `-only-testing:MagpieTests`: 2316 tests in 221 suites passed, with 2 known issues (existing `withKnownIssue`, not mine). Run on my iPhone 18 Pro simulator.
- `FinishSettingUpUITests` with MAGPIE_IT=1 against the dev stack:
  - iPad Pro 11-inch (M5): `testReviewCompletesEveryStepOnIPad` passed (83 s).
  - iPhone 18 Pro: `testReviewCompletesEveryStepOnIPhone` passed (84 s).
  - The other test in each run skips by idiom.
- `scripts/check-writes.sh`: exit 0.

**New tests**:
- `FinishSettingUpTests` (10):
  - the owner's sequence, ending with no card and kept across a relaunch, with no Lidarr writes and no duplicate profile or tag;
  - set-up on the iPad reuses the iPhone's profiles and tags;
  - a missing tag is made, and only it (one POST through the gate);
  - a same-named profile set up differently says why, then recovers after a rename;
  - not answering says so and recovers;
  - a refused key says so;
  - a public plain address is a step done in place;
  - a missing Finds library or a wrong mapping says why;
  - the checklist and the card agree at every step;
  - no checklist without a Lidarr.
- `ProvisionerTests` +3: `found` reads without writing, finds nothing while anything is missing, and refuses a conflicting profile.
- `FinishSettingUpUITests` (2): iPad and iPhone.
- Updated: `SettingsTopLevelTests.entryPointsOpenTheirPage`, which now pins the checklist.
- The fake: `SharedFakeLidarr`, one Lidarr both devices talk to, which keeps what gets posted.

## Screenshots (I looked at each)

All in `/private/tmp/claude-501/-Users-dr-ecs-Dev-magpie/2422653c-888b-4673-a9f1-99e14a6ab135/scratchpad/shots-final/`:
- `ipad-home-card.png`
- `ipad-checklist-start.png` (Allow changes "To do" with its switch, set-up "Done" found by reads, New music goes to "To do" with Choose…, Optional Finds)
- `ipad-all-set.png` (All set and Done at the top, six green Done steps)
- `ipad-home-no-card.png`
- `iphone-checklist-start.png`
- `iphone-all-set.png`
- `RED-ipad-settings-pulled-away.png`

## Self-review against the brief

1. Root cause reproduced in a hosted test of the owner's sequence. Conditions listed above. No "done but stale" case found; a real presentation bug was found and fixed.
2. Clear checklist, each control in place, never a "go elsewhere" without taking you there. The Finds steps push the exact page.
3. Rows update live. "All set" offers Done. The card goes without a relaunch (UI test). Failures show Didn't work, the reason and Try Again.
4. Error paths covered: unreachable, key refused, partial set-up, iPhone-made profiles and tags adopted by reads (never duplicated), Finds library missing, mapping mismatch. All are recoverable on the checklist.
5. Tests as listed. No sleeps; the hosted tests poll with `eventually`.
6. No new write shapes.
7. My own simulators, both deleted.
8. Docs: D560–D565 and FLOWS §g.

## Concerns

- **The dev Lidarr was written to.** The first UI run made Magpie's `magpie` and `magpie-find` tags there through the gate; they were missing. Later runs found them by reads. So the UI test exercises Set Up when the tags are missing and adoption when they are present. It accepts either.
- **The UI test runs only with MAGPIE_IT=1** (dev stack), like the other Lidarr UI tests. It is not in `test-app.sh --ipad`'s automatic list, because its file name has no "IPad". Run it with `-only-testing:MagpieUITests/FinishSettingUpUITests`.
- **D561 changes D542's per-device rule.** A device now counts as set up as soon as it finds every profile and tag by reads, even with Allow changes off. Try still needs Allow changes. I think that matches the brief's "recognise and reuse … by reads". Flagged for the controller's ruling.
- **The iPhone's Finds folder is still the owner's choice on the iPad** (G2, D558). It is not suggested from the transferred Finds library id.
- **A same-named profile set up differently is still refused**, never adopted (G5). If the owner hand-edited one of Magpie's profiles in Lidarr, the step will keep saying to rename it.

## Not done

- No push, merge or TestFlight upload; the controller does those.
- `check-writes-selftest.sh` not run, since no scripts changed.
- No Release-config leg run.

## Review minors (security and spec review approved; no Critical or High)

The tests came first: eee7d63e. The compile RED was `no member 'checklistTitle'`, `'fullTitle'` and `'setUpCanRun'`. Once those compiled, M2's behaviour RED was: `FinishSettingUpAurralOnlyTests.swift:22: Expectation failed: !cold.showsFinishSettingUp` and `:23 !cold.homeShowsFinishSettingUp`.

- **I1** (ccfac353):
  - FLOWS §g's "Set-up is per device" bullet is now "Set-up is per device, and found by reads". It says Finds is "Not finished" until this device knows the profiles and both tags: found by reads when another device made them, or made here by Set up.
  - D542's status reads "Done (R34L1); amended by D561".
  - `docClaim_setUpIsFoundByReadsNotRunAgain` (hosted) quotes the FLOWS sentence. It proves Finds is `.on` with Allow changes off, set-up never tapped and no writes, and `.needsSetUpAgain` while the ids aren't known.
- **M1** (d6aaa061): `NewMusicRootControl` takes a `title`. The checklist passes `checklistTitle` ("Folder"). Every case's label is `Text(title).accessibilityLabel("New music goes to")`, so VoiceOver hears the full title. The Lidarr page keeps "New music goes to". Test: `theChecklistsRootRowIsNotTitledTwice`.
- **M2** (d6aaa061): `showsFinishSettingUp` now steps aside on `lidarrStepsAside`, the checklist's own rule, instead of `isAurralOnly`. It is a superset: it also holds before the session is back while Aurral only is saved. So "All set" and "no card" stay equal. Test: `FinishSettingUpAurralOnlyTests.signedOutAurralOnlyHasNeitherCardNorChecklist`.
- **M3** (d6aaa061): `AppModel.setUpCanRun` is true only when changes are allowed, there's no blocker and Lidarr has been read here. Set Up and its Try Again use it, so a failure no longer enables the button with changes off. Test: `setUpRunsOnlyWithChangesAllowed`.
- **L3** (ccfac353): the UI test header now says it writes only what's missing. On a fresh dev Lidarr that is the four profiles and two tags; once they exist, nothing. One correction to the review note: `dev/reset.sh` is what wipes the stack; `dev/bootstrap.sh` alone keeps what is there. The header says so.

**Runs after the minors**, on fresh simulators of my own ("R36F1m iPhone", "R36F1m iPad"; deleted afterwards):
- FinishSettingUpTests + FinishSettingUpAurralOnlyTests + related suites: 174/174 in 13 suites.
- `FinishSettingUpUITests` on iPad Pro 11-inch (M5): passed (84 s).
- `scripts/check-writes.sh`: exit 0.
- Full hosted `MagpieTests`: 2320 tests in 222 suites passed, with 2 known issues that were already there.
- `swift test`: 2497 passed, 0 failed (15 test runs).
- Fresh iPad checklist screenshot: `scratchpad/shots-final/ipad-checklist-minors.png`. It shows "2 steps left on this iPad", Allow changes To do, Set up Done (found by reads), New music goes to To do with its row titled "Folder", and Choose….
