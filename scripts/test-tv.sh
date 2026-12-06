#!/usr/bin/env bash
# Round 32 T5 (D490): the Apple TV app's tests (scheme MagpieTV: MagpieTVTests and MagpieTVUITests) on the dedicated
# "Magpie TV Tests" simulator (scripts/test-sim.sh --tv, created if missing), never on any other: the UI tests launch
# the real app and reset its Keychain, and the owner's simulators may be signed in to real servers (G0, as
# scripts/test-app.sh). The TV tests use in-process fakes only; no dev stack is handed to them.
#   scripts/test-tv.sh [--release] [-only-testing:<id> | -skip-testing:<id>]...
# `--release` runs them in the optimised Release configuration with testability on (B1, D120), UI tests skipped, as
# scripts/archive.sh --platform tvos --upload does first. Only `-only-testing:<id>` and `-skip-testing:<id>` go to
# xcodebuild; anything else (a -destination above all) is refused with the usage, exit 2, before a simulator or the
# project is touched. scripts/test-tv-selftest.sh pins it. MAGPIE_TEST_APP_DRY_RUN=1 prints the xcodebuild command
# instead of running it (no simulator is created).
set -euo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")/.."

usage() {
  echo "usage: $0 [--release] [-only-testing:<id> | -skip-testing:<id>]..." >&2
  exit 2
}
release=()
passthrough=()
while [ $# -gt 0 ]; do
  case "$1" in
    --release)
      release=(-configuration Release ENABLE_TESTABILITY=YES SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG -skip-testing:MagpieTVUITests) ;;
    -only-testing:?*|-skip-testing:?*) passthrough+=("$1") ;;
    *) echo "refusing \"$1\": only -only-testing:<id> and -skip-testing:<id> are passed to xcodebuild" >&2; usage ;;
  esac
  shift
done

if [ "${MAGPIE_TEST_APP_DRY_RUN:-0}" = 1 ]; then
  echo xcodebuild test -project Magpie.xcodeproj -scheme MagpieTV -destination "platform=tvOS Simulator,id=<dry-run>" -quiet \
    ${release[@]+"${release[@]}"} ${passthrough[@]+"${passthrough[@]}"}
  exit 0
fi

sim="$(scripts/test-sim.sh --tv)"
xcodegen generate
xcodebuild test -project Magpie.xcodeproj -scheme MagpieTV -destination "platform=tvOS Simulator,id=$sim" -quiet \
  ${release[@]+"${release[@]}"} ${passthrough[@]+"${passthrough[@]}"}
