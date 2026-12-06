#!/usr/bin/env bash
set -euo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd "$(dirname "$0")/.."

# B1 (D120): `--release` runs the hosted suite in the optimised Release configuration (what TestFlight ships), with
# testability on. Build 14's Home bug showed only there. UI tests are left to the Debug run.
# Round 32 I2 (D453): `--ipad` runs on "Magpie Tests iPad" (scripts/test-sim.sh --ipad): the iPad suites (files under
# Tests/MagpieTests/IPad/ or named *IPad*, and Tests/MagpieUITests/*IPad*) plus the smoke list below; with your own
# -only-testing: arguments, only those. Any other arguments go to xcodebuild as they are (e.g.
# `scripts/test-app.sh -only-testing:MagpieTests/DeviceCopyTests`); before round 32 they were ignored.
release=()
ipad=0
while [ $# -gt 0 ]; do
  case "$1" in
    --release)
      release=(-configuration Release ENABLE_TESTABILITY=YES SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG -skip-testing:MagpieUITests)
      shift ;;
    --ipad) ipad=1; shift ;;
    *) break ;;
  esac
done
passthrough=("$@")

# The iPad smoke list: the app starts, Settings and the device words are the iPad's, a sign-in browses and plays
# (the dev-stack ones skip without MAGPIE_IT=1).
ipad_smoke=(
  MagpieTests/AppSmokeTests
  MagpieTests/DeviceCopyTests
  MagpieTests/SettingsIPadTests
  MagpieTests/SettingsTopLevelTests
  MagpieUITests/AppLaunchTests
  MagpieUITests/LetterIndexUITests
  MagpieUITests/BrowseFlowTests/testSignInBrowsePlay
  MagpieUITests/BrowseFlowTests/testAccountsAndServersPages
)

# The suites (struct or class names ending in Tests) declared in the iPad test files, as -only-testing: identifiers.
ipad_suites() {
  local target file
  for target in MagpieTests MagpieUITests; do
    for file in Tests/$target/IPad/*.swift Tests/$target/*IPad*.swift; do
      [ -f "$file" ] || continue
      grep -hoE '(struct|class) [A-Za-z0-9_]+Tests\b' "$file" | awk -v t="$target" '{ print t "/" $2 }'
    done
  done
}

# MAGPIE_IT=1: hand the dev-stack address and credentials to the UI tests (xcodebuild passes
# TEST_RUNNER_-prefixed variables to the test runner without the prefix). Guard G0: the file must
# carry the dev-stack marker and point at localhost. Credentials stay in dev/.env.local (git-ignored).
if [ "${MAGPIE_IT:-}" = "1" ]; then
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
fi

# C-I1 (G0): hosted tests launch the real app and UI tests reset its Keychain, so they run only on the dedicated
# "Magpie Tests" simulator (created if missing), never on one that may be signed in to real servers. Round 32 I2:
# --ipad uses the dedicated "Magpie Tests iPad" the same way.
selection=()
if [ "$ipad" = 1 ]; then
  sim="$(scripts/test-sim.sh --ipad)"
  chosen=0
  for arg in ${passthrough[@]+"${passthrough[@]}"}; do
    case "$arg" in -only-testing:*) chosen=1 ;; esac
  done
  if [ "$chosen" = 0 ]; then
    for id in $( (printf '%s\n' "${ipad_smoke[@]}"; ipad_suites) | awk '!seen[$0]++'); do
      selection+=("-only-testing:$id")
    done
  fi
else
  sim="$(scripts/test-sim.sh)"
fi

xcodegen generate
xcodebuild test -project Magpie.xcodeproj -scheme Magpie -destination "platform=iOS Simulator,id=$sim" -quiet \
  ${release[@]+"${release[@]}"} ${selection[@]+"${selection[@]}"} ${passthrough[@]+"${passthrough[@]}"}
