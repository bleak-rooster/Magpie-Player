#!/usr/bin/env bash
# Round 32 T5 (D490, G0): scripts/test-tv.sh passes only -only-testing:<id> and -skip-testing:<id> to xcodebuild, and
# runs only on "Magpie TV Tests". A -destination (a second simulator, maybe one signed in to real servers) or anything
# else is refused with exit 2 before a simulator or the project is touched. The accepted forms are checked with
# MAGPIE_TEST_APP_DRY_RUN=1, which prints the xcodebuild command and creates no simulator. TEST_TV=<path> checks
# another copy; a copy without dry-run support would run the real suite, so it is refused. Also: test-sim.sh refuses
# an unknown option and names "Magpie TV Tests" for --tv.
set -uo pipefail
cd "$(dirname "$0")/.."
script="${TEST_TV:-scripts/test-tv.sh}"
grep -q MAGPIE_TEST_APP_DRY_RUN "$script" || { echo "test-tv selftest: $script has no dry run; refusing to run it" >&2; exit 2; }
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

refused -destination "platform=tvOS Simulator,id=00000000-0000-0000-0000-000000000000"
refused -destination=platform=tvOS
refused -only-testing:MagpieTVTests -destination "platform=tvOS Simulator,id=00000000-0000-0000-0000-000000000001"
refused -only-testing MagpieTVTests
refused -only-testing:
refused -skip-testing:
refused -derivedDataPath /tmp/elsewhere
refused -scheme Magpie
refused --ipad
refused --bogus

out="$(dry)" || fail "a plain dry run exited $?"
[ "$(grep -o -- '-destination' <<< "$out" | wc -l | tr -d ' ')" = 1 ] || fail "not exactly one -destination: $out"
grep -q -- '-scheme MagpieTV ' <<< "$out" || fail "not the MagpieTV scheme: $out"
grep -q -- 'platform=tvOS Simulator' <<< "$out" || fail "not a tvOS simulator: $out"

out="$(dry -only-testing:MagpieTVTests)" || fail "-only-testing: exited $?"
grep -q -- '-only-testing:MagpieTVTests' <<< "$out" || fail "the caller's -only-testing was dropped: $out"
[ "$(grep -o -- '-destination' <<< "$out" | wc -l | tr -d ' ')" = 1 ] || fail "not exactly one -destination: $out"

out="$(dry --release -skip-testing:MagpieTVTests/TVSetupTests)" || fail "--release -skip-testing: exited $?"
grep -q -- '-configuration Release' <<< "$out" || fail "--release lost: $out"
grep -q -- '-skip-testing:MagpieTVUITests' <<< "$out" || fail "--release runs the UI tests: $out"
grep -q -- '-skip-testing:MagpieTVTests/TVSetupTests' <<< "$out" || fail "-skip-testing dropped: $out"

# test-sim.sh: --tv names the dedicated simulator; anything unknown is refused before simctl runs.
grep -q '"Magpie TV Tests"' scripts/test-sim.sh || fail "test-sim.sh doesn't name \"Magpie TV Tests\""
grep -q 'Apple-TV-4K-3rd-generation-1080p' scripts/test-sim.sh || fail "test-sim.sh --tv isn't the Apple TV 4K (3rd generation) (at 1080p)"
out="$(bash scripts/test-sim.sh --television 2>&1)"; status=$?
[ "$status" = 2 ] || fail "test-sim.sh --television exited $status, expected 2: $out"

if [ "$failures" = 0 ]; then echo "test-tv selftest: all checks passed"; else echo "test-tv selftest: $failures failed" >&2; exit 1; fi
