# Magpie for Android — plan and expected cost

Owner (2026-12-21): "Generate a thorough plan on how you can build Magpie for Android as well. This should include
everything similar to setting it up so it can work similar to Test flight, and a prediction on the token usage
requirements. Also bear in mind that I do not have an Android device, so there would need to be an incredibly
thorough testing environment to ensure there are no faults. I could do some of this testing myself in a virtual
environment. Don't do any coding, just generate a plan and the expected cost."

Status: **approved 2026-12-22, A0 under way** in the sibling repo `magpie-android`. Owner answers are in §9.

---

## 1. What we'd be building

The same Magpie as the iPhone app: Navidrome alone, + Lidarr, + Aurral, + ListenBrainz (all four setups, every
feature working, hidden or explained), sign-in to a Magpie server (round 43), downloads and offline, Finds/Try/Keep,
Discover and flows, the Lidarr write gate with its ledger, and **Android Auto** in place of CarPlay.

What exists to port (measured 2026-12-21):

| Part | iOS size | Android equivalent |
|---|---|---|
| Logic package (`MagpieKit`, 17 modules) | ~53,000 lines Swift | Pure Kotlin/JVM modules, tested on the Mac without an emulator |
| App screens (`App/`, 20 screen areas) | ~63,000 lines Swift | Jetpack Compose screens |
| CarPlay (`CarPlayUI`) | ~4,000 lines | Android Auto via Media3 `MediaLibraryService` browse tree |
| Package tests | 2,699 tests, ~55,000 lines | JUnit tests, ported one to one |
| App/UI tests | ~2,750 tests, ~72,000 lines | Robolectric + Compose UI + emulator tests |
| Shared fixtures | 92 JSON fixtures (+ `ios-calls.json`) | Reused as-is: the contract both apps must meet |
| Rules | 695 decisions, `FLOWS.md`, `RUNBOOK.md` | The spec. Android gets its own `A###` decisions only where Android differs |

