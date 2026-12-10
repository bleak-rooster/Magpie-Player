# R35I2 report: landscape iPad Now Playing, arranged properly at every size

**Status:** DONE_WITH_CONCERNS (the owner's cover shapes are inferred; the RED run for margins and centring stopped early; see Concerns)
Branch: `r35-i2`, from `v0.0.1-custom` @ 07b76381. The integration branch hasn't moved since, so there was nothing to merge.

Owner (2026-12-11, build 35, iPad Pro or Air 11-inch, full screen, landscape): "the landscape now playing screen is completely inappropriately arranged. The album art is overlapping the content on the right, and it doesn't seem to be aesthetically arranged. This is imperative to be fixed."

## Commits
- `aa3a4b84` R35I2: landscape iPad Now Playing tests (RED): plan tests for the 13-inch, both 11-inches, mini, base and odd windows; a hosted 1180 × 776 balance test; a UI test with wide and tall covers that checks nothing the cover draws touches the column or a control, margins, gutter and centring
- `e6b1acf3` R35I2: the covers UI test (RED) reads only Now Playing's own controls and sets its library up before the test, so it doesn't hang
- `238b5551` R35I2: landscape iPad Now Playing is well arranged at every size: a cover that isn't square is cropped to its square instead of spilling over the right column; 48 pt margins match the gutter; the art is as tall as the room allows beside a column of at least 440 pt; Up next sits on the bottom row (D550, D551)
- `dd309026` R35I2: in landscape the column matches the art in lyrics mode too, Up next is centred in its room, and the 1180 × 776 hosted test allows for the host's safe area (D550, D551)
- `3ab675bd` Docs: R35I2 decision rows for landscape iPad Now Playing (D550–D552)
- (this report) Docs: R35I2 report

## 1. What R34I1 verified on, and why it missed this
R34I1 used the iPad Pro 13-inch (M5), the iPad Pro 11-inch (M5, 1210 × 834) and the iPad mini (A17 Pro), always with the showcase fake library's **square** 600 × 600 cover. Its frame markers sat on the art's *slot* (`np-art-frame`), not on what the cover actually draws. So nothing could see the bug: it is not tied to one size, it is tied to **covers that aren't square**.

## 2. Reproduction (before), and the cause
Simulators: my own iOS 27.0 devices, "R35I2 pro11" (iPad Pro 11-inch M5), "R35I2 air11" (iPad Air 11-inch M4), "R35I2 base" (iPad A16), "R35I2 mini" (iPad mini A17 Pro; the A20 Pro won't run on iOS 27.0), "R35I2 pro13" (iPad Pro 13-inch M5) and "R35I2 iphone" (iPhone 18 Pro). Never the shared "Magpie Tests" ones.

Fixture: the showcase fake library on 127.0.0.1, with a long title, lyrics and Up next. New in this round: `oddCovers`, which gives the first song a **wide 1200 × 675 cover** and the second a **tall 600 × 900** one; the rest stay square.

**The cause.** `NowPlayingView.art` drew `SleeveArt(image:, side: nil)`. Inside it, `image.resizable().scaledToFill()` sits in a `ZStack` with the placeholder, so the stack reports the *filled picture's* size, not the square it was offered. A wide cover therefore came out wider than its square. The slot's `.frame(width: side, height: side)` centred it, and nothing clipped it. The clip shape clips to the stack's own (wide) bounds, so it cut nothing.

Measured RED (UI test, XCUI frames in points):

| Device (landscape window) | Art slot | Drawn cover | Right column | What overlapped |
|---|---|---|---|---|
| iPad Air 11-inch / iPad A16 (1180 × 820) | x 24, 542 wide | x −187, **964 wide** | x 614 | The cover runs 163 pt into the column, over the title, artist and scrubber, and 187 pt off the left edge |
| iPad Pro 11-inch (1210 × 834) | x 24, 557 | x −192.5, **990 wide** | x 629 | 168 pt into the column (title, artist, scrubber) |
| iPad mini (1133 × 744) | x 24, 518 | x −177.5, **921 wide** | x 590 | 154 pt into the column |
| iPad Pro 13-inch (1376 × 1032) | x 64, 640 | x −185, **1138 wide** | x 752 | 202 pt into the column |

The same cover also ran past both edges of the window in portrait, and on the phone: see `shots/r35-i2-before-air11-820x1180-portrait.png`.

With a square cover there was no overlap on any size (R34I1's tests stay green on the old build). The layout did look loose, though:
- **24 pt outer margins.** The art almost touched the window's left edge and the column its right edge, while the gutter was 48.
- **A dead band.** Up next filled from the top, leaving a band above the bottom row.
- **Lyrics mode out of line.** The column ran from the top bar to the foot of the page while the art stayed centred, so the title and the bottom row didn't line up with the art.

Before-shots:
- `shots/r35-i2-before-{pro11,air11,base}-*-wide.png` and `-portrait.png`: the wide cover over the column; the overlap the owner describes.
- `shots/r35-i2-before-{pro11,air11,base,mini,pro13}-*-default-{art,lyrics}.png`: the square cover.
- No wide-cover shots for mini and 13-inch: their first RED runs never launched (simulator "server died"), and the re-runs record the failures above but no wide shot. Their default art and lyrics shots are there.

## 3. The fix (D550, D551)
`App/Screens/NowPlaying/NowPlayingView.swift`:
- **`art`** (D551): the cover is laid over `Color.clear.aspectRatio(1, .fit)`, which takes exactly the slot's square, as an `.overlay`, and then clipped with the hero corner radius. A cover of any shape fills its square and is cropped to it. A square cover draws exactly as before: the hosted renders are byte-identical (§4).
- **`columns`**: the outer horizontal padding is the plan's `margin`. Up next is centred in its room (`alignment: .center`), so the height left after whole rows is shared above and below it instead of leaving one band above the bottom row.
- **`columnsPlan(_:available:)`**: passes the whole page to the plan.

`App/Screens/NowPlaying/NowPlayingLayout.swift`: `columnsPlan(page:…)` replaces `columnsPlan(available:…)`. It takes the page (inside the safe area) and owns its margins:
- **Margins:** `columnsMargin(width:)` is 48 pt, the same as the gutter, from 1000 pt wide. It eases linearly to 24 pt at the narrowest two-column window (700 pt), so a Stage Manager window gets proportionate margins and the art never shrinks as a window widens.
- **Art:** as tall as the room below the top bar allows, at most 720, beside a column of at least 440 pt (`columnsRightMinWidth`, or 45% of the width between the margins in a narrow window), in whole points.
- **Column:** `min(560, the rest)`.
- **Sizes per device:**
  - 13-inch: art 720, column 512.
  - 11-inch Pro: 626 / 440.
  - 11-inch Air and iPad (A16): 596 / 440.
  - mini: 549 / 440.
  - 900 × 700 Stage Manager window: margins 40, art 425, column 347.
  - 700 × 650 window: 333 / 271.
- **Column height:** as tall as the art in **both** modes. It grows past the art only when its parts need it, or to give the lyrics at least 200 pt (`columnsLyricsMinHeight`), up to the room.
- The pair is centred, and the top bar spans the pair as before.
- **Unchanged:** `fits` and the fall-back to the one scrolling column, the xl/m spacing choice, the phone and portrait layouts, Dynamic Type (accessibility sizes still scroll in one column; XXXL keeps two columns and both are pinned by UI tests), VoiceOver, D428 and D497.

UI-test-only hook: `np-art-drawn` (`nowPlayingUITestFrame`) on the drawn, clipped cover. It exists only with `-MagpieUITesting YES`.

After-shots (all green), judged by eye:
- **13-inch** (`r35-i2-after-pro13-13in-*`): a 720 pt cover with 48 pt margins, five Up next songs, the title in full, and the column lined up with the art top and bottom. Balanced.
- **11-inch Pro** (`after-pro11-11in-*`) and **11-inch Air / iPad A16** (`after-air11-11in-air-*`, `after-base-11in-air-*`): a 626 or 596 cover. The wide and tall covers are cropped inside their squares, with nothing touching the column. Three or four Up next songs, centred between the transport and the bottom row. Lyrics: the pane fills between the transport and the bottom row, the column matching the art.
- **mini** (`after-mini-mini-*`): a 549 cover; at XXXL two Up next songs, with nothing cramped.
- **Portrait on iPad** (`after-*-portrait.png`): the wide cover is cropped to its square instead of running off both edges.

What I'd still flag aesthetically:
- With the 440 pt column, the showcase's very long title truncates after two lines on the 11-inch and mini (D43's line limit). On the 13-inch it fits.
- At XXXL on the 11-inch there's about 60 pt above and below the centred Up next list. I judged this reads as a section break, not a gap.

## 4. Tests
**RED** (built from `aa3a4b84`; the plan API took the whole page but kept the old maths):
- `xcodebuild test-without-building … -destination id=<R35I2 pro11> -only-testing:MagpieTests/NowPlayingLandscapePlanTests -only-testing:MagpieTests/NowPlayingIPadLayoutTests`: 39 failed expectations. For example:
  - `pro13(): Expectation failed: p.margin == 48`, `p.side == 720`
  - `pro11(): p.side == 626`
  - `air11AndBase(): p.side == 596`
  - `mini(): p.side == 549`
  - `stageManager900x700(): p.margin == 40`
  - `landscape1180x776IsBalanced(): abs(art.minX - 48) <= 1`
  - `columnsPlanCapsTheArtAndFillsTheRight(): plan.side == 720`
- UI, `IPadNowPlayingLandscapeUITests/testLandscapeIsWellArrangedWithCoversOfAnyShape`, failed on all five iPads with the frames in §2. For example: `XCTAssertTrue failed - the cover is drawn inside its square: 11in-air wide cover: window (0.0, 0.0, 1180.0, 820.0), art (24.0, 177.0, 542.0, 542.0), drawn (-187.0, 177.0, 964.0, 542.0), column (614.0, 177.0, 542.0, 542.0)`, followed by "the cover doesn't reach the column", "inside the safe area", and "the cover overlaps the title / artist / position".
- Honesty notes on the RED runs:
  - In `aa3a4b84` the UI test then stopped on an ambiguous `app.buttons["Previous"]` (the mini player under the cover has one too). It also hung in teardown, because I had made the test `async` and it waits synchronously.
  - `e6b1acf3` fixes both: queries are scoped to `now-playing`, and the library is set up in `setUp`.
  - The mini and 13-inch RED evidence comes from the `aa3a4b84` build, stopped at teardown by me. It recorded the overlap assertions above before stopping.
  - I did not rebuild the old app with `e6b1acf3`'s test, because the harness refused the source reset that needed (see Concerns). So the RED run never reached the margin, gutter and centring assertions on a real device. The overlap assertions are the real RED.

**GREEN** (HEAD `dd309026`):

| Suite | Device | Result |
|---|---|---|
| NowPlayingLandscapePlanTests and NowPlayingIPadLayoutTests (with NowPlayingSmallPhoneTests, NowPlayingLyricsLayoutTests and NowPlayingLayoutTests) | iPhone 18 Pro | `✔ Test run with 33 tests in 5 suites passed` |
| The same five suites | iPad Air 11-inch | `✔ Test run with 33 tests in 5 suites passed` |
| An earlier run, plan and hosted iPad suites only | iPad Pro 11-inch | `✔ 22 tests in 2 suites passed` |
| `IPadNowPlayingLandscapeUITests`, all 3 tests (default text, XXXL, covers of any shape) | iPad Pro 11-inch, iPad Air 11-inch, iPad mini, iPad Pro 13-inch | 3/3 passed on each |
| `IPadNowPlayingLandscapeUITests` | iPad (A16) | Default and XXXL passed. The covers test sat for 13 minutes in "Wait for com.apple.springboard to idle" (the simulator's own hang; R34I1 saw the same), so I stopped it, rebooted that simulator and ran it alone: passed (88.7 s) |
| `scripts/test-app.sh --ipad`'s selection (21 `-only-testing:` ids, from its dry run), via xcodebuild on my own iPad Pro 11-inch | iPad Pro 11-inch | Hosted: `✔ Test run with 62 tests in 11 suites passed`. UI: 16 executed, 0 failures, 5 skipped (the dev-stack BrowseFlow and FindsSetupIPad tests without MAGPIE_IT): AppLaunchTests, LetterIndexUITests ×3, IPadLayoutUITests 4/4 (keyboard included), IPadNowPlayingLandscapeUITests 3/3 |
| `scripts/check-writes.sh` | | exit 0 |

**Portrait and iPhone pixel-identical.** The hosted renders from the old build (`aa3a4b84`) and the new one (`dd309026`) are compared byte for byte with `cmp`, on the iPhone 18 Pro and on the iPad Air 11-inch:
- Identical: `now-playing-375x667`, `-hint-error`, `-hearing`, `lyrics-375x667`, `lyrics-430x932`, `ipad-1032x1376` (13-inch portrait), `ipad-744x1133` (mini portrait) and `ipad-1000x480-xxxl` (the scrolling fall-back).
- Different, as intended: only the three landscape renders.
- Copies are in `shots/r35-i2-{before,after}-{iphone,ipad}-portrait-*-hosted.png` and `shots/r35-i2-{before,after}-ipad-landscape-1180x776-hosted.png`.
- Not run: `swift test`. The package wasn't touched.

Tests added or changed:
- `Tests/MagpieTests/IPad/NowPlayingLandscapePlanTests.swift` (rewritten, 11 tests): pro13, pro11, air11AndBase, mini, stageManager900x700, narrowest700x650, shortWindowTheHeightSetsTheArt, lyricsMatchTheArt, partsTallerThanTheArtGrowTheColumn, artCap, everyWidthIsWellFormed. The last sweeps 700–2000 pt at 7 heights: the pair always fits, the art fits the room, it's in whole points, and it never shrinks as the window widens.
- `Tests/MagpieTests/IPad/NowPlayingIPadLayoutTests.swift`:
  - New: `landscape1180x776IsBalanced`, hosted. Checks the art size, matching margins, the gutter, the top bar over the pair, nothing in the column touching the art, and centring. It allows for the host's safe area.
  - Changed: the four `columnsPlan` calls take `page:`, and the 13-inch art is now 720.
- `Tests/MagpieUITests/IPadNowPlayingLandscapeUITests.swift`: new `testLandscapeIsWellArrangedWithCoversOfAnyShape`, which opens in portrait, then turns to landscape while open. It checks the wide, tall and square covers, every Now Playing control, the safe area, margins of at least 44 that match, a gutter of at least 32, the top bar lined up with the pair, and vertical centring. Also new: the "11in-air" device name.
- `Tests/MagpieUITests/IPadLayoutUITests.swift`: `IPadFakeLibrary.start(showcase:oddCovers:)` serves the wide and tall covers by `id`. The defaults are unchanged.

## 5. Files changed
`App/Screens/NowPlaying/NowPlayingLayout.swift`, `App/Screens/NowPlaying/NowPlayingView.swift`, the four test files above, `docs/decisions.md` (D550–D552) and this report. The shots (70 PNGs, about 1–2 MB each) are left untracked in `shots/` in the worktree. `docs/FLOWS.md` has no iPad or landscape section, so it isn't changed.

## 6. Decision rows (added to docs/decisions.md, round 35 section)
- **D550:** landscape margins match the gutter; the art is as tall as the room allows beside a 440 pt column; the column matches the art in lyrics mode too. Amends D535.
- **D551:** a cover that isn't square is cropped to its square, in every layout; Up next is centred in its room.
- **D552:** tests with covers of any shape (`oddCovers`, `np-art-drawn`).
- D553–D554: unused.

## 7. Self-review against the brief
- **Req 1, reproduce first on real simulators** (all five sizes, showcase library, before-shots, overlap described, failing UI geometry test): done. The overlap fails on the 11-inch (both) before the fix. The wide-cover before-shot is missing for mini and 13-inch; their failures are recorded.
- **Req 2, fixed at every iPad size and odd widths:**
  - Side by side and never overlapping: the cover is clipped to its slot.
  - Art as large as the height allows: limited by the 440 column on the 11-inch and mini, by the room or the 720 cap elsewhere.
  - Consistent margins and gutter (48/48), the pair centred, the top bar aligned.
  - Up next and lyrics: no overflow, no squashed controls, the column aligned.
  - Dynamic Type: XXXL passes in UI tests; accessibility sizes scroll (unchanged).
  - The plan drives the views: one `GeometryReader` size, and the cover's intrinsic size can no longer compete.
  - Portrait and iPhone are pixel-identical for square covers (byte-identical renders). For a non-square cover, portrait and the phone now crop it instead of letting it spill off-screen: a deliberate fix in the shared `art` (D551).
- **Req 3, tests:** plan tests per device and odd widths; UI geometry on 11-inch (both) and 13-inch, plus mini and A16; after-shots for every device, looked at.
- **Req 4, simulators:** my own, never the shared ones. Other agents' xcodebuild processes were never touched; `pkill` patterns matched only my scratch paths or my simulators' UDIDs. My simulators are deleted at the end.
- **Req 5, docs:** done; FLOWS has nothing to update.
- Line by line: no trapping conversions, no copy changes, no new accessibility elements outside UI testing, no Lidarr, network or Deezer/Apple code touched.

## 8. Concerns
1. **The owner's real cover shape is inferred.** A square cover never overlapped on any simulator; only a non-square one does, and it reproduces the description exactly ("album art is overlapping the content on the right"). If the owner's covers are all square, something else would be at play, but I found no other path to an overlap: every frame check passes with square covers at every size and both text sizes.
2. A cover that isn't square loses SleeveArt's faint 6% outline on the cropped sides. It is drawn on the uncropped bounds and clipped away. Square covers are unchanged.
3. The harness's destructive-command gate refused resetting the two app files to rebuild an old-app build with the fixed UI test (§4). I didn't route around it; I used the earlier old build for mini and 13-inch instead.
4. The iPad (A16) simulator hung in "springboard to idle" once (13 minutes); it passed after a reboot. This is the same simulator flakiness R34I1 reported.

## 9. Not done
- No `swift test` (package untouched).
- No full `scripts/test-app.sh` (it uses the shared simulators); its `--ipad` selection ran on my own simulator instead.
- No dev-stack tests.
- Shots not committed.
- No FLOWS change.

## 10. Review minors (after approval: no Critical or Important findings)
The integration branch had moved (R35L2, D555–D558), so I merged it before the final run.

The commits, in order:
- `40136549` R35I2 review minors: tests (RED): SleeveArt with no side reports the square it is offered for wide and tall pictures; the cover stays in its slot in portrait on a phone and an iPad; lyrics beside a wide cover in landscape overlap nothing
- `20825311` R35I2 review minors: M1 SleeveArt draws the picture over its square, so it reports the square it is offered and its outline falls on it (the Now Playing wrapper goes); M4 its taps stay in the square too, so a wide cover's overflow no longer swallows the Lyrics button beside it
- a `Docs:` commit: D551 says the sleeve keeps its taps to its square too (review M4).
- `312b4e38` Merge branch 'v0.0.1-custom' into r35-i2. The docs conflict was two round-35 sections; I kept both, R35L2's first. The merge has git's default message without the AI trailer, because the harness refused amending it as a history rewrite.

### M1: the trap fixed at its source
- **Change.** `Packages/MagpieKit/Sources/DesignSystem/Components/SleeveArt.swift` now draws `placeholder.overlay { image.resizable().scaledToFill() }`, then `.aspectRatio(1, .fit)`. The sleeve reports the square it is offered for every caller, and the clip and the 6% outline fall on that square. That restores the outline on a cropped cover's sides.
- **Now Playing.** The call-site wrapper in `NowPlayingView.art` is gone; the code there is R34's again, plus the UI-test-only `np-art-drawn` marker.
- **Test.** New `Tests/MagpieTests/SleeveArtSquareTests.swift` (hosted, 2 tests, 5 cases):
  - `noSideIsTheProposedSquare`: wide, tall and square pictures in 4 proposals.
  - `aFixedSideStaysThatSide`.
- **RED** (built from `40136549`, iPhone 18 Pro): `✘ Test run with 2 tests in 1 suite failed … with 8 issues`. For example:
  - "a wide cover in (542.0, 542.0) is (963.67, 542.0), not 542.0 square"
  - "a tall cover in (300.0, 300.0) is (300.0, 450.0), not 300.0 square"
- **GREEN:** 2/2.

### M4: lyrics beside a wide cover, which found a second, real bug
- **Test.** In the landscape covers test, with the wide cover, Lyrics is toggled on: overlap, safe area, margins and centring are checked again, and no lyric line may meet the drawn cover. Then it is toggled off and Up next returns.
- **The bug.** The test failed every time: the Lyrics button never responded. The run logs, a shot taken after the tap, and an experiment test (since removed) showed why:
  - A clip trims only what is drawn. A wide cover's invisible overflow, about 230 pt either side of the art in landscape, still caught taps.
  - The Lyrics button (at x ≈ 714 on an 11-inch Air) sits inside that overflow, so its taps went to the cover.
  - Play and Queue, outside the overflow, worked.
  - With square covers it worked.
  - The same overflow covered other controls for any non-square cover, in every layout, before R35I2 too. For example, a tall cover in portrait covered the title row.
- **Fix.** `SleeveArt` adds `.contentShape(RoundedRectangle(…))` after its clip, so its taps stay in its square. No pixels change.
- **RED:** "the lyrics" failed on the 11-inch Air and 13-inch with the M1 build (logs `m-ui-*`, `m2-ui-*`, `m3-ui-*`). **GREEN** after the fix.

### M2: portrait with a wide cover
- **New test.** `testPortraitCoverStaysInItsSlot` runs on a phone (`launchPlaying(…, allowCompact: true)`) and on an iPad. For the wide and then the tall cover, the drawn cover must be inside its slot and the window, square, and clear of the title.
- **Hook.** The phone and portrait art slot gains the UI-test-only `np-art-frame` marker. The covers test also checks portrait before turning.
- **RED:** none on a real device. Now Playing was already cropped by the earlier wrapper, so this is a regression guard. The before-shot `shots/r35-i2-before-air11-820x1180-portrait.png` shows the bug it guards against.

### M3 and M5
No change, as ruled.

Follow-up, not fixed now: `NowPlayingIPadLayoutTests.swift` polls with `Task.sleep(for: .milliseconds(60))` in `host` and `resettle` (about lines 357 and 377). These are deadline-bounded polls, but they use sleeps where the rules ask for none.

### Final run (merged tree `312b4e38`, my own simulators: iPhone 18 Pro, iPad Air 11-inch M4, iPad Pro 13-inch M5, all deleted afterwards)
| What | Device | Result |
|---|---|---|
| `swift test` | | 2494 Swift Testing tests, 0 failures, exit 0 |
| `SleeveArtSquareTests` | iPhone | 2/2 |
| Hosted NowPlayingSmallPhoneTests, NowPlayingIPadLayoutTests, NowPlayingLyricsLayoutTests, NowPlayingLayoutTests, NowPlayingLandscapePlanTests | iPhone | `✔ 33 tests in 5 suites passed` |
| The same hosted suites | iPad Air 11-inch | `✔ 33 tests in 5 suites passed` |
| `IPadNowPlayingLandscapeUITests` | iPad Air 11-inch | 4/4 |
| `IPadNowPlayingLandscapeUITests` | iPad Pro 13-inch | 4/4 |
| `testPortraitCoverStaysInItsSlot` | iPhone | passed (the landscape tests skip on a phone, as designed) |
| `scripts/check-writes.sh` | | exit 0 |

- **`swift test` flake.** An earlier `swift test`, run while three simulators were busy, failed once in `OutsideArtHardeningTests.theRealTransportStopsReadingPastTwoMegabytes` (bytes sent under load). It passed alone and in the final run. That suite is unrelated to this change.
- **Square covers still match.** The hosted renders from the original build (`aa3a4b84`'s app) and the final build are byte-identical for every portrait and phone render: `375x667`, hint-error, hearing, lyrics at 375 and 430, iPad portrait 1032×1376 and 744×1133, and the 1000×480 XXXL fall-back. That holds on both the iPhone and the iPad Air.
- **Landscape renders.** They differ only from the old build; they are byte-identical to R35I2's approved ones.

New shots:
- `shots/r35-i2-after2-*`: the wide-cover lyrics, and portrait wide and tall on the iPhone, iPad Air and 13-inch.
- `shots/r35-i2-final-*`: from the merged build.
