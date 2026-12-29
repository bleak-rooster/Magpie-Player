#!/usr/bin/env bash
set -euo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd "$(dirname "$0")/.."

# B1 (D120): `--release` runs the hosted suite in the optimised Release configuration (what TestFlight ships), with
# testability on. Build 14's Home bug showed only there. UI tests are left to the Debug run.
# Round 32 I2 (D453): `--ipad` runs on "Magpie Tests iPad" (scripts/test-sim.sh --ipad): the iPad suites (files under
# Tests/MagpieTests/IPad/ or named *IPad*, and Tests/MagpieUITests/*IPad*) plus the smoke list below; with your own
# -only-testing: arguments, only those. `-only-testing:<id>` and `-skip-testing:<id>` go to xcodebuild as they are
# (e.g. `scripts/test-app.sh -only-testing:MagpieTests/DeviceCopyTests`); before round 32 they were ignored.
# Fix round 1 (review I2, G0): nothing else is passed through. A `-destination` (or anything else) is refused with
# the usage, exit 2, before a simulator, the project or the dev stack is touched: a second destination would run the
# Keychain-resetting tests on a simulator that may be signed in to real servers. scripts/test-app-selftest.sh pins it.
# MAGPIE_TEST_APP_DRY_RUN=1 prints the xcodebuild command instead of running it (no simulator is created).
usage() {
  echo "usage: $0 [--release] [--ipad] [-only-testing:<id> | -skip-testing:<id>]..." >&2
  exit 2
}
release=()
ipad=0
passthrough=()
while [ $# -gt 0 ]; do
  case "$1" in
    --release)
      release=(-configuration Release ENABLE_TESTABILITY=YES SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG -skip-testing:MagpieUITests) ;;
    --ipad) ipad=1 ;;
    -only-testing:?*|-skip-testing:?*) passthrough+=("$1") ;;
    *) echo "refusing \"$1\": only -only-testing:<id> and -skip-testing:<id> are passed to xcodebuild" >&2; usage ;;
  esac
  shift
done
dry_run="${MAGPIE_TEST_APP_DRY_RUN:-0}"

# The iPad smoke list: the app starts, Settings and the device words are the iPad's, a sign-in browses and plays
# (the dev-stack ones skip without MAGPIE_IT=1).
ipad_smoke=(
  MagpieTests/AppSmokeTests
  MagpieTests/DeviceCopyTests
  MagpieTests/SettingsIPadTests
  MagpieTests/SettingsTopLevelTests
  MagpieUITests/AppLaunchTests
  MagpieUITests/BrowseFlowTests/testSignInBrowsePlay
  MagpieUITests/BrowseFlowTests/testAccountsAndServersPages
  # R32 I1 fix round 3: the swipe's and A–Z bar's iPad tests extend these suites (not declared in IPad/ files); the
  # A–Z bar's UI tests find the tabs in either bar and tap at the bar's own slot (fix round 3b). Small covers' jump
  # to R lands low on the iPad (R's first row at y 855 of 1210; open, R32I1 report), so that test is iPhone-only.
  MagpieTests/StackSwipeTests
  MagpieTests/LetterIndexBarTests
  MagpieUITests/LetterIndexUITests/testTapJumpsToThatLetterAndScrollsOn
  MagpieUITests/LetterIndexUITests/testSlowLibraryLatestLetterWins
  MagpieUITests/LetterIndexUITests/testScrollIndicatorSitsBesideTheBar
)

