#!/usr/bin/env bash
# Round 32 I2 fix round 1 (review I2, G0): scripts/test-app.sh passes only -only-testing:<id> and -skip-testing:<id>
# to xcodebuild. A -destination (a second simulator, maybe one signed in to real servers) or anything else is refused
# with exit 2 before a simulator, the project or the dev stack is touched. The accepted forms are checked with
# MAGPIE_TEST_APP_DRY_RUN=1, which prints the xcodebuild command and creates no simulator.
# TEST_APP=<path> checks another copy of the script (used to show the check fails on the round 31 script). Round 32
# re-review N2: a copy without dry-run support would run the real suite on the destinations below, so it is refused.
set -uo pipefail
cd "$(dirname "$0")/.."
script="${TEST_APP:-scripts/test-app.sh}"
grep -q MAGPIE_TEST_APP_DRY_RUN "$script" || { echo "test-app selftest: $script has no dry run; refusing to run it" >&2; exit 2; }
failures=0

fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

refused() {
  local out status
  out="$(env -u MAGPIE_IT MAGPIE_TEST_APP_DRY_RUN=1 bash "$script" "$@" 2>&1)"; status=$?
  [ "$status" = 2 ] || fail "\"$*\" exited $status, expected 2 (refused): $out"
  case "$out" in *usage:*) ;; *) fail "\"$*\" didn't print the usage" ;; esac
}

dry() {
  env -u MAGPIE_IT MAGPIE_TEST_APP_DRY_RUN=1 bash "$script" "$@" 2>&1
}

refused -destination "platform=iOS Simulator,id=00000000-0000-0000-0000-000000000000"
refused -destination=platform=iOS
refused --ipad -destination "platform=iOS Simulator,id=00000000-0000-0000-0000-000000000000"
refused -only-testing:MagpieTests/DeviceCopyTests -destination "platform=iOS Simulator,id=00000000-0000-0000-0000-000000000001"
refused -only-testing MagpieTests/DeviceCopyTests
refused -skip-testing:
refused -derivedDataPath /tmp/elsewhere
refused --bogus

out="$(dry --ipad -only-testing:MagpieTests/DeviceCopyTests)" || fail "--ipad -only-testing: exited $?"
[ "$(grep -o -- '-destination' <<< "$out" | wc -l | tr -d ' ')" = 1 ] || fail "not exactly one -destination: $out"
grep -q -- '-only-testing:MagpieTests/DeviceCopyTests' <<< "$out" || fail "the caller's -only-testing was dropped: $out"
grep -q -- 'AppSmokeTests' <<< "$out" && fail "the smoke list ran beside the caller's -only-testing: $out"

out="$(dry --ipad)" || fail "--ipad exited $?"
grep -q -- '-only-testing:MagpieTests/AppSmokeTests' <<< "$out" || fail "--ipad lacks the smoke list: $out"
[ "$(grep -o -- '-only-testing:MagpieTests/SettingsIPadTests' <<< "$out" | wc -l | tr -d ' ')" = 1 ] \
  || fail "SettingsIPadTests not listed exactly once: $out"

out="$(dry --release -skip-testing:MagpieTests/AppSmokeTests)" || fail "--release -skip-testing: exited $?"
grep -q -- '-configuration Release' <<< "$out" || fail "--release lost: $out"
grep -q -- '-skip-testing:MagpieTests/AppSmokeTests' <<< "$out" || fail "-skip-testing dropped: $out"

if [ "$failures" = 0 ]; then echo "test-app selftest: all checks passed"; else echo "test-app selftest: $failures failed" >&2; exit 1; fi
