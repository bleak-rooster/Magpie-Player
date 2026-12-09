# R34I1 report: iPad Now Playing in landscape looks right

**Status:** DONE_WITH_CONCERNS (one existing keyboard UI test is red on my 13-inch simulator only; see Concerns)
Branch: `r34-i1` off v0.0.1-custom @ 4919befc (the integration branch hasn't moved since; nothing to merge).
Owner's words (2026-12-09): "Also for the iPad app, the landscape view of the now playing looks terrible and has to be corrected."

## Commits
- `d6a1a3fa` R34I1: landscape iPad Now Playing tests (RED): the corrected two-column plan for 13-inch, 11-inch and mini, a showcase fake library with a cover, a long title and lyrics, and UI-test-only frame markers
- `f11b31f4` R34I1: landscape iPad Now Playing looks deliberate: the art is the big half (up to 720 pt), the right column is as tall as the art with its title at the art's top and its bottom row at the art's bottom, the pair centred both ways, and the top bar as wide as the pair (D535)
- (this report) Docs: R34I1 report

## 1. Evidence first: the before-shots and every defect

Shots, in the main checkout: `/Users/dr_ecs/Dev/magpie/.superpowers/sdd/2026-12-08-round-34/shots/i1-before-{13in,11in,mini}-{default,xxxl}-{art,lyrics}.png` (12 files).
- Devices: my own iOS 27.0 simulators: iPad Pro 13-inch (M5) and iPad Pro 11-inch (M5). The iPad mini (A20 Pro) device type won't run on iOS 27.0 ("Incompatible device"), so the mini is an iPad mini (A17 Pro); its landscape window is the same 1133 × 744.
- Fixture: a real launch, signed in to the showcase fake library that the UI test runner serves on 127.0.0.1 (`IPadFakeLibrary(showcase:)`). It has a cover, a long title ("Track One (North by Northwest, Under the Lighthouse at the End of the Long Pier)") and a long artist, five songs in Up next, and 40 synced lyric lines. Shots were taken at the default text size and at the largest standard one (XXXL), with the art showing and in lyrics mode.
- How the shots are taken: XCTest's own `app.screenshot()` comes out cropped for a landscape iPad (both its raw PNG and a redraw), so the test asks the host for each picture through a request folder. The host takes it with `xcrun simctl io <udid> screenshot`, which is upright and whole.

Defects seen (harsh), worst first:
1. **The art is small on the biggest screens.** It was capped at 520 pt. On a 13-inch the room below the top bar is about 890 pt, so the cover used 58% of the height and 38% of the width. The page's hero element read as a thumbnail. On the 11-inch: 520 of about 694.
2. **The two columns don't relate to each other.** The right column ran from just under the top bar to the page's foot, while the art sat centred at mid-height. On a 13-inch the title started about 180 pt above the art's top and the bottom row ended about 180 pt below the art's bottom. On the 11-inch the column was 166 pt taller than the art; on the mini 78 pt. In XCUI frames: art (124, 294, 520, 520) beside a column of (692, 112, 560, 884).
3. **Dead band and a stranded bottom row.** Up next filled whole rows from the top of its slot, which left about 300 pt of empty space (13-inch) above Lyrics / Sleep timer / Play on / Queue. That row sat alone at the foot of the page, cut off from the transport it belongs with.
4. **Floating art.** About 190 pt of empty space above and below the cover on a 13-inch, with nothing beside those bands but the column's top and bottom: the eye reads two unrelated blocks.
5. **The top bar disowns the content.** It spanned the whole window, so the close chevron and the More button hugged the window edges (24 pt in), about 100 pt outside the art and the column on a 13-inch. The page's edges were inconsistent: 24 pt for the top bar, 124 pt for the content.
6. **The art was not the big half.** On a 13-inch the art (520) was narrower than the right column (560).
7. Seen but left alone (not layout defects, or ruled by other decisions):
   - At XXXL the long title truncates after two lines (D43's line limit).
   - On the mini the pair spans the full width (24 pt margins, the same as the top bar), which is fine.
   - In lyrics mode the pane's top line is cut by the lyrics' own scroll position (LyricsContent, not the layout).
   - The scrubber is the column's width, which is right.
   - No overlaps, no clipping, nothing outside the safe area: the before-run's frame checks of containment and centring across passed.

Failing assertions from the before-run: on all three iPads, "the column is as tall as the art" (off by 364 / 166 / 77.5 pt) and "the bottom row ends the column". On the 13-inch also "the art fills the height" (520 < 632.8) and "the art is the big half" (520 < 531.2), at both text sizes and in both modes.

## 2. The fix (D535, amending D444; only the two-column, landscape plan changes)

`NowPlayingLayout.columnsPlan(...)`, which gains `lyrics:`:
- **Art:** `side = max(120, floor(min(720, (width − 48) / 2, room)))`, where room is the height below the top bar and its gap. That gives 640 pt on a 13-inch, 557 on an 11-inch and 518 on a mini (whole points). The new constant is `columnsMaxSide = 720`. The portrait or centred cap `regularMaxSide = 520` is unchanged.
- **Right column:** `min(560, width − side)` wide (560 / 557 / 519). It is **as tall as the art**: `min(room, max(side, parts))`. The title starts at the art's top, the bottom row ends at the art's bottom, and Up next fills the rows between. It grows past the art only when its parts need it (the largest standard text, the hint or the error), up to the room. In **lyrics mode** it takes the whole room (the lyrics get the most height) and there's no Up next.
- **The pair is centred both ways** in the room below the top bar. `leftWidth = side`, so the pair is tight: art, a 48 pt gap, then the column.
- **The top bar is as wide as the pair** (`pairWidth`), so the close button sits over the art's left edge, the More button over the column's right edge, and "Playing from" over the pair's centre.
- Unchanged:
  - The spacing choice (xl, then m).
  - `fits`, and the fall-back to the centred scrolling column (D444 fix rounds 1–3).
  - The phone and portrait layouts: `stack()`, `pagePlan`, `plan()` and `artSide()` are untouched.
  - Dynamic Type, VoiceOver labels and actions, 44 pt targets, Reduce Motion, D428's scrubber, D497's swipe-down.

Hooks (UI tests only, with `-MagpieUITesting YES`; production adds nothing):
- `nowPlayingUITestFrame("np-art-frame" | "np-right-column")`: a clear, untouchable element over the part.
- `artworkTestMarker("np-art-loaded")` on the cover.

After-shots: `/Users/dr_ecs/Dev/magpie/.superpowers/sdd/2026-12-08-round-34/shots/i1-after-{13in,11in,mini}-{default,xxxl}-{art,lyrics}.png` (12 files).
- 13-inch: a 640 pt cover with the column aligned top and bottom, Up next showing 4 songs, and no dead band.
- 11-inch: 557 pt with 3 songs.
- Mini: 518 pt with 3 songs.
- Lyrics: the column fills the room, with the art centred beside it.

## 3. Tests

RED first, with real failures against a build of commit d6a1a3fa (today's plan reported in the new fields):
- Command: `xcodebuild test-without-building -xctestrun …/Magpie_iphonesimulator27.2-arm64.xctestrun -destination "platform=iOS Simulator,id=<R34I1 iPad 13>" -only-testing:MagpieTests/NowPlayingLandscapePlanTests -only-testing:MagpieTests/NowPlayingIPadLayoutTests`
- Output: `✘ Test run with 17 tests in 2 suites failed after 33.853 seconds with 26 issues.` For example:
  - `pro13(): Expectation failed: p.side == 640`, `p.columnHeight == 640`, `p.upNextRows == 5`
  - `mini(): p.side == 518`
  - `landscape1376x1032ArtIsTheBigHalf(): art.width > 520.5 && art.width <= 720.5`, `abs(meta.minY - art.minY) <= 1`, `abs(bottom.maxY - art.maxY) <= 1`
  - `columnsPlanCapsTheArtAndFillsTheRight(): plan.side == 640`
- UI RED: the before-run of `IPadNowPlayingLandscapeUITests` failed on all three iPads (2/2 tests failed on each), with the assertions listed in §1.
- One earlier RED attempt ran 0 tests because the project had been generated before the plan-test file existed. It was regenerated and rebuilt, and the evidence above is from that run.

GREEN:
- **Hosted, iPad 11-inch:** `✔ Test run with 33 tests in 7 suites passed`. Suites: NowPlayingLandscapePlanTests (7), NowPlayingIPadLayoutTests, NowPlayingLayoutTests, NowPlayingLyricsLayoutTests, NowPlayingSmallPhoneTests, LayoutSettleSweepTests, SwipeDownToCloseTests.
- **Hosted, iPad 13-inch:** the same 7 suites, `✔ 33 tests in 7 suites passed` (final run).
- **iPhone (my own iPhone 18 Pro, iOS 27.0):** `✔ Test run with 45 tests in 11 suites passed`. Suites: the plan tests, NowPlayingIPadLayoutTests (hosted at every size), NowPlayingLayoutTests, NowPlayingLyricsLayoutTests, NowPlayingSmallPhoneTests, NowPlayingModesTests, NowPlayingMoreTests, NowPlayingQueueSheetTests, NowPlayingStallFlapTests, LayoutSettleSweepTests, CarPlayNowPlayingOrderTests. The two landscape UI tests skip on the iPhone, as designed.
- **iPad UI, `IPadNowPlayingLandscapeUITests` (new):** 2/2 passed on each of the 13-inch, 11-inch and mini.
- **iPad UI, `IPadLayoutUITests` (existing):**
  - 11-inch: 4/4 passed (keyboard test in 54 s).
  - 13-inch: 3/4 passed. `testKeyboardSpaceTogglesPlayback` failed twice there; see Concerns.
- **Package:** `swift test` passed, 2465 Swift Testing tests in 15 runs, 0 failures.
- **Write audit:** `scripts/check-writes.sh` exit 0.
- Not run: `scripts/test-app.sh` in full (the brief asks for the layout and iPad suites); the dev-stack `testNowPlayingFitsOneScreenAndTogglesLyrics` (needs MAGPIE_IT).

Tests added or changed:
- `Tests/MagpieTests/IPad/NowPlayingLandscapePlanTests.swift` (new, 7 tests): pro13, pro11, mini, shortWindowTheHeightSetsTheArt, lyricsTakeTheRoomsFullHeight, partsTallerThanTheArtGrowTheColumn, artCap.
- `Tests/MagpieTests/IPad/NowPlayingIPadLayoutTests.swift`:
  - The 520 expectations become D535's. `landscape1376x1032ArtLeft520Max` is now `landscape1376x1032ArtIsTheBigHalf`, which also checks the title at the art's top and the bottom row at its bottom.
  - `resettle` now nudges the window 2 pt wider and taller instead of 1 pt wider. The probes report only changes, and under the new plan the art's frame doesn't move when a room-limited window widens by 1 pt (the pair stays centred), so `fallbackReturnsToColumnsWhenTextShrinks` found no "art" frame. This is a test-harness fix, not a layout change.
- `Tests/MagpieUITests/IPadNowPlayingLandscapeUITests.swift` (new, 2 tests) checks:
  - The art and the column are side by side, at least 32 pt apart, and inside the safe area.
  - The pair is centred across the window and centred down the room below the top bar (within 24 pt), with the art and column sharing a centre line.
  - The art is at least 70% of the room's height and at least 40% of the width.
  - In art mode the column is the art's height, its title is at the top and its bottom row at the bottom.
  - The shared sign-in helper `launchPlaying(on:arguments:)` moved here from `IPadLayoutUITests` as an `XCTestCase` extension.
- `Tests/MagpieUITests/IPadLayoutUITests.swift`:
  - `IPadFakeLibrary.start(showcase:)` adds the cover, long title and artist, `songLyrics`, and `getLyricsBySongId`.
  - The default (non-showcase) answers are unchanged.
  - `launchPlaying()` calls the shared helper.

How to repeat the shots: build for testing, then run `IPadNowPlayingLandscapeUITests` with `TEST_RUNNER_MAGPIE_SHOTS_REQUESTS=<folder>` while a host loop answers each `<name>.want` with `xcrun simctl io <udid> screenshot` into `shots/i1-<phase>-<name>.png`, then writes `<name>.done`. My script is `scratchpad/r34i1/ui.sh` (session scratch, not committed).

## 4. Files changed
- `App/Screens/NowPlaying/NowPlayingLayout.swift`: the plan, the `columnsMaxSide` constant, the `pairWidth` and `columnHeight` fields, the `lyrics:` parameter, and the UI-test frame marker.
- `App/Screens/NowPlaying/NowPlayingView.swift`: `columns()` uses `pairWidth` and `columnHeight`, passes `lyrics:`, and adds the UI-test markers.
- Tests as listed above. Nothing outside the owned paths; no project.yml change; no docs/decisions.md edit (the controller writes the rows).
- FLOWS.md has no iPad Now Playing section, so it isn't changed.

## 5. Proposed decision rows (D535–D539 range; two used)
| D535 | **Landscape iPad Now Playing is one balanced group.** Amends D444's landscape plan: the art is the big half, at most half the width beside the 48 pt gap, at most 720 pt, as tall as the room below the top bar allows, in whole points (640 / 557 / 518 pt on a 13-inch / 11-inch / mini). The right column (at most 560 pt) is as tall as the art: its title starts at the art's top, its bottom row ends at the art's bottom, and Up next fills the rows between. It grows past the art only when its parts need it (largest standard text, hint, error). In lyrics mode it takes the whole room. The pair is centred both ways in the room below the top bar, and the top bar is as wide as the pair. Portrait (centred, 520 cap), every iPhone, the fall-back to one scrolling column, D428 and D497 are unchanged. Pinned by `NowPlayingLandscapePlanTests`, `NowPlayingIPadLayoutTests.landscape1376x1032ArtIsTheBigHalf` and `IPadNowPlayingLandscapeUITests` (13-inch, 11-inch, mini; default and XXXL; art and lyrics). | Owner (round 34, 2026-12-09) | Done (R34I1) |
| D536 | **Landscape Now Playing shots come from the simulator.** XCTest's screenshot of a landscape iPad comes out cropped, so `IPadNowPlayingLandscapeUITests` asks the host for each picture (`MAGPIE_SHOTS_REQUESTS` request folder, answered with `simctl io screenshot`). The app gains UI-test-only frame markers (`np-art-frame`, `np-right-column`, `np-art-loaded`), present only with `-MagpieUITesting YES`. The fake library's `showcase` serves a cover, a long title and lyrics on 127.0.0.1. | R34I1 | Done (R34I1) |

## 6. Self-review against the brief
- Req 1 (evidence first: shots at three sizes with art, long title, Up next, lyrics, largest standard text; defects listed): done. The mini is an A17 Pro (the A20 Pro won't run on iOS 27.0); same window size.
- Req 2 (deliberate, balanced, Apple-Music-like: big art left, controls right, vertically centred as a group, consistent spacing; D444 amended by a proposed decision; portrait and iPhone pixel-identical): done.
  - Only the `.columns` branch changed. Portrait and iPhone are pinned by the unchanged phone and centred suites (green on iPhone and iPad).
  - The only other difference anywhere is the UI-test-only markers.
- Req 3 (after-shots at the same sizes): done.
- Tests RED first (plan tests and an iPad UI test of frames: centred, no overlap, inside the safe area): done, with real RED evidence.
- Line by line: the `fits` computation is the same expression as before (renamed `spare`); the `rows` cap and finiteness guards are kept; no trapping conversions; no copy changes.

## 7. Concerns
1. **`IPadLayoutUITests/testKeyboardSpaceTogglesPlayback` fails on my 13-inch simulator only.**
   - What fails: "⌘→ in the field skipped the song" (Track Four → Track Six).
   - In both 13-inch runs the app never reported idle from the very first sign-in keystroke ("App animations complete notification not received", a 60 s wait on every step, 13 and 19 minutes). The fake songs are a minute long, so songs ended on their own during slow steps.
   - The same build passes the test in 54 s on my 11-inch simulator, and the 13-inch passed the other three `IPadLayoutUITests` and both new landscape tests.
   - The test plays the plain (non-showcase) fake library and opens Now Playing only in portrait, which this change doesn't alter.
   - I did not run this test against the base build on the 13-inch, so "simulator state, not the change" is inferred, not proven. Worth one run on the shared "Magpie Tests iPad" simulator.
2. D497's swipe-down area on the top bar now spans the pair's width rather than the whole window: about 40 pt narrower each side on a 13-inch, and almost the same elsewhere. The cover's swipe-down is unchanged, and `testSwipeDownClosesFullScreenNowPlaying` passes.
3. In landscape lyrics mode the art keeps its size and stays centred beside a full-height column, so the column's title no longer lines up with the art's top in that mode. This is deliberate (the lyrics get the most room) and is written into D535.
4. The Write tool refused the main-checkout report path from this worktree, so this report is committed on `r34-i1` at the same relative path. The shots were written to the main checkout by the test host script.

## 8. Not done
- No change to TV, portrait or the phone layouts. No new features. No docs/decisions.md edit (the rows are proposed above). No FLOWS.md change (it has no iPad section).
- Not run: the full `scripts/test-app.sh` and the dev-stack phone UI test.
- My simulators (R34I1 iPad 13, iPad 11, iPad mini and iPhone) are deleted after this report.