# The suites (struct or class names ending in Tests) declared in the iPad test files, as -only-testing: identifiers.
ipad_suites() {
  local target file
  for target in MagpieTests MagpieUITests; do
    for file in Tests/$target/IPad/*.swift Tests/$target/*IPad*.swift; do
      [ -f "$file" ] || continue
      # Fix round 1 (review M5): only a declaration line (attributes and modifiers allowed), never a comment.
      grep -hE '^[[:space:]]*(@[A-Za-z]+(\([^)]*\))?[[:space:]]+)*((final|public|internal|private|fileprivate)[[:space:]]+)*(struct|class)[[:space:]]+[A-Za-z0-9_]+Tests\b' "$file" \
        | grep -oE '(struct|class)[[:space:]]+[A-Za-z0-9_]+Tests\b' | awk -v t="$target" '{ print t "/" $2 }'
    done
  done
}

# MAGPIE_IT=1: hand the dev-stack address and credentials to the UI tests (xcodebuild passes
# TEST_RUNNER_-prefixed variables to the test runner without the prefix). Guard G0: the file must
# carry the dev-stack marker and point at localhost. Credentials stay in dev/.env.local (git-ignored).
# Round 32 re-review N1: a dry run starts nothing, so the dev-stack block (stubs included) is skipped.
if [ "${MAGPIE_IT:-}" = "1" ] && [ "$dry_run" != 1 ]; then
  envfile=dev/.env.local
  [ -f "$envfile" ] || { echo "MAGPIE_IT=1 needs $envfile (run dev/bootstrap.sh)" >&2; exit 1; }
  grep -q "Magpie dev stack" "$envfile" || { echo "$envfile lacks the dev-stack marker; refusing" >&2; exit 1; }
  envval() { grep -E "^$1=" "$envfile" | head -1 | cut -d= -f2-; }
  it_url="$(envval NAVIDROME_URL)"
  case "$it_url" in
    http://127.0.0.1:*|http://localhost:*|https://127.0.0.1:*|https://localhost:*) ;;
    *) echo "NAVIDROME_URL ($it_url) is not local; refusing" >&2; exit 1 ;;
  esac
  export TEST_RUNNER_MAGPIE_IT=1
  export TEST_RUNNER_MAGPIE_IT_URL="$it_url"
  export TEST_RUNNER_MAGPIE_IT_USER="$(envval NAVIDROME_ADMIN_USER)"
  export TEST_RUNNER_MAGPIE_IT_PASSWORD="$(envval NAVIDROME_ADMIN_PASSWORD)"
  lidarr_url="$(envval LIDARR_URL)"
  case "$lidarr_url" in
    http://127.0.0.1:*|http://localhost:*|https://127.0.0.1:*|https://localhost:*)
      export TEST_RUNNER_MAGPIE_IT_LIDARR_URL="$lidarr_url"
      export TEST_RUNNER_MAGPIE_IT_LIDARR_KEY="$(envval LIDARR_API_KEY)" ;;
    "") ;;
    *) echo "LIDARR_URL ($lidarr_url) is not local; refusing" >&2; exit 1 ;;
  esac
  # Round 14: the localhost stub Aurral 2.13 (dev/aurral-stub; the dev stack has no Aurral), started if not running.
  aurral_url="$(dev/aurral-stub/start.sh)"
  export TEST_RUNNER_MAGPIE_IT_AURRAL_URL="$aurral_url"
  export TEST_RUNNER_MAGPIE_AURRAL_STUB_URL="$aurral_url"
  # Round 29 E4 fix round 2: a second localhost stub, as Aurral 3 on its own port (so the 2.13 one keeps running), for
  # AurralRequestsUITests; start.sh binds 127.0.0.1 only, and a non-local answer is refused as above.
  aurral3_stub_url="$(AURRAL_STUB_VERSION=3 AURRAL_STUB_PORT=3911 dev/aurral-stub/start.sh)"
  case "$aurral3_stub_url" in
    http://127.0.0.1:*) export TEST_RUNNER_MAGPIE_AURRAL3_STUB_URL="$aurral3_stub_url" ;;
    *) echo "the Aurral 3 stub ($aurral3_stub_url) is not local; refusing" >&2; exit 1 ;;
  esac
  # Round 41 A3: a localhost stub AudioMuse-AI (dev/audiomuse-stub), for SuggestionsUITests; 127.0.0.1 only.
  muse_stub_url="$(dev/audiomuse-stub/start.sh)"
  case "$muse_stub_url" in
    http://127.0.0.1:*) export TEST_RUNNER_MAGPIE_AUDIOMUSE_STUB_URL="$muse_stub_url" ;;
    *) echo "the AudioMuse-AI stub ($muse_stub_url) is not local; refusing" >&2; exit 1 ;;
  esac
fi

# C-I1 (G0): hosted tests launch the real app and UI tests reset its Keychain, so they run only on the dedicated
# "Magpie Tests" simulator (created if missing), never on one that may be signed in to real servers. Round 32 I2:
# --ipad uses the dedicated "Magpie Tests iPad" the same way.
selection=()
if [ "$dry_run" = 1 ]; then
  sim="<dry-run>"
elif [ "$ipad" = 1 ]; then
  sim="$(scripts/test-sim.sh --ipad)"
else
  sim="$(scripts/test-sim.sh)"
fi
if [ "$ipad" = 1 ]; then
  chosen=0
  for arg in ${passthrough[@]+"${passthrough[@]}"}; do
    case "$arg" in -only-testing:*) chosen=1 ;; esac
  done
  if [ "$chosen" = 0 ]; then
    for id in $( (printf '%s\n' "${ipad_smoke[@]}"; ipad_suites) | awk '!seen[$0]++'); do
      selection+=("-only-testing:$id")
    done
  fi
fi

if [ "$dry_run" = 1 ]; then
  echo xcodebuild test -project Magpie.xcodeproj -scheme Magpie -destination "platform=iOS Simulator,id=$sim" -quiet \
    ${release[@]+"${release[@]}"} ${selection[@]+"${selection[@]}"} ${passthrough[@]+"${passthrough[@]}"}
  exit 0
fi

xcodegen generate
# Round 47 R1: the simulator has finished booting before the tests start (test-sim.sh waits too; this is the guard
# right before xcodebuild, in case it was shut down meanwhile).
xcrun simctl bootstatus "$sim" -b >/dev/null
xcodebuild test -project Magpie.xcodeproj -scheme Magpie -destination "platform=iOS Simulator,id=$sim" -quiet \
  ${release[@]+"${release[@]}"} ${selection[@]+"${selection[@]}"} ${passthrough[@]+"${passthrough[@]}"}