Apple TV, the iPad layout and Wear OS are **out of scope** for the first Android version (Android tablets get the
phone layout, widened like the web player's).

## 2. Approach: native Kotlin, ported module by module (recommended)

| Option | Verdict |
|---|---|
| **Native Kotlin + Jetpack Compose + Media3 (ExoPlayer)** | **Recommended.** Best background playback, downloads, Android Auto and accessibility. The logic is ported from Swift with the same tests and fixtures, so the behaviour is proven to match. |
| Kotlin Multiplatform shared with iOS | No: it would mean rewriting the working iOS logic in Kotlin as well. All the risk and none of the gain. |
| Flutter / React Native | No: the UI is rewritten anyway; background audio, Android Auto and downloads are weaker and need native plugins. |
| Wrap the web player (PWA / Trusted Web Activity) | **A free stop-gap, not the product.** The NUC web player already installs to an Android home screen and plays in the background, at no cost. But it has no Android Auto, weak offline downloads, and the OS may stop it. Worth trying in the emulator today while the real app is built. |

Tech stack: Kotlin 2.x, Compose (Material 3, styled to Magpie's design system), Media3 ExoPlayer +
`MediaLibraryService` (one service for phone, lock screen, Bluetooth and Android Auto), OkHttp, kotlinx.serialization,
Room (library cache, ledger, downloads index), WorkManager (downloads, scrobble queue), DataStore (settings), Android
Keystore for secrets (the Keychain's role), Coil (artwork). Minimum Android version: **Android 10 (API 29)** proposed
(≈95% of devices), targeting the latest API level Google Play requires.

Project rules carried over unchanged: tests first; `Redactor` for logs; no direct Deezer/Apple hosts
(`RefusedMediaHosts`); Aurral exact allow-list; **Lidarr writes only through a ported `LidarrWriteGate` with
`WriteConfinement`, persist-before-write, re-prove a lost answer**; a ported `check-writes.sh` audit for Kotlin;
plain warm British copy; state as text + symbol; 48 dp targets (Android's equivalent of 44 pt); TalkBack labels and
actions; font scaling up to 200%.

## 3. Repository and ways of working

- New repo `magpie-android` (sibling of `magpie` and `magpie-web-player`), same `AGENTS.md` / `CLAUDE.md` /
  ways-of-working, same agent roles (planner, implementer, reviewers, crash hunter, docs verifier). Decisions `A1…`.
- **Shared fixtures are copied with a sync check** (like web W600): a test fails if Android's copy of a fixture differs
  from the iOS original, so the two apps can't drift apart without anyone noticing.
- **Cross-language parity tests** (the key protection against faults you can't see on a device): for the pure logic
  (letter index and filing, search ranking, genre groups, match index, suggestion sets, pagers, write-gate decisions,
  request planning), a small Swift command exports *input → output* pairs from the iOS code, and Kotlin tests assert
  the same output for the same input. Thousands of seeded cases per module. Where iOS and Android disagree, the test
  says exactly where.
- Every heavy job goes through `cool-run` (heat guard); emulators run headless, one at a time on the Mac. The big
  emulator matrix runs on GitHub Actions' Linux runners (with hardware acceleration), so the Mac stays cool.

## 4. Phases

Each phase is a round with briefs, review, re-review and merge, the same process as iOS.

| Phase | What | Proven by |
|---|---|---|
| **A0 Setup** | Android SDK/Gradle/emulator images on the Mac (Apple Silicon arm64 images), repo, CI, lint (detekt, ktlint, Android Lint), the fixture sync check, the write audit, the parity-export tool on the Swift side | CI green on an empty app; the parity tool round-trips one module |
| **A1 Core logic** | MagpieCore, NavidromeKit, Browse, Search, MatchIndex, HubKit (Magpie server), ListenBrainzKit, AudioMuseKit, SlskdKit, MagpieTransfer | Ported tests + parity tests + hostile-data tests on the JVM |
| **A2 Safety-critical logic** | LidarrKit + the write gate + confinement ledger, AurralKit + allow-list, Requests (the largest module) | As A1, plus a dedicated **security review** and the Kotlin write audit with its self-test |
| **A3 Playback and downloads** | Media3 service, queue, shuffle/repeat, seek in every case (streamed, cached, downloaded), quality by network, cache upgrade, downloads with fixed concurrency, scrobbling, audio focus, headphones unplugged, lock screen/notification controls, surviving process death | Robolectric + emulator tests against the local dev stack (Navidrome in Docker, reached from the emulator at 10.0.2.2) |
| **A4 Screens** | Setup/sign-in, Home, Library (with the round-44 letter filter), Search, Album/Artist/Playlist, Now Playing, Queue, Downloads, Genres, Discover/flows, Finds/Try, Settings, Activity | Compose UI tests + screenshot tests at several sizes and font scales, TalkBack checks |
| **A5 Android Auto** | Browse tree mirroring CarPlay's rules (letter groups, pages, "More…", depth limits), Now Playing actions, voice search ("play X on Magpie") | Media3 browse tests + the Desktop Head Unit (an Android Auto screen on the Mac) |
| **A6 Hardening** | Crash hunt, seeded fuzzing, memory leaks, slow-phone performance, battery (Doze, App Standby), OEM background-killing workarounds | Firebase Test Lab real-device runs (§5, layer 9) |
| **A7 Release** | Signing, Play Console internal testing, store listing (private), upload script, testing guide for you | First build installed in your emulator from the Play Store |

## 5. Testing without an Android device

The aim: nothing should reach you that a machine could have caught. Ten layers, cheapest and fastest first:

1. **JVM unit tests:** every ported Swift test, on the Mac in seconds, no emulator.
2. **Parity tests (Swift ↔ Kotlin):** identical outputs for identical inputs on all pure logic (§3).
3. **Contract tests:** the 92 shared fixtures and `ios-calls.json`. Android must send the same requests and read the
   same answers as iOS, byte for byte where it matters.
4. **Robolectric:** Android-framework code (services, WorkManager, Room, notifications) on the JVM.
5. **Compose UI + screenshot tests** (Roborazzi): every screen at phone, small phone, tablet and foldable sizes;
   100%, 150% and 200% font; light and dark. Screenshots are kept, and any change shows as a picture diff for review.
6. **Emulator instrumented tests** (Gradle Managed Devices, headless "ATD" images): Android 10, 12, 14 and the newest;
   phone and tablet. Covers real playback, downloads, rotation, process death (`adb shell am kill`), Doze
   (`adb shell dumpsys deviceidle force-idle`), network loss and slow networks (emulator network shaping), storage full.
   Runs against the local Navidrome/Lidarr dev stack only, never your servers.
7. **Android Auto:** the Desktop Head Unit plus Media3's browse-tree tests, following Google's car app quality
   guidelines, which Play checks before an Auto app is allowed.
8. **Robustness:** seeded `adb monkey` runs, StrictMode on in test builds, LeakCanary, ANR (app not responding)
   watchdog, and hostile-server fuzzing ported from `HostileDataTests`.
9. **Real phones in the cloud: Firebase Test Lab.** Each release candidate runs the instrumented suite and a
   "Robo" crawl on a small matrix of *physical* devices (e.g. a Pixel, a Samsung Galaxy A-series, a Xiaomi/Redmi).
   Samsung and Xiaomi aggressively kill background music apps, which no emulator shows, so this matters. The free
   tier allows a few physical-device runs a day; a release usually fits within it (§8).
10. **Your hands-on testing:** Android Studio's emulator with a **Google Play** system image, signed in with a Google
    account, installing Magpie from the Play internal test track exactly as a tester would. I'd write a
    `docs/ANDROID-TESTING.md` checklist for each build (what changed, what to try), like `TESTFLIGHT.md`. Android Auto
    can be tried with the Desktop Head Unit on the Mac. Caveats: no real Bluetooth, car or Samsung battery behaviour.
    Layer 9 covers those as far as possible, and a cheap second-hand Android phone (~A$150) would close the gap
    (optional, your call).

Gates per build: layers 1–5 on every change; 6–8 on every merge; 9 on every release candidate; 10 by you.

## 6. The TestFlight equivalent

| TestFlight | Android |
|---|---|
| Apple Developer account | **Google Play Console** developer account: one-off US$25, identity verification (yours, a few days). Only you can do this. |
| TestFlight internal testers | **Play internal testing track**: up to 100 testers by email, available within minutes, no review wait. This is the recommended equivalent. |
| External TestFlight | Closed testing track. Note: Google requires new *personal* accounts to run a closed test with ≥12 testers for 14 days before the app can go **public**. That only matters if Magpie is ever published to everyone. |
| Alternative | **Firebase App Distribution** (free): testers get an email link and install the APK. A good fallback, but not needed if Play internal testing works. |
| `scripts/check-release.sh` + archive + upload | `scripts/android-release.sh`: signed **App Bundle**, version code bump, Gradle Play Publisher upload to the internal track via a Play service-account key kept in the Keychain, never in the repo. As with TestFlight, only the controller uploads. |
| Signing | Play App Signing (Google holds the release key; we keep an upload key in the Keychain with a backup you hold). |

You'd install builds in the emulator through the Play Store app (Google Play image), and updates arrive like any app.
A heads-up to check at setup: Google is rolling out mandatory developer verification for apps installed outside the
Play Store. Play distribution isn't affected, but it's a reason to prefer the internal track over sideloaded APKs.

## 7. Risks and how the plan answers them

| Risk | Answer |
|---|---|
| Behaviour drifts from iOS | Parity tests + shared fixtures with sync checks + the same decisions as the spec |
| Lidarr writes misbehave | Gate ported first with its tests, its own security review, the Kotlin write audit; off by default as on iOS |
| Background playback killed on some phones | Media3 foreground service done properly; Test Lab on Samsung/Xiaomi; in-app guidance for battery settings where needed |
| No device for the owner | Layers 1–9 catch nearly everything before you see a build; your emulator testing is the final look, not the safety net |
| Mac overheating | Heat guard; headless emulators one at a time; big matrix on GitHub Actions Linux runners |
| Two apps to maintain from now on | Each later round briefs iOS, web and Android together; a feature isn't "done" until all three agree (parity tests make that cheap to prove) |

## 8. Expected cost

### What the calibration says (from this project's own logs)
The week of 14–19 Dec 2026 (rounds 41–43), measured from the session logs: ~17,000 model turns, **~15 M output
tokens, ~88 M cache-write tokens, ~3.6 billion cache-read tokens**. That week used about **85% of your weekly
allowance**. So **"one week" below means one weekly window used to ~85–90%.** Magpie so far (iOS ~117k lines + tests,
the web player ~121k lines) took ~8 weeks since 26 Oct at roughly that pace.

At API prices that same week is worth about US$730 if run all on Sonnet 5.5 and US$1,460 all on Opus 5.5
(Opus 5.5: $4 in / $20 out / $0.20 cache read per million; Sonnet 5.5: $2 / $10 / $0.10). The real mix of the two was
about **US$1,100 a week**. On your subscription you don't pay this per token: the cost is weekly allowance.

### Estimate for Android
Porting is much cheaper than designing. The 695 decisions, the flows, the fixtures and the tests already exist, so
agents translate and verify rather than invent. The new costs are the test harness, Media3/Android Auto and the
emulator runs.

| Phase | Weeks of allowance (≈85% each) | Output tokens | Cache reads |
|---|---|---|---|
| A0 Setup + parity tool | 0.3 | ~5 M | ~1.1 B |
| A1 Core logic | 0.8 | ~12 M | ~2.9 B |
| A2 Safety-critical logic (+ security review) | 0.8 | ~12 M | ~2.9 B |
| A3 Playback and downloads | 0.6 | ~9 M | ~2.2 B |
| A4 Screens | 1.0 | ~15 M | ~3.6 B |
| A5 Android Auto | 0.3 | ~5 M | ~1.1 B |
| A6 Hardening | 0.4 | ~6 M | ~1.4 B |
| A7 Release pipeline + first build | 0.2 | ~3 M | ~0.7 B |
| **Total (central estimate)** | **≈ 4.4 weeks** | **≈ 67 M** | **≈ 16 B** |
| **Range** | **3–6.5 weeks** | 45–100 M | 11–23 B |

API-equivalent: **about US$4,800 central (range US$3,300–7,000)** at the Sonnet-heavy mix the memory rule asks for
(Sonnet implementers and reviewers, Opus only for the write gate, security review and rulings). All-Opus would be
~1.4× that; leaning harder on Haiku for mechanical ports could shave 10–15%.

What moves it: a feature added to iOS during the port (each later iOS round then costs ~30–40% extra to mirror on
Android); low weekly caps (the calendar stretches, the total doesn't); choosing the web-wrapper stop-gap first (adds
~0.2 week).

### Money outside tokens
Google Play Console US$25 once. Firebase Test Lab: within the free daily quota for a normal release cadence, otherwise
a few US dollars per release. GitHub Actions: free on a public repo; a private repo's free minutes may run out
on the emulator matrix (~US$10–30 a month if so). Optional second-hand Android phone ~A$150.

### Calendar
At your 93% weekly cap with nothing else running: **about 5 calendar weeks** (central), during which iOS/web work would
pause or share the allowance.

## 9. Questions only you can answer (before anything starts)

1. **Go-ahead and pace:** full allowance for ~5 weeks, or alongside iOS/web work at a slower pace?
2. **Play Console account:** created by the owner (2026-12-21). Still to confirm: personal or organisation account.
3. **Repo:** `magpie-android`, public (like Magpie-Player) or private (like the web player)?
4. **Minimum Android version:** Android 10 (recommended) or newer?
5. **Android Auto in the first version** (recommended, it's CarPlay's twin) or a later round?
6. **Stop-gap:** try the web player installed as an app on the emulator now, while the native app is built?
7. **A cheap real phone:** worth buying one later for the things no emulator shows, or rely on Firebase Test Lab?

### Owner answers (2026-12-22)

Owner: "Create a one to one clone of Magpie iOS to work on Android. The visual and UI of the app should feel native
to Android but all functionality should be identical and those features should be thoroughly tested. Create this in
a separate folder and ensure that it uses appropriate GIT conventions. Also ensure that you develop an excellent
testing environment for myself that I can easily deploy and test since I don't have an android of my own."

1. **Pace:** phased, starting now; each phase reviewed and merged; work stops at the weekly cap and resumes next week.
2. **Play Console:** exists (personal/organisation still to confirm before A7).
3. **Repo:** `magpie-android`, **private** on GitHub, pushed after each merge.
4. **Minimum Android:** Android 10 (API 29).
5. **Android Auto:** in the first version (A5).
6. **Stop-gap:** not pursued (controller default).
7. **Real phone:** not for now; Firebase Test Lab covers physical devices (controller default).
8. **UI:** feels native to Android (Material 3 components, Android navigation and back behaviour, Material You where it
   fits) while every behaviour matches iOS; the owner asked for this directly, so it overrides §2's "styled to Magpie's
   design system" where the two differ.
